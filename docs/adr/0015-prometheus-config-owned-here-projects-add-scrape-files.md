# Prometheus main config owned here, projects add scrape files

**Date:** 2026-12-04
**Status:** Accepted

## Context

ADR-0014 took the whole `/etc/prometheus/prometheus.yml` from the pulseGuard
repo, because Baromio was the only project in Grafana. chess-analysis-v3 runs
on the same VPS (API production :3007, staging :3011) and now exposes
`/v1/ops/prometheus`. Adding its jobs to pulseGuard's file would make one
project's repo own another project's monitoring, and every Baromio deploy
would decide whether chess-analysis is scraped.

## Decision

1. This repo owns `/etc/prometheus/prometheus.yml`: `global`, plus
   `scrape_config_files: /etc/prometheus/scrape.d/*.yml` and
   `rule_files: /etc/prometheus/rules.d/*.yml` (Prometheus 2.43+).
2. One scrape file per project in `scrape.d/`, job names prefixed by the
   project (`chess_api`, `baromio_app`). Baromio's file is pulseGuard's
   `prometheus.yml` from its `scrape_configs:` line on, so pulseGuard needs no change.
3. Scrape targets of services that run on this host (ports, token files) are
   host facts and live here. Dashboards and alert rules follow a project's
   metric names and stay in that project's repo.
4. node-exporter (127.0.0.1:9100) is a host component, job `node`, for every project.
5. `scripts/deploy-observability.sh` stays the single deploy; a missing
   project checkout skips that project instead of failing.

## Alternatives considered

- **chess jobs in pulseGuard's prometheus.yml**: no new mechanism, but the
  wrong owner, and a Baromio change could drop chess-analysis silently.
- **A second Prometheus and Grafana for chess-analysis (Docker)**: a second
  login and stack on the same VPS for no gain.

## Consequences

- pulseGuard's file must keep `scrape_configs:` as its last top-level key;
  `promtool check config` in the deploy fails otherwise.
- The `prometheus` self-scrape job stays in Baromio's file for now; moving it
  here needs the same change in pulseGuard, or job names collide.
