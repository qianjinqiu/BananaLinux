#!/bin/bash
# perf/qemu-run.sh <aarch64 bananads> <tag> [frames]
# The Pokémon White scene (the player's resume state: the scene every device number of this round is from) headless
# under qemu-user, with the device's libraries from the base rootfs, writing the emulated sound and a hash of main RAM
# after every frame: compare two builds (or two settings) with cmp / diff (it is deterministic: two runs of a build,
# and a PGO and a non-PGO build of the same source, give the same bytes). About 25 emulated frames a second on this PC.
#   env EXTRA="--set k=v --set k2=v2"   more settings
#   env ROM=<path.nds>                  another ROM (a test ROM): no state is loaded
#   env DUMP=<dir>                     both screens as PPMs every 50 frames (headless.dump_dir)
set -u
BIN=$1; TAG=$2; N=${3:-600}
R=/home/qianj/ffwork/rootfs
O=/home/qianj/ffwork/perf/q/$TAG; rm -rf "$O"; mkdir -p "$O/saves" "$O/states"
if [ -n "${ROM:-}" ]; then
    GAME="$ROM"
else
    GAME=/mnt/e/bananaos/.ref/roms/nds/white.nds
    cp /mnt/e/bananaos/.ref/roms/states/white.resume.mst "$O/states/white.resume.mst"
    cp /mnt/e/bananaos/.ref/roms/saves/white.sav "$O/saves/white.sav"
fi
date +%T
qemu-aarch64 -L $R -cpu cortex-a55 "$BIN" --frontend headless --set save.dir=$O/saves --set state.dir=$O/states \
  --set resume.on_start=on --set resume.on_quit=off --set wifi.dns=off --set core.arm9_mhz=133 --set headless.frames=$N \
  --set headless.audio_dump=$O/audio --set headless.ram_hash=$O/ram --set render.renderer=soft --set render.threaded=off \
  --set render.2d=banana --set log.file=$O/log.txt ${DUMP:+--set headless.dump_dir=$DUMP --set headless.dump_every=50} \
  ${EXTRA:-} "$GAME" > $O/stdout.txt 2>&1
echo EXIT=$?
date +%T
grep -E "headless\]|fps|state loaded|error|Error" $O/stdout.txt | tail -6
ls -la $O/audio $O/ram 2>&1
