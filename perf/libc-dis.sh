#!/bin/bash
T=/home/qianj/bootlin/aarch64--glibc--stable-2025.08-1/bin/aarch64-buildroot-linux-gnu-
L=/home/qianj/ffwork/rootfs/lib/libc.so.6
echo "=== around 0x89eec ==="; ${T}objdump -d --start-address=0x89e60 --stop-address=0x89f30 $L | tail -n +7 | cut -c1-90
echo "=== around 0x7e5e4 ==="; ${T}objdump -d --start-address=0x7e560 --stop-address=0x7e620 $L | tail -n +7 | cut -c1-90
echo "=== exported symbols near ==="; ${T}nm -D -n --defined-only $L | awk '$1 >= "000000000007e000" && $1 <= "000000000007f000" || $1 >= "0000000000089c00" && $1 <= "000000000008a200"' | cut -c1-110
