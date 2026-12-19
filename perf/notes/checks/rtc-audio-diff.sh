#!/bin/bash
# rtc-audio-diff.sh: 5-frame runs of the baseline (off) and the lazy RTC (on) from the pristine resume
# state, then the first differing audio byte (a sample-level timeline of the divergence)
#   usage: rtc-audio-diff.sh <my binary> <baseline binary>
set -u
MY=$1; BASE=$2
for tag in q5b q5r; do
    rm -rf "/tmp/q-rtc5-$tag"
    mkdir -p "/tmp/q-rtc5-$tag/saves" "/tmp/q-rtc5-$tag/states"
    cp /mnt/e/bananaos/.ref/roms/states/white.resume.mst "/tmp/q-rtc5-$tag/states/white.resume.mst"
    cp /mnt/e/bananaos/.ref/roms/saves/white.sav "/tmp/q-rtc5-$tag/saves/white.sav"
done
bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$BASE" rtc5b 5 > /dev/null 2>&1 || true
MELONDS_RTCDEBUG=1 EXTRA="--set core.rtc_lazy=on" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$MY" rtc5r 5 > /dev/null 2>&1 || true
echo "--- audio first diffs (byte offset octal-1based: on off), sample = offset/2 at 48 kHz ---"
cmp -l /tmp/q-rtc5r/audio /tmp/q-rtc5b/audio 2>/dev/null | head -10 || true
echo "--- ram hash lines ---"
diff /tmp/q-rtc5r/ram /tmp/q-rtc5b/ram | head -6 || true
echo "--- rtc trace ---"
grep -a rtcdbg /tmp/q-rtc5r/stdout.txt | head -8 || true
