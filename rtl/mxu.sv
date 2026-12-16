// -----------------------------------------------------------------------------
// mxu.sv -- Matrix Multiply Unit: systolic array plus input skew and output
// deskew, behind a simple "one row in, one row out" streaming interface.
//
// Computes  C = A x W  with  A : M x K,  W : K x N,  K = ROWS,  N = COLS.
//
// 1) LOAD WEIGHTS  (ROWS cycles)
//    Hold w_load high for ROWS consecutive cycles, presenting one row of W per
//    cycle on w_in, LAST row first:  W[ROWS-1], W[ROWS-2], ..., W[0].
//    (The weights shift down the columns, so the first one in ends up at the
//    bottom.)
//
// 2) STREAM ACTIVATIONS  (1 row per cycle, any number of rows, gaps allowed)
//    Each cycle with a_valid high, present one row A[m] (K values) on a_in.
//    Exactly LATENCY cycles later, out_valid is high and out holds C[m]
//    (N values). Rows come out in the order they went in.
//
// Rule: don't load new weights while rows are still in flight. Wait until the
// last row's out_valid has been seen. (Real TPUs double-buffer the weights to
// hide this; see the README.)
//
// Why skew? Row r of the grid is r PEs further from the top, so its product
// for a given A row must arrive r cycles later to meet the partial sum coming
// down. Column c's result appears c cycles later than column 0's, so the
// deskew delays column c by (COLS-1-c) to line the whole row back up.
//
//   input A[m] at cycle t
//   -> element r enters the grid at          t + r              (skew)
//   -> PE(r,c) uses it at                    t + r + c
//   -> column c's sum leaves the bottom at   t + ROWS + c
//   -> after deskew every column is ready at t + ROWS + COLS - 1 = t + LATENCY
//
// Vector ports are packed arrays (x[i] is element i); see the note in
// systolic_array.sv. The data is two's-complement signed.
// -----------------------------------------------------------------------------
module mxu #(
    parameter int ROWS   = 4,   // K: reduction dimension
    parameter int COLS   = 4,   // N: output columns
    parameter int DATA_W = 8,
    parameter int ACC_W  = 32
) (
    input  logic                        clk,
    input  logic                        rst,

    // weight load
    input  logic                        w_load,
    input  logic [COLS-1:0][DATA_W-1:0] w_in,       // one row of W

    // activation stream in
    input  logic                        a_valid,
    input  logic [ROWS-1:0][DATA_W-1:0] a_in,       // one row of A

    // result stream out
    output logic                        out_valid,
    output logic [COLS-1:0][ACC_W-1:0]  out         // one row of C
);

    localparam int LATENCY = ROWS + COLS - 1;

    logic [ROWS-1:0][DATA_W-1:0] a_gated;
    logic [ROWS-1:0][DATA_W-1:0] a_skewed;
    logic [COLS-1:0][ACC_W-1:0]  psum_raw;

    // Skew: row r is delayed by r cycles.
    for (genvar r = 0; r < ROWS; r++) begin : g_skew
        // Not needed for correctness (garbage rows only produce garbage
        // outputs, which out_valid marks invalid). Zeroing them keeps the
        // datapath quiet, which saves power and makes waveforms easier to read.
        assign a_gated[r] = a_valid ? a_in[r] : '0;

        delay_line #(
            .WIDTH (DATA_W),
            .DEPTH (r)
        ) u_skew (
            .clk (clk),
            .rst (rst),
            .d   (a_gated[r]),
            .q   (a_skewed[r])
        );
    end

    systolic_array #(
        .ROWS   (ROWS),
        .COLS   (COLS),
        .DATA_W (DATA_W),
        .ACC_W  (ACC_W)
    ) u_array (
        .clk      (clk),
        .rst      (rst),
        .w_load   (w_load),
        .w_in     (w_in),
        .a_in     (a_skewed),
        .psum_out (psum_raw)
    );

    // Deskew: column c is delayed by (COLS-1-c) cycles.
    for (genvar c = 0; c < COLS; c++) begin : g_deskew
        delay_line #(
            .WIDTH (ACC_W),
            .DEPTH (COLS - 1 - c)
        ) u_deskew (
            .clk (clk),
            .rst (rst),
            .d   (psum_raw[c]),
            .q   (out[c])
        );
    end

    // The valid bit travels alongside the data with the same total latency.
    delay_line #(
        .WIDTH (1),
        .DEPTH (LATENCY)
    ) u_valid (
        .clk (clk),
        .rst (rst),
        .d   (a_valid),
        .q   (out_valid)
    );

endmodule
