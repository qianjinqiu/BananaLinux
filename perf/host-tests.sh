#!/bin/bash
# (run inside WSL: wsl bash /mnt/e/bananaos/.ref/perf/host-tests.sh) — the FPS counter's two tests, cross-built as
# Buildroot builds the package (the test targets of CMakeLists.txt: the firmware's build compiles them too), then run
# under qemu-user with the device's libraries, the card test with the menu's own font
set -u
W=/home/qianj/ffwork/perf
cd /mnt/e/bananaos/.ref/bds-perf/bananads
cmake --build "$W/base-pgo" --target bananads-ratefit-test bananads-menu-fps-test -j24 > "$W/logs/host-tests.build.log" 2>&1
rc=$?
if [ $rc != 0 ] || grep -q -E "error:" "$W/logs/host-tests.build.log"; then
    echo "BUILD_FAILED rc=$rc"; grep -n -E "error:" "$W/logs/host-tests.build.log" | head -20; exit 1
fi
echo BUILD_CLEAN
R=/home/qianj/ffwork/rootfs
qemu-aarch64 -L $R "$W/base-pgo/bananads-ratefit-test"
BANANADS_MENU_FONT=/mnt/e/bananaos/.ref/BananaLinux-zjz/ui/assets/rnds/fonts/PixelifySans-Medium.ttf \
    qemu-aarch64 -L $R "$W/base-pgo/bananads-menu-fps-test" | grep -E "FAIL|all passed|SKIP"
echo HOST_TESTS_DONE
