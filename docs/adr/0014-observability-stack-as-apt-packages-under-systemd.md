# Observability stack as apt packages under systemd, config from two repos

**Date:** 2026-12-04
**Status:** Accepted, point 4 amended by ADR-0015 (main Prometheus config owned here)

## Context

Baromio (pulseGuard repo) needs an outside view of whether it keeps up:
dashboards, history and alerts that keep working when its Websupport hosting
stalls (pulseGuard ADR-0066). ableneo's Tech Radar (Backend / Platforms
2026.09) has Grafana, Prometheus and k6 in Adopt. This VPS already runs nginx,
Certbot, PostgreSQL 16 and every other Service, with 4 vCPU and 15 GB RAM.

## Decision

1. Grafana, Prometheus, blackbox_exporter and k6 are installed from apt
   (Ubuntu, apt.grafana.com, dl.k6.io) and run as their packaged systemd
   units. No Docker, no PM2.
2. Our settings go into systemd drop-ins that load an extra `EnvironmentFile`;
   the packaged `/etc/default/*` files are never edited, so upgrades do not prompt.
3. Every daemon listens on 127.0.0.1 only. nginx exposes Grafana at
   `grafana.saniolabs.com` with a Certbot certificate.
4. Host settings live in this repo (`observability/`); scrape targets,
   blackbox modules, datasources and dashboards live in the pulseGuard repo
   (`docs/observability/`), because they follow Baromio's metric names.
   `scripts/deploy-observability.sh` combines both.
5. Secrets (Grafana admin password, metrics token, database password) are
   generated or kept on the VPS only.

## Alternatives considered

| Alternative | Why not |
|-------------|---------|
| Docker Compose | No Docker on this VPS (ADR-0012 reasoning); a daemon for three single-binary services adds parts without removing any |
| Copy all config into this repo | Dashboards and scrape config would drift from Baromio's metric names; they belong next to the code that defines them |
| Grafana Cloud free tier | Sends Baromio's operational data to a third party and adds an account to manage; the VPS has room |
| Expose Prometheus publicly for k6 from a laptop | k6 runs on the VPS instead, so Prometheus never leaves localhost |

## Consequences

- One script deploys and verifies the whole stack; reruns are safe.
- A deploy needs a local pulseGuard checkout; the script fails fast if a file is missing.
- `inventory/services.yml` tracks the three units under `systemd_services`,
  with Grafana on port 3012. Found while doing this: port 3011 is used by
  chess-analysis-v3-staging's server, which the inventory did not list.
