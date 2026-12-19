#!/bin/bash
# perf/host-build.sh <name>: an x86-64 host build of a BananaDS worktree for the unit tests, the difference harness and
# headless runs on this PC (no Gengis: it is aarch64 only). SRC=<bananads dir>, MELONDS=<melonDS dir> (env), J=<jobs>
set -u
NAME=${1:?name}
S=${SRC:-/mnt/e/bananaos/.ref/bds-perf/bananads}
M=${MELONDS:-/mnt/e/bananaos/.ref/melonDS-perf}
B=/home/qianj/ffwork/perf/host-$NAME
unset PKG_CONFIG_LIBDIR PKG_CONFIG_PATH   # (the host's own alsa: the aarch64 pkg-config files are the cross build's)
mkdir -p "$B"
if [ ! -f "$B/CMakeCache.txt" ] || [ "${RECFG:-0}" = 1 ]; then
  cmake -S "$S" -B "$B" -DBANANADS_MELONDS_DIR="$M" -DBANANADS_MELONDS_PATCHES=OFF \
    -DBANANADS_SDL=OFF -DBANANADS_ALSA=ON -DBANANADS_KMS=OFF -DBANANADS_LAN=OFF \
    -DBANANADS_2D=ON -DBANANADS_GENGIS=OFF -DBANANADS_PGO=off -DBANANADS_LTO=OFF > "$B.cfg.log" 2>&1
  echo CFG=$?
  tail -3 "$B.cfg.log"
fi
# (bananads-color-test is new (kms.color_cpu's): only in trees that have it, so the baselines build as before)
CT=
grep -q "^bananads-color-test" "$B/Makefile" 2>/dev/null && CT=bananads-color-test
cmake --build "$B" --target bananads-tests bananads-cpugov-test bananads-stretch-test bananads-pacephase-test \
  bananads-ffdraw-test bananads-compoverlay-test bananads-menu-sounds-test bananads-menu-cjk-test bananads-jit-encodings \
  $CT bananads bananads-difftest -j"${J:-12}" > "$B.build.log" 2>&1
echo BUILD=$?
grep -n -E "error|Error " "$B.build.log" | head -20
(cd "$B" && ctest --output-on-failure 2>&1 | tail -14)
ls -la "$B/bananads" "$B/bananads-difftest" 2>&1
echo "HOST_BUILD_DONE $NAME"
