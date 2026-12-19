#!/bin/bash
# rtc-ramcmp.sh: one off-run of my binary with RAM dumps, then the frame-by-frame comparisons against the
# already-dumped lazy runs (/tmp/rd-tp-*.bin per-tick, /tmp/rd-tc-*.bin collapsed)
set -u
MY=/home/qianj/ffwork/perf/core/bananads
rm -rf /tmp/q-rdoff
mkdir -p /tmp/q-rdoff/saves /tmp/q-rdoff/states
cp /mnt/e/bananaos/.ref/roms/states/white.resume.mst /tmp/q-rdoff/states/white.resume.mst
cp /mnt/e/bananaos/.ref/roms/saves/white.sav /tmp/q-rdoff/saves/white.sav
MELONDS_RAMDUMP="3:/tmp/rd-b-3.bin,5:/tmp/rd-b-5.bin,33:/tmp/rd-b-33.bin,40:/tmp/rd-b-40.bin,45:/tmp/rd-b-45.bin" \
    bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$MY" rdoff 45 > /dev/null 2>&1
echo "=== per-tick (rd-tp) vs off (rd-b) ==="
for pair in 3 5 33 40 45; do
    if cmp -s "/tmp/rd-tp-$pair.bin" "/tmp/rd-b-$pair.bin"; then
        echo "frame $pair: same"
    else
        echo "frame $pair: DIFFERS:"
        cmp -l "/tmp/rd-tp-$pair.bin" "/tmp/rd-b-$pair.bin" 2>/dev/null | head -4
    fi
done
echo "=== collapsed (rd-tc) vs off (rd-b) ==="
for pair in 3 5 33 40 45; do
    if cmp -s "/tmp/rd-tc-$pair.bin" "/tmp/rd-b-$pair.bin"; then
        echo "frame $pair: same"
    else
        echo "frame $pair: DIFFERS:"
        cmp -l "/tmp/rd-tc-$pair.bin" "/tmp/rd-b-$pair.bin" 2>/dev/null | head -4
    fi
done
