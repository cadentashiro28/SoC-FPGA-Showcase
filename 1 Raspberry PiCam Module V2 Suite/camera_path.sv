// Camera capture path: CSI-2 RX pixels -> AXI-stream words for the PDMA.
//
//   cam0_csi2_rx --> camera_write --> camera_fifo --> camera_gearbox --> PDMA dat2_i
//                    (can't stall)    (buffer)        (can stall)
//
// - camera_write: marks start-of-frame (bit 40), gates capture on vsync, drops the
//   rest of a frame after an overflow.
// - camera_fifo:  Efinix FIFO IP, 1024 x 41, single clock, FWFT.
// - camera_gearbox: packs 4 RAW10 pixels into 5 bytes, regroups into 32-bit words,
//   asserts tlast every FRAME_WORDS words, forces tlast to close a short frame.
//
// Everything runs on one clock (io_ddrMasters_0_clk in the top level), so there is
// no clock crossing inside this module. reset is active-high.
module camera_path #(
    parameter int unsigned FRAME_WORDS = 631400
) (
    input  logic        clk,
    input  logic        reset,

    // From cam0_csi2_rx (4 pixels/clk assumed, first pixel in [9:0])
    input  logic [39:0] pixel_data,
    input  logic        pixel_data_valid,
    input  logic        vsync_vc0,
    input  logic [5:0]  datatype,

    // Control: capture on/off, already synchronized into clk's domain
    input  logic        enable,

    // AXI-stream out to the PDMA
    output logic [31:0] tdata,
    output logic        tvalid,
    input  logic        tready,
    output logic        tlast,

    // Status
    output logic        overflow,      // 1-cycle pulse: a group was lost, rest of frame dropped
    output logic [10:0] fifo_level     // current FIFO fill (entries), for a max-fill tracker
);

    // camera_write <-> camera_fifo (write side)
    logic [40:0] fifo_wdata;
    logic        fifo_wr_en;
    logic        fifo_full;
    logic        fifo_rst_busy;

    // camera_fifo <-> camera_gearbox (read side)
    logic [40:0] fifo_rdata;
    logic        fifo_empty;
    logic        fifo_rd_en;

    camera_write u_camera_write (
        .clk              (clk),
        .reset            (reset),
        .pixel_data       (pixel_data),
        .pixel_data_valid (pixel_data_valid),
        .vsync_vc0        (vsync_vc0),
        .enable           (enable),
        .fifo_full        (fifo_full),
        .fifo_rst_busy    (fifo_rst_busy),
        .fifo_wdata       (fifo_wdata),
        .fifo_wr_en       (fifo_wr_en),
        .overflow         (overflow),
        .datatype         (datatype[5:0])
    );

    camera_fifo u_camera_fifo (
        .clk_i          (clk),
        .a_rst_i        (reset),
        .wr_en_i        (fifo_wr_en),
        .wdata          (fifo_wdata),
        .full_o         (fifo_full),
        .rst_busy       (fifo_rst_busy),
        .rd_en_i        (fifo_rd_en),
        .rdata          (fifo_rdata),
        .empty_o        (fifo_empty),
        .datacount_o    (fifo_level),
        // unused status outputs
        .almost_full_o  (),
        .almost_empty_o (),
        .wr_ack_o       (),
        .rd_valid_o     (),
        .overflow_o     (),
        .underflow_o    ()
    );

    camera_gearbox #(.FRAME_WORDS(FRAME_WORDS)) u_camera_gearbox (
        .clk    (clk),
        .reset  (reset),
        .valid  (!fifo_empty),
        .data   (fifo_rdata),
        .tready (tready),
        .tdata  (tdata),
        .tvalid (tvalid),
        .tlast  (tlast),
        .rd_en  (fifo_rd_en)
    );
endmodule
