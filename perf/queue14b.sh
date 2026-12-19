#!/bin/bash
# perf/queue14b.sh : the two display-capture games at NORMAL speed with the release defaults (kms.autoskip on): does the
# game keep its 60? (queue14 profiled them in fast-forward.) From boot under Pokémon White's path, 15 s to settle, 25 s
# read, from at most 60 C.   env BIN=fps3 GAMES="zeldaph mphunters"
cd /e/bananaos/.ref/perf
BIN=${BIN:-fps3}
GAMES=${GAMES:-"zeldaph mphunters"}
K=/data/bananads/prof
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
for g in $GAMES; do
    r="p14b-$g"
    $S "rm -rf $K/saves-$g $K/states-$g; mkdir -p $K/saves-$g $K/states-$g"
    TMAX=600 SOAK=30 OVERLAY="$K/roms/$g.nds" bash dev.sh $BIN "$r" 25 15 $NS "BANANADS_SAVE_DIR=$K/saves-$g" "BANANADS_STATE_DIR=$K/states-$g" > /dev/null 2>&1
    echo "=== $g"
    python sum1.py "$r" | sed -n '2,3p' | cut -c1-200
    $S "rm -rf $K/saves-$g $K/states-$g"
done
echo QUEUE14B_DONE
