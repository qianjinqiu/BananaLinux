#!/bin/bash
# batch 4: the JIT's blocks and stubs named (MELONDS_JIT_PERFMAP) in the emulator's thread profile; and the Fast timing
# (core.slice=auto) against Accurate (64) in this game
cd /e/bananaos/.ref/perf
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
bash dev.sh idle2 idle-jitmap 40 25 $COMMON prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-jitmap.txt prof.raw=/data/bananads/prof/out/prof-jitmap.raw MELONDS_JIT_PERFMAP=1 2>&1 | grep -E "ms/s|emulated/s|start temperature|perfmap|PERFMAP|jit\] code" | tail -14
bash dev.sh idle2 idle-slicauto 40 25 kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000 core.slice=auto 2>&1 | grep -E "ms/s|emulated/s|start temperature|scheduler slice|slice:" | tail -14
echo BATCH4_DONE
