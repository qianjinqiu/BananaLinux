#!/bin/bash
# perf/queue14.sh : where the emulator's thread's time goes in the games that capture the display every frame (Zelda:
# Phantom Hourglass, Metroid Prime Hunters), in fast-forward: the in-process profiler (prof.hz, prof.lr) on that thread.
# From boot under Pokémon White's path (the overlay), fast-forward 3x from the first frame, 15 s to settle and 25 s
# sampled, from at most 60 C (the shares, not the frames a second, are what is read). The binary unstripped beside
# itself for the names (prof.syms).
#   env BIN=fps3 GAMES="zeldaph mphunters" EXTRA="k=v ..."
cd /e/bananaos/.ref/perf
BIN=${BIN:-fps3}
GAMES=${GAMES:-"zeldaph mphunters"}
K=/data/bananads/prof
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
SCP="scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes"
FF="kms.ff_speed=3 kms.ff_auto=1 kms.stats=60 cpugov.min_khz=1608000 cpugov.max_khz=1608000 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
$S "mkdir -p $K/bin $K/roms $K/out $K/saves $K/states $K/scratch $K/logs"
$SCP push/$BIN root@192.168.5.12:$K/bin/$BIN
for g in $GAMES; do $SCP "../roms/regress/$g.nds" root@192.168.5.12:$K/roms/$g.nds; done
$S "chmod 755 $K/bin/$BIN; sha256sum $K/bin/$BIN | cut -c1-16"
for g in $GAMES; do
    r="p14-$g"
    $S "rm -rf $K/saves-$g $K/states-$g; mkdir -p $K/saves-$g $K/states-$g"
    TMAX=600 SOAK=30 OVERLAY="$K/roms/$g.nds" bash dev.sh $BIN "$r" 25 15 $FF prof.hz=1000 prof.lr=on prof.syms=$K/bin/$BIN ${EXTRA:-} \
        "BANANADS_SAVE_DIR=$K/saves-$g" "BANANADS_STATE_DIR=$K/states-$g" > /dev/null 2>&1
    echo "=== $g"
    python sum1.py "$r" | sed -n '2,3p' | cut -c1-200
    grep -a -h -E "^\[2d\] 2D thread|unit A 3D lines|unit B lines drawn" runs/$r/logs/$r.log | cut -c1-260
    grep -a -h -E "^\[prof\]" runs/$r/logs/$r.log | cut -c1-230 | head -90
    $S "rm -rf $K/saves-$g $K/states-$g"
done
$S "echo mounts left: \$(grep -c nds/P.Pokemon /proc/mounts) \$(grep -c usr/bin/bananads /proc/mounts); ls /data/banana/bananads.env 2>&1 | head -1"
echo QUEUE14_DONE
