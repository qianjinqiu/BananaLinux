#!/bin/bash
# perf/build-incr.sh <name> <pgo:off|auto>: an incremental build of an existing perf build dir (same source trees),
# then the binary is copied to .ref/perf/push/<name> for the device
set -u
NAME=${1:?name}; PGO=${2:-auto}; J=${3:-28}
W=/home/qianj/ffwork/perf; B=$W/$NAME; L=$W/logs
date
cmake --build "$B" --target bananads -j"$J" > "$L/$NAME.build.log" 2>&1
echo BUILD=$?
if grep -q -E "error:|internal compiler|Error [0-9]" "$L/$NAME.build.log"; then
    echo "BUILD_FAILED: ERRORS (nothing new was built, the old binary stays):"
    grep -n -E "error:|internal compiler|Error [0-9]" "$L/$NAME.build.log" | head -30
    exit 1
fi
echo BUILD_CLEAN
ls -la "$B/bananads"
mkdir -p /mnt/e/bananaos/.ref/perf/push && cp "$B/bananads" /mnt/e/bananaos/.ref/perf/push/$NAME && echo COPIED
date
echo "PERF_INCR_DONE $NAME"
