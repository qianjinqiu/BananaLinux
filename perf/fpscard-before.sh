#!/bin/bash
# (run inside WSL: wsl bash /mnt/e/bananaos/.ref/perf/fpscard-before.sh) — the FPS counter's card over the panel pictures
# the handheld gave (queue12's kms.frame_dump captures), drawn by the menu.c of before the change (<commit>) and by the
# working tree's, with the menu's own font; then, on the PC, perf/fpscard-pair.py puts the top-left corners side by side.
#   env BEFORE=8ebd229 BIN=push/fps3 RUNS="fps3-ns:600:298:0 fps3-ff:1444:716:3"
set -u
B=${BEFORE:-8ebd229}
RUNS=${RUNS:-"fps3-ns:600:298:0 fps3-ff:1444:716:3"}
P=/mnt/e/bananaos/.ref/perf
S=/mnt/e/bananaos/.ref/bds-perf
F=${BANANADS_MENU_FONT:-/mnt/e/bananaos/.ref/BananaLinux-zjz/ui/assets/rnds/fonts/PixelifySans-Medium.ttf}
O=/home/qianj/ffwork/perf/host/fpscard
mkdir -p "$O"
[ -s "$P/menu-before.c" ] || { echo "no $P/menu-before.c (git -C bds-perf show <commit>:bananads/src/menu.c > it, from Git Bash)"; exit 1; }
cd "$S/bananads"
gcc -std=gnu11 -O1 -w -Isrc "$P/fpscard.c" "$P/menu-before.c" src/lang.c -o "$O/fpscard-before" -pthread -lm || exit 1

gcc -std=gnu11 -O1 -w -Isrc "$P/fpscard.c" src/menu.c src/lang.c -o "$O/fpscard-after" -pthread -lm
for r in $RUNS; do
    IFS=: read -r name fps game ff <<< "$r"
    BANANADS_MENU_FONT=$F "$O/fpscard-before" "$P/runs/$name/$name.xrgb" "$P/runs/$name/before.xrgb" "$fps" "$game" "$ff" || echo "before failed on $name"
    echo "$name: before drawn with $B's menu.c ($fps $game $ff)"
done
echo FPSCARD_DONE
