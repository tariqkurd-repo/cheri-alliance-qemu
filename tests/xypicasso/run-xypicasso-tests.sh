#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# Build and run the bare-metal Xypicasso tests against qemu-system-riscv64y.
# Usage: run-xypicasso-tests.sh <qemu-system-riscv64y> [clang]
# Uses the macros from tests/rvy (all RVY instructions are emitted with
# .insn, so any RISC-V clang works).
set -eu

QEMU=$1
CC=${2:-clang}
SRC_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
RVY_DIR=$SRC_DIR/../rvy
BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT
: "${XYP_TEST_TIMEOUT:=20}"

QEMU_ARGS="-bios none -display none -serial none"

build() {
    "$CC" --target=riscv64 -march=rv64g_zicbom_zicboz -nostdlib -static \
        -fuse-ld=lld -Wl,-T,"$RVY_DIR/link.ld" -I"$RVY_DIR" -I"$SRC_DIR" \
        "$SRC_DIR/$1.S" -o "$BUILD_DIR/$1.elf"
}

# run <test> <expected-exit-code> [extra qemu args...]
run() {
    test_name=$1
    expected=$2
    shift 2
    for machine in virt spike; do
        status=0
        timeout -k 5 "$XYP_TEST_TIMEOUT" $QEMU -machine "$machine" \
            $QEMU_ARGS "$@" -kernel "$BUILD_DIR/$test_name.elf" \
            </dev/null || status=$?
        if [ "$status" != "$expected" ]; then
            echo "FAIL: $test_name ($machine) $* (exit code $status, expected $expected)"
            exit 1
        fi
        echo "PASS: $test_name ($machine) $* (exit code $status)"
    done
}

build test-xypicasso
build test-xypicasso-off
build test-xypicasso-hlvx

run test-xypicasso 0 -cpu rv64,xypicasso=on
# Without the property the first Xypicasso instruction is illegal; the
# test's trap handler skips it, so the test fails at test id 1.
run test-xypicasso 1 -cpu rv64
run test-xypicasso-off 0 -cpu rv64
run test-xypicasso-off 1 -cpu rv64,xypicasso=on
run test-xypicasso-hlvx 0 -cpu rv64,h=true,xypicasso=on

echo "All Xypicasso tests passed"
