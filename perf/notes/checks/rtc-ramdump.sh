#!/bin/bash
# rtc-ramdump.sh: short runs of the baseline (off) and the lazy RTC (on: per-tick and collapsed), main RAM
# dumped at frames around each run's first divergence; per-run dump paths
#   usage: rtc-ramdump.sh <my binary> <baseline binary>
set -u
MY=$1; BASE=$2
run() {
    local bin=$1 tag=$2 dumps=$3; shift 3
    local extra=""
    for s in "$@"; do extra="$extra --set $s"; done
    rm -rf "/tmp/q-$tag"
    mkdir -p "/tmp/q-$tag/saves" "/tmp/q-$tag/states"
    cp /mnt/e/bananaos/.ref/roms/states/white.resume.mst "/tmp/q-$tag/states/white.resume.mst"
    cp /mnt/e/bananaos/.ref/roms/saves/white.sav "/tmp/q-$tag/saves/white.sav"
    if [ -n "$extra" ]; then
        MELONDS_RAMDUMP="$dumps" EXTRA="$extra" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$bin" "$tag" 45 > /dev/null 2>&1
    else
        MELONDS_RAMDUMP="$dumps" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$bin" "$tag" 45 > /dev/null 2>&1
    fi
}
run "$BASE" rdb "3:/tmp/rd-b-3.bin,5:/tmp/rd-b-5.bin,33:/tmp/rd-b-33.bin,40:/tmp/rd-b-40.bin,45:/tmp/rd-b-45.bin"
MELONDS_RTCTICK=1 run "$MY" rdtp "3:/tmp/rd-tp-3.bin,5:/tmp/rd-tp-5.bin,33:/tmp/rd-tp-33.bin,40:/tmp/rd-tp-40.bin,45:/tmp/rd-tp-45.bin" core.rtc_lazy=on
run "$MY" rdtc "3:/tmp/rd-tc-3.bin,5:/tmp/rd-tc-5.bin,33:/tmp/rd-tc-33.bin,40:/tmp/rd-tc-40.bin,45:/tmp/rd-tc-45.bin" core.rtc_lazy=on
echo "=== per-tick (rdtp) vs base (rdb) ==="
for spec in "3" "5" "33" "40" "45"; do
    if cmp -s "/tmp/rd-tp-$spec.bin" "/tmp/rd-b-$spec.bin"; then echo "frame $spec: same"; else
        echo "frame $spec: DIFFERS — first bytes:"
        cmp -l "/tmp/rd-tp-$spec.bin" "/tmp/rd-b-$spec.bin" 2>/dev/null | head -4
    fi
done
echo "=== collapsed (rdtc) vs base (rdb) ==="
for spec in "3" "5" "33" "40" "45"; do
    if cmp -s "/tmp/rd-tc-$spec.bin" "/tmp/rd-b-$spec.bin"; then echo "frame $spec: same"; else
        echo "frame $spec: DIFFERS — first bytes:"
        cmp -l "/tmp/rd-tc-$spec.bin" "/tmp/rd-b-$spec.bin" 2>/dev/null | head -4
    fi
done
