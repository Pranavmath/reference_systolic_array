// -----------------------------------------------------------------------------
// tb_mxu.sv -- self-checking testbench for mxu.
//
// For each test it builds A (M x K) and W (K x N), computes the expected
// C = A x W in plain SystemVerilog, drives the DUT and compares every output
// row. Prints PASS/FAIL and exits.
//
// Override the shape from the command line, e.g. (Icarus):
//   iverilog -g2012 -P tb_mxu.ROWS=3 -P tb_mxu.COLS=5 ...
// Run with +vcd to dump waveforms to mxu.vcd.
// -----------------------------------------------------------------------------
module tb_mxu;

    parameter int ROWS   = 4;    // K
    parameter int COLS   = 4;    // N
    parameter int DATA_W = 8;
    parameter int ACC_W  = 32;
    parameter int M      = 16;   // rows of A per test

    localparam int LATENCY = ROWS + COLS - 1;

    // ---------------------------------------------------------------- DUT ----
    // Packed vectors to match the DUT ports. out[n] is UNSIGNED (see the note in
    // systolic_array.sv), so we wrap it in $signed() when printing.
    logic                        clk = 1'b0;
    logic                        rst;
    logic                        w_load;
    logic [COLS-1:0][DATA_W-1:0] w_in;
    logic                        a_valid;
    logic [ROWS-1:0][DATA_W-1:0] a_in;
    logic                        out_valid;
    logic [COLS-1:0][ACC_W-1:0]  out;

    always #5 clk = ~clk;

    mxu #(
        .ROWS   (ROWS),
        .COLS   (COLS),
        .DATA_W (DATA_W),
        .ACC_W  (ACC_W)
    ) dut (
        .clk       (clk),
        .rst       (rst),
        .w_load    (w_load),
        .w_in      (w_in),
        .a_valid   (a_valid),
        .a_in      (a_in),
        .out_valid (out_valid),
        .out       (out)
    );

    // ---------------------------------------------------------- test data ----
    logic signed [DATA_W-1:0] A     [M][ROWS];
    logic signed [DATA_W-1:0] W     [ROWS][COLS];
    logic signed [ACC_W-1:0]  C_exp [M][COLS];

    int errors   = 0;
    int out_row  = 0;   // next expected output row
    int in_cycle [M];   // cycle each row went in, to check latency
    int cycle    = 0;

    always @(posedge clk) cycle <= cycle + 1;

    // Golden model: a plain triple loop.
    task automatic compute_expected();
        for (int m = 0; m < M; m++) begin
            for (int n = 0; n < COLS; n++) begin
                C_exp[m][n] = '0;
                for (int k = 0; k < ROWS; k++) begin
                    C_exp[m][n] += ACC_W'(A[m][k]) * ACC_W'(W[k][n]);
                end
            end
        end
    endtask

    // ------------------------------------------------------------ monitor ----
    // Sampled on the clock edge, so we see the values the DUT drove during the
    // cycle that just ended.
    always @(posedge clk) begin
        if (!rst && out_valid) begin
            if (out_row >= M) begin
                $display("ERROR: unexpected extra output row");
                errors++;
            end else begin
                if (cycle - in_cycle[out_row] != LATENCY) begin
                    $display("ERROR: row %0d latency %0d, expected %0d",
                             out_row, cycle - in_cycle[out_row], LATENCY);
                    errors++;
                end
                for (int n = 0; n < COLS; n++) begin
                    if (out[n] !== C_exp[out_row][n]) begin
                        $display("ERROR: C[%0d][%0d] = %0d, expected %0d",
                                 out_row, n, $signed(out[n]), C_exp[out_row][n]);
                        errors++;
                    end
                end
                out_row++;
            end
        end
    end

    // ------------------------------------------------------------ drivers ----
    // Inputs are driven with nonblocking assignments right after the rising
    // edge, so the DUT samples them cleanly on the next edge (no races).

    task automatic load_weights();
        // Last row first: it has to travel furthest down the columns.
        for (int k = ROWS - 1; k >= 0; k--) begin
            @(posedge clk);
            w_load <= 1'b1;
            for (int n = 0; n < COLS; n++) w_in[n] <= W[k][n];
        end
        @(posedge clk);
        w_load <= 1'b0;
    endtask

    task automatic stream_activations(input bit gaps);
        for (int m = 0; m < M; m++) begin
            // optionally insert 0-2 idle cycles before each row
            if (gaps) begin
                repeat ($urandom % 3) begin
                    @(posedge clk);
                    a_valid <= 1'b0;
                end
            end
            @(posedge clk);
            a_valid     <= 1'b1;
            in_cycle[m] <= cycle + 1;   // DUT samples it on the next edge
            for (int k = 0; k < ROWS; k++) a_in[k] <= A[m][k];
        end
        @(posedge clk);
        a_valid <= 1'b0;
    endtask

    task automatic run_test(input string name, input bit gaps);
        int errors_before;
        errors_before = errors;
        compute_expected();
        out_row = 0;

        load_weights();
        stream_activations(gaps);

        // wait for the pipeline to drain
        repeat (LATENCY + 2) @(posedge clk);

        if (out_row != M) begin
            $display("ERROR: got %0d output rows, expected %0d", out_row, M);
            errors++;
        end
        $display("%-28s %s", name, (errors == errors_before) ? "ok" : "FAILED");
    endtask

    // -------------------------------------------------------------- tests ----
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("mxu.vcd");
            $dumpvars(0, tb_mxu);
        end

        $display("mxu test: K=ROWS=%0d  N=COLS=%0d  M=%0d  latency=%0d",
                 ROWS, COLS, M, LATENCY);

        rst     = 1'b1;
        w_load  = 1'b0;
        a_valid = 1'b0;
        for (int n = 0; n < COLS; n++) w_in[n] = '0;
        for (int k = 0; k < ROWS; k++) a_in[k] = '0;
        repeat (3) @(posedge clk);
        rst <= 1'b0;

        // 1) identity weights (needs K == N): output row must equal input row
        if (ROWS == COLS) begin
            for (int k = 0; k < ROWS; k++)
                for (int n = 0; n < COLS; n++)
                    W[k][n] = (k == n) ? 1 : 0;
            for (int m = 0; m < M; m++)
                for (int k = 0; k < ROWS; k++)
                    A[m][k] = DATA_W'(m * ROWS + k);
            run_test("identity", 1'b0);
        end

        // 2) random, back-to-back rows
        for (int k = 0; k < ROWS; k++)
            for (int n = 0; n < COLS; n++) W[k][n] = DATA_W'($urandom);
        for (int m = 0; m < M; m++)
            for (int k = 0; k < ROWS; k++) A[m][k] = DATA_W'($urandom);
        run_test("random, back-to-back", 1'b0);

        // 3) new random weights, rows with gaps (reloads weights too)
        for (int k = 0; k < ROWS; k++)
            for (int n = 0; n < COLS; n++) W[k][n] = DATA_W'($urandom);
        for (int m = 0; m < M; m++)
            for (int k = 0; k < ROWS; k++) A[m][k] = DATA_W'($urandom);
        run_test("random, with gaps", 1'b1);

        // 4) extremes: -128 * -128 and 127 * -128 everywhere (sign handling)
        for (int k = 0; k < ROWS; k++)
            for (int n = 0; n < COLS; n++)
                W[k][n] = {1'b1, {(DATA_W-1){1'b0}}};            // most negative
        for (int m = 0; m < M; m++)
            for (int k = 0; k < ROWS; k++)
                A[m][k] = (m % 2 == 1) ? {1'b0, {(DATA_W-1){1'b1}}}   // most positive
                                  : {1'b1, {(DATA_W-1){1'b0}}};  // most negative
        run_test("extremes (sign handling)", 1'b0);

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

    // watchdog
    initial begin
        #1_000_000;
        $display("FAIL: timeout");
        $finish;
    end

endmodule
