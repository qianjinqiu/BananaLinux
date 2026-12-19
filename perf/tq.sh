#!/bin/bash
# perf/tq.sh : the temperature query of dev.sh, on its own (prints what the loop sees)
SSH="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes -o ConnectTimeout=8 root@192.168.5.12"
for i in $(seq 1 2); do
    t0=$(date +%s)
    t=$($SSH 'for z in /sys/class/thermal/thermal_zone*; do cat $z/temp 2>/dev/null; done | sort -n | tail -1' 2>/dev/null | tr -d '\r')
    t1=$(date +%s)
    if [ -n "$t" ] && [ "$t" -le "${TMAX:-500}" ]; then r=cool; else r=wait; fi
    echo "t=[$t] seconds=$((t1-t0)) TMAX=${TMAX:-500} -> $r"
    sleep 1
done
