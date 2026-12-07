# Alertmanager mails the serious chess-analysis alerts

The chess-analysis rules were evaluated but nobody was told. The owner chose
(2026-12-08) e-mail for serious things only. We run the Ubuntu
`prometheus-alertmanager` package on the VPS, bound to localhost, sending through
the Postfix that is already there from `alerty@chess-analysis.com` (SPF names
this host).

Rejected: recreating the rules as Grafana-managed alerts, which would move them
out of the project repo and its `promtool` tests; a paid mail or paging service,
which one VPS and one owner do not need.

Consequence: if the whole VPS is down, no mail leaves it. Baromio's outside
monitors cover that case.
