#!/bin/bash
# perf/validate.sh <binary> <tag> [EXTRA_ON="settings ..."]: does this build emulate and draw exactly as the baseline? Two runs on the device:
#  1. fast-forward 3x with the emulated sound tapped (audio.tap: the mixer's output, emulated time): its first
#     VALIDATE_SECS emulated seconds must equal the baseline's byte for byte (the emulation is exact)
#  2. normal speed with render.gengis_crc=1 and kms.autoskip=off: every frame is drawn there (a frame not drawn has no
#     checksum, and the windows move), so the 3D layer's CRC lines name the same
#     emulated frames in every run: they must equal the baseline's (the pixels are the same)
# The baseline's are runs/valff-base and runs/valcrc-base (make them once: validate.sh baseline base)
set -u
BIN=$1; TAG=$2; SECS=${VALIDATE_SECS:-45}
cd /e/bananaos/.ref/perf
COMMON="kms.stats=600 cpugov.min_khz=1608000 cpugov.max_khz=1608000 rtc.fixed=2026-12-19_20:00:00"
bash dev.sh $BIN valff-$TAG $SECS 12 $COMMON kms.ff_speed=3 kms.ff_auto=200 wifi.dns=off audio.tap=/data/bananads/prof/out/tap-$TAG.raw audio.tap_secs=$SECS ${EXTRA_ON:-} 2>&1 | grep -E "emulated/s|start temperature" | tail -3
bash dev.sh $BIN valcrc-$TAG 30 10 $COMMON wifi.dns=off render.gengis_crc=1 kms.autoskip=off ${EXTRA_ON:-} 2>&1 | grep -E "emulated/s|start temperature" | tail -3
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@${IP:-192.168.5.12} "cat /data/bananads/prof/out/tap-$TAG.raw" > runs/valff-$TAG/tap.raw
echo "--- the sound: $(stat -c %s runs/valff-$TAG/tap.raw) bytes"
if [ "$TAG" != base ]; then
  n=$(stat -c %s runs/valff-$TAG/tap.raw); b=$(stat -c %s runs/valff-base/tap.raw); [ $n -lt $b ] && b=$n
  cmp -n $b runs/valff-base/tap.raw runs/valff-$TAG/tap.raw && echo "AUDIO: identical to the baseline over $b bytes ($(echo "$b/131072" | bc) s)" || echo "AUDIO: DIFFERS from the baseline"
  grep -h "gengis\] crc" runs/valcrc-base/logs/valcrc-base.log > /tmp/crc-base.txt
  grep -h "gengis\] crc" runs/valcrc-$TAG/logs/valcrc-$TAG.log > /tmp/crc-new.txt
  if [ -s /tmp/crc-new.txt ] && [ "$(head -3 /tmp/crc-base.txt)" = "$(head -3 /tmp/crc-new.txt)" ]; then echo "3D CRC: the first $(comm -12 <(sort /tmp/crc-base.txt) <(sort /tmp/crc-new.txt) | wc -l) lines equal the baseline's of $(wc -l < /tmp/crc-new.txt)"; else echo "3D CRC: DIFFERS or missing ($(wc -l < /tmp/crc-new.txt 2>/dev/null) lines)"; fi
fi
echo "VALIDATE_DONE $TAG"
