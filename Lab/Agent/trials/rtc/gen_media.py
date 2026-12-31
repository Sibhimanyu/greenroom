#!/usr/bin/env python3
"""Synthetic media: testsrc2 with a frame number burned in as blocks, and a tone. Usage: gen_media.py DIR"""
import os, subprocess, sys

W, H, FPS, SECONDS, BITS, CELL = 1920, 1080, 30, 10, 12, 48
out = sys.argv[1]
os.makedirs(out, exist_ok=True)
ff = ["ffmpeg", "-v", "error", "-y"]

source = subprocess.Popen(ff + ["-f", "lavfi", "-i", f"testsrc2=size={W}x{H}:rate={FPS}:duration={SECONDS}",
                                "-vf", "noise=alls=12:allf=t", "-pix_fmt", "yuv420p", "-f", "rawvideo", "-"],
                          stdout=subprocess.PIPE)
# The same encoder family and settings the helper uses: High profile, no B-frames, a key frame every 2 s.
encoder = subprocess.Popen(ff + ["-f", "rawvideo", "-pix_fmt", "yuv420p", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
                                 "-c:v", "h264_videotoolbox", "-profile:v", "high", "-realtime", "1", "-b:v", "6M",
                                 "-g", str(FPS * 2), "-bf", "0", "-f", "h264", os.path.join(out, "video.h264")],
                           stdin=subprocess.PIPE)
size = W * H * 3 // 2
for n in range(FPS * SECONDS):
    frame = bytearray(source.stdout.read(size))
    # 12 bits of the number, then the same 12 inverted so a misread is caught.
    for cell in range(BITS * 2):
        bit = (n >> (cell % BITS)) & 1
        luma = 235 if bit ^ (cell >= BITS) else 16
        for y in range(CELL):
            frame[y * W + cell * CELL: y * W + (cell + 1) * CELL] = bytes([luma]) * CELL
    # Grey chroma under the blocks, or testsrc2's colours tint them.
    strip = BITS * 2 * CELL // 2
    for plane in (W * H, W * H + W * H // 4):
        for y in range(CELL // 2):
            frame[plane + y * W // 2: plane + y * W // 2 + strip] = bytes([128]) * strip
    encoder.stdin.write(frame)
encoder.stdin.close()
assert encoder.wait() == 0 and source.wait() == 0

subprocess.check_call(ff + ["-f", "lavfi", "-i", f"sine=frequency=440:sample_rate=48000:duration={SECONDS}", "-ac", "1",
                            "-c:a", "libopus", "-b:a", "32k", "-frame_duration", "20", os.path.join(out, "audio.ogg")])
