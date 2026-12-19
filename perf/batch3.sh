#!/bin/bash
# batch 3: kms.ff_render=idle (binary idle2) against the baseline's 57 emulated/s; its emulator-thread profile with
# callers (prof.lr); and with the shader off
cd /e/bananaos/.ref/perf
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
bash dev.sh idle2 idle-ff3x 40 25 $COMMON kms.lowlat_trace=/data/bananads/prof/out/trace-idle-ff3x.txt 2>&1 | tail -45
bash dev.sh idle2 idle-prof 40 25 $COMMON prof.hz=1000 prof.from=900 prof.pmu=on prof.top=70 prof.lr=on prof.out=/data/bananads/prof/out/prof-idle.txt 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
bash dev.sh idle2 idle-noshader 40 25 $COMMON kms.shader=none 2>&1 | grep -E "ms/s|emulated/s|start temperature|ff_draw: [0-9]" | tail -14
echo BATCH3_DONE
