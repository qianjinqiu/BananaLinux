#!/bin/bash
# perf/queue7b.sh : queue7's fast-forward half as it was meant, after its script's slip. queue7.sh's run() did not give
# dev.sh its settle argument, so dev.sh took the first setting of every list for it and dropped it: the fast-forward
# runs of the first regression (queue7.log, 2026-12-19) ran at the owner's kms.ff_speed=2, not 3, and counted from the
# boot frame. Their sound comparisons stand (both builds ran the same way); their frames a second are "at 2x from boot".
# Here, per game, from boot with no save and no state, the clock pinned at 1608 MHz, from 50 C after dev.sh's soak, 10 s
# to settle, then 30 s of fast-forward 3x: the baseline (0.8.0.4) and the release build; the first 40 emulated seconds of
# sound must be the baseline's byte for byte again. The game runs under Pokémon White's path (the overlay: the launcher
# starts only the games its library knows), so it has that page's settings: 4x and its shader nds-color. OWNGAMES: the
# release build once more with the owner's own shader, the one a game without a page's shader gets (PGSHADER).
#   env BIN=int15   env GAMES="mkds nsmb ..."   env OWNGAMES="mkds nsmb cvportrait" (OWNGAMES= for none)
cd /e/bananaos/.ref/perf
BIN=${BIN:-int15}
GAMES=${GAMES:-"mkds nsmb zeldaph cvportrait layton1 mphunters"}
OWNGAMES=${OWNGAMES-mkds nsmb cvportrait}
K=/data/bananads/prof
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
FF="kms.ff_speed=3 kms.ff_auto=1 kms.stats=60 cpugov.min_khz=1608000 cpugov.max_khz=1608000 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
fps() {  # fps <run>: the emulated frames a second of the windows (mean, first, max)
    grep -a -h "frames shown in" runs/$1/logs/$1.log | sed -E 's/.*frames shown in [0-9.]+ s \([0-9.]+\/s\), ([0-9.]+) emulated.*/\1/' | awk '{ n++; s += $1; if (n == 1) f = $1; if ($1 > mx) mx = $1 } END { if (n) printf "%.1f (first %.1f, max %.1f, %d windows)", s / n, f, mx, n; else printf "none" }'
}
run() {  # run <binary> <run> <secs> <settings...>: from boot, with folders of the game's own, 10 s to settle first
    $S "rm -rf $K/saves-$g $K/states-$g; mkdir -p $K/saves-$g $K/states-$g"
    TMAX=500 SOAK=30 OVERLAY="$OV" bash dev.sh "$1" "$2" "$3" 10 "${@:4}" "BANANADS_SAVE_DIR=$K/saves-$g" "BANANADS_STATE_DIR=$K/states-$g" > /dev/null 2>&1
}
taps() {  # taps <baseline run> <new run> <what>: the two sound taps against each other
    $S "cat $K/out/tap-$1.raw" > runs/$1/tap.raw; $S "cat $K/out/tap-$2.raw" > runs/$2/tap.raw
    n=$(stat -c %s runs/$2/tap.raw 2>/dev/null || echo 0); b=$(stat -c %s runs/$1/tap.raw 2>/dev/null || echo 0); [ "$n" -lt "$b" ] && b=$n
    if [ "$b" = 0 ]; then echo "   $3 SOUND: no tap"; elif cmp -s -n $b runs/$1/tap.raw runs/$2/tap.raw; then echo "   $3 SOUND: identical over $b bytes ($(awk -v b=$b 'BEGIN { printf "%.1f", b / 131072 }') emulated s)"; else echo "   $3 SOUND: DIFFERS (first at $(cmp runs/$1/tap.raw runs/$2/tap.raw 2>&1 | head -1 | sed 's/.*differ: //') of $b bytes)"; fi
}
scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes push/$BIN root@192.168.5.12:$K/bin/$BIN
scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes push/baseline root@192.168.5.12:$K/bin/baseline
$S "chmod 755 $K/bin/$BIN $K/bin/baseline; sha256sum $K/bin/$BIN $K/bin/baseline | cut -c1-16; mkdir -p $K/roms"
for g in $GAMES; do
    scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes "../roms/regress/$g.nds" root@192.168.5.12:$K/roms/$g.nds
done
for g in $GAMES; do
    OV=$K/roms/$g.nds
    echo "=== $g"
    run baseline "$g-f3b" 30 $FF audio.tap=$K/out/tap-$g-f3b.raw audio.tap_secs=40
    run $BIN "$g-f3n" 30 $FF audio.tap=$K/out/tap-$g-f3n.raw audio.tap_secs=40
    taps "$g-f3b" "$g-f3n" "fast-forward 3x"
    grep -a -h -o -E 'Inserted cart with game code: [A-Z0-9]+' runs/$g-f3n/logs/$g-f3n.log | head -1
    echo "   fast-forward 3x, emulated/s over 30 s after 10 s: baseline $(fps $g-f3b); $BIN $(fps $g-f3n)"
    [ -f runs/$g-f3b/logs/$g-f3b.log ] || echo "   THE BASELINE RUN LEFT NO LOG"
    echo "      drawn/s: baseline $(grep -a -h 'frames shown in' runs/$g-f3b/logs/$g-f3b.log | sed -E 's/.*\(([0-9.]+)\/s\),.*/\1/' | awk '{ s += $1; n++ } END { if (n) printf "%.1f", s / n }'); $BIN $(grep -a -h 'frames shown in' runs/$g-f3n/logs/$g-f3n.log | sed -E 's/.*\(([0-9.]+)\/s\),.*/\1/' | awk '{ s += $1; n++ } END { if (n) printf "%.1f", s / n }'); $(python sum1.py $g-f3n | tail -1 | sed -E 's/.*window from/from/')"
    case " $OWNGAMES " in *" $g "*)
        PGSHADER=4xlcd-subpixel-warm run $BIN "$g-f3o" 30 $FF
        echo "      with the owner's shader 4xlcd-subpixel-warm: $(fps $g-f3o) ($(grep -a -h -o -E '^\[kms\] shader [a-z0-9-]+: [a-z]+' runs/$g-f3o/logs/$g-f3o.log | head -1 | sed 's/\[kms\] shader //'))" ;;
    esac
    grep -a -h "display capture" runs/$g-f3n/logs/$g-f3n.log | sed -E 's/.* ([0-9]+) lines with unit A drawn in place.*/      \1 lines with unit A drawn in place (display capture)\n/' | awk '{ printf "%s", $0 }'
    $S "rm -rf $K/saves-$g $K/states-$g; echo mounts left on the game path: \$(grep -c nds/P.Pokemon /proc/mounts), on the page shader file: \$(grep -c nds-per-game-shader /proc/mounts)"
done
echo QUEUE7B_DONE
