#!/bin/bash
# perf/queue4.sh : the rest of the device measurements for the integrated build (after queue2's step 1: the sound tap
# of a fast-forward run is the baseline's with everything off and with everything on). Every short fast-forward run
# starts from at most 50.0 C, as every number quoted before it did: from 55 C a 40 s run reaches the 70 C trip and its
# last windows are throttled (seen in the first q-off). dev.sh's temperature wait compares in one unit since 17:40.
#   env BIN=int10   env ALL="<settings>" (default: everything of the round but render.gengis_trimtrl, which changes
#   pixels by design and is measured by the bisect)
cd /e/bananaos/.ref/perf
BIN=${BIN:-int10}
ALL=${ALL-"render.2d_skip_a=on render.gengis_skipid=1 jit.tsreg=on jit.slice_chain7=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on"}
NOTS="render.2d_skip_a=on render.gengis_skipid=1 jit.slice_chain7=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on"
CORE="jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on"
HGR="/data/roms/nds/P Pokemon Gen2RE 灵魂之银(RPG).nds"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
ff() {  # ff <run> <settings...>: a fast-forward run from at most 50 C, its numbers from the log
    TMAX=500 bash dev.sh $BIN "$1" 40 20 $COMMON ${@:2} 2>&1 | grep -E "start temperature" | tail -1
    bash ffsum.sh "$1" | cut -c1-400
}
echo "=== 2. fast-forward A/B from 50 C (emulated frames a second of every window, the mean of the last six)"
echo "--- all off"; ff q-off
echo "--- all on"; ff q-all $ALL
echo "--- all but jit.tsreg"; ff q-allnots $NOTS
echo "--- core only"; ff q-core $CORE
echo "=== 3. three minutes as the player holds it (all on)"
TMAX=500 bash dev.sh $BIN q-long 180 20 $COMMON $ALL 2>&1 | grep -E "ms/s|start temperature" | tail -14
bash ffsum.sh q-long | cut -c1-700
grep -E "timeline" -A200 runs/q-long/report.txt | awk '/^[0-9]+:[0-9]+:[0-9]+ /{print $3, $4}' | sort | uniq -c | tr '\n' ';'; echo
echo "=== 4. normal speed: autoskip off / on, the sound compared"
TMAX=500 bash dev.sh $BIN ns-off 30 10 $NS $ALL audio.tap=/data/bananads/prof/out/tap-nsoff.raw audio.tap_secs=30 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh ns-off | cut -c1-300
TMAX=500 bash dev.sh $BIN ns-skip 30 10 $NS $ALL kms.autoskip=on audio.tap=/data/bananads/prof/out/tap-nsskip.raw audio.tap_secs=30 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh ns-skip | cut -c1-300
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12 'cat /data/bananads/prof/out/tap-nsoff.raw' > runs/ns-off/tap.raw
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12 'cat /data/bananads/prof/out/tap-nsskip.raw' > runs/ns-skip/tap.raw
n=$(stat -c %s runs/ns-skip/tap.raw); b=$(stat -c %s runs/ns-off/tap.raw); [ $n -lt $b ] && b=$n
cmp -n $b runs/ns-off/tap.raw runs/ns-skip/tap.raw && echo "NORMAL SPEED SOUND: identical over $b bytes with and without autoskip" || echo "NORMAL SPEED SOUND: DIFFERS"
echo "=== 5. HeartGold at 4x: fast-forward (baseline, new on), normal speed (new, autoskip off / on)"
TMAX=500 ROM="$HGR" bash dev.sh baseline hg-base 40 20 $COMMON 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh hg-base | cut -c1-400
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-all 40 20 $COMMON $ALL 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh hg-all | cut -c1-400
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-normal 30 10 $NS 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh hg-normal | cut -c1-300
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-normal-skip 30 10 $NS $ALL kms.autoskip=on 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh hg-normal-skip | cut -c1-300
echo "=== 6. where the emulator's thread goes with everything on (PERFMAP names the JIT's blocks), and core.slice=auto"
TMAX=500 bash dev.sh $BIN q-prof 40 20 $COMMON $ALL prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-all.txt MELONDS_JIT_PERFMAP=1 2>&1 | grep -E "start temperature" | tail -1
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12 'cat /data/bananads/prof/out/prof-all.txt' > runs/prof-all.txt
ls -la runs/prof-all.txt | awk '{print $5}'
ff q-slicauto $ALL core.slice=auto
echo QUEUE4_DONE
