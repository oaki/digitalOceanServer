# digitalOceanServer

Infrastructure documentation & scripts for the Hostinger VPS at
`187.7.19.10` (Ubuntu 26.04, hosts chess-analysis.com and related
projects; migrated from the DigitalOcean Droplet, see ADR-0013). This repo is the source of truth for what runs there and how to
change it — it replaced the old `droplet` Claude skill, which held the same
knowledge as unstructured prose with no tracked state.

- **[CONTEXT.md](./CONTEXT.md)** — domain glossary (Service, Static Site,
  Domain, Mail Alias, Deployment, Inventory)
- **[docs/](./docs/)** — runbooks: connecting, deploying a service, deploying
  a static site, adding a domain, adding a mail alias, common operations
- **[docs/adr/](./docs/adr/)** — why things are set up this way
- **[docs/analytics.md](./docs/analytics.md)** - self-hosted Umami at
  analytics.saniolabs.com: add analytics to a site, upgrade Umami
- **[docs/observability.md](./docs/observability.md)** - shared Grafana, Prometheus,
  blackbox, node-exporter and k6 for Baromio and chess-analysis-v3
  (grafana.saniolabs.com): deploy with
  `scripts/deploy-observability.sh`, secrets, load tests
- **[inventory/](./inventory/)** — current state as data: `services.yml`,
  `domains.yml`, `mail-aliases.yml`, `analytics.yml`
- **[scripts/](./scripts/)** — local bash scripts wrapping SSH to actually
  make changes (nothing is installed on the droplet itself)

Start at [docs/connecting.md](./docs/connecting.md).
