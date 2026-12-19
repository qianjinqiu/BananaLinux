#!/bin/bash
# batch 5 (after batch 3): where a frame's wall time goes (kms.frame_times); the baseline's exactness references
# (sound tap, 3D CRC); the idle build validated against them; the JIT's blocks named; the Fast timing; a walking scene
cd /e/bananaos/.ref/perf
until grep -q "BATCH3_DONE" runs/batch3.log 2>/dev/null; do sleep 5; done
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NOWAIT=1 TMAX=520 bash dev.sh idle5 ft-idle 30 15 $COMMON kms.frame_times=240 2>&1 | grep -E "ms/s|emulated/s|frame times|every thread|^ *[0-9]+ +[0-9]+ root" | tail -40
TMAX=500 bash validate.sh baseline base 2>&1 | tail -8
TMAX=500 bash validate.sh idle5 idle5 2>&1 | tail -8
TMAX=500 bash dev.sh idle5 idle-jitmap 40 20 $COMMON prof.hz=1000 prof.from=900 prof.pmu=on prof.top=80 prof.lr=on prof.out=/data/bananads/prof/out/prof-jitmap.txt prof.raw=/data/bananads/prof/out/prof-jitmap.raw MELONDS_JIT_PERFMAP=1 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
TMAX=500 bash dev.sh idle5 idle-slicauto 40 20 $COMMON core.slice=auto 2>&1 | grep -E "ms/s|emulated/s|start temperature|scheduler slice|slice:" | tail -14
TMAX=500 bash dev.sh idle5 idle-walk 40 20 $COMMON kms.input=@/data/bananads/prof/walk.txt 2>&1 | grep -E "ms/s|emulated/s|start temperature|kms.input" | tail -14
echo BATCH5_DONE
