#!/usr/bin/env bash
# (Re)starts the processes of the throwaway copy. start.sh [database pool size]
set -euo pipefail
B=/opt/loadtest-chess
PG=/usr/lib/postgresql/16/bin
POOL=${1:-20}
systemctl stop lt-worker lt-api lt-delay lt-pg 2>/dev/null || true
systemctl reset-failed lt-worker lt-api lt-delay lt-pg 2>/dev/null || true
systemd-run -q --unit=lt-pg --slice=loadtest.slice --uid=postgres $PG/postgres -D $B/pg -p 5599 -h 127.0.0.1 -k $B/sock -c max_connections=100 -c shared_buffers=1GB
for i in $(seq 30); do $PG/pg_isready -q -h 127.0.0.1 -p 5599 && break; sleep 1; done
cd $B/app/server
SECRETS=$(DATABASE_URL=postgres://postgres@127.0.0.1:5599/chess $B/bin/node --env-file=$B/api.env --import tsx src/cli/createWorker.ts --name "loadtest-$(date +%s)" --count 6)
psql -q -h 127.0.0.1 -p 5599 -U postgres chess -c "DELETE FROM ops.analysis_job" >/dev/null
systemd-run -q --unit=lt-delay --slice=loadtest.slice --uid=nobody $B/bin/node $B/bin/delay.js
sleep 1
systemd-run -q --unit=lt-api --slice=loadtest.slice --uid=nobody -p WorkingDirectory=$B/app/server -p CPUWeight=400 \
  --setenv=HOME=/tmp --setenv=DATABASE_URL=postgres://postgres@127.0.0.1:5600/chess --setenv=DB_POOL_MAX=$POOL \
  $B/bin/node --env-file=$B/api.env --import tsx src/main.ts
for i in $(seq 60); do curl -fs -m 2 http://127.0.0.1:4999/readyz >/dev/null && break; sleep 1; done
systemd-run -q --unit=lt-worker --slice=loadtest.slice --uid=nobody -p WorkingDirectory=$B/app/worker \
  --setenv=HOME=/tmp --setenv=WORKER_SECRET="$SECRETS" --setenv=API_WS_URL=ws://127.0.0.1:4999/v1/workers/connect \
  --setenv=STOCKFISH_PATH=$B/bin/fake-engine.js --setenv=THREADS=1 --setenv=HASH_MB=16 --setenv=IDLE_WORK=false \
  $B/bin/node --import tsx src/main.ts
sleep 8
echo "pool $POOL: $(curl -s -m 5 http://127.0.0.1:4999/readyz)"
