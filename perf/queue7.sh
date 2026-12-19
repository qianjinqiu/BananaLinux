#!/bin/bash
# perf/queue7.sh : the release build against the baseline on games of the owner's library. Every run starts from boot
# with no save and no state (a run leaves a save behind, and the next boot would not be the same: the first attempt at
# this compared runs that were not starting from the same place). The launcher (banana-ui) starts only the games its
# library knows, so each test ROM is bind-mounted over the path of one it does (the kit's usual Pokémon White) for its
# runs (kit/dev-run.sh: PERF_OVERLAY). Per game, five runs from the same start:
#   1-2. fast-forward on from the start, 30 s: the first 40 emulated seconds of sound must be the baseline's byte for
#        byte (the emulation is the same whatever is drawn); the emulated frames a second of both builds.
#   3-4. normal speed, 20 s, render.gengis_crc=1 (kms.autoskip=off on the new build, so every frame is drawn): the
#        sound of the first 20 emulated seconds must be the baseline's, and the 3D layer's checksums window by window.
#   5.   the new build, normal speed, render.2d_verify=on: every line the 2D cache gives redrawn the reference way
#        and compared: 0 must differ (slow, so not a run for numbers).
# From at most 65 C: the temperatures do not matter to these comparisons (they do to the frames a second: read them as
# what a run got, not as a ratio).
#   env BIN=int15   env GAMES="mkds nsmb ..."
cd /e/bananaos/.ref/perf
BIN=${BIN:-int15}
GAMES=${GAMES:-"mkds nsmb zeldaph cvportrait layton1 mphunters"}
K=/data/bananads/prof
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
FF="kms.ff_speed=3 kms.ff_auto=1 kms.stats=60 cpugov.min_khz=1608000 cpugov.max_khz=1608000 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=60 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
fps() {  # fps <run>: the emulated frames a second of the windows (mean, max)
    grep -a -h "frames shown in" runs/$1/logs/$1.log | sed -E 's/.*frames shown in [0-9.]+ s \(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | awk '{ n++; s += $1; if ($1 > mx) mx = $1 } END { if (n) printf "%.0f (max %.0f, %d windows)", s / n, mx, n; else printf "none" }'
}
run() {  # run <binary> <run> <secs> <settings...>: from boot, with folders of the game's own, 10 s to settle first
    # (dev.sh's fourth argument is the settle time and has to be given. The first regression of 2026-12-19 ran without
    # this line's: the first setting of every list was taken for it and dropped, so the fast-forward runs ran at the
    # owner's kms.ff_speed=2, not 3, and all of them counted from the boot frame: queue7b.sh is that half redone)
    $S "rm -rf $K/saves-$g $K/states-$g; mkdir -p $K/saves-$g $K/states-$g"
    TMAX=650 OVERLAY="$OV" bash dev.sh "$1" "$2" "$3" 10 "${@:4}" "BANANADS_SAVE_DIR=$K/saves-$g" "BANANADS_STATE_DIR=$K/states-$g" > /dev/null 2>&1
}
taps() {  # taps <baseline run> <new run> <what>: the two sound taps against each other
    $S "cat $K/out/tap-$1.raw" > runs/$1/tap.raw; $S "cat $K/out/tap-$2.raw" > runs/$2/tap.raw
    n=$(stat -c %s runs/$2/tap.raw 2>/dev/null || echo 0); b=$(stat -c %s runs/$1/tap.raw 2>/dev/null || echo 0); [ "$n" -lt "$b" ] && b=$n
    if [ "$b" = 0 ]; then echo "$3 SOUND: no tap"; elif cmp -s -n $b runs/$1/tap.raw runs/$2/tap.raw; then echo "$3 SOUND: identical over $b bytes ($(echo "$b/131072" | bc) s)"; else echo "$3 SOUND: DIFFERS (first at $(cmp runs/$1/tap.raw runs/$2/tap.raw 2>&1 | head -1 | sed 's/.*differ: //') of $b bytes)"; fi
}
scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes push/$BIN root@192.168.5.12:$K/bin/$BIN
$S "chmod 755 $K/bin/$BIN; sha256sum $K/bin/$BIN; mkdir -p $K/roms" | cut -c1-16
for g in $GAMES; do
    OV=$K/roms/$g.nds
    scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes "../roms/regress/$g.nds" root@192.168.5.12:$K/roms/$g.nds
    echo "=== $g"
    run baseline "$g-ffb" 30 $FF audio.tap=$K/out/tap-$g-ffb.raw audio.tap_secs=40
    run $BIN "$g-ffn" 30 $FF audio.tap=$K/out/tap-$g-ffn.raw audio.tap_secs=40
    taps "$g-ffb" "$g-ffn" "fast-forward"
    grep -a -h -E "Inserted cart with game code" runs/$g-ffn/logs/$g-ffn.log | head -1 | cut -c1-60
    echo "   emulated/s in fast-forward: baseline $(fps $g-ffb); $BIN $(fps $g-ffn)"
    run baseline "$g-nsb" 20 $NS render.gengis_crc=1 audio.tap=$K/out/tap-$g-nsb.raw audio.tap_secs=24
    run $BIN "$g-nsn" 20 $NS render.gengis_crc=1 kms.autoskip=off audio.tap=$K/out/tap-$g-nsn.raw audio.tap_secs=24
    taps "$g-nsb" "$g-nsn" "normal speed"
    python crccmp.py runs/$g-nsb/logs/$g-nsb.log runs/$g-nsn/logs/$g-nsn.log
    echo "   emulated/s at normal speed (autoskip off): baseline $(fps $g-nsb); $BIN $(fps $g-nsn)"
    run $BIN "$g-ver" 20 $NS render.2d_verify=on kms.autoskip=off
    echo "   2D verify: $(grep -a -h '2d-verify' runs/$g-ver/logs/$g-ver.log | cut -c18-60 | sort | uniq -c | awk '{printf "%s x%s; ", $3" "$4" "$5" "$6" "$7, $1}')"
    grep -a -h "display capture" runs/$g-ver/logs/$g-ver.log | sed -E 's/.* ([0-9]+) lines with unit A drawn in place.*/\1/' | awk '{ printf "   %s lines with unit A drawn in place (display capture)\n", $1 }'
    $S "rm -rf $K/saves-$g $K/states-$g; echo mounts left on the game's path: \$(grep -c 'nds/P Pokemon' /proc/mounts)"
done
echo QUEUE7_DONE
