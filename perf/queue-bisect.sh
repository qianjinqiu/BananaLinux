#!/bin/bash
# perf/queue-bisect.sh : which of this round's settings changes the 3D layer's picture at normal speed (the all-on run's
# CRC lines all differed from the baseline's; with everything off they equal it): one run per setting, the CRC lines
# compared with runs/valcrc-base. Alternates with a queue already running: dev.sh takes the device lock per run.
cd /e/bananaos/.ref/perf
BIN=${BIN:-int10}
NS="cpugov.min_khz=1608000 cpugov.max_khz=1608000 kms.stats=300 wifi.dns=off rtc.fixed=2026-12-19_20:00:00"
grep -h "gengis\] crc" runs/valcrc-base/logs/valcrc-base.log | sort > /tmp/crc-base.txt
one() {  # one <run name> <settings...>
    R=$1; shift
    TMAX=650 bash dev.sh $BIN "$R" 30 10 $NS render.gengis_crc=1 "$@" > /dev/null 2>&1
    L=runs/$R/logs/$R.log
    n=$(grep -c "gengis\] crc" $L 2>/dev/null)
    c=$(grep -h "gengis\] crc" $L 2>/dev/null | sort | comm -12 - /tmp/crc-base.txt | wc -l)
    printf '%-12s CRC lines like the baseline: %s of %s   [%s]\n' "$R" "$c" "$n" "$*"
}
one b-skipid render.gengis_skipid=1
one b-trimtrl render.gengis_trimtrl=1
one b-2da render.2d_skip_a=on
one b-jit jit.tsreg=on jit.slice_chain7=on
one b-core jit.divread=on core.fast_divsched=on core.fast_sqrt=on core.fast_adpcm=on
echo BISECT_DONE
