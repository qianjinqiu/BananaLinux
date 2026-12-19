#!/bin/bash
# perf/install-patches.sh : after mk-bds-patches.sh: this round's Buildroot patches (perf/bds-patches/0018+) into the two
# trees that carry BananaDS's patch set — the build tree (.ref/BananaLinux-zjz) and the main repository's working tree
# (new, untracked files there; 0015-0017, which only the build tree had, go along so the main tree's set is whole)
set -eu
R=/e/bananaos/.ref
Z=$R/BananaLinux-zjz/buildroot/patches/bananads
M=/e/bananaos/buildroot/patches/bananads
for f in "$R"/perf/bds-patches/00[0-9][0-9]-*.patch; do
    n=$(basename "$f" | cut -d- -f1)
    [ "$n" -ge 18 ] || continue
    cp "$f" "$Z/"; cp "$f" "$M/"
done
for n in 0015 0016 0017; do
    f=$(ls "$Z"/$n-*.patch)
    [ -e "$M/$(basename "$f")" ] || cp "$f" "$M/"
done
echo "--- the build tree:"; ls "$Z" | wc -l; ls "$Z" | tail -13 | cut -c1-90
echo "--- the main tree:"; ls "$M" | wc -l
cd /e/bananaos && git status --porcelain -- buildroot/patches/bananads | head -20
