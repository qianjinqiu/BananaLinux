#!/bin/bash
# host-white.sh: the White scene on the host x86-64 build (the second, compiler-independent check)
#   usage: host-white.sh [frames]
set -u
N=${1:-1500}
H=/home/qianj/ffwork/perf
run() {
    local bin=$1 tag=$2; shift 2
    local extra=""
    for s in "$@"; do extra="$extra --set $s"; done
    mkdir -p /tmp/hw-$tag/saves /tmp/hw-$tag/states
    cp /mnt/e/bananaos/.ref/roms/states/white.resume.mst /tmp/hw-$tag/states/white.resume.mst
    cp /mnt/e/bananaos/.ref/roms/saves/white.sav /tmp/hw-$tag/saves/white.sav
    "$bin" --frontend headless --set save.dir=/tmp/hw-$tag/saves --set state.dir=/tmp/hw-$tag/states \
        --set resume.on_start=on --set resume.on_quit=off --set wifi.dns=off --set core.arm9_mhz=133 --set headless.frames=$N \
        --set headless.audio_dump=/tmp/hw-$tag/audio --set headless.ram_hash=/tmp/hw-$tag/ram \
        --set render.renderer=soft --set render.threaded=off --set render.2d=banana \
        ${extra:+$extra} /mnt/e/bananaos/.ref/roms/nds/white.nds > /tmp/hw-$tag/stdout.txt 2>&1
}
run $H/host-core/bananads hw-off
run $H/host-core/bananads hw-rtc core.rtc_lazy=on
run $H/host-core/bananads hw-adpcm core.fast_adpcm=on
run $H/host-core/bananads hw-all core.fast_adpcm=on jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.rtc_lazy=on
for t in hw-rtc hw-adpcm hw-all; do
    if cmp -s /tmp/hw-$t/audio /tmp/hw-off/audio; then echo "AUDIO OK ($t vs hw-off)"; else echo "AUDIO DIFF ($t vs hw-off)"; fi
    if diff -q /tmp/hw-$t/ram /tmp/hw-off/ram > /dev/null; then echo "RAM OK ($t vs hw-off)"; else echo "RAM DIFF ($t vs hw-off)"; fi
done
if [ -x $H/host-base/bananads ]; then
    run $H/host-base/bananads hw-base
    if cmp -s /tmp/hw-off/audio /tmp/hw-base/audio; then echo "AUDIO OK (hw-off vs hw-base)"; else echo "AUDIO DIFF (hw-off vs hw-base)"; fi
    if diff -q /tmp/hw-off/ram /tmp/hw-base/ram > /dev/null; then echo "RAM OK (hw-off vs hw-base)"; else echo "RAM DIFF (hw-off vs hw-base)"; fi
fi
echo HOST-WHITE-DONE
