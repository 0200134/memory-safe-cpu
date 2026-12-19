GHDL ?= ghdl
GHDLFLAGS ?= --std=08
BUILD_DIR ?= build

.PHONY: test clean

test:
	mkdir -p $(BUILD_DIR)
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(BUILD_DIR) rtl/cpu.vhd tests/cpu_tb.vhd
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(BUILD_DIR) cpu_tb
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(BUILD_DIR) cpu_tb --assert-level=error

clean:
	$(GHDL) --clean $(GHDLFLAGS) --workdir=$(BUILD_DIR)
