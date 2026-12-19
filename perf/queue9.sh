#!/bin/bash
# perf/queue9.sh : the release build's three rules on the owner's scene, one run each (BIN, default int15):
#   fast-forward 3x (the emulator can't keep up: the drawn frames are spaced), fast-forward 2x (the owner's setting: it
#   keeps up, so a frame a refresh), normal speed (kms.autoskip: the game at 60, the spacing never applied)
#   env BIN=int15
cd /e/bananaos/.ref/perf
BIN=${BIN:-int15}
COMMON="kms.ff_auto=300 kms.stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes push/$BIN root@192.168.5.12:/data/bananads/prof/bin/$BIN
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12 "chmod 755 /data/bananads/prof/bin/$BIN; sha256sum /data/bananads/prof/bin/$BIN" | cut -c1-16
one() {  # one <run> <tmax> <secs> <settings...>
    TMAX=$2 bash dev.sh $BIN "$1" $3 20 "${@:4}" > /dev/null 2>&1
    grep -a -E "start temperature" runs/$1/report.txt | tr '\n' ' '
    grep -a -h "frames shown in" runs/$1/logs/$1.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2(\1)/' | awk '{ printf "%s ", $1 } END { printf "  [emulated(shown) a second]\n" }'
    grep -a -h -E "^\[kms\] ff_draw: fast-forward" runs/$1/logs/$1.log | cut -c1-170
}
echo "=== fast-forward 3x: behind the speed asked for, so spaced"
one q9-ff3 500 40 $COMMON kms.ff_speed=3
echo "=== fast-forward 2x (the owner's setting): keeps up, so a frame a refresh"
one q9-ff2 500 40 $COMMON kms.ff_speed=2
echo "=== normal speed, the defaults (kms.autoskip on)"
one q9-ns 600 30 $NS
echo QUEUE9_DONE
