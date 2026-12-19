#!/bin/bash
# perf/longsum.sh <run> : a long fast-forward run: the mean emulated frames a second over the run and over its thirds, the
# seconds spent at each (clock, cooling state), the hottest temperature, the threads' load
cd /e/bananaos/.ref/perf
r=$1
grep -a -h "frames shown in" runs/$r/logs/$r.log | sed -E 's/.*frames shown in [0-9.]+ s \(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2 \1/' > /tmp/longsum-windows.txt
awk -v r="$r" '
    $1 > 61 { n++; e[n] = $1; d[n] = $2; se += $1; sd += $2 }
    END {
        if (n < 3) { printf "%s: %d fast-forward windows\n", r, n; exit }
        m = int(n / 3)
        for (i = 1; i <= n; i++) {
            if (i <= m || n - m < 1) { a += e[i]; ad += d[i]; na++ }
            else if (i > n - m) { c += e[i]; cd += d[i]; nc++ }
            else { b += e[i]; bd += d[i]; nb++ }
        }
        printf "%s: %d windows; mean %.1f emulated/s over the run (drawn %.1f/s); first third %.1f (drawn %.1f), middle %.1f (drawn %.1f), last third %.1f (drawn %.1f)\n", r, n, se / n, sd / n, a / na, ad / na, b / nb, bd / nb, c / nc, cd / nc
    }' /tmp/longsum-windows.txt
echo -n "   seconds at (clock MHz, cooling state): "
grep -a -E "^[0-9]+:[0-9]+:[0-9]+ " runs/$r/report.txt | awk '{printf "%d/%s\n", $2 / 1000, $4}' | sed 's/cooling=//g' | sort | uniq -c | sort -k2,2n -k3,3n | awk '{printf "%ss@%s ", $1, $2}'
echo
echo -n "   hottest: "; grep -a -E "^[0-9]+:[0-9]+:[0-9]+ " runs/$r/report.txt | awk '{if ($3 > m) m = $3} END {printf "%.1f C; ", m / 1000}'
grep -a -E "start temperature" runs/$r/report.txt | tr '\n' ' '; echo
grep -a -E "ms/s" runs/$r/report.txt | awk '$1+0 > 5 { printf "   %s %s\n", $1, $3 }' | tr '\n' ' '; echo
