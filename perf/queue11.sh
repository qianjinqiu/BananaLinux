#!/bin/bash
# perf/queue11.sh : the shader's share, with the release build (BIN, default int15) on the owner's scene; every run
# from the same temperature (dev.sh's TMAX with SOAK: the reading has to have been cool for 30 s, for a run started
# right after another climbs several degrees while it settles), and the window's own start temperature printed with it.
# Three shaders: none (the display plane scales the frames: rgb565), nds-color (what the owner's page for Pokémon White
# says: every earlier run of this scene had it) and the owner's own 4xlcd-subpixel-warm (banana/shaders). That one has
# to go in as the game's page's shader (PGSHADER): the launcher takes its folder from the page's line, and exports
# BANANADS_* and MELONDS_* only from bananads.env, so kms.shader=<it> there leaves the emulator on none (which is what
# queue10's two "own" runs measured).
#   normal speed, kms.autoskip=off, 30 s from 52 C: the shader is in the chain of every frame there; no throttling
#   normal speed, the default (kms.autoskip): the owner's shader (none: queue10's s10-ns-none; nds-color: q9-ns)
#   fast-forward 3x, 40 s from 50 C: all three (queue10's s10-ff-none and q9-ff3 had no soak)
#   env BIN=int15
cd /e/bananaos/.ref/perf
BIN=${BIN:-int15}
S="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes root@192.168.5.12"
COMMON="kms.ff_speed=3 kms.ff_auto=300 kms.stats=120 cpugov.min_khz=1608000 cpugov.max_khz=1608000"
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=120 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
one() {  # one <run> <tmax> <secs> <settings...>  (env PGSHADER=<name>)
    TMAX=$2 SOAK=30 bash dev.sh $BIN "$1" $3 20 "${@:4}" > /dev/null 2>&1
    python sum1.py "$1"
}
scp -q -i $HOME/.ssh/id_ed25519 -o BatchMode=yes kit/dev-run.sh root@192.168.5.12:/data/bananads/prof/dev-run.sh
$S "chmod 755 /data/bananads/prof/dev-run.sh; sha256sum /data/bananads/prof/dev-run.sh /data/bananads/prof/bin/$BIN" | cut -c1-16
sha256sum kit/dev-run.sh | cut -c1-16
# the owner's shader has to be on for its runs: five seconds, then the log has to say so, and the page's file free again
echo "=== smoke test: the owner's shader through the page's line"
PGSHADER=4xlcd-subpixel-warm NOWAIT=1 bash dev.sh $BIN s11-smoke 5 5 $NS > /dev/null 2>&1
grep -a -h -E "^\[kms\] shader |^\[shader\] " runs/s11-smoke/logs/s11-smoke.log | cut -c1-120
$S "grep -a -E 'has its own shader|shader' /data/banana/logs/bananads/bananads.log 2>/dev/null | head -3; echo page file mounted: \$(grep -c nds-per-game-shader /proc/mounts); echo game files mounted: \$(grep -c 'nds/P Pokemon' /proc/mounts); cat /data/banana/nds-per-game-shader.conf"
grep -a -q -E "^\[kms\] shader 4xlcd-subpixel-warm: on" runs/s11-smoke/logs/s11-smoke.log || { echo "THE OWNER'S SHADER IS NOT ON: stopped"; echo QUEUE11_DONE; exit 1; }
echo "=== normal speed, kms.autoskip=off, 30 s: the game's own frames a second (the panels' in brackets)"
echo "--- none";                               one s11-off-none  520 30 $NS kms.autoskip=off kms.shader=none
echo "--- nds-color (the owner's page for this game)"; one s11-off-color 520 30 $NS kms.autoskip=off
echo "--- 4xlcd-subpixel-warm (the owner's own)"; PGSHADER=4xlcd-subpixel-warm one s11-off-own 520 30 $NS kms.autoskip=off
echo "=== normal speed, the default (kms.autoskip), 30 s"
echo "--- 4xlcd-subpixel-warm"; PGSHADER=4xlcd-subpixel-warm one s11-ns-own 580 30 $NS
echo "=== fast-forward 3x, 40 s"
echo "--- none";                               one s11-ff-none  500 40 $COMMON kms.shader=none
echo "--- nds-color";                          one s11-ff-color 500 40 $COMMON
echo "--- 4xlcd-subpixel-warm"; PGSHADER=4xlcd-subpixel-warm one s11-ff-own 500 40 $COMMON
echo QUEUE11_DONE
