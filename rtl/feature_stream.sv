// Synthesizable streaming IP. Handwritten, independent of the Vitis memory wrapper.
// All handshakes occur on a rising edge. Synchronous active-high reset aborts a job.
module feature_stream #(parameter integer PIPE = 1) (
    input wire clk, input wire rst,
    input wire cmd_valid, output wire cmd_ready, input wire [31:0] cmd_n,
    output reg done, output reg error,
    input wire s_valid, output wire s_ready, input wire [15:0] s_data,
    output wire m_valid, input wire m_ready, output wire [63:0] m_data,
    output wire m_last
);
    reg active;
    reg [16:0] unread;
    reg [12:0] unwritten;
    wire bad = (cmd_n < 32'd16) || (cmd_n > 32'd65536) || (cmd_n[3:0] != 0);
    wire can_read = active && (unread != 0) && !rst;
    wire input_ready, output_valid;
    assign cmd_ready = !active && !rst;
    assign s_ready = can_read && input_ready;
    assign m_valid = active && output_valid && !rst;
    assign m_last = m_valid && (unwritten == 1);
    wire take = s_valid && s_ready;
    wire send = m_valid && m_ready;

    // Reader and writer count accepted beats, including those separated by stalls.
    always @(posedge clk) begin
        done <= 0;
        error <= 0;
        if (rst) begin
            active <= 0;
            unread <= 0;
            unwritten <= 0;
        end else if (cmd_ready && cmd_valid) begin
            if (bad) begin
                done <= 1;
                error <= 1;
            end else begin
                active <= 1;
                unread <= cmd_n[16:0];
                unwritten <= cmd_n[16:4];
            end
        end else begin
            if (take) unread <= unread - 1'b1;
            if (send) begin
                unwritten <= unwritten - 1'b1;
                if (m_last) begin
                    done <= 1;
                    active <= 0;
                end
            end
        end
    end

    wire [15:0] x;
    wire x_valid, x_ready;
    wire [31:0] pair_in, pair_out;
    wire p_valid, p_ready, pair_space;
    wire [63:0] packed_word;
    wire emit, word_space;
    generate if (PIPE != 0) begin : pipelined
        fifo2 #(.WIDTH(16)) samples (
            .clk(clk), .rst(rst), .din(s_data), .push(take), .space(input_ready),
            .dout(x), .valid(x_valid), .pop(x_ready && x_valid));
        fifo2 #(.WIDTH(32)) pairs (
            .clk(clk), .rst(rst), .din(pair_in), .push(x_ready && x_valid), .space(pair_space),
            .dout(pair_out), .valid(p_valid), .pop(p_valid && p_ready));
        fifo2 #(.WIDTH(64)) records (
            .clk(clk), .rst(rst), .din(packed_word), .push(emit), .space(word_space),
            .dout(m_data), .valid(output_valid), .pop(send));
    end else begin : serial_store
        // The single-loop reference schedule dedicates a separate beat to a store.
        reg pending;
        reg [63:0] held;
        assign input_ready = x_ready;
        assign x_valid = s_valid && can_read;
        assign x = s_data;
        assign pair_out = pair_in;
        assign p_valid = x_valid;
        assign pair_space = p_ready;
        assign word_space = !pending;
        assign m_data = held;
        assign output_valid = pending;
        always @(posedge clk) begin
            if (rst) pending <= 0;
            else if (emit) begin
                held <= packed_word;
                pending <= 1;
            end else if (send) pending <= 0;
        end
    end endgenerate

    // The difference stage advances only when its pair transfers.
    reg [3:0] diff_pos;
    reg [15:0] prev;
    wire [15:0] abs_diff = (x >= prev) ? (x - prev) : (prev - x);
    assign pair_in = {(diff_pos == 0 ? 16'd0 : abs_diff), x};
    assign x_ready = pair_space;
    always @(posedge clk) begin
        if (rst) diff_pos <= 0;
        else if (x_valid && x_ready) begin
            prev <= x;
            diff_pos <= diff_pos + 1'b1;
        end
    end

    // Separate position counters allow the two stages to stall independently.
    // Both wrap at 16. The first token overwrites all stale state after reset.
    reg [3:0] pos;
    reg [19:0] sum, tv;
    reg [15:0] low, high;
    wire [15:0] sample_in = pair_out[15:0];
    wire [15:0] diff = pair_out[31:16];
    wire [19:0] sum_next = (pos == 0 ? 20'd0 : sum) + {4'd0, sample_in};
    wire [19:0] tv_next = (pos == 0 ? 20'd0 : tv) + {4'd0, diff};
    wire [15:0] low_next = (pos == 0 || sample_in < low) ? sample_in : low;
    wire [15:0] high_next = (pos == 0 || sample_in > high) ? sample_in : high;
    wire [15:0] span = high_next - low_next;
    assign packed_word = {12'd0, tv_next, span, sum_next[19:4]};
    assign p_ready = word_space || ((PIPE != 0) && pos != 15);
    assign emit = p_valid && p_ready && (pos == 15);
    always @(posedge clk) begin
        if (rst) pos <= 0;
        else if (p_valid && p_ready) begin
            pos <= pos + 1'b1;
            sum <= sum_next;
            tv <= tv_next;
            low <= low_next;
            high <= high_next;
        end
    end
endmodule

// Two entries decouple the ready paths. A full queue accepts again on the
// cycle after a pop. With one entry it can replace its head every cycle.
module fifo2 #(parameter integer WIDTH = 16) (
    input wire clk, input wire rst,
    input wire [WIDTH-1:0] din, input wire push, output wire space,
    output wire [WIDTH-1:0] dout, output wire valid, input wire pop
);
    reg [WIDTH-1:0] front, back;
    reg [1:0] count;
    assign valid = count != 0;
    assign space = count != 2;
    assign dout = front;
    always @(posedge clk) begin
        if (rst) count <= 0;
        else begin
            if (push && !pop) count <= count + 1'b1;
            if (pop && !push) count <= count - 1'b1;
            if (push && (count == 0 || pop)) front <= din;
            if (push && count == 1 && !pop) back <= din;
            if (pop && count == 2) front <= back;
        end
    end
endmodule
