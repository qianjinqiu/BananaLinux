#!/bin/bash
# batch 1: settings-only A/Bs on the baseline binary (the saved scene, fast-forward 3x from frame 300)
cd /e/bananaos/.ref/perf
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NOWAIT=1 bash dev.sh baseline ff3x-wake3 40 25 $COMMON render.gengis_wake=3 2>&1 | grep -E "ms/s|emulated/s|gengis-stats" | tail -14
NOWAIT=1 bash dev.sh baseline ff3x-noshader 40 25 $COMMON kms.shader=none 2>&1 | grep -E "ms/s|emulated/s|gengis-stats|rgb565|shader" | tail -16
NOWAIT=1 bash dev.sh baseline ff3x-half 40 25 $COMMON kms.ff_draw=half 2>&1 | grep -E "ms/s|emulated/s|gengis-stats|ff_draw:" | tail -14
NOWAIT=1 bash dev.sh baseline ff3x-1992 40 25 kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1992000 cpugov.max_khz=1992000 cpugov.cap_4x_khz=0 2>&1 | grep -E "ms/s|emulated/s|gengis-stats|_clock|timeline|^[0-9][0-9]:" | tail -22
echo BATCH1_DONE
