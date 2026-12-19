#!/bin/bash
# The perf kit's PC side: dev.sh <binary|stock> <run> <seconds> [settle] [KEY=VALUE ...]
# waits for the handheld to be cool enough, runs dev-run.sh there over SSH, keeps its report in
# E:\bananaos\.ref\perf\runs\<run>\ (report, the run's log, its out folder) and prints the report.
#   IP=<address> (default 192.168.5.12)   ROM=<path on the handheld> (default Pokémon White's)   OVERLAY=<a file on the
#   handheld>: bind-mounted over that ROM for the run (another game under a path the launcher's library knows)   PGSHADER=<a shader
#   name>: the game's page's shader for the run (a file of the owner's in banana/shaders is found there too)   NOWAIT=1: don't
#   wait for the temperature   TMAX=<0.1 C> (default 500: the menu on the panels keeps an idle handheld at 43-45 C)
#   SOAK=<seconds> (default 30: how long the reading has to have been cool before the run starts)
set -u
IP=${IP:-192.168.5.12}
R=/e/bananaos/.ref/perf
SSH="ssh -i $HOME/.ssh/id_ed25519 -o BatchMode=yes -o ConnectTimeout=8 root@$IP"
BIN=$1; RUN=$2; SECS=$3; SETTLE=${4:-25}; shift 4 2>/dev/null || shift $#
O=$R/runs/$RUN; rm -rf "$O"; mkdir -p "$O"
# one run at a time: the handheld runs one game, and two batches interleaved on it spoil each other's runs
LOCK=$R/device.lock
n=0; until mkdir "$LOCK" 2>/dev/null; do sleep 3; n=$((n+1)); [ $n = 1 ] && echo "waiting: another run holds the handheld"; [ $n -gt 1200 ] && { echo "the lock is stale"; rmdir "$LOCK"; }; done
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
if [ "${NOWAIT:-0}" != 1 ]; then
    # the reading falls within seconds of a load ending; the heat in the SoC does not, and a run started then climbs
    # several degrees during its settle time (on 2026-12-19 three runs "from 60 C" began their windows at 67.5, 69.4 and
    # 70.0 C, the last already throttled). So once it reads cool: SOAK seconds more, and a last look
    soak=0; said=0
    for i in $(seq 1 240); do
        t=$($SSH 'for z in /sys/class/thermal/thermal_zone*; do cat $z/temp 2>/dev/null; done | sort -n | tail -1' 2>/dev/null | tr -d '\r')
        if [ -n "$t" ] && [ "$t" -le $(( ${TMAX:-500} * 100 )) ]; then
            if [ $soak = 1 ]; then break; fi
            soak=1; sleep "${SOAK:-30}"; continue
        fi
        soak=0
        [ $said = 0 ] && { echo "waiting: the SoC is at $t (millidegrees) for $RUN"; said=1; }
        sleep 5
    done
    echo "$t" > "$O/start-temp.txt"; echo "start temperature: $t (millidegrees)"
fi
# the script as the device has it (pushed by hand: scp kit/dev-run.sh root@$IP:/data/bananads/prof/)
$SSH "PERF_ROM='${ROM:-/data/roms/nds/P Pokemon Gen5 白(RPG).nds}'${OVERLAY:+ PERF_OVERLAY='$OVERLAY'}${PGSHADER:+ PERF_PG_SHADER='$PGSHADER'} sh /data/bananads/prof/dev-run.sh '$BIN' '$RUN' '$SECS' '$SETTLE' $(printf "'%s' " "$@")" 2>&1 | tr -d '\r' | tee "$O/report.txt"
$SSH "cd /data/bananads/prof && tar -cf - logs/$RUN.log out/$RUN" 2>/dev/null | (cd "$O" && tar -xf - 2>/dev/null)
ls "$O" "$O/out/$RUN" 2>/dev/null | tr '\n' ' '; echo
