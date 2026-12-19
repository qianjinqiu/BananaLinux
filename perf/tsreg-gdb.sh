#!/bin/bash
# (run inside WSL) perf/tsreg-gdb.sh <aarch64 bananads> "<settings>" : the White scene under qemu-user with its gdb stub.
# The fast memory's faults are SIGSEGVs the emulator handles itself, so every SIGSEGV is passed on; the handler's entry
# is a breakpoint that logs the faulting PC, the fault address and the registers and goes on. The last line of the log is
# the fatal fault: the handler declines it, restores the default action and the faulting instruction runs again.
# Linux aarch64 ucontext_t (qemu-user builds the same): uc_flags, uc_link, uc_stack (24 bytes), uc_sigmask (128 bytes),
# then sigcontext: fault address (index 21 in unsigned long), regs[0..30] (22..52), sp (53), pc (54).
set -u
BIN=$1; S=$2
TC=/home/qianj/bootlin/aarch64--glibc--stable-2025.08-1/bin
R=/home/qianj/ffwork/rootfs
O=/tmp/q-gdb; rm -rf /tmp/q-gdb; mkdir -p /tmp/q-gdb/saves /tmp/q-gdb/states
cp /mnt/e/bananaos/.ref/roms/states/white.resume.mst /tmp/q-gdb/states/white.resume.mst
cp /mnt/e/bananaos/.ref/roms/saves/white.sav /tmp/q-gdb/saves/white.sav
ARGS=""
set -- $S
for k in "$@"; do ARGS="$ARGS --set $k"; done
run_qemu() {
    qemu-aarch64 -g 1234 -L "$R" -cpu cortex-a55 "$BIN" --frontend headless --set save.dir=/tmp/q-gdb/saves \
      --set state.dir=/tmp/q-gdb/states --set resume.on_start=on --set resume.on_quit=off --set wifi.dns=off \
      --set core.arm9_mhz=133 --set headless.frames=300 --set render.renderer=soft --set render.threaded=off \
      --set render.2d=banana --set log.file=/tmp/q-gdb/log.txt $ARGS \
      /mnt/e/bananaos/.ref/roms/nds/white.nds > /tmp/q-gdb/stdout.txt 2>&1 &
    QP=$!
    sleep 2
}
cat > /tmp/q-gdb/gdb.cmd <<'EOF'
set pagination off
set confirm off
target remote localhost:1234
handle SIGSEGV nostop noprint pass
handle SIGBUS nostop noprint pass
break SigsegvHandler
commands
silent
set $u = (unsigned long*)$x2
printf "fault\n"
x/46gx $x2+184
printf "code:\n"
x/10i $u[55]-20
continue
end
continue
echo === the end ===\n
EOF
run_qemu
"$TC/aarch64-buildroot-linux-gnu-gdb" -q -batch -x /tmp/q-gdb/gdb.cmd "$BIN" > /tmp/q-gdb/gdb.log 2>&1
RC=$?
sleep 1; kill $QP 2>/dev/null; wait $QP 2>/dev/null
echo "gdb exit $RC; faults logged: $(grep -c '^fault' /tmp/q-gdb/gdb.log)"
grep -E "^fault" /tmp/q-gdb/gdb.log | tail -4
grep -E "SIGSEGV|SIGABRT|exited|=== the end" /tmp/q-gdb/gdb.log | tail -3
echo "--- the emulator's last lines"; tail -3 /tmp/q-gdb/stdout.txt | cut -c1-160
# the last fault's instructions
PC=$(grep -E "^fault" /tmp/q-gdb/gdb.log | tail -1 | sed -E 's/^fault pc=([0-9a-f]+).*/\1/')
if [ -n "$PC" ]; then
    echo "--- the last fault's code (pc=0x$PC)"
    cat > /tmp/q-gdb/gdb2.cmd <<EOF
set pagination off
set confirm off
target remote localhost:1234
handle SIGSEGV nostop noprint pass
handle SIGBUS nostop noprint pass
break SigsegvHandler
commands
silent
set \$u = (unsigned long*)\$x2
if \$u[54] == 0x$PC
x/14i \$u[54]-44
end
continue
end
continue
EOF
    run_qemu
    "$TC/aarch64-buildroot-linux-gnu-gdb" -q -batch -x /tmp/q-gdb/gdb2.cmd "$BIN" > /tmp/q-gdb/gdb2.log 2>&1
    sleep 1; kill $QP 2>/dev/null; wait $QP 2>/dev/null
    grep -E "=>|^ +0x" /tmp/q-gdb/gdb2.log | cut -c1-150 | tail -16
fi
