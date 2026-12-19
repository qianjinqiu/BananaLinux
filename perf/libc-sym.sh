#!/bin/bash
T=/home/qianj/bootlin/aarch64--glibc--stable-2025.08-1/bin/aarch64-buildroot-linux-gnu-
L=/home/qianj/ffwork/rootfs/lib/libc.so.6
ls -la $L
for a in 89eec 7ec9c; do
  echo "--- 0x$a:"
  ${T}nm -D -n --defined-only $L 2>/dev/null | awk -v A=$((16#$a)) '{ v = strtonum("0x" $1); if (v <= A) { last = $0; lastv = v } else if (!done) { done = 1 } } END { print last, "offset +" A - lastv }'
  ${T}addr2line -f -e $L 0x$a 2>/dev/null | head -2
done
${T}readelf -n /home/qianj/ffwork/rootfs/lib/libc.so.6 | grep -i "build id" | head -2
