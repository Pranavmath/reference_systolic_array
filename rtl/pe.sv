// -----------------------------------------------------------------------------
// pe.sv -- one Processing Element of a weight-stationary systolic array.
//
// A PE holds ONE weight and, every cycle:
//   * multiplies the activation arriving from the left by its weight,
//   * adds the partial sum arriving from above,
//   * passes the activation to the right and the new partial sum down.
//
//                 w_in   psum_in
//                   |      |
//                   v      v
//            +-----------------+
//   a_in --->| weight          |---> a_out      (registered, 1 cycle)
//            | psum_in + a*w   |
//            +-----------------+
//                   |      |
//                   v      v
//                 w_out  psum_out              (psum_out registered, 1 cycle)
//
// Weight loading: while w_load is high, the weight register takes w_in and
// exposes its old value on w_out, so the PEs of a column form a shift register
// that weights are shifted down through.
// -----------------------------------------------------------------------------
module pe #(
    parameter int DATA_W = 8,   // activation / weight width (e.g. int8)
    parameter int ACC_W  = 32   // partial-sum width (e.g. int32)
) (
    input  logic                     clk,
    input  logic                     rst,       // synchronous, active high

    // weight shift chain (vertical)
    input  logic                     w_load,
    input  logic signed [DATA_W-1:0] w_in,
    output logic signed [DATA_W-1:0] w_out,

    // activations (horizontal, left -> right)
    input  logic signed [DATA_W-1:0] a_in,
    output logic signed [DATA_W-1:0] a_out,

    // partial sums (vertical, top -> bottom)
    input  logic signed [ACC_W-1:0]  psum_in,
    output logic signed [ACC_W-1:0]  psum_out
);

    logic signed [DATA_W-1:0]   weight;
    logic signed [2*DATA_W-1:0] product;

    // int8 * int8 fits exactly in 16 bits. Both operands are signed, so this
    // is a signed multiply. (If either were unsigned, the whole expression would
    // become unsigned -- a classic SystemVerilog gotcha.)
    assign product = a_in * weight;

    assign w_out = weight;

    always_ff @(posedge clk) begin
        if (rst) begin
            weight   <= '0;
            a_out    <= '0;
            psum_out <= '0;
        end else begin
            if (w_load) begin
                weight <= w_in;
            end
            a_out    <= a_in;
            // ACC_W'(product) is a size cast. Because product is signed, it is
            // sign-extended to ACC_W bits before the add.
            psum_out <= psum_in + ACC_W'(product);
        end
    end

endmodule
