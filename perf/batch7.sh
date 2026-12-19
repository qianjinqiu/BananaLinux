#!/bin/bash
# batch 7 (after batch 6): kms.autoskip at normal speed (Pokémon White, 4x: 30 emulated/s = half speed today), its sound
# compared with the baseline's; and HeartGold (the project's other benchmark game, at 4x here): fast-forward and
# normal speed, baseline against the new build
cd /e/bananaos/.ref/perf
until grep -q "BATCH6_DONE" runs/batch6.log 2>/dev/null; do sleep 5; done
scp -i $HOME/.ssh/id_ed25519 -o BatchMode=yes -q push/int3 root@192.168.5.12:/data/bananads/prof/bin/int3
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@${IP:-192.168.5.12} 'chmod 755 /data/bananads/prof/bin/int3'
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 render.gengis_stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
ON="render.2d_skip_a=on render.gengis_skipid=on render.gengis_trimtrl=on"
HGR="/data/roms/nds/P Pokemon Gen2RE 灵魂之银(RPG).nds"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
# normal speed, Pokémon White: the baseline, then the new build with autoskip: the sound must be the same
bash dev.sh baseline ns-base 30 10 $NS audio.tap=/data/bananads/prof/out/tap-nsbase.raw audio.tap_secs=30 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
bash dev.sh int3 ns-skip 30 10 $NS kms.autoskip=on audio.tap=/data/bananads/prof/out/tap-nsskip.raw audio.tap_secs=30 2>&1 | grep -E "ms/s|emulated/s|start temperature|autoskip" | tail -13
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@${IP:-192.168.5.12} 'cat /data/bananads/prof/out/tap-nsbase.raw' > runs/ns-base/tap.raw
ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@${IP:-192.168.5.12} 'cat /data/bananads/prof/out/tap-nsskip.raw' > runs/ns-skip/tap.raw
n=$(stat -c %s runs/ns-skip/tap.raw); b=$(stat -c %s runs/ns-base/tap.raw); [ $n -lt $b ] && b=$n
cmp -n $b runs/ns-base/tap.raw runs/ns-skip/tap.raw && echo "NORMAL SPEED SOUND: identical over $b bytes with and without autoskip" || echo "NORMAL SPEED SOUND: DIFFERS"
# HeartGold
ROM="$HGR" bash dev.sh baseline hg-base 40 20 $COMMON 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
ROM="$HGR" bash dev.sh int3 hg-idle 40 20 $COMMON $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
ROM="$HGR" bash dev.sh int3 hg-normal 30 10 $NS 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
ROM="$HGR" bash dev.sh int3 hg-normal-skip 30 10 $NS kms.autoskip=on $ON 2>&1 | grep -E "ms/s|emulated/s|start temperature" | tail -12
echo BATCH7_DONE
