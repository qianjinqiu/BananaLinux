#!/bin/bash
# perf/queue13.sh : do the emulator thread's micro-optimizations add up? The release build plus their switches (bds-perf
# exp-micro = rel + the six setting commits; melonDS-perf perf-lin), BIN, Pokémon White from the owner's state,
# fast-forward 3x with the release defaults (kms.ff_draw=4, kms.autoskip, render.2d_skip_a, render.gengis_skipid), the
# clock pinned at 1608 MHz, every run from 50 °C after dev.sh's soak, 40 s. Three settings, interleaved so that a drift
# of the device's heat falls on all of them alike, REPS runs of each:
#   off   nothing of them on (what the package has)
#   five  jit.slice_chain7, jit.divread, core.fast_divsched, core.fast_sqrt, core.fast_adpcm
#   six   the five and jit.tsreg
# The emulator's thread is what fast-forward is bound by here, so besides the emulated frames a second every run gives
# that thread's milliseconds an emulated frame (the lower, the better), and the mean, the spread and the difference.
#   env BIN=micro REPS=5   (about 2.7 minutes a run)
cd /e/bananaos/.ref/perf
BIN=${BIN:-micro}
REPS=${REPS:-5}
K=/data/bananads/prof
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
SCP="scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
FIVE="jit.slice_chain7=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on"
one() {  # one <run> <settings...>
    TMAX=500 SOAK=30 bash dev.sh $BIN "$1" 40 20 $COMMON "${@:2}" > /dev/null 2>&1
}
$S "mkdir -p $K/bin $K/out $K/saves $K/states $K/scratch $K/logs"
$SCP push/$BIN root@192.168.5.12:$K/bin/$BIN
$S "chmod 755 $K/bin/$BIN; sha256sum $K/bin/$BIN | cut -c1-16"
# the order: forward and back, so no setting is always the first after a pause
for i in $(seq 1 $REPS); do
    if [ $((i % 2)) = 1 ]; then order="off five six"; else order="six five off"; fi
    for a in $order; do
        case $a in off) X="" ;; five) X="$FIVE" ;; six) X="$FIVE jit.tsreg=on" ;; esac
        # shellcheck disable=SC2086
        one "m13-$a-$i" $X
        echo "run $i $a done"
    done
done
echo "--- every run: emulated frames a second (all windows but the first), the emulator's thread's ms an emulated frame"
for a in off five six; do
    for i in $(seq 1 $REPS); do
        r="m13-$a-$i"
        fps=$(grep -a -h "frames shown in" runs/$r/logs/$r.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | awk 'NR > 1 { s += $1; n++ } END { printf "%.2f", s / n }')
        emu=$(awk -v r="$r" '$3 == "bds-emu" { printf "%.1f", $1 }' runs/$r/report.txt)
        per=$(awk -v e="$emu" -v f="$fps" 'BEGIN { printf "%.3f", e / f }')
        t=$(sed -n 1p runs/$r/start-temp.txt 2>/dev/null)
        echo "$a $i fps=$fps emu_ms_s=$emu ms_per_frame=$per start=$t"
    done
done
echo "--- means (the emulator's ms an emulated frame; the emulated frames a second), the spread, and against off"
for a in off five six; do
    for i in $(seq 1 $REPS); do r="m13-$a-$i"; awk -v r="$r" '$3 == "bds-emu" { printf "%.3f\n", $1 }' runs/$r/report.txt > runs/$r/emu.txt; done
done
python - "$REPS" <<'EOF'
import re, sys, os, statistics as st
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'runs')
reps = int(sys.argv[1])
def load(a):
    fps, per, thr = [], [], []
    for i in range(1, reps + 1):
        r = 'm13-%s-%d' % (a, i)
        log = open(os.path.join(R, r, 'logs', r + '.log'), errors='replace').read()
        w = [float(b) for b in re.findall(r'frames shown in [\d.]+ s \([\d.]+/s\), ([\d.]+) emulated', log)][1:]
        rep = open(os.path.join(R, r, 'report.txt'), errors='replace').read()
        m = re.search(r'^\s*([\d.]+) ms/s\s+bds-emu\s*$', rep, re.M)
        if not w or not m:
            print('  (no data: %s)' % r); continue
        e = float(m.group(1)); f = sum(w) / len(w)
        fps.append(f); per.append(e / f); thr.append(e)
    return fps, per, thr
res = {a: load(a) for a in ('off', 'five', 'six')}
base = res['off'][1]
print('%-5s %22s %26s %18s %20s' % ('', 'ms a frame (mean +- sd)', 'frames a second (mean +- sd)', 'emulator thread ms/s', 'against off'))
for a in ('off', 'five', 'six'):
    fps, per, thr = res[a]
    if not per: continue
    d = '%+.1f%%' % ((st.mean(per) / st.mean(base) - 1) * 100) if a != 'off' and base else '—'
    print('%-5s %13.3f +- %-7.3f %15.1f +- %-8.1f %13.0f +- %-4.0f %s' % (a, st.mean(per), st.stdev(per) if len(per) > 1 else 0, st.mean(fps), st.stdev(fps) if len(fps) > 1 else 0,
          st.mean(thr), st.stdev(thr) if len(thr) > 1 else 0, d))
# the standard error of each difference (independent runs): what a difference has to exceed to be seen
for a in ('five', 'six'):
    if len(res[a][1]) > 1 and len(base) > 1:
        se = (st.stdev(res[a][1]) ** 2 / len(res[a][1]) + st.stdev(base) ** 2 / len(base)) ** 0.5
        diff = st.mean(res[a][1]) - st.mean(base)
        print('%s against off: %+.3f ms a frame, the difference\'s standard error %.3f (t = %+.1f)' % (a, diff, se, diff / se if se else 0))
EOF
$S "rm -rf $K/out/m13-*; echo mounts left: \$(grep -c nds/P.Pokemon /proc/mounts) \$(grep -c usr/bin/bananads /proc/mounts); ls /data/banana/bananads.env 2>&1 | head -1"
echo QUEUE13_DONE
