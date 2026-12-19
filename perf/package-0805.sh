#!/bin/bash
set -e
W=/home/qianj/ffwork
Z=/mnt/e/bananaos/.ref/BananaLinux-zjz
VER=0.8.0.5
BASE=$W/base/banana-rgds-plus-0.8.0.update
DIR=banana-rgds-plus-$VER.update
OUT=$W/out
R=$W/rootfs
TCD=/home/qianj/bootlin/aarch64--glibc--stable-2025.08-1/bin
TC=$TCD/aarch64-buildroot-linux-gnu-
PBIN=$W/perf/final/bananads
UBIN=$W/ui/banana-ui
test -x $PBIN
test -x $UBIN
echo '--- source/binaries ---'
ls -la $PBIN $UBIN
cmp -s $PBIN $W/bds-a64-verify/bananads && echo "WARN pgo binary identical to non-pgo" || echo "pgo binary differs from non-pgo (expected)"
echo '--- strip binaries ---'
${TC}strip $PBIN $UBIN
ls -la $PBIN $UBIN
file $PBIN $UBIN | cut -c1-160
echo '--- clean rootfs from base ---'
sudo rm -rf $R
sudo unsquashfs -q -d $R $BASE/rootfs.squashfs
echo -n 'base rootfs version: '; cat $R/etc/banana/version; echo
echo '--- deps/versions ---'
for B in $PBIN $UBIN; do
  echo "=== $B ==="
  ${TC}readelf -d $B | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p' | tr '\n' ' '; echo
  ${TC}readelf -V $B 2>/dev/null | grep -oE 'Name: (GLIBC|GLIBCXX)_[0-9.]+' | awk '{print $2}' | sort -Vu | tail -3
  for l in $(${TC}readelf -d $B | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p'); do
    if [ ! -e "$R/lib/$l" ] && [ ! -e "$R/usr/lib/$l" ]; then echo "MISSING $l"; exit 1; fi
  done
done
echo '--- strings ---'
for s in 'ff_sound' 'kms.ff_draw' 'cpugov.cap_4x_khz' 'jit.flagstub' 'alsa_ff_rate' 'kms.ff_render' 'kms.autoskip' 'render.2d_skip_a' 'gengis_trimtrl' 'kms.frame_dump' 'kms] counter:'; do printf '%s: ' "$s"; strings $PBIN | grep -c -F "$s" || true; done
echo '--- install ---'
sudo install -m 0755 $PBIN $R/usr/bin/bananads
sudo install -m 0755 $UBIN $R/usr/bin/banana-ui
sudo install -m 0644 $Z/ui/assets/lang/zh-cn.tsv $R/usr/share/banana/lang/zh-cn.tsv
sudo install -m 0644 $Z/ui/assets/lang/zh-hant.tsv $R/usr/share/banana/lang/zh-hant.tsv
printf '%s\n' $VER | sudo tee $R/etc/banana/version >/dev/null
sudo chmod 0644 $R/etc/banana/version
echo '--- repack ---'
rm -rf $OUT && mkdir -p $OUT/$DIR
sudo mksquashfs $R $OUT/$DIR/rootfs.squashfs -comp zstd -b 131072 -noappend -quiet
sudo chown qianj:qianj $OUT/$DIR/rootfs.squashfs
cp -a $BASE/Image $BASE/boot-confirm $BASE/rk3568-anbernic-rg-ds-plus.dtb $BASE/board $OUT/$DIR/
printf '%s\n' $VER > $OUT/$DIR/VERSION
( cd $OUT/$DIR && sha256sum Image *.dtb rootfs.squashfs boot-confirm > sha256sums )
tar -cf $OUT/banana-rgds-plus-$VER.update.tar -C $OUT $DIR
( cd $OUT && sha256sum banana-rgds-plus-$VER.update.tar > SHA256SUMS-rgds-plus.txt )
echo '--- verify ---'
rm -rf $W/verify && mkdir -p $W/verify
tar -xf $OUT/banana-rgds-plus-$VER.update.tar -C $W/verify
( cd $W/verify/$DIR && sha256sum -c sha256sums )
S=$OUT/$DIR
echo -n 'version: '; unsquashfs -cat $S/rootfs.squashfs etc/banana/version
echo -n 'board: '; unsquashfs -cat $S/rootfs.squashfs etc/banana/board
echo -n 'zh-cn entry: '; unsquashfs -cat $S/rootfs.squashfs usr/share/banana/lang/zh-cn.tsv | grep 'at its own pitch' || true
echo '-- hashes squashfs vs built --'
unsquashfs -cat $S/rootfs.squashfs usr/bin/bananads | sha256sum; sha256sum $PBIN
unsquashfs -cat $S/rootfs.squashfs usr/bin/banana-ui | sha256sum; sha256sum $UBIN
echo -n 'CN extras: '; unsquashfs -ll $S/rootfs.squashfs 2>/dev/null | grep -cE 'net-boost|filemanager|boxart-zh.tsv|ime.dict' || true
echo '--- deliverables ---'
printf '0.8.0.5' > $Z/VERSION
D=/mnt/e/bananaos/output/zjz-cn-$VER
rm -rf $D && mkdir -p $D
cp $OUT/banana-rgds-plus-$VER.update.tar $OUT/SHA256SUMS-rgds-plus.txt $D/
cd $Z && git add -A && git diff --cached v0.8.0-bananaosCN > $D/zjz-cn-$VER-source.patch
cat > $D/PGO-build-notes.txt <<'EOF'
BananaDS 0.8.0.5 (zjz CN base v0.8.0-bananaosCN) - the fast-forward round of 2026-12-19
Source: bananads patches 0014-0017 as 0.8.0.4, plus 0018-0032 (SuperDrastic b735f96 + 0002, 0010-0032 = the tree the
binary was built from, .ref/bds-perf branch "rel", checked: the series applies in order and gives that tree). melonDS
itself is unchanged: its 75 patches are as before. Upstream BananaOS 0.8.1 (the SD card GPT fix, #582) is not in this
package: it changes full images and first boot, nothing an OTA updates.
 0018 kms.ff_render=idle (default): in fast-forward the emulator's thread never waits for the render threads
 0019 render.2d_skip_a: unit A's 3D lines from a cache of their split products (on by default since 0023)
 0020 render.gengis_skipid (on by default since 0024), render.gengis_trimtrl (opt-in: it changes pixels by design)
 0021 kms.autoskip: the idle rule at normal speed (on by default since 0025)
 0022 kms.ff_draw=<N>: one drawn frame every N refreshes while fast-forwarding (4 by default since 0026; 0027: only
      while the emulator can't keep up with kms.ff_speed, never at normal speed)
 0028 docs/PERF.md: the round's record
 0029 the FPS counter's reading (src/ratefit.h, with its test): a line through two seconds of the emulator's own frame
      times, where the last half second's frames doubled read 58.0, 60.0 and 62.0 over a steady 60
 0030 Frontend: the counter's numbers stand still; its line under kms.stats; kms.frame_dump (the top panel's picture
      written to a file, a measurement aid)
 0031 Menu: the counter's card is as long as its words (on the RG DS Plus's top panel 189, 301, 336 and 448 pixels
      before for its four shapes; 137, 203, 251 and 321 now), the game's own rate in whole frames ("30 FPS  emu 60"),
      with its test
 0032 docs/PERF.md: the record corrected and completed (the six games' fast-forward at 3x, the shader, the FPS counter)
Defaults in bananads.conf terms: kms.ff_render=idle, kms.autoskip=on, kms.ff_draw=4, render.2d_skip_a=on,
render.gengis_skipid=1. The owner's file (core.arm9_mhz=133, render.scale=4, kms.shader=4xlcd-subpixel-warm,
kms.ff_speed=2, kms.fps=on, render.edge_marking=off, render.fog=off) overrides none of them.
To go back to 0.8.0.4's behaviour: kms.ff_render=wait, kms.autoskip=off, render.2d_skip_a=off, render.gengis_skipid=0.
Written, exact, and left out because the handheld measured no gain: the emulator thread's jit.tsreg, jit.slice_chain7,
jit.divread, core.fast_divsched, core.fast_sqrt, core.fast_adpcm (E:\bananaos\.ref\bds-perf, branch perf-lin-full;
E:\bananaos\.ref\melonDS-perf, branch perf-lin); jit.budget crashed; core.rtc_lazy was not exact; kms.color_cpu was
not finished.
PGO build: -DBANANADS_PGO=auto with the pgo/ profiles (the same 168-profile set as 0.8.0.4; this round changed no code
they cover: frontend, the 2D engine and Gengis's unit setup).
Toolchain: Bootlin aarch64 glibc stable 2025.08-1 (GCC 14.3.0, glibc 2.41), -O3 -flto=auto -fprofile-use
-fprofile-correction -fprofile-partial-training. banana-ui as 0.8.0.4 (unchanged).
Device-measured (RG DS Plus, Pokémon White from the owner's resume state, 4x, 1608 MHz, fast-forward):
55 emulated frames a second over three minutes before; 125 with a drawn frame a refresh, 143 with one every four
refreshes (the default: 1608 MHz throughout, 70.0 C at most); at the owner's kms.ff_speed=2 the 120 asked for, with 29
drawn frames a second. Normal speed: the game runs 60 frames a second (53 before, 41 warm) with 25-30 drawn.
Exactness: the sound tap of a fast-forward run and the 3D checksums of every window are the 0.8.0.4 binary's, in
Pokémon White and in six other games; the binary in this package (with the FPS counter's patches) was checked the same
way again, and under qemu-user against the reference hashes. The FPS counter: at normal speed its number stands at
60.0 (the emulator runs one DS frame a panel refresh); fast-forward 3x in Pokémon White 143 emulated frames a second
with it, as before it. The whole record: E:\bananaos\.ref\notes\perf\SUMMARY.md.
The unstripped binary is bananads.syms beside this file (prof.syms in it).
EOF
ls -la $D
cat $D/SHA256SUMS-rgds-plus.txt
sha256sum $D/banana-rgds-plus-$VER.update.tar
echo '=== PACKAGE_0805_DONE ==='
