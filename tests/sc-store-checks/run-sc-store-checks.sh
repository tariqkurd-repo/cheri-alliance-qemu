#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# Build and run the SC store-check test against qemu-system-riscv64y.
# Usage: run-sc-store-checks.sh <qemu-system-riscv64y> [clang]
# Uses the macros from tests/rvy (RVY instructions are emitted with .insn).
set -eu

QEMU=$1
CC=${2:-clang}
SRC_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
RVY_DIR=$SRC_DIR/../rvy
BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT

"$CC" --target=riscv64 -march=rv64g -nostdlib -static -fuse-ld=lld \
    -Wl,-T,"$RVY_DIR/link.ld" -I"$RVY_DIR" \
    "$SRC_DIR/test-sc-store-checks.S" -o "$BUILD_DIR/test.elf"

for machine in virt spike; do
    status=0
    timeout -k 5 20 "$QEMU" -machine "$machine" -cpu rv64 -bios none \
        -display none -serial none -kernel "$BUILD_DIR/test.elf" </dev/null || status=$?
    if [ "$status" != 0 ]; then
        echo "FAIL: test-sc-store-checks ($machine): failing test id $status"
        exit 1
    fi
    echo "PASS: test-sc-store-checks ($machine)"
done
