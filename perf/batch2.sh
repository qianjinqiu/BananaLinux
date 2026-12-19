#!/bin/bash
# batch 2: the emulator's thread profiled (prof.hz), the slow-access/JIT/idle counters, and the no-raster bound
cd /e/bananaos/.ref/perf
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
bash dev.sh baseline ff3x-prof 40 25 $COMMON prof.hz=1000 prof.from=900 prof.pmu=on prof.top=70 prof.out=/data/bananads/prof/out/prof-emu.txt prof.raw=/data/bananaads/prof/out/prof-raw.txt 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
bash dev.sh baseline ff3x-counts 30 20 $COMMON MELONDS_IOSTATS=1500 jit.stats=600 core.idle_stats=600 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
bash dev.sh baseline ff3x-noraster 40 25 $COMMON render.gengis_ab=0 2>&1 | grep -E "ms/s|emulated/s|start temperature|ab mode" | tail -14
echo BATCH2_DONE
