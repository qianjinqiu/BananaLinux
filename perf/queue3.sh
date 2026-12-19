#!/bin/bash
# perf/queue3.sh : after queue2: the self-checks of the render threads' shortcuts on the device (every line and every
# unit redrawn the reference way and compared), at normal speed where every frame is drawn
#   env BIN=int8
cd /e/bananaos/.ref/perf
BIN=${BIN:-int8}
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=300 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
ON2D="render.2d_skip_a=on render.gengis_skipid=1 render.gengis_trimtrl=1"
echo "=== 1. render.2d_verify=on: every cached unit-A line redrawn the reference way (must be 0 differ)"
TMAX=600 bash dev.sh $BIN v-2dverify 30 10 $NS render.2d_verify=on $ON2D 2>&1 | grep -E "emulated/s|start temperature" | tail -3
grep -h -i -E "\[2d\].*(differ|a-cache|cache|verify)" runs/v-2dverify/logs/v-2dverify.log | tail -6 | cut -c1-400
echo "--- any DIFFERS line: $(grep -c -i 'differs' runs/v-2dverify/logs/v-2dverify.log)"
echo "=== 2. render.gengis_verify=1: every unit drawn both ways and compared (must be 0 differing units)"
TMAX=600 bash dev.sh $BIN v-gxverify 30 10 $NS render.gengis_verify=1 $ON2D 2>&1 | grep -E "emulated/s|start temperature" | tail -3
grep -h -i -E "gengis.*(verify|differ)" runs/v-gxverify/logs/v-gxverify.log | tail -4 | cut -c1-400
echo "--- any differ line: $(grep -c -i 'differ' runs/v-gxverify/logs/v-gxverify.log)"
echo "=== 3. the 2D and Gengis threads' load at normal speed, off / on (every frame drawn)"
TMAX=600 bash dev.sh $BIN ns2-off 30 10 $NS 2>&1 | grep -E "ms/s|emulated/s" | tail -12
TMAX=600 bash dev.sh $BIN ns2-on 30 10 $NS $ON2D 2>&1 | grep -E "ms/s|emulated/s" | tail -12
echo QUEUE3_DONE
