#!/bin/bash
# qemu-settings.sh: run the Pokémon White scene 600 frames under qemu for each new setting (on) and compare
# the audio dump and the main-RAM hash against /tmp/q-base (the same run of the same sources with everything off)
#   usage: qemu-settings.sh <aarch64 binary>
set -u
BIN=$1
BASE=/tmp/q-base
run() {
    local tag=$1; shift
    echo "=== $tag ==="
    if [ $# -gt 0 ]; then
        local extra=""
        for s in "$@"; do extra="$extra --set $s"; done
        EXTRA="$extra" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$BIN" "$tag" 600 > /tmp/run-$tag.log 2>&1
    else
        bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$BIN" "$tag" 600 > /tmp/run-$tag.log 2>&1
    fi
    if cmp -s /tmp/q-$tag/audio $BASE/audio; then echo "AUDIO OK ($tag)"; else echo "AUDIO DIFF ($tag)"; fi
    if diff -q /tmp/q-$tag/ram $BASE/ram > /dev/null; then echo "RAM OK ($tag)"; else echo "RAM DIFF ($tag)"; fi
}
run off
run adpcm core.fast_adpcm=on
run divread jit.divread=on
run divsched core.fast_divsched=on
run sqrt core.fast_sqrt=on
run rtc core.rtc_lazy=on
run all core.fast_adpcm=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.rtc_lazy=on
