#!/bin/bash
# batch 6 (after batch 5): the merged build (int2: kms.ff_render=idle + render.2d_skip_a + render.gengis_skipid/trimtrl):
# its pixel proofs on the device, the A/B with everything off, and a 3-minute sustained run (heat)
cd /e/bananaos/.ref/perf
until grep -q "BATCH5_DONE" runs/batch5.log 2>/dev/null; do sleep 5; done
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
ON="render.2d_skip_a=on render.gengis_skipid=on render.gengis_trimtrl=on"
# the proofs at normal speed (every frame drawn): the 2D engine's and Gengis's own checks
bash dev.sh int2 int2-verify 30 10 $COMMON wifi.dns=off $ON render.2d_verify=on render.gengis_verify=1 2>&1 | grep -E "2d-verify|gengis\] verify|ms/s|emulated/s" | tail -14
grep -h -E "2d-verify|gengis\] verify" runs/int2-verify/logs/int2-verify.log | sort | uniq -c | sort -rn | head -14
# the A/B in fast-forward
bash dev.sh int2 int2-off 40 20 $COMMON 2>&1 | grep -E "ms/s|emulated/s|start temperature|_cooling" | tail -14
bash dev.sh int2 int2-on 40 20 $COMMON $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature|_cooling|gengis-stats" | tail -14
grep -h "gengis-stats" runs/int2-on/logs/int2-on.log | tail -1 | cut -c1-330
grep -h "gengis-stats" runs/int2-off/logs/int2-off.log | tail -1 | cut -c1-330
# three minutes as the player would hold it: what the heat leaves
bash dev.sh int2 int2-long 180 20 $COMMON $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature|_cooling" | tail -16
grep -E "frames shown in" runs/int2-long/logs/int2-long.log | sed -E 's/.*\(([0-9.]+)\/s\), ([0-9.]+) emulated.*/\2/' | awk '{n++; s+=$1; if($1>mx)mx=$1; if(mn==""||$1<mn)mn=$1} END {printf "sustained 180 s: mean %.1f emulated/s, min %.1f, max %.1f over %d windows\n", s/n, mn, mx, n}'
echo BATCH6_DONE
