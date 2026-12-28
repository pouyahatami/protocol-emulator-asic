#!/usr/bin/env bash
# Runs the DE1-SoC testbenches in Icarus Verilog, and the existing top-level cocotb test with the
# FPGA memory in place of the IHP model. Independent tests run at the same time
set -u
cd "$(dirname "$0")"

build=sim_build/de1_soc
fpga=../fpga/de1_soc
rm -rf "$build"
mkdir -p "$build"
chip="../src/project.v ../src/sync_2ff.sv ../src/spi_slave.sv ../src/bootloader.sv
      ../src/imem_port.sv ../src/fifo.sv ../src/host_regs.sv"

run_testbench() {
  local name=$1
  local plusargs=$2
  shift 2
  if iverilog -g2012 -DFUNCTIONAL -o "$build/$name.vvp" -s "$name" "$@" "${name%_tb}/$name.sv" \
      > "$build/$name.compile.log" 2>&1; then
    for plusarg in $plusargs; do
      vvp -n "$build/$name.vvp" "+$plusarg" > "$build/$name.$plusarg.log" 2>&1 &
    done
    wait
  fi
}

run_testbench sram_64x16_fpga_tb all "$fpga/sram_64x16_fpga.sv" \
  ihp_sram/RM_IHPSG13_1P_64x16_c2.v ihp_sram/RM_IHPSG13_1P_core_behavioral.v &
# shellcheck disable=SC2086
run_testbench de1_soc_top_tb "skip_faults only_faults" $chip \
  "$fpga/sram_64x16_fpga.sv" "$fpga/sram_macro_fpga.sv" \
  de1_soc_top/de1_soc_pll_model.sv "$fpga/reset_sync.sv" "$fpga/loader_self_test.sv" \
  "$fpga/de1_soc_top.sv" &
# The variables on the command line replace the memory model without a change to the Makefile. The
# two long tests run beside the others, and -none stops all three from writing the same waveform
run_cocotb() {
  local group=$1
  local filter=$2
  rm -f "$build/results_$group.xml"
  make -B SIM_BUILD="$build/cocotb_$group" COCOTB_RESULTS_FILE="$PWD/$build/results_$group.xml" \
    SRAM_MODEL="$PWD/$fpga/sram_64x16_fpga.sv $PWD/$fpga/sram_macro_fpga.sv" \
    COCOTB_TEST_FILTER="$filter" FST=-none > "$build/cocotb_$group.log" 2>&1
}

long_tests='test_every_word_of_every_macro|test_configuration_registers'
run_cocotb memory 'test_every_word_of_every_macro' &
run_cocotb configuration 'test_configuration_registers' &
run_cocotb others "'^(?!.*($long_tests))'" &
wait

failures=0
for run in sram_64x16_fpga_tb.all de1_soc_top_tb.skip_faults de1_soc_top_tb.only_faults; do
  if grep -q "^PASS: ${run%.*}," "$build/$run.log"; then
    echo "PASS: $run"
  else
    echo "FAIL: $run, see test/$build/$run.log"
    failures=$((failures + 1))
  fi
done

# cocotb returns success when a test fails, so the results files are checked. The count also finds
# a test that no group ran
passed=0
for group in memory configuration others; do
  results="$build/results_$group.xml"
  if [[ ! -f $results ]] || grep -q '<failure\|<error' "$results"; then
    echo "FAIL: cocotb group $group, see test/$build/cocotb_$group.log"
    failures=$((failures + 1))
  else
    passed=$((passed + $(grep -c '<testcase' "$results") - $(grep -c '<skipped' "$results")))
  fi
done
expected=$(grep -c '^@cocotb.test' test.py)
if [[ $passed -eq $expected ]]; then
  echo "PASS: top-level cocotb test with the FPGA memory, $passed of $expected tests"
else
  echo "FAIL: top-level cocotb test with the FPGA memory, $passed of $expected tests passed"
  failures=$((failures + 1))
fi

echo "DE1-SoC regression: $failures failure(s)"
exit $((failures != 0))
