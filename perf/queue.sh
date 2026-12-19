#!/bin/bash
# the device queue (one at a time; dev.sh holds the device lock): the exactness proofs and the A/Bs of this round
cd /e/bananaos/.ref/perf
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@${IP:-192.168.5.12}"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
ON="render.2d_skip_a=on render.gengis_skipid=on render.gengis_trimtrl=on"
HGR="/data/roms/nds/P Pokemon Gen2RE 灵魂之银(RPG).nds"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
scp -i $HOME/.ssh/id_ed25519 -o BatchMode=yes -q push/int3 root@192.168.5.12:/data/bananads/prof/bin/int3
$S 'chmod 755 /data/bananads/prof/bin/*; rm -rf /data/bananads/perf-device.lock 2>/dev/null; ls /data/bananads/prof/bin'
echo "=== 1. the baseline's references (sound tap in fast-forward, 3D CRC at normal speed)"
bash validate.sh baseline base 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE|temperature" 
echo "=== 2. int3 with everything off: must equal the baseline (audio, CRC)"
bash validate.sh int3 int3off 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE"
echo "=== 3. int3 with 2d_skip_a + gengis skipid/trimtrl: must equal the baseline"
EXTRA_ON="$ON" bash validate.sh int3 int3on 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE" 
echo "=== 4. fast-forward A/B: off / on"
bash dev.sh int3 q-off 40 20 $COMMON 2>&1 | grep -E "ms/s|emulated/s|start temperature|_cooling" | tail -14
bash dev.sh int3 q-on 40 20 $COMMON $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature|_cooling" | tail -14
grep -h "gengis-stats" runs/q-on/logs/q-on.log | tail -1 | cut -c1-360
echo "=== 5. three minutes as the player holds it"
bash dev.sh int3 q-long 180 20 $COMMON $ON 2>&1 | grep -E "ms/s|start temperature|_cooling" | tail -14
grep -E "frames shown in" runs/q-long/logs/q-long.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | awk '{n++; s+=$1; if($1>mx)mx=$1; if(mn==""||$1<mn)mn=$1} END {printf "sustained 180 s: mean %.1f emulated/s, min %.1f, max %.1f over %d windows\n", s/n, mn, mx, n}'
grep -E "timeline" -A200 runs/q-long/report.txt | awk '/^[0-9]+:[0-9]+:[0-9]+ /{print $4}' | sort | uniq -c | sort -k2,2n | tr '\n' ';'; echo
echo "=== 6. normal speed: the baseline (half speed?), then autoskip"
bash dev.sh baseline ns-base 30 10 $NS audio.tap=/data/bananads/prof/out/tap-nsbase.raw audio.tap_secs=30 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
bash dev.sh int3 ns-skip 30 10 $NS kms.autoskip=on $ON audio.tap=/data/bananads/prof/out/tap-nsskip.raw audio.tap_secs=30 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
$S 'cat /data/bananads/prof/out/tap-nsbase.raw' > runs/ns-base/tap.raw; $S 'cat /data/bananads/prof/out/tap-nsskip.raw' > runs/ns-skip/tap.raw
n=$(stat -c %s runs/ns-skip/tap.raw); b=$(stat -c %s runs/ns-base/tap.raw); [ $n -lt $b ] && b=$n
cmp -n $b runs/ns-base/tap.raw runs/ns-skip/tap.raw && echo "NORMAL SPEED SOUND: identical over $b bytes with and without autoskip" || echo "NORMAL SPEED SOUND: DIFFERS"
echo "=== 7. HeartGold at 4x: fast-forward (baseline, new), normal speed (new, with and without autoskip)"
ROM="$HGR" bash dev.sh baseline hg-base 40 20 $COMMON 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
ROM="$HGR" bash dev.sh int3 hg-idle 40 20 $COMMON $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
ROM="$HGR" bash dev.sh int3 hg-normal 30 10 $NS 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
ROM="$HGR" bash dev.sh int3 hg-normal-skip 30 10 $NS kms.autoskip=on $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
echo "=== 8. the JIT's blocks and stubs named (PERFMAP), the Fast timing, a walking scene"
bash dev.sh int3 q-jitmap 40 20 $COMMON $ON prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-int3.txt prof.raw=/data/bananads/prof/out/prof-int3.raw MELONDS_JIT_PERFMAP=1 2>&1 | grep -E "emulated/s|ms/s" | tail -11
bash dev.sh int3 q-slicauto 40 20 $COMMON $ON core.slice=auto 2>&1 | grep -E "emulated/s|ms/s|start temperature" | tail -12
bash dev.sh int3 q-walk 40 20 $COMMON $ON kms.input=@/data/bananads/prof/walk.txt 2>&1 | grep -E "emulated/s|ms/s|start temperature" | tail -12
$S 'cd /data/bananads/prof/out && tar -cf - prof-int3.txt' | (cd runs && tar -xf - 2>/dev/null)
echo QUEUE_DONE
