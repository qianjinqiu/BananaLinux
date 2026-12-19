#!/bin/bash
# perf/ffsum.sh <run> [<run>...] : a fast-forward run's numbers from what dev.sh kept in perf/runs/<run>: the emulated
# frames a second of every stats window (the log's "[kms] N frames shown in T s (D/s), E emulated/s" lines, windows
# with E > 61 only: they are fast-forward's), their mean over the last six, the drawn frames a second, the threads'
# load and the temperatures
cd /e/bananaos/.ref/perf
for r in "$@"; do
    L=runs/$r/logs/$r.log
    [ -f "$L" ] || { echo "$r: no log"; continue; }
    grep -E "frames shown in" "$L" > /tmp/ffsum-lines.txt
    sed -E 's/.*frames shown in [0-9.]+ s \(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\1 \2/' /tmp/ffsum-lines.txt | awk -v r="$r" '
        $2 > 61 { n++; v[n] = $2; d += $1; if (n > 1) printf " "; printf "%.1f", $2 }
        END {
            if (n < 1) { printf "\n%s: no fast-forward window\n", r; exit }
            printf "\n%s: %d fast-forward windows", r, n
            if (n >= 6) { for (i = n - 5; i <= n; i++) s6 += v[i]; mn = mx = v[n - 5]; for (i = n - 5; i <= n; i++) { if (v[i] < mn) mn = v[i]; if (v[i] > mx) mx = v[i] }
                printf "; emulated/s: mean of the last 6 %.1f (min %.1f max %.1f)", s6 / 6, mn, mx }
            printf "; drawn %.1f/s\n", d / n
        }'
    grep -E "ms/s" runs/$r/report.txt | awk '$1+0 > 5 { printf "   %s %s\n", $1, $3 }' | tr '\n' ' '; echo
    grep -E "start temperature" runs/$r/report.txt | tr '\n' ' '
    grep -E "^_clock" runs/$r/report.txt | sed -E 's/_temp cpu-thermal ([0-9]+)[0-9]/\1 C/; s/_temp gpu-thermal [0-9]+//; s/_cooling devfreq[^;]*;//g; s/_gpu [0-9]+;//' | cut -c1-150
done
