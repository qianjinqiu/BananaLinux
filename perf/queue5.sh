#!/bin/bash
# perf/queue5.sh : after queue4's steps 2-4: HeartGold in fast-forward (the baseline's and the new build's), the emulator's
# thread profile with everything on, and the heat side of fast-forward: three-minute runs with the drawn frames spaced
# one every three and one every four refreshes (kms.ff_draw=3 / 4) against queue4's q-long (one a refresh). The
# emulator's thread never waits for a drawn frame (kms.ff_render=idle), but the render threads' work is heat, and a
# fast-forward run from 50 C reaches the 70 C trip within its 40 s. Each run starts from at most 50 C.
#   env BIN=int11  env ALL="<settings>"
cd /e/bananaos/.ref/perf
BIN=${BIN:-int11}
ALL=${ALL-"render.2d_skip_a=on render.gengis_skipid=1 jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on"}
HGR="/data/roms/nds/P Pokemon Gen2RE 灵魂之银(RPG).nds"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
short() {  # short <binary> <run> <settings...>: a 40 s fast-forward run from at most 50 C
    TMAX=500 bash dev.sh $1 "$2" 40 20 $COMMON "${@:3}" > /dev/null 2>&1
    grep -E "start temperature" runs/$2/report.txt | tr '\n' ' '
    bash ffsum.sh "$2" | sed -n '1,3p' | cut -c1-430
}
long() {  # long <run> <settings...>: three minutes
    TMAX=500 bash dev.sh $BIN "$1" 180 20 $COMMON $ALL "${@:2}" > /dev/null 2>&1
    grep -E "start temperature" runs/$1/report.txt | tr '\n' ' '
    bash ffsum.sh "$1" | sed -n '2p;3p' | cut -c1-430
    echo -n "   seconds at (clock kHz, cooling state, tens of C): "
    grep -E "^[0-9]+:[0-9]+:[0-9]+ " runs/$1/report.txt | awk '{t=substr($4,1,2); print $3, $5, t}' | sort | uniq -c | sort -k2,2n -k3,3n | awk '{printf "%ss@%s/%s/%sC ", $1, $2, $3, $4}'
    echo
}
echo "=== 5. HeartGold at 4x in fast-forward: the baseline, the new build with everything on"
TMAX=500 ROM="$HGR" bash dev.sh baseline hg-base 40 20 $COMMON > /dev/null 2>&1
bash ffsum.sh hg-base | sed -n '1,3p' | cut -c1-430
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-all 40 20 $COMMON $ALL > /dev/null 2>&1
bash ffsum.sh hg-all | sed -n '1,3p' | cut -c1-430
echo "=== 6. the emulator's thread with everything on (PERFMAP names the JIT's blocks)"
TMAX=500 bash dev.sh $BIN q-prof 40 20 $COMMON $ALL prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-all.txt MELONDS_JIT_PERFMAP=1 > /dev/null 2>&1
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12 'cat /data/bananads/prof/out/prof-all.txt' > runs/prof-all.txt
ls -la runs/prof-all.txt | awk '{print "profile bytes:", $5}'
echo "=== 7. the heat side: three minutes, one drawn frame every three refreshes (kms.ff_draw=3)"
long q-draw3 kms.ff_draw=3
echo "=== 8. three minutes, one drawn frame every four refreshes (kms.ff_draw=4)"
long q-draw4 kms.ff_draw=4
echo QUEUE5_DONE
