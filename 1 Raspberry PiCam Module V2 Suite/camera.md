This code includes most components that directly contact the camera.

On the RTL side, camera_write.sv handles transactions between the camera and the FIFO IP.
camera_gearbox takes 40-bits from the FIFO and packs it into 5-bytes of pixel data

On the software side, camera.c / .h programs the board to startup over I2C using some handwritten helper functions

Some justifications and notes:
camera_write.sv is necessary to handle the handshake between the camera and FIFO. The camera cannot stop outputting data
and the FIFO can overfill, so camera_write serves as a way to not write to a full FIFO, and also track when we are losing
frames in the overflow signal.

camera_gearbox.sv solves a previous design issue. My colleague's previous iteration used a padding method which took each
pixel's 10-bits and padded to 16-bits. The throughput of this design is (1920 * 1080) pixels/frame * 16 bpp * 30 fps = 124.4 MB/s 
which almost completely throttles our 1Gbps Ethernet link.

By packing 40-bits to 5 bytes, we preserve our 10bpp, and our throughput is a much healthier 77.76 MB/s.
However we ended up changing our resolution to a 1640x1232 which is native to the PiCam module we are using.
