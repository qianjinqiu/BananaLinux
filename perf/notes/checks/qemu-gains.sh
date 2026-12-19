#!/bin/bash
# qemu-gains.sh: sequential (no other load) 600-frame runs, off and each setting on, for wall-time gains
#   usage: qemu-gains.sh <my binary>
set -u
MY=$1
for spec in "g-off:" "g-adpcm:core.fast_adpcm=on" "g-divread:jit.divread=on" "g-divsched:core.fast_divsched=on" "g-sqrt:core.fast_sqrt=on" "g-all:core.fast_adpcm=on,jit.divread=on,core.fast_divsched=on,core.fast_sqrt=on"; do
    tag="${spec%%:*}"; settings="${spec#*:}"
    extra=""
    if [ -n "$settings" ]; then
        IFS=','
        for s in $settings; do extra="$extra --set $s"; done
        unset IFS
    fi
    if [ -n "$extra" ]; then
        EXTRA="$extra" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$MY" "$tag" 600 > /tmp/run-$tag.log 2>&1
    else
        bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$MY" "$tag" 600 > /tmp/run-$tag.log 2>&1
    fi
    printf '%s: ' "$tag"
    grep -a "frames in" /tmp/q-$tag/stdout.txt | tail -1
done
echo GAINS-DONE
