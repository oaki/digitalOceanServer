#!/usr/bin/env bash
# Builds a throwaway copy of the app on the VPS: own PostgreSQL, no .env of production, no network
# beyond localhost, all processes inside a slice capped at 2 of the 4 cores. teardown.sh removes it.
set -euo pipefail
B=/opt/loadtest-chess
SRC=/opt/apps/chess-analysis-v3
PG=/usr/lib/postgresql/16/bin

mkdir -p $B/{app,bin,sock,out}
rsync -a --exclude='.env*' --exclude='/apps' --exclude='/.git' "$SRC/" $B/app/
cp /root/.nvm/versions/node/v24.18.1/bin/node $B/bin/node
cp $B/lt/delay.js $B/lt/fake-engine.js $B/bin/
chmod 755 $B/bin/fake-engine.js
cp $B/lt/seed.ts $B/app/server/loadtest-seed.ts
chmod -R o+rX $B
echo "env files in the copy: $(find $B/app -name '.env*' -not -name '*.example' -not -path '*/node_modules/*' | wc -l)"

cat > /run/systemd/system/loadtest.slice <<EOF
[Slice]
CPUQuota=200%
CPUWeight=20
MemoryMax=5G
IPAddressDeny=any
IPAddressAllow=localhost
EOF
systemctl daemon-reload

install -d -o postgres -g postgres -m 700 $B/pg
chown postgres $B/sock
sudo -u postgres $PG/initdb -D $B/pg -A trust -U postgres >/dev/null
systemd-run -q --unit=lt-pg --slice=loadtest.slice --uid=postgres $PG/postgres -D $B/pg -p 5599 -h 127.0.0.1 -k $B/sock -c max_connections=100 -c shared_buffers=1GB
for i in $(seq 30); do $PG/pg_isready -q -h 127.0.0.1 -p 5599 && break; sleep 1; done
$PG/createdb -h 127.0.0.1 -p 5599 -U postgres chess

KEY=$($B/bin/node -e 'const {generateKeyPairSync}=require("crypto"); console.log(generateKeyPairSync("ed25519").privateKey.export({format:"pem",type:"pkcs8"}).trim().replace(/\n/g,"\\n"))')
umask 022
cat > $B/api.env <<EOF
APP_ENV=development
HTTP_PORT=4999
TOKEN_SIGNING_KEY="$KEY"
CLOUD_EVAL_ENABLED=false
TB_LICHESS_FALLBACK=false
LOCAL_ENGINE_PATH=off
PM2_LOG_DIR=off
PM2_BIN=off
ADMIN_EMAILS=nobody@loadtest.test
EOF
DIRECT=postgres://postgres@127.0.0.1:5599/chess
cd $B/app/server
$B/bin/node --env-file=$B/api.env --import tsx -e '' && DATABASE_URL=$DIRECT $B/bin/node --env-file=$B/api.env --import tsx src/cli/migrate.ts | tail -2
DATABASE_URL=$DIRECT OUT_DIR=$B/out API_JS=$B/app/scripts/load/api.js $B/bin/node --env-file=$B/api.env --import tsx loadtest-seed.ts
SECRETS=$(DATABASE_URL=$DIRECT $B/bin/node --env-file=$B/api.env --import tsx src/cli/createWorker.ts --name loadtest --count 6)
chmod -R o+rX $B/out $B/api.env

systemd-run -q --unit=lt-delay --slice=loadtest.slice --uid=nobody $B/bin/node $B/bin/delay.js
sleep 1
systemd-run -q --unit=lt-api --slice=loadtest.slice --uid=nobody -p WorkingDirectory=$B/app/server -p CPUWeight=400 \
  --setenv=HOME=/tmp --setenv=DATABASE_URL=postgres://postgres@127.0.0.1:5600/chess \
  $B/bin/node --env-file=$B/api.env --import tsx src/main.ts
for i in $(seq 60); do curl -fs -m 2 http://127.0.0.1:4999/readyz >/dev/null && break; sleep 1; done
systemd-run -q --unit=lt-worker --slice=loadtest.slice --uid=nobody -p WorkingDirectory=$B/app/worker \
  --setenv=HOME=/tmp --setenv=WORKER_SECRET="$SECRETS" --setenv=API_WS_URL=ws://127.0.0.1:4999/v1/workers/connect \
  --setenv=STOCKFISH_PATH=$B/bin/fake-engine.js --setenv=THREADS=1 --setenv=HASH_MB=16 --setenv=IDLE_WORK=false \
  $B/bin/node --import tsx src/main.ts
sleep 8
echo "readyz: $(curl -s -m 5 http://127.0.0.1:4999/readyz)"
echo "outside network from the slice: $(systemd-run -q --pipe --wait --slice=loadtest.slice --uid=nobody curl -s -m 5 -o /dev/null -w '%{http_code}' https://v3.chess-analysis.com/healthz || true)"
