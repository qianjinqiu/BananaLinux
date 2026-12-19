#!/bin/bash
# perf/queue10.sh : does the shader matter, with the release build (BIN, default int15) on the owner's scene?
# The shader is a full-screen pass the presenter thread draws on the GPU: nds-color (what the owner's Pokémon White page
# says), 4xlcd-subpixel-warm (the owner's own, the global default in bananads.conf; it lives in /data/banana/shaders, so
# the folder goes with it), or none (the display plane scales the frames). Fast-forward 3x from 50 C (the rule of
# kms.ff_draw=4), normal speed with the default (kms.autoskip) and without it, from 60 C. The runs with nds-color are
# queue9's (q9-ff3, q9-ns) and queue6's (ns-off).
#   env BIN=int15
cd /e/bananaos/.ref/perf
BIN=${BIN:-int15}
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
OWN="kms.shader=4xlcd-subpixel-warm DSFLIP_SHADER_DIR=/data/banana/shaders"
one() {  # one <run> <tmax> <secs> <settings...>
    TMAX=$2 bash dev.sh $BIN "$1" $3 20 "${@:4}" > /dev/null 2>&1
    printf '%-10s ' "$1"
    grep -a -h "frames shown in" runs/$1/logs/$1.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2(\1)/' | tr '\n' ' ' | cut -c1-260
    printf ' | '
    grep -a -E "ms/s" runs/$1/report.txt | awk '$1+0 > 5 && ($3 == "bananads" || $3 == "bds-emu" || $3 == "bananads-2d") { printf "%s:%s ", $3, $1 }'
    printf '| '
    grep -a -h -E "^\[kms\] (shader [a-z0-9-]+: on|rgb565: on|rgb565: frames)|^\[shader\] " runs/$1/logs/$1.log | head -1 | cut -c1-70
    grep -a -h -E "^\[kms\] shader: [0-9.]+ ms" runs/$1/logs/$1.log | tail -2 | sed -E 's/.*shader: ([0-9.]+) ms a frame on average, ([0-9.]+) at most/GPU \1 ms a frame (max \2)/' | tail -1
    grep -a -E "^_clock" runs/$1/report.txt | sed -E 's/_temp cpu-thermal ([0-9]+)[0-9]/\1 C/' | cut -c1-44 | tr '\n' ' '
    echo
}
$S "chmod 755 /data/bananads/prof/bin/$BIN; sha256sum /data/bananads/prof/bin/$BIN" | cut -c1-16
echo "=== normal speed, kms.autoskip on (the default), from 60 C: the game's frames a second and the panels'"
echo "--- none";        one s10-ns-none 600 30 $NS kms.shader=none
echo "--- 4xlcd-subpixel-warm (the owner's own)"; one s10-ns-own 600 30 $NS $OWN
echo "=== normal speed, kms.autoskip=off (the rule before 0.8.0.5), from 60 C: the shader is on the frame's chain there"
echo "--- none";        one s10-off-none 600 30 $NS kms.autoskip=off kms.shader=none
echo "--- 4xlcd-subpixel-warm"; one s10-off-own 600 30 $NS kms.autoskip=off $OWN
echo "--- nds-color";   one s10-off-color 600 30 $NS kms.autoskip=off
echo "=== fast-forward 3x from 50 C (nds-color: queue9's q9-ff3: 143.8 152.3 150.6 151.8 150.9 151.9 150.6, presenter 65 ms/s)"
echo "--- none";        one s10-ff-none 500 40 $COMMON kms.shader=none
echo "--- 4xlcd-subpixel-warm"; one s10-ff-own 500 40 $COMMON $OWN
echo QUEUE10_DONE
