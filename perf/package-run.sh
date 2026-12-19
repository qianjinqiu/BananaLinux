#!/bin/bash
# (run inside WSL: wsl bash /mnt/e/bananaos/.ref/perf/package-run.sh) — the 0.8.0.5 update package with the binary of
# perf/push/$1 (default fps3: the final build, unstripped): the binary goes to final/bananads (package-0805.sh strips it
# there), the package is built by package-0805.sh, and the unstripped binary is put beside the package as bananads.syms
#   env BIN=fps3
set -eu
B=${BIN:-fps3}
P=/mnt/e/bananaos/.ref/perf
W=/home/qianj/ffwork
mkdir -p "$W/perf/final"
cp "$P/push/$B" "$W/perf/final/bananads"
cp "$P/push/$B" "$W/perf/final/bananads.unstripped"
sha256sum "$P/push/$B" | cut -c1-16
bash "$P/package-0805.sh"
cp "$W/perf/final/bananads.unstripped" "/mnt/e/bananaos/output/zjz-cn-0.8.0.5/bananads.syms"
echo '--- bananads.syms:'
sha256sum "/mnt/e/bananaos/output/zjz-cn-0.8.0.5/bananads.syms" | cut -c1-80
echo PACKAGE_RUN_DONE
