#!/bin/sh
# The perf kit's run on the handheld (BananaDS fast-forward work): started over SSH as root.
#   dev-run.sh <binary|stock> <run name> <seconds> [settle seconds] [KEY=VALUE ...]
# <binary>: a file in /data/bananads/prof/bin, bind-mounted over /usr/bin/bananads for this run (stock: the system's).
#   env PERF_OVERLAY=<file in /data/bananads/prof/roms>: bind-mounted over the ROM (see below)
#        PERF_PG_SHADER=<shader name>: the game's page's shader for this run (see below)
# The game is started the way A on it in the library would (its path in /run/banana/launch), so the launcher gives
# it everything it gives a real game. KEY=VALUE are BananaDS settings for this run (BANANADS_<KEY>, written to
# /data/banana/bananads.env for the launcher to export). The saves and states of the run go to the kit's own
# folders (copies), never the player's. After <seconds> the game is asked to quit (TERM: it saves its state), the
# threads' CPU over the measured window is reported, and the bind mount is always undone.
set -u
ROM="${PERF_ROM:-/data/roms/nds/P Pokemon Gen5 白(RPG).nds}"
K=/data/bananads/prof
BIN=$1; RUN=$2; SECS=$3; SETTLE=${4:-20}; shift 4 2>/dev/null || shift $#
[ -n "$RUN" ] && [ -n "$SECS" ] || { echo "usage: dev-run.sh <binary|stock> <run> <seconds> [settle] [KEY=VALUE ...]" >&2; exit 2; }
mkdir -p $K/bin $K/out $K/saves $K/states $K/logs $K/scratch
OUT=$K/out/$RUN
rm -rf $OUT; mkdir -p $OUT
if [ "$BIN" != stock ]; then
    [ -f $K/bin/$BIN ] || { echo "no such binary: $K/bin/$BIN" >&2; exit 1; }
    cp $K/bin/$BIN /dev/shm/bananads-perf
    chmod 755 /dev/shm/bananads-perf
    mount --bind /dev/shm/bananads-perf /usr/bin/bananads || { echo "bind mount failed" >&2; exit 1; }
    MOUNTED=1
else
    MOUNTED=0
fi
# PERF_OVERLAY=<file>: a ROM bind-mounted over $ROM for this run. The launcher (banana-ui) starts only the games its
# library knows, so another game is started under the path of one it does (the kit's usual Pokémon White); the file
# under that path is not touched, and the run's saves and states must go to folders of their own (save.dir, state.dir)
OVERLAY=${PERF_OVERLAY:-}
if [ -n "$OVERLAY" ]; then
    [ -f "$OVERLAY" ] || { echo "no such overlay ROM: $OVERLAY" >&2; exit 1; }
    mount --bind "$OVERLAY" "$ROM" || { echo "ROM overlay failed" >&2; [ "$MOUNTED" = 1 ] && umount -f /usr/bin/bananads; exit 1; }
    ROMOUNTED=1
else
    ROMOUNTED=0
fi
# PERF_PG_SHADER=<shader name>: the game's own shader, as its page in the library gives one (a line of
# nds-per-game-shader.conf for the ROM's name), for this run only: a file with that one line is bind-mounted over the
# file the launcher reads (the owner's file is not touched). The launcher then does what it does for such a line: the
# shader for this run, and banana/shaders as the shader folder when the shader is a file of the owner's there (the
# folder is its DSFLIP_SHADER_DIR, which bananads.env cannot reach: the launcher exports BANANADS_* and MELONDS_*)
PGSHADER=${PERF_PG_SHADER:-}
if [ -n "$PGSHADER" ]; then
    printf '%s = %s\n' "${ROM##*/}" "$PGSHADER" > $K/scratch/pg-shader.conf
    mount --bind $K/scratch/pg-shader.conf /data/banana/nds-per-game-shader.conf || { echo "per-game shader overlay failed" >&2
        [ "$ROMOUNTED" = 1 ] && umount -f "$ROM"; [ "$MOUNTED" = 1 ] && umount -f /usr/bin/bananads; exit 1; }
    PGSMOUNTED=1
else
    PGSMOUNTED=0
fi
cleanup() {
    [ "${PGSMOUNTED:-0}" = 1 ] && umount -f /data/banana/nds-per-game-shader.conf 2>/dev/null
    [ "${ROMOUNTED:-0}" = 1 ] && umount -f "$ROM" 2>/dev/null
    [ "${MOUNTED:-0}" = 1 ] && umount -f /usr/bin/bananads 2>/dev/null
    rm -f /dev/shm/bananads-perf /data/banana/bananads.env
    echo "perf-kit: cleaned up (bind mount off, bananads.env removed)"
}
trap cleanup EXIT INT TERM HUP   # (HUP too: the ssh session that started it may be closed from the computer)
# the run's settings: the kit's own saves, states and log, then the caller's
{
    echo "BANANADS_SAVE_DIR=$K/saves"
    echo "BANANADS_STATE_DIR=$K/states"
    echo "BANANADS_LOG_FILE=$K/logs/$RUN.log"
    for kv in "$@"; do
        k=${kv%%=*}; v=${kv#*=}
        case $k in
            BANANADS_*|MELONDS_*|DSFLIP_*) echo "$k=$v" ;;   # (a variable in its env form already: MELONDS_IOSTATS=..., BANANADS_..., DSFLIP_SHADER_DIR=...)
            *) printf 'BANANADS_%s=%s\n' "$(echo "$k" | tr '.a-z-' '_A-Z_')" "$v" ;;
        esac
    done
} > /data/banana/bananads.env
G=${ROM##*/}; G=${G%.*}
# every run starts from the same place: the state as it was copied off the card (a run saves its own at its end)
[ -f "$K/golden/$G.resume.mst" ] && cp "$K/golden/$G.resume.mst" "$K/states/$G.resume.mst"
[ -f "$K/states/$G.resume.mst" ] || { echo "perf-kit: no $K/states/$G.resume.mst (the scene to start from)" >&2; }
echo "--- settings for this run:"; cat /data/banana/bananads.env
date '+%F %T'
echo "$ROM" > /run/banana/launch
# the game's process (the launcher's exec leaves one process: the emulator)
n=0
while [ $n -lt 300 ] && { [ ! -f /run/banana/game.pid ] || [ "$(cat /run/banana/game.pid 2>/dev/null | awk '{print $2}')" = "" ]; }; do
    sleep 0.1; n=$((n+1))
done
GP=$(awk '{print $1}' /run/banana/game.pid 2>/dev/null)
[ -n "$GP" ] || { echo "perf-kit: the game didn't start" >&2; cat $OUT/../$RUN.log 2>/dev/null; exit 1; }
echo "perf-kit: game pid $GP; settling $SETTLE s, then measuring $SECS s"
snap() {   # snap <file>: every thread's CPU ticks so far, the clock, the temperature and the cooling state
    {
        for t in /proc/$GP/task/*; do
            awk -v t="$(cat $t/comm 2>/dev/null)" '{ print t, $14 + $15 }' $t/stat 2>/dev/null
        done
        echo "_clock $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq 2>/dev/null)"
        for z in /sys/class/thermal/thermal_zone*; do
            echo "_temp $(cat $z/type 2>/dev/null | tr ' ' '_') $(cat $z/temp 2>/dev/null)"
        done
        for c in /sys/class/thermal/cooling_device*; do
            echo "_cooling $(cat $c/type 2>/dev/null | tr ' ' '_') $(cat $c/cur_state 2>/dev/null)"
        done
        echo "_gpu $(cat /sys/class/devfreq/fde60000.gpu/cur_freq 2>/dev/null)"
    } > "$1"
}
# samples every second during the measured window (for the run's time line): clock, the hottest zone, the cooling state
timeline() {
    while :; do
        t=$(for z in /sys/class/thermal/thermal_zone*; do cat $z/temp 2>/dev/null; done | sort -n | tail -1)
        c=$(cat /sys/class/thermal/cooling_device0/cur_state 2>/dev/null)
        echo "$(date +%T) $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq 2>/dev/null) ${t:-0} cooling=${c:-?}"
        sleep 1
    done
}
sleep "$SETTLE"
kill -0 $GP 2>/dev/null || { echo "perf-kit: the game left during the settle time" >&2; exit 1; }
snap $OUT/before.txt
timeline > $OUT/timeline.txt &
TL=$!
sleep "$SECS"
snap $OUT/after.txt
kill $TL 2>/dev/null
top -b -n 1 -H -p $GP > $OUT/top.txt 2>&1
top -b -n 1 -H > $OUT/top-all.txt 2>&1
# the report: each thread's CPU over the window (ticks are 10 ms: USER_HZ 100)
awk '
    FNR == 1 { f++ }
    f == 1 && $1 !~ /^_/ { b[$1] = $2; next }
    f == 2 && $1 !~ /^_/ { d = $2 - b[$1]; if (d > 0) printf "%7.1f ms/s  %s\n", d * 10 / W, $1; tot += d; next }
    END { printf "%7.1f ms/s  = all threads (%d%% of a core each 10)\n", tot * 10 / W, 0 }
' W="$SECS" $OUT/before.txt $OUT/after.txt | sort -rn > $OUT/threads.txt
cat $OUT/threads.txt
echo "--- every thread of the system over one second (the menu, the kernel: what else takes the cores)"
top -b -n 2 -d 1 -H | awk '/^Mem:/{n++} n==2' | head -22
echo "--- before / after: clock, temperatures (0.1 C), cooling, GPU"
grep '^_' $OUT/before.txt | tr '\n' ';'; echo
grep '^_' $OUT/after.txt | tr '\n' ';'; echo
echo "--- timeline (second, clock kHz, hottest 0.1 C, cooling state)"
cat $OUT/timeline.txt
kill -TERM $GP 2>/dev/null
n=0
while [ $n -lt 200 ] && kill -0 $GP 2>/dev/null; do sleep 0.1; n=$((n+1)); done
kill -0 $GP 2>/dev/null && { echo "perf-kit: still there after TERM: KILL"; kill -KILL $GP; }
sleep 1
echo "--- the run's log (kms.stats, gengis-stats, ff, 2d, cpugov lines)"
grep -E "\[kms\] (stats|ff_|fast-forward|asked)|\[gengis-stats\]|\[gengis\] [0-9a-z]+ frames|\[2d\]|\[cpugov\].*(staying|step|late|capped)|\[prof|\[emu\] (ARM9|core|state)" $K/logs/$RUN.log 2>/dev/null | tail -80
echo "PERF_RUN_DONE $RUN"
