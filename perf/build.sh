#!/bin/bash
# perf build of BananaDS: .ref/perf/build.sh <name> <pgo:off|auto> [jobs]   (env SRC=<bananads dir>, MELONDS=<melonDS dir> override the trees)
# source: /mnt/e/bananaos/.ref/bds-perf (SuperDrastic worktree, branch perf) + /mnt/e/bananaos/.ref/melonDS-perf
# output: /home/qianj/ffwork/perf/<name>/bananads (unstripped), the way buildroot/package/bananads/bananads.mk configures it
set -u
NAME=${1:?name}; PGO=${2:-off}; J=${3:-24}
TC=/home/qianj/bootlin/aarch64--glibc--stable-2025.08-1/bin
PFX=aarch64-buildroot-linux-gnu
S=${SRC:-/mnt/e/bananaos/.ref/bds-perf/bananads}
M=${MELONDS:-/mnt/e/bananaos/.ref/melonDS-perf}
W=/home/qianj/ffwork/perf
B=$W/$NAME
L=$W/logs
R=/home/qianj/ffwork/rootfs
export PKG_CONFIG_LIBDIR=/mnt/e/bananaos/.ref/wsl/pkgconfig
unset PKG_CONFIG_PATH
mkdir -p "$B" "$L"
date
if [ ! -f "$B/CMakeCache.txt" ] || [ "${RECFG:-0}" = 1 ]; then
  EXTRA=()
  if [ "$PGO" = auto ]; then
    PD=$W/pgo-$NAME
    [ -d "$PD" ] || { rm -rf "$PD"; cp -a "$W/pgo-base" "$PD"; }
    EXTRA=(-DBANANADS_PGO=auto -DBANANADS_PGO_DIR=$PD)
  else
    EXTRA=(-DBANANADS_PGO=off)
  fi
  cmake -S "$S" -B "$B" -G "Unix Makefiles" \
    -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
    -DCMAKE_C_COMPILER=$TC/$PFX-gcc -DCMAKE_CXX_COMPILER=$TC/$PFX-g++ \
    -DBANANADS_MELONDS_DIR=$M -DBANANADS_MELONDS_PATCHES=OFF \
    -DBANANADS_JIT=melonds -DBANANADS_SDL=OFF -DBANANADS_ALSA=ON -DBANANADS_KMS=ON -DBANANADS_LAN=OFF \
    -DBANANADS_CPU=cortex-a55 -DBANANADS_LTO=ON -DBANANADS_2D=ON -DBANANADS_GENGIS=ON \
    -DCMAKE_AR=$TC/$PFX-gcc-ar -DCMAKE_RANLIB=$TC/$PFX-gcc-ranlib \
    -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath-link,$R/usr/lib -Wl,--allow-shlib-undefined" \
    "${EXTRA[@]}" > "$L/$NAME.cfg.log" 2>&1
  echo CFG=$?
  grep -E '^BANANADS_(PGO|KMS|SDL|2D|GENGIS|LTO|JIT|CPU|MELONDS_PATCHES|PGO_DIR):' "$B/CMakeCache.txt"
fi
# a PGO build may hit GCC 14.3's ICE on a TU: drop that TU's profile and build on (as .ref/build-pgo3.sh does)
for iter in $(seq 1 25); do
  if cmake --build "$B" --target bananads -j"$J" > "$L/$NAME.build.log" 2>&1; then echo BUILD_OK; break; fi
  objs=$(grep -oE '\[[^]]*\.o\]' "$L/$NAME.build.log" | tr -d '[]' | sort -u)
  n=0
  for o in $objs; do
    [ -f "$o" ] && rm -f "$o"
    g=$(echo "$o" | sed 's/\.o$/.gcda/' | tr '/' '#')
    if [ "$PGO" = auto ] && [ -f "$W/pgo-$NAME/$g" ]; then rm -f "$W/pgo-$NAME/$g"; echo "excluded $g"; n=$((n+1)); fi
  done
  [ "$n" = 0 ] && { echo BUILD_FAILED; break; }
done
date
grep -n -i -E 'error|internal compiler' "$L/$NAME.build.log" | grep -v -i 'Werror' | head -20
ls -la "$B/bananads" 2>&1
echo "PERF_BUILD_DONE $NAME"
