#!/usr/bin/env bash
# Runs every Ethernet module testbench, smallest first, and prints one result line for each.
# Icarus Verilog runs the testbenches it supports; Questa runs the ones that pass queues to tasks
# or use ref arguments. Questa runs in batch mode without wave logging
set -u
cd "$(dirname "$0")"

build=sim_build/eth
mkdir -p "$build"
failures=0

run_icarus() {
  local name=$1
  shift
  local sources=()
  for module in "$@"; do sources+=("../src/$module.sv"); done
  if ! iverilog -g2012 -o "$build/$name.vvp" "${sources[@]}" "$name/${name}_tb.sv"; then
    echo "FAIL: $name, compile error"
    failures=$((failures + 1))
    return
  fi
  report "$name" "$(vvp -n "$build/$name.vvp")"
}

run_questa() {
  local name=$1
  shift
  local sources=()
  for module in "$@"; do sources+=("../../src/$module.sv"); done
  local output
  output=$(cd "$name" && vlib work > /dev/null &&
           vlog -sv -suppress 2892 "${sources[@]}" "${name}_tb.sv" > /dev/null &&
           vsim -c "work.${name}_tb" -do "run -all; quit -f")
  report "$name" "$output"
}

report() {
  local result
  result=$(echo "$2" | grep -E "(PASS|FAIL): $1_tb" | sed 's/^# //')
  if [[ $result == PASS* ]]; then
    echo "$result"
  else
    echo "${result:-FAIL: $1, no result line}"
    failures=$((failures + 1))
  fi
}

run_icarus eth_timebase eth_timebase
run_icarus byte_fifo byte_fifo
run_icarus crc_unit crc_unit
run_questa eth_tx_bus sync_2ff eth_tx_bus
run_questa eth_rx_bus byte_fifo eth_rx_bus
run_questa eth_link eth_link
run_questa eth_rx crc_unit eth_rx
run_questa eth_tx crc_unit eth_tx
run_icarus eth_autoneg eth_timebase eth_link eth_autoneg
run_questa eth_rx_cdr sync_2ff eth_rx_cdr
run_questa eth_10baset sync_2ff crc_unit eth_timebase byte_fifo eth_tx_bus eth_rx_bus eth_tx \
  eth_rx_cdr eth_rx eth_link eth_autoneg eth_10baset

echo "Ethernet regression: $failures failure(s)"
exit $((failures != 0))
