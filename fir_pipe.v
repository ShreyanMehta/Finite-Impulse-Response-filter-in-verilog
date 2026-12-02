// -----------------------------------------------------------------------------
// 16-tap symmetric (linear-phase) pipelined FIR filter  -  speed + power oriented
//
//  Low-power techniques:
//   1. Coefficient symmetry: h[k] = h[15-k]  -> only 8 multipliers instead of 16
//   2. Clock-enable on every register (en=0 -> nothing toggles, no dynamic power)
//   3. Constant coefficients (synthesis can simplify / use DSP block efficiently)
//   4. Datapath registers have NO reset (less routing, less area); only the
//      delay line + valid chain are reset
//   5. Output only meaningful when dout_valid=1
//
//  High-speed techniques:
//   - 7 pipeline stages: delay line -> pre-add -> multiply -> 3-level adder tree
//     -> round/saturate. Every stage has at most one adder or one multiplier.
//
//  Format: din 16-bit signed (Q1.15), coefficients Q1.15, dout 16-bit signed.
//  Latency: 7 enabled clock cycles.
// -----------------------------------------------------------------------------
module fir_pipe (
    input  wire               clk,
    input  wire               rst_n,       // synchronous, active low
    input  wire               en,          // sample strobe / clock enable
    input  wire signed [15:0] din,
    output reg  signed [15:0] dout,
    output wire               dout_valid
);

    // Symmetric half of the coefficient set (Q15). Regenerate with fir1/firpm/
    // scipy and paste new values here. Lowpass, fc = 0.2*fs, Hamming window.
    function signed [15:0] coef;
        input integer k;
        begin
            case (k)
                0: coef =      0;
                1: coef =    183;
                2: coef =    259;
                3: coef =   -541;
                4: coef =  -1665;
                5: coef =      0;
                6: coef =   6025;
                7: coef =  12124;
                default: coef = 0;
            endcase
        end
    endfunction

    // Stage 0: delay line
    reg signed [15:0] x [0:15];
    // Stage 1: pre-adders (exploit symmetry)
    reg signed [16:0] s1 [0:7];
    // Stage 2: multipliers
    reg signed [32:0] p  [0:7];
    // Stages 3-5: adder tree
    reg signed [33:0] a1 [0:3];
    reg signed [34:0] a2 [0:1];
    reg signed [35:0] acc;

    reg [6:0] vld;                  // valid pipeline
    assign dout_valid = vld[6];

    integer i;

    // ---- delay line + valid chain (reset) ----
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 16; i = i + 1) x[i] <= 16'sd0;
            vld <= 7'd0;
        end else if (en) begin
            x[0] <= din;
            for (i = 1; i < 16; i = i + 1) x[i] <= x[i-1];
            vld  <= {vld[5:0], 1'b1};
        end
    end

    // ---- pre-add + multiply (no reset) ----
    genvar k;
    generate
        for (k = 0; k < 8; k = k + 1) begin : g_mac
            always @(posedge clk) if (en) begin
                s1[k] <= x[k] + x[15-k];
                p[k]  <= s1[k] * coef(k);
            end
        end
    endgenerate

    // ---- adder tree ----
    always @(posedge clk) if (en) begin
        a1[0] <= p[0] + p[1];
        a1[1] <= p[2] + p[3];
        a1[2] <= p[4] + p[5];
        a1[3] <= p[6] + p[7];
        a2[0] <= a1[0] + a1[1];
        a2[1] <= a1[2] + a1[3];
        acc   <= a2[0] + a2[1];
    end

    // ---- round (+0.5 LSB) and saturate to 16 bit ----
    wire signed [35:0] rnd = (acc + 36'sd16384) >>> 15;
    always @(posedge clk) if (en) begin
        if      (rnd >  36'sd32767)  dout <=  16'sh7FFF;
        else if (rnd < -36'sd32768)  dout <=  16'sh8000;
        else                         dout <=  rnd[15:0];
    end

endmodule
