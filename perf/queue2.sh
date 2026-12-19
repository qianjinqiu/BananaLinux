#!/bin/bash
# perf/queue2.sh : the device queue for the integrated build (BIN, default int10: idle mode + 2D line cache + Gengis trims +
# jit.slice_chain7 + the core's four), one run at a time; dev.sh holds the device lock. The baseline's references
# (runs/valff-base, runs/valcrc-base) must exist already (queue.sh step 1).
# Short runs start from at most 560 (0.1 C): a fast-forward run reaches the low sixties from there, far from the 70 C
# trip; the three-minute run waits for 500 like every number quoted before it.
#   env BIN=int7
cd /e/bananaos/.ref/perf
BIN=${BIN:-int10}
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
ON2D="render.2d_skip_a=on render.gengis_skipid=1 render.gengis_trimtrl=1"
ONJIT="jit.tsreg=on jit.slice_chain7=on"
ONCORE="jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on"
ALL="$ON2D $ONJIT $ONCORE"
ALLNOTS="$ON2D jit.slice_chain7=on $ONCORE"
HGR="/data/roms/nds/P Pokemon Gen2RE 灵魂之银(RPG).nds"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
scp -i $HOME/.ssh/id_ed25519 -o BatchMode=yes -q push/$BIN root@192.168.5.12:/data/bananads/prof/bin/$BIN
$S "chmod 755 /data/bananads/prof/bin/$BIN; sha256sum /data/bananads/prof/bin/$BIN" | cut -c1-16
ff() {  # a fast-forward run: the emulated frames a second of every window
    TMAX=${TMAX:-560} bash dev.sh $BIN "$1" 40 20 $COMMON ${@:2} 2>&1 | grep -E "emulated/s|start temperature" | tail -13
}
echo "=== 1. exactness on the device: everything off, then everything on (sound tap in fast-forward, 3D CRC at normal speed)"
TMAX=650 bash validate.sh $BIN i-off 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE"
TMAX=650 EXTRA_ON="$ALL" bash validate.sh $BIN i-all 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE"
echo "=== 2. fast-forward A/B (emulated frames a second; the last line of each run is its steady state)"
echo "--- all off"; ff q-off
echo "--- all on"; ff q-all $ALL
echo "--- 2D/Gengis only"; ff q-2d $ON2D
echo "--- JIT only (jit.tsreg, jit.slice_chain7)"; ff q-jit $ONJIT
echo "--- all but jit.tsreg (its share is the difference to all on)"; ff q-allnots $ALLNOTS
echo "--- core only"; ff q-core $ONCORE
echo "=== 3. three minutes as the player holds it (all on)"
TMAX=500 bash dev.sh $BIN q-long 180 20 $COMMON $ALL 2>&1 | grep -E "ms/s|start temperature" | tail -14
grep -E "frames shown in" runs/q-long/logs/q-long.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | awk '{n++; s+=$1; if($1>mx)mx=$1; if(mn==""||$1<mn)mn=$1} END {printf "sustained 180 s: mean %.1f emulated/s, min %.1f, max %.1f over %d windows\n", s/n, mn, mx, n}'
grep -E "timeline" -A200 runs/q-long/report.txt | awk '/^[0-9]+:[0-9]+:[0-9]+ /{print $3, $4}' | sort | uniq -c | tr '\n' ';'; echo
echo "=== 4. normal speed: autoskip off / on (the emulated frames a second), the sound compared"
TMAX=500 bash dev.sh $BIN ns-off 30 10 $NS $ALL audio.tap=/data/bananads/prof/out/tap-nsoff.raw audio.tap_secs=30 2>&1 | grep -E "emulated/s|start temperature" | tail -6
TMAX=500 bash dev.sh $BIN ns-skip 30 10 $NS $ALL kms.autoskip=on audio.tap=/data/bananads/prof/out/tap-nsskip.raw audio.tap_secs=30 2>&1 | grep -E "emulated/s|start temperature" | tail -6
$S 'cat /data/bananads/prof/out/tap-nsoff.raw' > runs/ns-off/tap.raw; $S 'cat /data/bananads/prof/out/tap-nsskip.raw' > runs/ns-skip/tap.raw
n=$(stat -c %s runs/ns-skip/tap.raw); b=$(stat -c %s runs/ns-off/tap.raw); [ $n -lt $b ] && b=$n
cmp -n $b runs/ns-off/tap.raw runs/ns-skip/tap.raw && echo "NORMAL SPEED SOUND: identical over $b bytes with and without autoskip" || echo "NORMAL SPEED SOUND: DIFFERS"
echo "=== 5. HeartGold at 4x: fast-forward (baseline, new on), normal speed (new, autoskip off / on)"
TMAX=500 ROM="$HGR" bash dev.sh baseline hg-base 40 20 $COMMON 2>&1 | grep -E "emulated/s|start temperature" | tail -13
TMAX=500 ROM="$HGR" ff hg-all $ALL
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-normal 30 10 $NS 2>&1 | grep -E "emulated/s|start temperature" | tail -6
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-normal-skip 30 10 $NS $ALL kms.autoskip=on 2>&1 | grep -E "emulated/s|start temperature" | tail -6
echo "=== 6. where the emulator's thread goes with everything on (PERFMAP names the JIT's blocks), and core.slice=auto"
TMAX=500 bash dev.sh $BIN q-prof 40 20 $COMMON $ALL prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-all.txt MELONDS_JIT_PERFMAP=1 2>&1 | grep -E "emulated/s" | tail -3
ff q-slicauto core.slice=auto
$S 'cd /data/bananads/prof/out && tar -cf - prof-all.txt' | (cd runs && tar -xf - 2>/dev/null)
ls runs/prof-all.txt 2>/dev/null
echo QUEUE2_DONE
