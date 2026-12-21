// Independent activity measurement. Delays only order simulator events.
// The ordinary RTL and netlist regressions check the numerical results.
module stage_tb;
    localparam int N = 65536;
    bit clk, rst, cmd_valid, s_valid;
    bit [15:0] sample;
    wire cmd_ready, done, error, s_ready, m_valid, m_last;
    wire [63:0] record;
    feature_stream #(.PIPE(1)) dut (
        .clk(clk), .rst(rst), .cmd_valid(cmd_valid), .cmd_ready(cmd_ready),
        .cmd_n(N), .done(done), .error(error),
        .s_valid(s_valid), .s_ready(s_ready), .s_data(sample),
        .m_valid(m_valid), .m_ready(1'b1), .m_data(record), .m_last(m_last)
    );

    // Sample the firing conditions before each active edge.
    wire [3:0] fire = {m_valid, dut.p_valid && dut.p_ready,
                       dut.x_valid && dut.x_ready, s_valid && s_ready};
    int first_edge[4], last_edge[4], transfers[4];
    int cycle, overlap;

    task automatic tick;
        clk = 1;
        #1;
        clk = 0;
        #1;
    endtask

    initial begin
        cycle = 0;
        overlap = 0;
        for (int k = 0; k < 4; k++) transfers[k] = 0;
        rst = 1;
        #1;
        tick();
        rst = 0;
        cmd_valid = 1;
        #1;
        if (!cmd_ready) $fatal(1, "command blocked");
        tick();
        cmd_valid = 0;

        while (!done && cycle < 2*N) begin
            cycle++;
            s_valid = (transfers[0] < N);
            sample = 16'(transfers[0]);
            #1;
            for (int k = 0; k < 4; k++) begin
                if (fire[k]) begin
                    if (transfers[k] == 0) first_edge[k] = cycle;
                    else if (cycle - last_edge[k] != (k == 3 ? 16 : 1))
                        $fatal(1, "unexpected gap at stage %0d", k);
                    last_edge[k] = cycle;
                    transfers[k]++;
                end
            end
            if (&fire) overlap++;
            // Each full ramp block has range and variation 15, floor mean 16*b+7.
            if (m_valid) begin
                if (m_last != (transfers[3] == N/16)) $fatal(1, "incorrect last flag");
                if (record != {32'd15, 16'd15, 16'((transfers[3]-1)*16+7)})
                    $fatal(1, "incorrect ramp result");
            end
            tick();
        end
        if (!done || error || cycle != N+3 || overlap != N/16-1)
            $fatal(1, "bad completion or overlap");
        for (int k = 0; k < 4; k++) begin
            if (transfers[k] != (k == 3 ? N/16 : N) ||
                first_edge[k] != (k == 3 ? 19 : k+1) || last_edge[k] != N+k)
                $fatal(1, "bad stage %0d activity", k);
            $display("STAGE %0d %0d %0d %0d", k, transfers[k], first_edge[k], last_edge[k]);
        end
        $display("OVERLAP %0d", overlap);
        $finish;
    end
endmodule
