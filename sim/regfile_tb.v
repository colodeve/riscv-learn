`timescale 1ns/1ps

module regfile_tb;
    reg         clk;
    reg         we;
    reg  [4:0]  rs1;
    reg  [4:0]  rs2;
    reg  [4:0]  rd;
    reg  [31:0] wdata;
    wire [31:0] rs1_data;
    wire [31:0] rs2_data;
    integer     passed;
    integer     i;

    regfile dut (
        .clk(clk),
        .we(we),
        .rs1(rs1),
        .rs2(rs2),
        .rd(rd),
        .wdata(wdata),
        .rs1_data(rs1_data),
        .rs2_data(rs2_data)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task write_reg;
        input [4:0]  addr;
        input [31:0] data;
        begin
            @(negedge clk);
            we    = 1'b1;
            rd    = addr;
            wdata = data;
            @(posedge clk);
            #1;
            we    = 1'b0;
            rd    = 5'd0;
            wdata = 32'd0;
        end
    endtask

    task check_reg;
        input [4:0]  addr;
        input [31:0] expected;
        begin
            rs1 = addr;
            #1;
            if (rs1_data !== expected) begin
                $display("FAIL: x%0d = %h, expected %h", addr, rs1_data, expected);
                $fatal(1, "register read mismatch");
            end
            passed = passed + 1;
        end
    endtask

    task check_pair;
        input [4:0]  a1;
        input [31:0] e1;
        input [4:0]  a2;
        input [31:0] e2;
        begin
            rs1 = a1;
            rs2 = a2;
            #1;
            if ((rs1_data !== e1) || (rs2_data !== e2)) begin
                $display("FAIL: x%0d=%h (expect %h), x%0d=%h (expect %h)",
                         a1, rs1_data, e1, a2, rs2_data, e2);
                $fatal(1, "dual-port read mismatch");
            end
            passed = passed + 1;
        end
    endtask

    initial begin
        passed = 0;
        we     = 1'b0;
        rs1    = 5'd0;
        rs2    = 5'd0;
        rd     = 5'd0;
        wdata  = 32'd0;

        // x0 always reads zero.
        check_reg(5'd0, 32'd0);
        check_pair(5'd0, 32'd0, 5'd0, 32'd0);

        // Basic write/read and dual-port read of different registers.
        write_reg(5'd1, 32'hdeadbeef);
        check_reg(5'd1, 32'hdeadbeef);

        write_reg(5'd2, 32'h00000007);
        check_pair(5'd1, 32'hdeadbeef, 5'd2, 32'd7);

        // Writing x0 must be ignored.
        write_reg(5'd0, 32'hffffffff);
        check_reg(5'd0, 32'd0);

        // Overwrite an existing register.
        write_reg(5'd1, 32'h12345678);
        check_reg(5'd1, 32'h12345678);

        // we=0 must not change a register.
        write_reg(5'd3, 32'h11111111);
        @(negedge clk);
        we    = 1'b0;
        rd    = 5'd3;
        wdata = 32'h22222222;
        @(posedge clk);
        #1;
        check_reg(5'd3, 32'h11111111);

        // Same-cycle read returns the old value; the new value is visible
        // after the rising edge.
        write_reg(5'd4, 32'haaaa0000);
        @(negedge clk);
        we    = 1'b1;
        rd    = 5'd4;
        wdata = 32'hbbbb1111;
        rs1   = 5'd4;
        #1;                             // still before the rising edge
        if (rs1_data !== 32'haaaa0000) begin
            $display("FAIL: same-cycle read = %h, expected old value aaaa0000", rs1_data);
            $fatal(1, "read-during-write semantics");
        end
        passed = passed + 1;
        @(posedge clk);
        #1;
        we = 1'b0;
        check_reg(5'd4, 32'hbbbb1111);

        // Write and verify every register except x0.
        for (i = 1; i < 32; i = i + 1) begin
            write_reg(i, 32'h1000_0000 + i);
        end
        for (i = 1; i < 32; i = i + 1) begin
            check_reg(i, 32'h1000_0000 + i);
        end
        check_reg(5'd0, 32'd0);

        $display("PASS: %0d register-file checks", passed);
        $finish;
    end
endmodule
