#!/bin/bash
# perf/ratefit-test.sh : the FPS counter reading's host test (src/ratefit.h), built and run here as CMake's "ratefit" test is
set -e
cd /mnt/e/bananaos/.ref/bds-perf/bananads
mkdir -p /home/qianj/ffwork/perf/host
g++ -std=c++17 -O2 -Wall -Wextra -Isrc tests/ratefit_test.cpp -o /home/qianj/ffwork/perf/host/ratefit-test
/home/qianj/ffwork/perf/host/ratefit-test
