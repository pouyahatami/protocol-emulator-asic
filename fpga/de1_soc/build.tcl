# Builds the DE1-SoC bitstream and checks the result. Run it from this folder with the quartus_sh
# of Quartus Prime 18.1; see README.md
package require ::quartus::project
package require ::quartus::flow
package require ::quartus::report

if {![string match "Version 18.1*" $quartus(version)]} {
    puts "FAIL: this project needs Quartus Prime 18.1, and this is $quartus(version)"
    exit 1
}

# Quartus 18.1 accepts a generate loop only between generate and endgenerate and with a separate
# genvar declaration, which SystemVerilog makes optional. This copies a chip file and rewrites
# only those lines
proc add_generate_keywords {file_name} {
    set source [open ../../src/$file_name r]
    set lines [split [read $source] "\n"]
    close $source
    file mkdir generated
    set target [open generated/$file_name w]
    fconfigure $target -translation lf
    set output {}
    set in_loop 0
    set loops 0
    foreach line $lines {
        if {[regexp {^  for \(genvar (\w+) (.*)$} $line -> variable rest]} {
            lappend output "  genvar $variable;" "  generate"
            set line "  for ($variable $rest"
            set in_loop 1
            incr loops
        }
        lappend output $line
        if {$in_loop && $line eq "  end"} {
            lappend output "  endgenerate"
            set in_loop 0
        }
    }
    puts -nonewline $target [join $output "\n"]
    close $target
    if {$loops == 0 || $in_loop} {
        puts "FAIL: src/$file_name does not have the expected generate loop"
        exit 1
    }
}
add_generate_keywords host_regs.sv

project_open de1_soc
if {[catch {execute_flow -compile} message]} {
    puts "FAIL: the build stopped: $message"
    project_close
    exit 1
}

load_report
set failures 0
proc check {name passed value} {
    global failures
    if {$passed} {
        puts "pass $name: $value"
    } else {
        puts "FAIL $name: $value"
        incr failures
    }
}

# Quartus reports no error when it drops the memory or builds it from registers
set ram_panel "Fitter||Resource Section||Fitter RAM Summary"
set macros 0
set ram_id [get_report_panel_id $ram_panel]
if {$ram_id != -1} {
    set rows [get_number_of_rows -id $ram_id]
    for {set row 1} {$row < $rows} {incr row} {
        set name [get_report_panel_data -id $ram_id -row $row -col 0]
        if {[string match "*i_chip|*i_imem*" $name]} {incr macros}
    }
}
check "instruction memories in block RAM" [expr {$macros == 4}] "$macros of 4"

# Each entry of the summary has a Type line and a Slack line
set worst ""
set entries 0
set summary [open output_files/de1_soc.sta.summary r]
while {[gets $summary line] >= 0} {
    if {[regexp {^Type\s*:\s*(.*)$} $line -> type]} {set current $type}
    if {[regexp {^Slack\s*:\s*(\S+)} $line -> slack]} {
        incr entries
        if {$worst eq "" || $slack < $worst} {
            set worst $slack
            set worst_type $current
        }
    }
}
close $summary
if {$entries == 0} {
    check "timing" 0 "no result"
} else {
    check "timing, worst of $entries results" [expr {$worst >= 0}] "$worst ns, $worst_type"
}

unload_report
project_close
if {$failures == 0} {
    puts "PASS: de1_soc build, all checks passed"
} else {
    puts "FAIL: de1_soc build, $failures check(s) failed"
}
exit [expr {$failures != 0}]
