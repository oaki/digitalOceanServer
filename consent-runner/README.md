# Consent Runner on the VPS: installed, checked, switched off

Installed on 187.7.19.10 on 2026-12-07 as a backup for the Mac runner. The service is **disabled** and has no
token: the VPS is in Manchester (GB, checked with Cloudflare trace and ipinfo.io), and Baromio's ADR-0061 lets a
runner claim scans only from the EU.

On the server: `/opt/consent-runner` (runner symlinked from `/opt/pulseGuard-monorepo`, Node 24, current
`chrome-headless-shell`), `/etc/systemd/system/consent-runner.service` plus the drop-in `vps.conf`, and the AppArmor
profile `/etc/apparmor.d/baromio-consent-chrome`.

`vps-check.mjs` ran inside a throwaway copy of the unit: loopback, the VPS's own addresses, private ranges and other
projects' files were unreachable, Chrome started with its sandbox on, and a trial scan of baromio.io completed. The
only failed line was the EU check.

To switch it on (owner's decision): mint a token through `/cron-trigger/mint-consent-runner-token/{secret}` with a
priority below the Mac runner's, write `/etc/consent-runner.env` (`BAROMIO_URL`, `CONSENT_RUNNER_TOKEN`,
`CONSENT_RUNNER_OWN_ADDRESSES`, `CONSENT_RUNNER_ISOLATION_CHECK=1`, `CONSENT_RUNNER_CAPABILITIES`, browser limits as
in the Mac installer, `CONSENT_RUNNER_EU_ONLY` according to the decision), then `systemctl enable --now
consent-runner`. Re-run the check first: the Chrome path in `vps.conf` names an exact version.
