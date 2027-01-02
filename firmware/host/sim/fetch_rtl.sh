#!/bin/sh
# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

# Copies RTL that is not on main yet from fixed commits into sim_build/rtl. Delete this script and
# point the Makefile at src/ once both branches have merged
set -eu

# Branch add-host-registers, pull request 10
REGISTERS_COMMIT=fd4024af6228017d2519889a27678a495ed548ba
# Branch pio-sm-rx
SM_COMMIT=7fafd09

cd "$(dirname "$0")"
root=$(git rev-parse --show-toplevel)
rm -rf sim_build/rtl
mkdir -p sim_build/rtl

copy() {
  git -C "$root" cat-file blob "$1:$2" > "sim_build/rtl/$(basename "$2")"
}

for commit in "$REGISTERS_COMMIT" "$SM_COMMIT"; do
  git -C "$root" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$root" fetch origin
done

for file in sync_2ff spi_slave bootloader host_regs fifo imem_port; do
  copy "$REGISTERS_COMMIT" "src/$file.sv"
done
for file in pio_pkg pio_sm pio_sm_clkdiv pio_sm_ctrl pio_sm_decode pio_sm_delay pio_sm_isr \
            pio_sm_osr pio_sm_pc pio_sm_pins pio_sm_pins_in pio_sm_scratch; do
  copy "$SM_COMMIT" "src/pio/$file.sv"
done
touch sim_build/rtl/fetched
