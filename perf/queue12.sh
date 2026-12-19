#!/bin/bash
# perf/queue12.sh : the FPS counter (kms.fps) with the build BIN on the owner's scene: what it shows, and its card as
# the panel gets it. kms.frame_dump=<file> writes the top panel's picture with its overlay once, three seconds in; with
# kms.stats=120 the counter logs what it shows every two seconds ("[kms] counter: ..."). Normal speed with the defaults
# (the owner's page for this game: its shader nds-color; the counter on, as the owner's file has it), normal speed as
# 0.8.0.4 drew (kms.autoskip=off: every frame, 53 a second of 60), and fast-forward 3x. The dumps come back as PNGs
# (xrgb2png.py: the panel, and its top-left corner at 2x).
#   env BIN=fps2   env PGSHADER=4xlcd-subpixel-warm (the owner's own shader instead of the page's)
cd /e/bananaos/.ref/perf
BIN=${BIN:-fps2}
K=/data/bananads/prof
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
SCP="scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
FF="kms.ff_speed=3 kms.ff_auto=1 kms.stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
one() {  # one <run> <tmax> <secs> <settings...>
    TMAX=$2 SOAK=30 bash dev.sh $BIN "$1" $3 20 "${@:4}" > /dev/null 2>&1
    echo "--- $1"
    python sum1.py "$1" | sed -n '2,4p' | cut -c1-230
    grep -a -h "\[kms\] counter:" runs/$1/logs/$1.log | sed 's/^\[kms\] counter: //' | cut -c1-120
    grep -a -h -o -E "^\[kms\] frame_dump: .*" runs/$1/logs/$1.log | head -1
}
$SCP push/$BIN root@192.168.5.12:$K/bin/$BIN
$S "chmod 755 $K/bin/$BIN; sha256sum $K/bin/$BIN | cut -c1-16; rm -f $K/out/fps3-*.xrgb"
echo "=== normal speed, the defaults: the counter should stand at 60.0"
one fps3-ns 600 30 $NS kms.frame_dump=$K/out/fps3-ns.xrgb
echo "=== normal speed, kms.autoskip=off (every frame drawn, as 0.8.0.4 did): a steady rate under 60"
one fps3-off 600 30 $NS kms.autoskip=off kms.frame_dump=$K/out/fps3-off.xrgb
echo "=== fast-forward 3x"
one fps3-ff 500 40 $FF kms.frame_dump=$K/out/fps3-ff.xrgb
for r in fps3-ns fps3-off fps3-ff; do
    $S "cat $K/out/$r.xrgb" > runs/$r/$r.xrgb
    python xrgb2png.py runs/$r/$r.xrgb runs/$r/$r.png 1024 768
done
$S "rm -f $K/out/fps3-*.xrgb; echo mounts left: \$(grep -c nds/P.Pokemon /proc/mounts) \$(grep -c nds-per-game-shader /proc/mounts) \$(grep -c usr/bin/bananads /proc/mounts)"
echo QUEUE12_DONE
