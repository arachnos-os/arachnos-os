#!/usr/bin/env python3
"""Generate the deterministic Arachnos Plymouth emblem PNG using stdlib only."""

import math
import struct
import zlib
from pathlib import Path


SIZE = 512
PIXELS = bytearray(SIZE * SIZE * 4)
GOLD = (230, 179, 74, 255)
VIOLET = (143, 72, 201, 255)
PALE = (238, 220, 255, 255)


def put_pixel(x, y, color):
    if 0 <= x < SIZE and 0 <= y < SIZE:
        offset = (y * SIZE + x) * 4
        PIXELS[offset : offset + 4] = bytes(color)


def disc(cx, cy, radius, color):
    radius_squared = radius * radius
    for y in range(max(0, cy - radius), min(SIZE, cy + radius + 1)):
        for x in range(max(0, cx - radius), min(SIZE, cx + radius + 1)):
            if (x - cx) ** 2 + (y - cy) ** 2 <= radius_squared:
                put_pixel(x, y, color)


def line(x0, y0, x1, y1, color, width=2):
    dx = abs(x1 - x0)
    sx = 1 if x0 < x1 else -1
    dy = -abs(y1 - y0)
    sy = 1 if y0 < y1 else -1
    error = dx + dy
    while True:
        disc(x0, y0, width // 2, color)
        if x0 == x1 and y0 == y1:
            break
        doubled = 2 * error
        if doubled >= dy:
            error += dy
            x0 += sx
        if doubled <= dx:
            error += dx
            y0 += sy


def png_chunk(kind, data):
    payload = kind + data
    return struct.pack(">I", len(data)) + payload + struct.pack(
        ">I", zlib.crc32(payload) & 0xFFFFFFFF
    )


def main():
    center_x, center_y = SIZE // 2, 220
    radius = 150
    points = []
    for index in range(8):
        angle = -math.pi / 2 + index * math.pi / 4
        points.append(
            (
                round(center_x + radius * math.cos(angle)),
                round(center_y + radius * math.sin(angle)),
            )
        )

    for index in range(8):
        x, y = points[index]
        next_x, next_y = points[(index + 1) % 8]
        line(x, y, next_x, next_y, VIOLET, 3)
        line(center_x, center_y, x, y, GOLD, 2)

    for fraction in (0.28, 0.52, 0.76):
        ring = [
            (
                round(center_x + (x - center_x) * fraction),
                round(center_y + (y - center_y) * fraction),
            )
            for x, y in points
        ]
        for index in range(8):
            line(*ring[index], *ring[(index + 1) % 8], GOLD, 2)

    for x, y in points:
        disc(x, y, 5, PALE)

    # A compact spider silhouette centered over the web.
    for leg_end in (
        (center_x - 58, center_y - 47),
        (center_x - 73, center_y - 14),
        (center_x - 68, center_y + 20),
        (center_x - 48, center_y + 48),
        (center_x + 58, center_y - 47),
        (center_x + 73, center_y - 14),
        (center_x + 68, center_y + 20),
        (center_x + 48, center_y + 48),
    ):
        side = -1 if leg_end[0] < center_x else 1
        joint = (center_x + side * 22, center_y + (leg_end[1] - center_y) // 2)
        line(center_x, center_y, *joint, PALE, 7)
        line(*joint, *leg_end, PALE, 6)
    disc(center_x, center_y + 4, 23, PALE)
    disc(center_x, center_y - 28, 14, PALE)
    disc(center_x - 5, center_y - 32, 2, VIOLET)
    disc(center_x + 5, center_y - 32, 2, VIOLET)

    rows = bytearray()
    stride = SIZE * 4
    for y in range(SIZE):
        rows.append(0)
        rows.extend(PIXELS[y * stride : (y + 1) * stride])
    image = (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", struct.pack(">2I5B", SIZE, SIZE, 8, 6, 0, 0, 0))
        + png_chunk(b"IDAT", zlib.compress(bytes(rows), 9))
        + png_chunk(b"IEND", b"")
    )
    theme_dir = (
        Path(__file__).resolve().parent.parent
        / "archiso"
        / "airootfs"
        / "usr"
        / "share"
        / "plymouth"
        / "themes"
        / "arachnos"
    )
    theme_dir.mkdir(parents=True, exist_ok=True)
    (theme_dir / "emblem.png").write_bytes(image)


if __name__ == "__main__":
    main()
