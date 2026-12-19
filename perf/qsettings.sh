#!/bin/bash
# (run inside WSL) perf/qsettings.sh <aarch64 bananads> <setting string> [<setting string> ...] : the White scene
# 300 frames per setting string under qemu-user (perf/qemu-run.sh); for each: EXACT / DIFFERS / CRASH against the
# reference (perf/qemu-ref.txt), which is remade from perf/push/baseline (the 0.8.0.4 source) when it is missing —
# /home/qianj/ffwork/perf/q is on disk: WSL's /tmp is emptied whenever the distro restarts
set -u
BIN=$1; shift
Q=/home/qianj/ffwork/perf/q
mkdir -p "$Q"
if [ ! -s "$Q/base1/audio" ] || [ "$(sha256sum "$Q/base1/audio" | cut -c1-16)" != "f4a1e365e3e9b5e6" ] || [ "$(sha256sum "$Q/base1/ram" | cut -c1-16)" != "190842fdc73ef534" ]; then
    rm -rf "$Q/base1"
    EXTRA="" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh /mnt/e/bananaos/.ref/perf/push/baseline base1 600 > /dev/null 2>&1
    echo "reference: audio $(sha256sum "$Q/base1/audio" | cut -c1-16), ram $(sha256sum "$Q/base1/ram" | cut -c1-16) (must be f4a1e365e3e9b5e6 / 190842fdc73ef534)"
fi
n=0
for S in "$@"; do
    n=$((n+1)); T="s$n"
    EXTRA="--set ${S// / --set }" bash /mnt/e/bananaos/.ref/perf/qemu-run.sh "$BIN" "$T" 300 > /dev/null 2>&1
    if [ ! -s "$Q/$T/audio" ]; then r=CRASH
    elif cmp -s -n "$(stat -c %s "$Q/$T/audio")" "$Q/$T/audio" "$Q/base1/audio" && cmp -s -n "$(stat -c %s "$Q/$T/ram")" "$Q/$T/ram" "$Q/base1/ram"; then r=EXACT
    else r=DIFFERS; fi
    printf '%-8s %s\n' "$r" "${S:-<defaults>}"
done
