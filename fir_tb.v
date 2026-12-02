`timescale 1ns/1ps
// Self-checking testbench: bit-accurate golden model + random enable gaps
module fir_tb;
    reg                clk = 0;
    reg                rst_n = 0;
    reg                en = 0;
    reg  signed [15:0] din = 0;
    wire signed [15:0] dout;
    wire               dout_valid;

    fir_pipe dut (.clk(clk), .rst_n(rst_n), .en(en), .din(din),
                  .dout(dout), .dout_valid(dout_valid));

    always #2 clk = ~clk;           // 250 MHz (matches SDC)

    // ---- golden model ----
    integer c [0:15];
    integer hist [0:15];
    integer expq [0:65535];
    integer wr = 0, rd = 0, errors = 0, checked = 0;
    integer i, n, y;
    real    t;

    initial begin
        c[0]=0;    c[1]=183;  c[2]=259;   c[3]=-541; c[4]=-1665; c[5]=0;
        c[6]=6025; c[7]=12124; c[8]=12124; c[9]=6025; c[10]=0;    c[11]=-1665;
        c[12]=-541; c[13]=259; c[14]=183;  c[15]=0;
        for (i = 0; i < 16; i = i + 1) hist[i] = 0;
    end

    // drive on negedge, DUT samples on posedge
    task push_sample(input integer s, input integer enable);
        begin
            @(negedge clk);
            en  = enable;
            din = s;
            if (enable) begin
                for (i = 15; i > 0; i = i - 1) hist[i] = hist[i-1];
                hist[0] = din;
                y = 0;
                for (i = 0; i < 16; i = i + 1) y = y + c[i] * hist[i];
                y = (y + 16384) >>> 15;
                if (y >  32767) y =  32767;
                if (y < -32768) y = -32768;
                expq[wr] = y; wr = wr + 1;
            end
        end
    endtask

    // ---- checker ----
    reg en_prev = 0;
    always @(posedge clk) en_prev <= en;

    always @(negedge clk) if (rst_n && dout_valid && rd < wr) begin
        // output register only changes when en was high on the last posedge
        if (en_prev) begin
            checked = checked + 1;
            if (dout !== expq[rd]) begin
                errors = errors + 1;
                $display("MISMATCH #%0d: got %0d exp %0d", rd, dout, expq[rd]);
            end
            rd = rd + 1;
        end
    end

    initial begin
        // Uncomment for VCD (needed for Power Analyzer when simulating gate-level)
        $dumpfile("fir.vcd"); $dumpvars(0, fir_tb);
        repeat (4) @(negedge clk);
        rst_n = 1;

        // 1) impulse response
        push_sample(16384, 1);
        for (n = 0; n < 30; n = n + 1) push_sample(0, 1);

        // 2) low-freq + high-freq tones, enable always on
        for (n = 0; n < 400; n = n + 1) begin
            t = 0.4*$sin(6.2831853*0.02*n) + 0.4*$sin(6.2831853*0.40*n);
            push_sample($rtoi(t*32767.0), 1);
        end

        // 3) random data with random enable gaps (checks clock-enable stalls)
        for (n = 0; n < 2000; n = n + 1)
            push_sample($random, ($random & 3) != 0);

        // 4) full-scale to test saturation
        for (n = 0; n < 40; n = n + 1) push_sample((n[2]) ? 32767 : -32768, 1);

        // flush
        for (n = 0; n < 20; n = n + 1) push_sample(0, 1);
        repeat (10) @(negedge clk);

        $display("DONE: checked=%0d errors=%0d", checked, errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $stop;
    end
endmodule
