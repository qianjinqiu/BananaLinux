#!/bin/bash
# perf/queue6.sh : the release candidate on the device, end to end (BIN, default int12: kms.ff_render=idle and
# render.2d_skip_a on by default; kms.autoskip, render.gengis_skipid, kms.ff_draw=N opt-in). Runs that do not depend on
# the temperature first (from at most 65 C), then the fast-forward runs, each from at most 50 C.
#   env BIN=int12
cd /e/bananaos/.ref/perf
BIN=${BIN:-int12}
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
HGR="/data/roms/nds/P Pokemon Gen2RE 灵魂之银(RPG).nds"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
crc() {  # crc <run> <settings...>: normal speed with the 3D checksums; how many lines equal the baseline's
    TMAX=650 bash dev.sh $BIN "$1" 30 10 $NS render.gengis_crc=1 "${@:2}" > /dev/null 2>&1
    L=runs/$1/logs/$1.log
    printf '%-12s 3D checksum lines like the baseline: %s of %s   [%s]\n' "$1" "$(grep -h 'gengis\] crc' $L | sort | comm -12 - /tmp/crc-base.txt | wc -l)" "$(grep -c 'gengis\] crc' $L)" "${*:2}"
}
short() {  # short <binary> <run> <settings...>: a 40 s fast-forward run from at most 50 C
    TMAX=500 bash dev.sh $1 "$2" 40 20 $COMMON "${@:3}" > /dev/null 2>&1
    grep -E "start temperature" runs/$2/report.txt | tr '\n' ' '
    bash ffsum.sh "$2" | sed -n '1,3p' | cut -c1-430
}
long() {  # long <run> <settings...>: three minutes, from at most 50 C
    TMAX=500 bash dev.sh $BIN "$1" 180 20 $COMMON "${@:2}" > /dev/null 2>&1
    grep -E "start temperature" runs/$1/report.txt | tr '\n' ' '
    bash ffsum.sh "$1" | sed -n '1,3p' | cut -c1-700
    echo -n "   seconds at (clock kHz, cooling state, tens of C): "
    grep -E "^[0-9]+:[0-9]+:[0-9]+ " runs/$1/report.txt | awk '{t=substr($4,1,2); print $3, $5, t}' | sort | uniq -c | sort -k2,2n -k3,3n | awk '{printf "%ss@%s/%s/%sC ", $1, $2, $3, $4}'
    echo
}
grep -h "gengis\] crc" runs/valcrc-base/logs/valcrc-base.log | sort > /tmp/crc-base.txt
scp -i $HOME/.ssh/id_ed25519 -o BatchMode=yes -q push/$BIN root@192.168.5.12:/data/bananads/prof/bin/$BIN
$S "chmod 755 /data/bananads/prof/bin/$BIN; sha256sum /data/bananads/prof/bin/$BIN" | cut -c1-16
echo "=== 1. exactness: the defaults (sound tap in fast-forward, 3D checksums at normal speed), then render.gengis_skipid=1"
TMAX=650 bash validate.sh $BIN r-def 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE"
crc r-skipid render.gengis_skipid=1
echo "=== 2. the render threads' self-checks at normal speed (every line and every unit redrawn the reference way)"
TMAX=650 bash dev.sh $BIN v-2dverify 30 10 $NS render.2d_verify=on > /dev/null 2>&1
echo "2D: $(grep -h -i -E '\[2d\]' runs/v-2dverify/logs/v-2dverify.log | grep -i -E 'differ|a-cache' | tail -2 | cut -c1-420)"
echo "2D lines with 'differs' in the log: $(grep -c -i 'differs' runs/v-2dverify/logs/v-2dverify.log)"
TMAX=650 bash dev.sh $BIN v-gxverify 30 10 $NS render.gengis_verify=1 render.gengis_skipid=1 > /dev/null 2>&1
echo "Gengis: $(grep -h -i -E 'gengis' runs/v-gxverify/logs/v-gxverify.log | grep -i -E 'verify|differ' | tail -2 | cut -c1-420)"
echo "Gengis lines with 'differ' in the log: $(grep -c -i 'differ' runs/v-gxverify/logs/v-gxverify.log)"
echo "=== 3. normal speed: the defaults, then kms.autoskip=on (the emulated frames a second of every window), the sound compared"
TMAX=600 bash dev.sh $BIN ns-off 30 10 $NS audio.tap=/data/bananads/prof/out/tap-nsoff.raw audio.tap_secs=30 > /dev/null 2>&1
grep -E "start temperature" runs/ns-off/report.txt | tr '\n' ' '; bash ffsum.sh ns-off | sed -n '1,2p' | cut -c1-300
grep -E "frames shown in" runs/ns-off/logs/ns-off.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | tail -6 | tr '\n' ' '; echo " (emulated/s of the last windows)"
grep -E "ms/s" runs/ns-off/report.txt | awk '$1+0 > 5 { printf "   %s %s\n", $1, $3 }' | tr '\n' ' '; echo
TMAX=600 bash dev.sh $BIN ns-skip 30 10 $NS kms.autoskip=on audio.tap=/data/bananads/prof/out/tap-nsskip.raw audio.tap_secs=30 > /dev/null 2>&1
grep -E "start temperature" runs/ns-skip/report.txt | tr '\n' ' '; bash ffsum.sh ns-skip | sed -n '1,2p' | cut -c1-300
grep -E "frames shown in" runs/ns-skip/logs/ns-skip.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | tail -6 | tr '\n' ' '; echo " (emulated/s of the last windows)"
grep -E "ms/s" runs/ns-skip/report.txt | awk '$1+0 > 5 { printf "   %s %s\n", $1, $3 }' | tr '\n' ' '; echo
$S 'cat /data/bananads/prof/out/tap-nsoff.raw' > runs/ns-off/tap.raw; $S 'cat /data/bananads/prof/out/tap-nsskip.raw' > runs/ns-skip/tap.raw
n=$(stat -c %s runs/ns-skip/tap.raw); b=$(stat -c %s runs/ns-off/tap.raw); [ $n -lt $b ] && b=$n
cmp -n $b runs/ns-off/tap.raw runs/ns-skip/tap.raw && echo "NORMAL SPEED SOUND: identical over $b bytes with and without autoskip" || echo "NORMAL SPEED SOUND: DIFFERS"
echo "=== 4. fast-forward, 40 s: the baseline's and the release candidate's"
short baseline f-base
short $BIN f-def
echo "=== 5. HeartGold at 4x in fast-forward: the baseline, the release candidate"
TMAX=500 ROM="$HGR" bash dev.sh baseline hg-base 40 20 $COMMON > /dev/null 2>&1
bash ffsum.sh hg-base | sed -n '1,3p' | cut -c1-430
TMAX=500 ROM="$HGR" bash dev.sh $BIN hg-def 40 20 $COMMON > /dev/null 2>&1
bash ffsum.sh hg-def | sed -n '1,3p' | cut -c1-430
echo "=== 6. three minutes as the player holds it: the defaults"
long r-long
echo "=== 7. three minutes with the drawn frames spaced: kms.ff_draw=3, then 4"
long r-draw3 kms.ff_draw=3
long r-draw4 kms.ff_draw=4
echo "=== 8. the emulator's thread's profile in fast-forward (PERFMAP names the JIT's blocks)"
TMAX=500 bash dev.sh $BIN q-prof 40 20 $COMMON prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-all.txt MELONDS_JIT_PERFMAP=1 > /dev/null 2>&1
$S 'cat /data/bananads/prof/out/prof-all.txt' > runs/prof-all.txt
ls -la runs/prof-all.txt | awk '{print "profile bytes:", $5}'
echo QUEUE6_DONE
