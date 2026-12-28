# The 50 MHz board clock, and the 60 MHz chip clock that the PLL makes from it
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]
derive_pll_clocks
derive_clock_uncertainty
