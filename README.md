# Reference systolic array (SystemVerilog)

A small, clean, fully tested **weight-stationary** systolic array, the same
dataflow as the matrix unit in Google's TPU. Use it as a reference while you
write your own.

It computes `C = A × W`, with `A : M×K` (int8), `W : K×N` (int8) and `C : M×N`
(int32), where `K = ROWS` and `N = COLS` of the array. `M` is unbounded: you
stream rows of `A` in, one per cycle.

## Files (read them in this order)

| file | what it is |
|---|---|
| `rtl/pe.sv` | one processing element: holds a weight and does `psum + a*w` each cycle |
| `rtl/delay_line.sv` | N-cycle delay; `DEPTH=0` is a wire. Used for skew, deskew and valid |
| `rtl/systolic_array.sv` | the `ROWS×COLS` grid of PEs, built with nested `generate` loops |
| `rtl/mxu.sv` | array + input skew + output deskew behind a "row in, row out" interface |
| `tb/tb_mxu.sv` | self-checking testbench with a golden model; tests several shapes |

## How it works

```
             W[*][0]   W[*][1]   W[*][2]     weights are shifted in from the top,
                |         |         |        then stay put ("weight stationary")
  A[m][0] --> PE00 ----> PE01 ----> PE02 -->
                |         |         |
  A[m][1] --> PE10 ----> PE11 ----> PE12 -->   activations flow right
                |         |         |
  A[m][2] --> PE20 ----> PE21 ----> PE22 -->
                |         |         |
             C[m][0]   C[m][1]   C[m][2]     partial sums flow down
```

`PE(r,c)` holds `W[r][c]`. A partial sum that walks down column `c` collects
`A[m][0]*W[0][c] + A[m][1]*W[1][c] + ...` and leaves the bottom as `C[m][c]`.

**Skew.** Each hop is one register, so `PE(r,c)` must see `A[m][r]` at cycle
`m + r + c` to meet the matching partial sum. The input skew delays row `r` by
`r` cycles. The output deskew delays column `c` by `COLS-1-c` cycles so the
whole output row appears at once.

Example with K = N = 2 (`Am,k` means `A[m][k]`):

| cycle | PE00 | PE01 | PE10 | PE11 | bottom col 0 | bottom col 1 |
|---|---|---|---|---|---|---|
| 0 | A0,0 | | | | | |
| 1 | A1,0 | A0,0 | A0,1 | | | |
| 2 | A2,0 | A1,0 | A1,1 | A0,1 | C0,0 | |
| 3 | | A2,0 | A2,1 | A1,1 | C1,0 | C0,1 |
| 4 | | | | A2,1 | C2,0 | C1,1 |

**Latency** from `a_valid` to `out_valid` is `ROWS + COLS - 1` cycles. After
the pipeline fills, throughput is one output row per cycle.

## Interface (`mxu`)

1. **Load weights:** hold `w_load` high for `ROWS` cycles, driving one row of
   `W` per cycle on `w_in`, **last row first** (`W[ROWS-1]` ... `W[0]`).
2. **Stream:** each cycle with `a_valid` high, drive one row `A[m]` on `a_in`.
   Gaps are allowed. `LATENCY` cycles later, `out_valid` is high and `out` is
   `C[m]`.
3. Don't reload weights while rows are in flight.

## Running

```sh
sudo xbps-install -S iverilog verilator make gtkwave   # Void Linux

make test    # simulate 4x4, 3x5, 5x3, 8x8, 1x1, 1x6, 6x1
make lint    # verilator --lint-only -Wall
make waves   # dump build/mxu.vcd and open it in GTKWave
```

## SystemVerilog points worth noticing

- **`always_ff` with `<=`** for every register, and `assign` for combinational
  wires. Never mix blocking and nonblocking assignments in one process.
- **Signed math** (`pe.sv`): a multiply is signed only if *every* operand is
  signed. `ACC_W'(product)` is a size cast that sign-extends.
- **Packed vs unpacked arrays** (`systolic_array.sv` header): ports use packed
  `logic [N-1:0][W-1:0]` for tool portability. `signed` on a packed array
  applies to the whole vector, so element selects come out unsigned.
- **`generate` loops** with named blocks (`g_row[r].g_col[c].u_pe`). The names
  show up in the waveform hierarchy.
- **Edge-padded wire arrays** (`a_h [ROWS][COLS+1]`) remove the special cases
  for the grid edges.
- **Testbench drives inputs with `<=` right after `posedge`**, so the DUT
  samples them cleanly on the next edge (no race conditions).

## Where a real TPU goes further (good next steps for your design)

- **Double-buffered weights:** load the next tile's weights into a shadow
  register while the current tile computes, then swap. This removes the
  reload stall.
- **Accumulator memory** under the array, so you can tile `K > ROWS` by summing
  partial `C` tiles over several passes.
- **Unified buffer + DMA** to feed `A` and `W` from memory, and a small
  instruction stream (load weights / matmul / activate / store) that your
  tinygrad backend will emit.
- **Activation unit** after the accumulators (ReLU, requantize int32 → int8).
