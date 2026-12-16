IVERILOG  ?= iverilog
VVP       ?= vvp
VERILATOR ?= verilator
GTKWAVE   ?= gtkwave

RTL := rtl/delay_line.sv rtl/pe.sv rtl/systolic_array.sv rtl/mxu.sv
TB  := tb/tb_mxu.sv

.PHONY: all sim test lint waves clean

all: lint test

# default 4x4 array
sim: build/tb_mxu.vvp
	$(VVP) -n $<

build/tb_mxu.vvp: $(RTL) $(TB)
	@mkdir -p build
	$(IVERILOG) -g2012 -Wall -s tb_mxu -o $@ $^

# several shapes, including non-square and 1-wide edge cases
SHAPES := 4x4 3x5 5x3 8x8 1x1 1x6 6x1
test:
	@mkdir -p build
	@set -e; for s in $(SHAPES); do \
	  r=$${s%x*}; c=$${s#*x}; \
	  $(IVERILOG) -g2012 -s tb_mxu -P tb_mxu.ROWS=$$r -P tb_mxu.COLS=$$c \
	    -o build/tb_$$s.vvp $(RTL) $(TB); \
	  $(VVP) -n build/tb_$$s.vvp | tee build/tb_$$s.log; \
	  grep -q '^PASS' build/tb_$$s.log; \
	done
	@echo "all shapes passed"

lint:
	$(VERILATOR) --lint-only -Wall --top-module mxu $(RTL)

waves: build/tb_mxu.vvp
	cd build && $(VVP) -n tb_mxu.vvp +vcd
	$(GTKWAVE) build/mxu.vcd &

clean:
	rm -rf build
