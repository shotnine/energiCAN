#!/usr/bin/env python3
"""Replay an energiCAN Sniffer recording (can-<date>.csv) onto a CAN bus.

    pip install python-can
    python3 replay.py can-2026-12-07.csv --channel /dev/ttyACM0      # CANable (slcan)
    python3 replay.py log.csv --interface socketcan --channel can0 --speed 4

The tracker on the other end should show the same values energiCAN showed.
GPL-3.0, part of energiCAN.
"""
import argparse
import time

import can


def frames(path):
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or line.startswith("time,"):
                continue
            t, ident, ext, data = line.split(",")[:4]
            yield float(t), int(ident, 16), ext == "1", bytes.fromhex(data)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--interface", default="slcan")
    ap.add_argument("--channel", default="/dev/ttyACM0")
    ap.add_argument("--bitrate", type=int, default=500000)
    ap.add_argument("--speed", type=float, default=1.0, help="playback speed multiplier")
    ap.add_argument("--loop", action="store_true")
    a = ap.parse_args()

    bus = can.Bus(interface=a.interface, channel=a.channel, bitrate=a.bitrate)
    try:
        while True:
            start = None
            wall = time.monotonic()
            n = 0
            for t, ident, ext, data in frames(a.csv):
                if start is None:
                    start = t
                delay = (t - start) / a.speed - (time.monotonic() - wall)
                if delay > 0:
                    time.sleep(delay)
                bus.send(can.Message(arbitration_id=ident, is_extended_id=ext, data=data))
                n += 1
            print(f"sent {n} frames")
            if not a.loop:
                break
    finally:
        bus.shutdown()


if __name__ == "__main__":
    main()
