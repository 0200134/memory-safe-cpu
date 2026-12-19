GHDL ?= ghdl
GHDLFLAGS ?= --std=08
BUILD_DIR ?= build

.PHONY: test clean

test:
	mkdir -p $(BUILD_DIR)
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(BUILD_DIR) rtl/cpu.vhd rtl/cpu_axi_lite.vhd rtl/rmii_mac.vhd tests/cpu_tb.vhd tests/cpu_axi_lite_tb.vhd tests/rmii_mac_tb.vhd
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(BUILD_DIR) cpu_tb
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(BUILD_DIR) cpu_tb --assert-level=error
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(BUILD_DIR) cpu_axi_lite_tb
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(BUILD_DIR) cpu_axi_lite_tb --assert-level=error
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(BUILD_DIR) rmii_mac_tb
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(BUILD_DIR) rmii_mac_tb --assert-level=error

clean:
	$(GHDL) --clean $(GHDLFLAGS) --workdir=$(BUILD_DIR)
