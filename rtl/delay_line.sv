// -----------------------------------------------------------------------------
// delay_line.sv -- delays a WIDTH-bit signal by DEPTH clock cycles.
//
// DEPTH = 0 is a plain wire. That lets callers write one generate loop where
// lane i gets DEPTH = i, which is exactly the triangular skew/deskew a
// systolic array needs.
// -----------------------------------------------------------------------------
module delay_line #(
    parameter int WIDTH = 8,
    parameter int DEPTH = 1
) (
    /* verilator lint_off UNUSEDSIGNAL */   // clk/rst are unused when DEPTH == 0
    input  logic             clk,
    input  logic             rst,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [WIDTH-1:0] d,
    output logic [WIDTH-1:0] q
);

    if (DEPTH == 0) begin : g_wire
        assign q = d;
    end else begin : g_regs
        logic [WIDTH-1:0] stage [DEPTH];

        always_ff @(posedge clk) begin
            if (rst) begin
                for (int i = 0; i < DEPTH; i++) stage[i] <= '0;
            end else begin
                stage[0] <= d;
                for (int i = 1; i < DEPTH; i++) stage[i] <= stage[i-1];
            end
        end

        assign q = stage[DEPTH-1];
    end

endmodule
