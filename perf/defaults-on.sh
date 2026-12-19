#!/bin/bash
# perf/defaults-on.sh : on .ref/bds-perf (branch perf-lin): this round's exact savings on by default, their docs rows with
# them, as one commit. Run from Git Bash after the device has measured them.
set -eu
cd /e/bananaos/.ref/bds-perf
E=bananads/src/emu.cpp
D=bananads/docs/SETTINGS.md
sed -i \
    -e 's|cfg_\.str("jit\.slice_chain7", "")|cfg_.str("jit.slice_chain7", "on")|' \
    -e 's|cfg_\.str("jit\.tsreg", "")|cfg_.str("jit.tsreg", "on")|' \
    -e 's|cfg_\.flag("jit\.divread", false)|cfg_.flag("jit.divread", true)|' \
    -e 's|cfg_\.flag("core\.fast_divsched", false)|cfg_.flag("core.fast_divsched", true)|' \
    -e 's|cfg_\.flag("core\.fast_sqrt", false)|cfg_.flag("core.fast_sqrt", true)|' \
    -e 's|cfg_\.flag("core\.fast_adpcm", false)|cfg_.flag("core.fast_adpcm", true)|' \
    -e 's|cfg_\.num("render\.gengis_skipid", 0)|cfg_.num("render.gengis_skipid", 1)|' \
    -e 's|cfg_\.flag("render\.2d_skip_a", false)|cfg_.flag("render.2d_skip_a", true)|' "$E"
sed -i \
    -e 's/^| `jit\.slice_chain7` | `off` |/| `jit.slice_chain7` | `on` |/' \
    -e 's/^| `jit\.tsreg` | `off` |/| `jit.tsreg` | `on` |/' \
    -e 's/^| `jit\.divread` | `off` |/| `jit.divread` | `on` |/' \
    -e 's/^| `core\.fast_divsched` | `off` |/| `core.fast_divsched` | `on` |/' \
    -e 's/^| `core\.fast_sqrt` | `off` |/| `core.fast_sqrt` | `on` |/' \
    -e 's/^| `core\.fast_adpcm` | `off` |/| `core.fast_adpcm` | `on` |/' \
    -e 's/^| `render\.2d_skip_a` | `off` |/| `render.2d_skip_a` | `on` |/' \
    -e 's/^| `render\.gengis_skipid` | `0` |/| `render.gengis_skipid` | `1` |/' "$D"
git diff --stat
git diff | grep -E "^[-+]" | grep -v "^+++\|^---" | cut -c1-150
