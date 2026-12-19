#!/bin/bash
# (run inside WSL: wsl bash /mnt/e/bananaos/.ref/perf/integ-check.sh <name>) — literal paths only: this harness's
# shell layer expands $variables inside a `wsl.exe bash -lc '...'` one-liner before WSL sees them
# The integrated tree of this round: an incremental PGO build of /home/qianj/ffwork/perf/base-pgo (bds-perf + melonDS-perf,
# branch perf), copied to perf/push/<name>, then the Pokémon White scene under qemu-user three times against the
# reference (perf/qemu-ref.txt): every setting off (the build's defaults), every setting on, and jit.tsreg on its own
set -u
NAME=${1:?name}
P=/mnt/e/bananaos/.ref/perf
W=/home/qianj/ffwork/perf
date +%T
cmake --build "$W/base-pgo" --target bananads -j24 > "$W/logs/$NAME.build.log" 2>&1
rc=$?
if [ $rc != 0 ] || grep -q -E "error:|internal compiler|Error [0-9]" "$W/logs/$NAME.build.log"; then
    echo "BUILD_FAILED rc=$rc"; grep -n -E "error:|internal compiler|Error [0-9]" "$W/logs/$NAME.build.log" | head -20; exit 1
fi
echo BUILD_CLEAN
cp "$W/base-pgo/bananads" "$P/push/$NAME" && sha256sum "$P/push/$NAME" | cut -c1-16
ALL="jit.tsreg=on jit.slice_chain7=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on render.2d_skip_a=on"
NOB="jit.tsreg=on"
for t in off all tsreg; do
    case $t in
        off) X="" ;;
        all) X="--set ${ALL// / --set }" ;;
        tsreg) X="--set ${NOB// / --set }" ;;
    esac
    EXTRA="$X" bash "$P/qemu-run.sh" "$P/push/$NAME" "i-$t" 600 2>&1 | grep -E "frames in"
    if cmp -s "/home/qianj/ffwork/perf/q/i-$t/audio" /home/qianj/ffwork/perf/q/base1/audio && cmp -s "/home/qianj/ffwork/perf/q/i-$t/ram" /home/qianj/ffwork/perf/q/base1/ram; then
        echo "EXACT: $t (audio and ram identical to the reference)"
    else
        echo "DIFFERS: $t"; cmp "/home/qianj/ffwork/perf/q/i-$t/audio" /home/qianj/ffwork/perf/q/base1/audio | head -2; cmp "/home/qianj/ffwork/perf/q/i-$t/ram" /home/qianj/ffwork/perf/q/base1/ram | head -2
    fi
done
sha256sum /home/qianj/ffwork/perf/q/i-*/audio | cut -c1-90
date +%T
echo "INTEG_DONE $NAME"
