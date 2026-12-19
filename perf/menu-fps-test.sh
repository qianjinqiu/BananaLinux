#!/bin/bash
# perf/menu-fps-test.sh : the FPS counter card's host test (tests/menu_fps_test.c), built and run here with the menu's own font (as CMake's "menu-fps" test is)
set -e
cd /mnt/e/bananaos/.ref/bds-perf/bananads
mkdir -p /home/qianj/ffwork/perf/host
F=${BANANADS_MENU_FONT:-/mnt/e/bananaos/.ref/BananaLinux-zjz/ui/assets/rnds/fonts/PixelifySans-Medium.ttf}
gcc -std=gnu11 -O1 -w -Isrc tests/menu_fps_test.c src/menu.c src/lang.c -o /home/qianj/ffwork/perf/host/menu-fps-test -pthread -lm
BANANADS_MENU_FONT=$F MENU_FPS_DUMP=/mnt/e/bananaos/.ref/perf/host-shots /home/qianj/ffwork/perf/host/menu-fps-test
