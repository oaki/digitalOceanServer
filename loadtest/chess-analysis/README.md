# Load test of chess-analysis on an isolated copy on the VPS

First run on 2026-12-07 with the owner's approval; results in the chess-analysis repo, `docs/observability.md`.

`setup.sh` copies the production app **without any `.env`** to `/opt/loadtest-chess`, creates a throwaway
PostgreSQL there, adds 39 ms to it (the distance to the Websupport database), starts the API on 4999 and six
fake engines. Everything runs in `loadtest.slice`: at most 2 of the 4 cores and no network beyond localhost.
Production's app, database and engines are not touched. `run.sh` stops the test when production's `/readyz`
is slow three times in a row. It still shares the VPS, so run it at a quiet hour and not during a promotion.

```bash
ssh root@187.7.19.10 mkdir -p /opt/loadtest-chess/lt
scp loadtest/chess-analysis/* root@187.7.19.10:/opt/loadtest-chess/lt/
ssh root@187.7.19.10 'bash /opt/loadtest-chess/lt/setup.sh'
ssh root@187.7.19.10 'cd /opt/loadtest-chess && bash lt/start.sh 20 && bash lt/run.sh explorer 40 && bash lt/run.sh explorer 150'
ssh root@187.7.19.10 'cd /opt/loadtest-chess && bash lt/run.sh analysis 12 1200'
ssh root@187.7.19.10 'cp /opt/loadtest-chess/lt/teardown.sh /root/ && bash /root/teardown.sh && rm /root/teardown.sh'
```

- `start.sh <pool>` (re)starts the copy with `DB_POOL_MAX`. Warm it with `explorer 40` before a heavy step:
  a cold pool under full load gives much worse numbers.
- `run.sh explorer <requests/s>`: 60 s of `position` queries; `degraded` is the share of answers missing data.
- `run.sh analysis <people> <offset>`: 120 s of people waiting for 10 s analyses; use a new offset each time.
- The results also go to Prometheus (`testid=vps-copy-…`), row *Load test (k6)* of the chess dashboard.
