// -----------------------------------------------------------------------------
// systolic_array.sv -- a ROWS x COLS grid of PEs (weight stationary).
//
// Computes  C = A x W  with  A : M x K,  W : K x N,  K = ROWS,  N = COLS.
//
//   * PE(r,c) holds W[r][c].
//   * Row r of the grid receives column r of A (one element per cycle) on its
//     left edge, and activations flow right.
//   * Partial sums start at 0 at the top and flow down. Column c's bottom
//     output is  sum_r A[m][r] * W[r][c] = C[m][c].
//
//               w_in[0]   w_in[1]   w_in[2]          (partial sums enter as 0)
//                  |         |         |
//   a_in[0] ---> PE(0,0) -> PE(0,1) -> PE(0,2) ->
//                  |         |         |
//   a_in[1] ---> PE(1,0) -> PE(1,1) -> PE(1,2) ->
//                  |         |         |
//   a_in[2] ---> PE(2,0) -> PE(2,1) -> PE(2,2) ->
//                  |         |         |
//              psum_out[0] psum_out[1] psum_out[2]
//
// This module is ONLY the grid. The caller must skew the inputs (row r delayed
// by r cycles) and deskew the outputs. See mxu.sv, which does both.
//
// Port style: vector ports are PACKED 2-D arrays, `logic [N-1:0][W-1:0]`,
// indexed as x[i]. Packed ports work in every simulator and synthesis tool.
// Unpacked ports (`logic [W-1:0] x [N]`) are legal SystemVerilog but poorly
// supported (Icarus 12 silently drops unpacked output ports; Yosys struggles).
// Gotcha: a `signed` keyword on a packed array applies to the WHOLE vector,
// so x[i] is unsigned. We just carry bits through the ports, and the signed
// math happens inside the PE, whose ports are plain signed vectors.
// -----------------------------------------------------------------------------
module systolic_array #(
    parameter int ROWS   = 4,
    parameter int COLS   = 4,
    parameter int DATA_W = 8,
    parameter int ACC_W  = 32
) (
    input  logic                        clk,
    input  logic                        rst,

    input  logic                        w_load,
    input  logic [COLS-1:0][DATA_W-1:0] w_in,       // top of each column
    input  logic [ROWS-1:0][DATA_W-1:0] a_in,       // left of each row (pre-skewed)
    output logic [COLS-1:0][ACC_W-1:0]  psum_out    // bottom of each column (skewed)
);

    // Wires between PEs. They are one larger than the grid in the direction of
    // flow, so the edges (inputs at index 0, outputs at the last index) need no
    // special cases inside the PE loop.
    //
    //   a_h[r][c] : activation entering PE(r,c) from the left
    //   w_v[r][c] : weight     entering PE(r,c) from above
    //   p_v[r][c] : psum       entering PE(r,c) from above
    /* verilator lint_off UNUSEDSIGNAL */   // a_h[*][COLS] and w_v[ROWS][*] fall off the edge
    logic signed [DATA_W-1:0] a_h [ROWS][COLS+1];
    logic signed [DATA_W-1:0] w_v [ROWS+1][COLS];
    /* verilator lint_on UNUSEDSIGNAL */
    logic signed [ACC_W-1:0]  p_v [ROWS+1][COLS];

    // edges
    for (genvar r = 0; r < ROWS; r++) begin : g_left
        assign a_h[r][0] = a_in[r];
    end

    for (genvar c = 0; c < COLS; c++) begin : g_top_bottom
        assign w_v[0][c]   = w_in[c];
        assign p_v[0][c]   = '0;
        assign psum_out[c] = p_v[ROWS][c];
    end

    // the grid
    for (genvar r = 0; r < ROWS; r++) begin : g_row
        for (genvar c = 0; c < COLS; c++) begin : g_col
            pe #(
                .DATA_W (DATA_W),
                .ACC_W  (ACC_W)
            ) u_pe (
                .clk      (clk),
                .rst      (rst),
                .w_load   (w_load),
                .w_in     (w_v[r][c]),
                .w_out    (w_v[r+1][c]),
                .a_in     (a_h[r][c]),
                .a_out    (a_h[r][c+1]),
                .psum_in  (p_v[r][c]),
                .psum_out (p_v[r+1][c])
            );
        end
    end

endmodule
