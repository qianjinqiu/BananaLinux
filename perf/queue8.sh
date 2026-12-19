#!/bin/bash
# perf/queue8.sh : the release build (BIN) on the handheld, the last checks before packaging: the sound tap of a
# fast-forward run with the defaults against the baseline's (kms.autoskip does not act in fast-forward, so it is off
# there for the checksum run's sake only), the 3D layer's checksums at normal speed with kms.autoskip=off against the
# baseline's (with it on, the frames the render threads can't draw are not drawn, and have no checksum), a fast-forward
# run with nothing but the defaults, and normal speed with the defaults (the game's speed).
#   env BIN=int14
cd /e/bananaos/.ref/perf
BIN=${BIN:-int14}
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes push/$BIN root@192.168.5.12:/data/bananads/prof/bin/$BIN
$S "chmod 755 /data/bananads/prof/bin/$BIN; sha256sum /data/bananads/prof/bin/$BIN" | cut -c1-16
echo "=== 0. the baseline for the three-minute number: fast-forward, three minutes, from 50 C"
TMAX=500 bash dev.sh baseline b-long 180 20 $COMMON > /dev/null 2>&1
bash longsum.sh b-long | cut -c1-520
echo "=== 1. the defaults against the baseline: the sound tap in fast-forward, the 3D checksums at normal speed (kms.autoskip=off)"
TMAX=650 EXTRA_ON="kms.autoskip=off" bash validate.sh $BIN r-final 2>&1 | grep -E "AUDIO|CRC|bytes|VALIDATE"
echo "=== 2. fast-forward, 40 s, the defaults (kms.ff_draw is now every third refresh): the emulated frames a second"
TMAX=500 bash dev.sh $BIN f-final 40 20 $COMMON 2>&1 | grep -E "start temperature" | tail -1
bash ffsum.sh f-final | sed -n '1,3p' | cut -c1-430
grep -a -h "ff_draw:" runs/f-final/logs/f-final.log | head -1 | cut -c1-160
echo "=== 3. normal speed, the defaults (kms.autoskip on): the game's frames a second and the panels'"
TMAX=600 bash dev.sh $BIN ns-final 30 10 $NS 2>&1 | grep -E "start temperature" | tail -1
bash ffemul.sh ns-final | head -1 | cut -c1-300
grep -a -E "ms/s" runs/ns-final/report.txt | awk '$1+0 > 5 { printf "   %s %s\n", $1, $3 }' | tr '\n' ' '; echo
grep -a -h -E "^\[kms\] (autoskip|ff_render)" runs/ns-final/logs/ns-final.log | cut -c1-160
echo QUEUE8_DONE
