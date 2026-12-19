#!/bin/bash
# rtc-four.sh: the four committed settings together (no rtc_lazy), 600 frames, vs /tmp/q-base
set -u
MY=/home/qianj/ffwork/perf/core/bananads
rm -rf /tmp/q-four
bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$MY" four 600 > /tmp/run-four.log 2>&1
cmp -s /tmp/q-four/audio /tmp/q-base/audio && echo FOUR-AUDIO-SAME || echo FOUR-AUDIO-DIFF
diff -q /tmp/q-four/ram /tmp/q-base/ram > /dev/null && echo FOUR-RAM-SAME || echo FOUR-RAM-DIFF
