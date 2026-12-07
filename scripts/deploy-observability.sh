#!/usr/bin/env bash
# Install or update the observability stack on the VPS: Prometheus,
# blackbox_exporter, node-exporter, Grafana (apt packages under systemd) and k6.
# Idempotent: rerun after any config or dashboard change.
#
# Usage: scripts/deploy-observability.sh [--tls]
#   --tls   also install the nginx vhost and run Certbot for grafana.saniolabs.com
#           (DNS A record must already point at the VPS, see docs/adding-a-domain.md)
#
# This repo owns the main prometheus.yml; every project adds its own scrape
# file to /etc/prometheus/scrape.d/ (ADR-0015). Pieces that follow a project's
# metric names stay in that project's repo:
#   Baromio (pulseGuard, docs/observability/): scrape targets, blackbox modules,
#     Grafana datasources and dashboards.
#   chess-analysis-v3 (deploy/observability/): alert rules and dashboards; its
#     scrape targets are host facts (ports, token files) and live here.
# Host pieces (listen addresses, retention, Grafana server settings, nginx,
# node-exporter) live here in observability/. Runbook: docs/observability.md.
# Decisions: ADR-0014, ADR-0015.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source lib.sh

BAROMIO_REPO="${BAROMIO_REPO:-$HOME/Sites/pulseGuard}"
SRC="$BAROMIO_REPO/docs/observability"
CHESS_REPO="${CHESS_REPO:-$HOME/Sites/chess-analysis-v3}"
CHESS_SRC="$CHESS_REPO/deploy/observability"
HOST_SRC="$REPO_ROOT/observability"
DOMAIN="grafana.saniolabs.com"
VPS_IP="187.7.19.10"
WITH_TLS=0
[ "${1:-}" = "--tls" ] && WITH_TLS=1

for f in prometheus/prometheus.yml prometheus/blackbox.yml \
         grafana/provisioning/datasources/prometheus.yml grafana/provisioning/datasources/postgres.yml \
         grafana/provisioning/dashboards/baromio.yml \
         grafana/dashboards/baromio-overview.json grafana/dashboards/baromio-k6-load-test.json; do
  [ -f "$SRC/$f" ] || { echo "missing $SRC/$f (set BAROMIO_REPO?)" >&2; exit 1; }
done

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$HOST_SRC/prometheus/prometheus.yml" "$SRC/prometheus/blackbox.yml" "$stage/"
cp "$HOST_SRC/prometheus/scrape.d/host.yml" "$stage/scrape-host.yml"
cp "$HOST_SRC/node-exporter.env" "$HOST_SRC/alertmanager.yml" "$stage/"
# Baromio's file also has a global block; a scrape.d file may hold scrape_configs only.
sed -n '/^scrape_configs:/,$p' "$SRC/prometheus/prometheus.yml" > "$stage/scrape-baromio.yml"
[ -s "$stage/scrape-baromio.yml" ] || { echo "no scrape_configs in $SRC/prometheus/prometheus.yml" >&2; exit 1; }

# chess-analysis-v3 is optional: without its checkout (or before its files are on main) it is skipped.
if [ -f "$CHESS_SRC/prometheus/alerts.yml" ] && [ -f "$CHESS_SRC/grafana/dashboards/chess-api.json" ]; then
  mkdir "$stage/chess"
  cp "$HOST_SRC/prometheus/scrape.d/chess-analysis.yml" "$stage/chess/scrape.yml"
  cp "$CHESS_SRC/prometheus/alerts.yml" "$stage/chess/rules.yml"
  cp "$HOST_SRC/grafana-dashboards-chess-analysis.yml" "$stage/chess/provider.yml"
  cp "$CHESS_SRC/grafana/dashboards/"*.json "$stage/chess/"
else
  echo "    chess-analysis skipped (no $CHESS_SRC/prometheus/alerts.yml; set CHESS_REPO?)"
fi
cp "$SRC/grafana/provisioning/datasources/prometheus.yml" "$stage/ds-prometheus.yml"
cp "$SRC/grafana/provisioning/datasources/postgres.yml" "$stage/ds-postgres.yml"
cp "$SRC/grafana/provisioning/dashboards/baromio.yml" "$stage/dashboards-provider.yml"
cp "$SRC/grafana/dashboards/"*.json "$stage/"
cp "$HOST_SRC/grafana.env" "$HOST_SRC/nginx-grafana.conf" "$stage/"
COPYFILE_DISABLE=1 tar --no-xattrs -C "$stage" -czf "$stage.tgz" .
trap 'rm -rf "$stage" "$stage.tgz"' EXIT

echo "==> Uploading config"
scp_to_droplet "$stage.tgz" /tmp/observability.tgz

ssh_run "WITH_TLS=$WITH_TLS DOMAIN=$DOMAIN bash -s" <<'REMOTE'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
work=$(mktemp -d); tar -C "$work" -xzf /tmp/observability.tgz; rm -f /tmp/observability.tgz

echo "==> Packages"
install -d -m 0755 /etc/apt/keyrings
[ -f /etc/apt/keyrings/grafana.gpg ] || curl -fsSL https://apt.grafana.com/gpg.key | gpg --dearmor -o /etc/apt/keyrings/grafana.gpg
[ -f /etc/apt/keyrings/k6.gpg ] || curl -fsSL https://dl.k6.io/key.gpg | gpg --dearmor -o /etc/apt/keyrings/k6.gpg
echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" > /etc/apt/sources.list.d/grafana.list
echo "deb [signed-by=/etc/apt/keyrings/k6.gpg] https://dl.k6.io/deb stable main" > /etc/apt/sources.list.d/k6.list
if ! dpkg -s prometheus prometheus-blackbox-exporter prometheus-node-exporter grafana k6 prometheus-alertmanager >/dev/null 2>&1; then
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends prometheus prometheus-blackbox-exporter prometheus-node-exporter grafana k6 prometheus-alertmanager >/dev/null
fi

echo "==> Prometheus + blackbox + node-exporter (127.0.0.1 only)"
install -d -m 0755 /etc/prometheus/scrape.d /etc/prometheus/rules.d
install -m 0644 "$work/prometheus.yml" /etc/prometheus/prometheus.yml
install -m 0644 "$work/scrape-host.yml" /etc/prometheus/scrape.d/host.yml
install -m 0644 "$work/scrape-baromio.yml" /etc/prometheus/scrape.d/baromio.yml
install -m 0644 "$work/blackbox.yml" /etc/prometheus/blackbox.yml
if [ -d "$work/chess" ]; then
  install -d -m 0750 -o root -g prometheus /etc/prometheus/chess-analysis
  for t in api-token api-staging-token; do
    f=/etc/prometheus/chess-analysis/$t
    [ -s "$f" ] || (umask 077; openssl rand -hex 32 | tr -d '\n' > "$f")
    chown root:prometheus "$f"; chmod 0640 "$f"
  done
  install -m 0644 "$work/chess/scrape.yml" /etc/prometheus/scrape.d/chess-analysis.yml
  install -m 0644 "$work/chess/rules.yml" /etc/prometheus/rules.d/chess-analysis.yml
fi
if [ ! -s /etc/prometheus/baromio_metrics_token ]; then
  (umask 077; openssl rand -hex 32 > /etc/prometheus/baromio_metrics_token)
fi
chown root:prometheus /etc/prometheus/baromio_metrics_token; chmod 0640 /etc/prometheus/baromio_metrics_token
promtool check config /etc/prometheus/prometheus.yml >/dev/null

install -m 0644 "$work/alertmanager.yml" /etc/prometheus/alertmanager.yml
amtool check-config /etc/prometheus/alertmanager.yml >/dev/null
# No clustering: the default would open a gossip port on every interface.
cat > /etc/prometheus/alertmanager.env <<'EOF'
ARGS="--config.file=/etc/prometheus/alertmanager.yml --storage.path=/var/lib/prometheus/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address="
EOF
install -d /etc/systemd/system/prometheus-alertmanager.service.d
printf '[Service]\nEnvironmentFile=/etc/prometheus/alertmanager.env\n' > /etc/systemd/system/prometheus-alertmanager.service.d/host.conf

# Drop-ins: a later EnvironmentFile wins, so the packaged /etc/default files stay untouched.
cat > /etc/prometheus/baromio.env <<'EOF'
ARGS="--web.listen-address=127.0.0.1:9090 --storage.tsdb.retention.time=90d --web.enable-remote-write-receiver"
EOF
cat > /etc/prometheus/blackbox-baromio.env <<'EOF'
ARGS="--config.file=/etc/prometheus/blackbox.yml --web.listen-address=127.0.0.1:9115"
EOF
install -d /etc/systemd/system/prometheus.service.d /etc/systemd/system/prometheus-blackbox-exporter.service.d /etc/systemd/system/grafana-server.service.d
printf '[Service]\nEnvironmentFile=/etc/prometheus/baromio.env\n' > /etc/systemd/system/prometheus.service.d/baromio.conf
printf '[Service]\nEnvironmentFile=/etc/prometheus/blackbox-baromio.env\n' > /etc/systemd/system/prometheus-blackbox-exporter.service.d/baromio.conf
install -m 0644 "$work/node-exporter.env" /etc/prometheus/node-exporter.env
install -d /etc/systemd/system/prometheus-node-exporter.service.d
printf '[Service]\nEnvironmentFile=/etc/prometheus/node-exporter.env\n' > /etc/systemd/system/prometheus-node-exporter.service.d/host.conf

echo "==> Grafana (127.0.0.1:3012)"
install -m 0640 -o root -g grafana "$work/grafana.env" /etc/grafana/baromio.env
[ -f /etc/grafana/baromio.secrets.env ] || install -m 0640 -o root -g grafana /dev/null /etc/grafana/baromio.secrets.env
printf '[Service]\nEnvironmentFile=/etc/grafana/baromio.env\nEnvironmentFile=-/etc/grafana/baromio.secrets.env\n' > /etc/systemd/system/grafana-server.service.d/baromio.conf

install -m 0644 "$work/ds-prometheus.yml" /etc/grafana/provisioning/datasources/baromio-prometheus.yml
if grep -q '^BAROMIO_PG_HOST=.' /etc/grafana/baromio.secrets.env; then
  install -m 0640 -o root -g grafana "$work/ds-postgres.yml" /etc/grafana/provisioning/datasources/baromio-postgres.yml
else
  rm -f /etc/grafana/provisioning/datasources/baromio-postgres.yml
  echo "    PostgreSQL datasource skipped (no BAROMIO_PG_HOST in baromio.secrets.env)"
fi
install -m 0644 "$work/dashboards-provider.yml" /etc/grafana/provisioning/dashboards/baromio.yml
install -d -m 0755 -o grafana -g grafana /var/lib/grafana/dashboards /var/lib/grafana/dashboards/baromio
install -m 0644 -o grafana -g grafana "$work"/*.json /var/lib/grafana/dashboards/baromio/
if [ -d "$work/chess" ]; then
  install -m 0644 "$work/chess/provider.yml" /etc/grafana/provisioning/dashboards/chess-analysis.yml
  install -d -m 0755 -o grafana -g grafana /var/lib/grafana/dashboards/chess-analysis
  install -m 0644 -o grafana -g grafana "$work"/chess/*.json /var/lib/grafana/dashboards/chess-analysis/
fi

systemctl daemon-reload
systemctl enable -q prometheus prometheus-alertmanager prometheus-blackbox-exporter prometheus-node-exporter grafana-server
# On first install the package starts it with its defaults, which fail without a private IP and hit the start limit.
systemctl reset-failed prometheus-alertmanager 2>/dev/null || true
systemctl restart prometheus prometheus-alertmanager prometheus-blackbox-exporter prometheus-node-exporter grafana-server

# First run only: a random admin password, kept on the VPS, never printed.
if [ ! -s /root/.grafana-admin-password ]; then
  for i in $(seq 1 60); do curl -fs http://127.0.0.1:3012/api/health >/dev/null && break; sleep 1; done
  (umask 077; openssl rand -base64 30 | tr -d '\n/+=' > /root/.grafana-admin-password)
  grafana cli --homepath /usr/share/grafana --config /etc/grafana/grafana.ini admin reset-admin-password "$(cat /root/.grafana-admin-password)" >/dev/null
fi

if [ "$WITH_TLS" = 1 ]; then
  echo "==> nginx + Certbot for $DOMAIN"
  if [ ! -f "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" ]; then
    install -m 0644 "$work/nginx-grafana.conf" "/etc/nginx/sites-available/$DOMAIN"
    ln -sf "/etc/nginx/sites-available/$DOMAIN" "/etc/nginx/sites-enabled/$DOMAIN"
    nginx -t -q && systemctl reload nginx
    # The VPS already has a registered Certbot account, so no -m is needed.
    certbot --nginx -d "$DOMAIN" --non-interactive --agree-tos --redirect >/dev/null
  fi
  nginx -t -q && systemctl reload nginx
fi
rm -rf "$work"

echo "==> Verify"
sleep 3
systemctl is-active prometheus prometheus-alertmanager prometheus-blackbox-exporter prometheus-node-exporter grafana-server | paste -sd' ' -
ss -ltn | awk '{print $4}' | grep -E ':(9090|9093|9094|9100|9115|3012)$' | sort | paste -sd' ' -
for i in $(seq 1 60); do curl -fs http://127.0.0.1:3012/api/health >/dev/null && break; sleep 1; done
curl -s http://127.0.0.1:3012/api/health | tr -d '\n'; echo
curl -s -u "admin:$(cat /root/.grafana-admin-password)" 'http://127.0.0.1:3012/api/search?type=dash-db' | python3 -c 'import json,sys; print("    dashboards:", ", ".join(d["title"] for d in json.load(sys.stdin)))'
sleep 30
curl -fs http://127.0.0.1:9090/api/v1/targets | python3 -c 'import json,sys; [print("   ", t["labels"]["job"], t["labels"].get("instance"), t["health"], t.get("lastError","")[:80]) for t in json.load(sys.stdin)["data"]["activeTargets"]]'
REMOTE
echo "Done. Grafana admin password: ssh root@$VPS_IP cat /root/.grafana-admin-password"
