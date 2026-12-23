# SoC-FPGA-Showcase
This is a showcase of some of my contributions to firmware on Husky Robotics Instrumentation's Efinix Sapphire Ti375 SoC FPGA. Includes documentation of C-code, some RTL, and system integration decisions.

I'd recommend taking a look at the general overview, then the individual blocks. Thank you for taking a looking at my work.

## General Overview:
<img width="1491" height="354" alt="Screenshot 2026-11-18 230448" src="https://github.com/user-attachments/assets/0cf2f76d-663b-466e-aca2-7c0d83c8dfc8" />                                        
1. camera.c: programs the PiCam's registers over I2C for a generic 1080p stream at 30FPS
   
2. Efinix camera_csi2_rx IP: outputs the camera's pixel stream, 10-bits per pixel, 4 pixels per clock
   
3. Multiple stages are handled by camera_path.sv
     - camera_write.sv: connects the camera IP to the FIFO IP
     - FIFO IP: holds frames in a buffer
     - camera_gearbox.sv: packs pixel data into bytes.
   
4. pdma.c: configures the video DMA channel to receive either a screenshot or a stream of video data

5. frame_tx: takes frames and chunks them into UDP sized packets to be sent over Ethernet 
   
## Camera Initialization (camera.c)
In this file I handled the initialization of our Raspberry PiCam Module V2, which required me to find a working register map for the camera module, write some i2c helper functions, and expose different register modification APIs to use during runtime.

First I found a register map for the camera module, which is a Sony IMX219, through the official Raspberry Pi Linux distribution on Github. I then wrote i2C helpers to read and write the camera, drafted up some quick verification testing with the camera's ID, and finally wrote a preset for each setting at initialization (resolution, vts, exposure, analog/digital gain). Finally, I made two functions that the user could interface with to adjust the digital and analog gain at runtime.

## Camera Pixel Stream (Hardware)
Some minor modifications had to be added before the camera's pixel stream could interface with the DMA engine. 
Our DMA on the FPGA works in bursts, or beats, although the DMA moves data relatively fast, between bursts we run the risk of backpressure: our pixel stream dropping data because the DMA engine is not asserting TREADY and cannot move data at the moment.
To solve this I implemented a FIFO as a buffer between this producer consumer pair which solves our issue by preserving data between DMA bursts. 

## Camera Gearbox (Pixel Packing)
A minor issue we ran into was the data throughput of our channel. Because we have not yet implemented data compression, a 16-bit padded 1080p stream outmatched our 1 Gbps Ethernet link (1920 * 1080 * 16 bpp * 30 fps = 125 MB/S). 

Although we ended up moving to 1232p to get a better aspect ratio, to accommodate the 1080p constraint, I created a gearbox that packed each clock cycle's 40 bits (4 pixels) into 5 bytes, and sent 4 bytes per cycle to match the 32-bit bus width of the AXI-Stream. This 5:4 gearbox helped get rid of empty throughput in padding each 10-bit pixel to 16-bits, and makes our system more realistically capable of moving 1080p data.

## DMA Engine (pdma.c)
(I originally named everything as 'p'dma for peripheral DMA, although a more fitting name would have been vdma)

The DMA acts as a high powered data bridge between the camera gearbox and our onboard DDR ram. Our needed functions at a high level were screenshots and streaming so I used two different implementations of our DMA for each.

For the streaming functionality I started the DMA in linked-list descriptor mode. I chose this mode because it runs continuously without needing the CPU. Instead, a ring buffer of descriptors stores the frame data from the DMA in one of its fields, then points it to the next frame descriptor in memory, while never writing to a descriptor whose status hasn't been cleared (hasn't been read). 

On every descriptor transfer completion, an interrupt fires which is handled in main. the CPU sends the frame over Ethernet through UDP with a custom header. Next part explains the UDP structure.

Special Note: Because we have not implemented compression yet, the CPU bottlenecks the data pipeline heavily because it has trouble handling 75 MB/s of data formatting and sending over UDP. Because our ring buffer is a single producer single consumer format, the DMA 'catches up' to the CPU frequently, for which the Efinix DMA IP chooses to stop. To handle this for our current stage before we implement compression, in the interrupt handler, I check if the DMA interrupt triggered because it stopped (caught up to an indice where CPU had not cleared the data / status), and if it did, I restart the linked-list descriptor flow. I track these as DMA 'overloads', but once we implement compression these should not happen in practice.

For the screenshot function, I used a direct-start mode for the DMA which just requests a data transfer the size of one frame. It fits cleanly with a live camera stream by waiting for a start-of-frame indicator before transferring. After the transfer we send the frame over the UDP protocol too.

## Sending Frames Through Ethernet (frame_tx.c)
Last, we send each frame through Ethernet to our host PC to decode the pixel stream and display each frame. Our currrent system uses the Lightweight IP stack (lwip) and I decided to use the User Datagram Protocol (UDP) with the help of lwip's API. UDP requires a maximum payload size of around 1500 bytes, known as the Maximum Transmission Unit (MTU), which means we must cut up each frame into many MTUs. 

I chose UDP because it lacks the handshaking that occurs in TCP, and has a much lower data throughput overhead due to lower header sizes. Custom to our own system, I needed to modify the base header a little by adding some necessary information for reconstruction on the host side. These fields include the chunk index and frame index. Chunk index lets us know if any chunk was lost in transmission, and frame index is helpful for hysteresis in case chunks come out of order. Otherwise we could derive the frame index from large chunk index resets.

## Host Assembly
At the host level I reassembled the raw-10 bayer pixel data into order, then displayed the stream through OpenCV2. In between I used RGB color lookup-tables to adjust the color channels to offset the camera's greenish tint, as I coudln't find any solutions at the camera's register level. Overall the finished product streamed at the 30 FPS target very well and continuously ,except for the before mentioned overloads, which happened about every 3s and caused minimal screen tearing. Our next steps for this project are frame compression, and porting to FreeRTOS.
