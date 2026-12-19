#!/bin/bash
# perf/ffemul.sh <run>... : every stats window's shown and emulated frames a second (the emulator's own numbers)
cd /e/bananaos/.ref/perf
for r in "$@"; do
    grep -h "frames shown in" runs/$r/logs/$r.log | sed -E 's/.*frames shown in [0-9.]+ s \(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2(\1)/' | awk -v r="$r" '{ if (NR > 1) printf " "; printf "%s", $1 } END { printf "\n" }'
    grep -E "start temperature" runs/$r/report.txt | tr '\n' ' '
    grep -E "^_clock" runs/$r/report.txt | sed -E 's/_temp cpu-thermal ([0-9]+)[0-9]/\1 C/' | cut -c1-60 | tr '\n' ' '
    echo
done
