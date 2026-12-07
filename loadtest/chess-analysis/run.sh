#!/usr/bin/env bash
# One load step with a watchdog on production: stops the whole slice when production gets slow.
#   run.sh explorer <requests per second>     run.sh analysis <people> [offset]
set -euo pipefail
B=/opt/loadtest-chess
KIND=$1
N=$2
OUT=$B/out/step-$KIND-$N.log

watch_prod() {
  local bad=0
  while true; do
    read -r code time < <(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}\n' http://127.0.0.1:3007/readyz || echo "000 5")
    echo "$code $time" >> $B/out/prod-$KIND-$N.log
    if [ "$code" != 200 ] || awk -v t="$time" 'BEGIN{exit !(t>0.5)}'; then bad=$((bad+1)); else bad=0; fi
    if [ $bad -ge 3 ]; then
      echo "ABORT: production readyz $code ${time}s" | tee -a $OUT
      systemctl stop loadtest.slice
      exit 0
    fi
    sleep 3
  done
}
: > $B/out/prod-$KIND-$N.log
watch_prod & WATCH=$!
trap 'kill $WATCH 2>/dev/null || true' EXIT

cpu_usage() { awk '/^usage_usec/{print $2}' /sys/fs/cgroup/loadtest.slice/lt-api.service/cpu.stat; }
before=$(cpu_usage); t0=$(date +%s)
extra=()
[ "$KIND" = explorer ] && extra=(--setenv=RATE="$N")
[ "$KIND" = analysis ] && extra=(--setenv=USERS="$N" --setenv=OFFSET="${3:-0}")
systemd-run -q --pipe --wait --slice=loadtest.slice --uid=nobody --setenv=HOME=/tmp \
  --setenv=K6_PROMETHEUS_RW_SERVER_URL=http://127.0.0.1:9090/api/v1/write --setenv=K6_PROMETHEUS_RW_TREND_STATS="p(95),p(99),avg,max" \
  "${extra[@]}" \
  k6 run --quiet -o experimental-prometheus-rw --tag project=chess-analysis --tag testid=vps-copy-$(date +%Y%m%d)-$KIND-$N $B/lt/$KIND.js >> $OUT 2>&1 || true
after=$(cpu_usage); t1=$(date +%s)
grep -h -E '^RESULT|ABORT' $OUT | tail -2 || tail -5 $OUT
awk -v a="$before" -v b="$after" -v s=$((t1-t0)) 'BEGIN{printf "api cpu: %.2f cores on average\n", (b-a)/1e6/s}'
sort -k2 -n $B/out/prod-$KIND-$N.log | awk '{t[NR]=$2; if($1!=200)e++} END{printf "production readyz during step: median %.3f s, max %.3f s, errors %d\n", t[int((NR+1)/2)], t[NR], e+0}'
