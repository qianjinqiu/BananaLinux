#!/bin/bash
B=/home/qianj/ffwork/perf/base-pgo
T=/home/qianj/bootlin/aarch64--glibc--stable-2025.08-1/bin/aarch64-buildroot-linux-gnu-
ls -la $B/bananads
cp $B/bananads /tmp/pgo-stripped && ${T}strip /tmp/pgo-stripped
echo "stripped rebuild: $(sha256sum /tmp/pgo-stripped | cut -c1-64)"
echo "device binary   : 262dcb87e439af8dde5dfe03a65736af4b26edfd98afb0b72671435aada1eb1a"
ls /home/qianj/ffwork/perf/pgo-base-pgo | wc -l
grep -c "internal compiler error" /home/qianj/ffwork/perf/logs/base-pgo.build.log
grep -E "^BANANADS_PGO" $B/CMakeCache.txt
${T}readelf -S $B/bananads | grep -E "symtab" 
