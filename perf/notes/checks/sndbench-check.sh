#!/bin/bash
# sndbench-check.sh: the sound test ROM (16 channels, PCM8/PCM16/ADPCM looping and one-shot, envelopes, both
# capture units writing main RAM) under qemu, against the baseline binary of the untouched sources
#   usage: sndbench-check.sh <my binary> <baseline binary>
set -u
MY=$1; BASE=$2
run() {
    local bin=$1 tag=$2; shift 2
    local extra=""
    for s in "$@"; do extra="$extra --set $s"; done
    if [ -n "$extra" ]; then
        ROM=/tmp/roms/sndbench.nds EXTRA="$extra" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$bin" "$tag" 600 > /tmp/run-$tag.log 2>&1
    else
        ROM=/tmp/roms/sndbench.nds bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$bin" "$tag" 600 > /tmp/run-$tag.log 2>&1
    fi
}
run "$BASE" sb-base
run "$MY" sb-off
run "$MY" sb-adpcm core.fast_adpcm=on
run "$MY" sb-all core.fast_adpcm=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.rtc_lazy=on
for pair in "sb-off sb-base" "sb-adpcm sb-base" "sb-all sb-base" "sb-adpcm sb-off" "sb-all sb-off"; do
    a=${pair% *}; b=${pair#* }
    if cmp -s /tmp/q-$a/audio /tmp/q-$b/audio; then echo "AUDIO OK ($a vs $b)"; else echo "AUDIO DIFF ($a vs $b)"; fi
    if diff -q /tmp/q-$a/ram /tmp/q-$b/ram > /dev/null; then echo "RAM OK ($a vs $b)"; else echo "RAM DIFF ($a vs $b)"; fi
done
