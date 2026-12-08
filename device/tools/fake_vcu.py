#!/usr/bin/env python3
"""A bench stand-in for an Energica on charge, for testing the tracker without the bike.

It broadcasts a charging bike (0x610 session, 0x200 battery, 0x203 cells, 0x10A, 0x412)
and answers the tracker's commands on 0x120 the way energiCAN's demo VCU does
(Model/DemoBus.swift): set AC/DC current, stop, read/set the charge limit.

    pip install python-can
    python3 fake_vcu.py --channel /dev/ttyACM0                 # AC charge from 40 %
    python3 fake_vcu.py --dc --soc 75 --rate 60                # DC, 60x faster

Every command is printed, so you can watch balance assist and the planner act.
GPL-3.0, part of energiCAN.
"""
import argparse
import time

import can


class Bike:
    def __init__(self, a):
        self.dc = a.dc
        self.soc = float(a.soc)
        self.capacity = 21.5
        self.ac_amps, self.ac_ceiling = 15, 15
        self.dc_amps, self.dc_max = 100, 100
        self.limit = a.limit
        self.plugged = True
        self.cells_spread = 40.0  # mV, shrinks near the top as the BMS balances

    # --- broadcast -------------------------------------------------------
    def charging(self):
        return self.plugged and self.soc < self.limit

    def pack_amps(self):
        if not self.charging():
            return 0.0
        if self.dc:
            return float(self.dc_amps)
        return self.ac_amps * 230 * 0.9 / 330  # mains amps -> pack amps

    def step(self, dt_h):
        amps = self.pack_amps()
        self.soc = min(100.0, self.soc + amps * 330 / 1000 * dt_h / self.capacity * 100)
        if self.soc > 80 and amps < 5:
            self.cells_spread = max(8.0, self.cells_spread - 30 * dt_h)

    def frames(self):
        out = []
        session = (0x23 if self.dc else 0x02) if self.charging() else 0x00
        flags = (0x08 | 0x10) if self.plugged else 0x00
        out.append((0x610, [flags, 0, 0, 0, 0xF1, 0, 0, session]))
        v = int(330 * 10)
        a = int(-self.pack_amps() * 10) & 0xFFFF
        out.append((0x200, [20, int(self.soc), 0, 25, v >> 8, v & 0xFF, a >> 8, a & 0xFF]))
        cmin = 4000 - int(self.cells_spread)
        out.append((0x203, [0x0F, 0x80, 3, 7, cmin >> 8, cmin & 0xFF, 4000 >> 8, 4000 & 0xFF]))
        e = int(self.soc / 100 * self.capacity / 0.002) & 0x7FFF
        out.append((0x10A, [0, 0, 0, e & 0xFF, e >> 8, 0, 0, min(255, self.ac_amps * 7)]))
        rng = int(self.soc * 2.5)
        out.append((0x412, [0, 0, rng & 0xFF, rng >> 8, 0, 0, 0, 0]))
        if self.dc:
            out.append((0x625, [0, 0x01, self.dc_max, 0xFF, 0, 0, 0, 0]))
        return out

    # --- commands ------------------------------------------------------------
    def handle(self, d):
        op, val = d[0], d[2]
        if op == 0x9A and self.plugged and not self.dc:
            self.ac_amps = min(val, self.ac_ceiling)
            print(f"  -> AC current {self.ac_amps} A")
            return [0x1A, 0xFF, self.ac_amps, 1, self.ac_ceiling, 0, 0, 0]
        if op == 0x98 and self.plugged and self.dc:
            self.dc_amps = min(val, self.dc_max)
            print(f"  -> DC current {self.dc_amps} A")
            return [0x18, 0xFF, self.dc_amps, 1, self.dc_max, 0, 0, 0]
        if op == 0x96:
            self.plugged = False
            print("  -> charge stopped")
            return None
        if op == 0xAC:
            self.limit = min(val, 100)
            print(f"  -> charge limit {self.limit} %")
            return [0x2C, 0xFF, self.limit, 0, 0, 0, 0, 0]
        if op == 0x2C:
            return [0x2C, 0xFF, self.limit, 0, 0, 0, 0, 0]
        return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--interface", default="slcan")
    ap.add_argument("--channel", default="/dev/ttyACM0")
    ap.add_argument("--dc", action="store_true")
    ap.add_argument("--soc", type=float, default=40)
    ap.add_argument("--limit", type=int, default=100)
    ap.add_argument("--rate", type=float, default=1.0, help="simulated time multiplier")
    a = ap.parse_args()

    bike = Bike(a)
    bus = can.Bus(interface=a.interface, channel=a.channel, bitrate=500000)
    last_tx, last_print = 0.0, 0.0
    try:
        while True:
            msg = bus.recv(timeout=0.05)
            if msg and msg.arbitration_id == 0x120 and not msg.is_extended_id and len(msg.data) == 8:
                print(f"RX 120 {msg.data.hex(' ').upper()}")
                reply = bike.handle(list(msg.data))
                if reply:
                    bus.send(can.Message(arbitration_id=0x121, is_extended_id=False, data=reply))
            now = time.monotonic()
            if now - last_tx >= 0.5:
                bike.step((now - last_tx) / 3600 * a.rate if last_tx else 0)
                last_tx = now
                for ident, data in bike.frames():
                    bus.send(can.Message(arbitration_id=ident, is_extended_id=False, data=data))
            if now - last_print >= 10:
                last_print = now
                print(f"soc {bike.soc:5.1f} %  pack {bike.pack_amps():5.1f} A  spread {bike.cells_spread:4.0f} mV  "
                      f"{'charging' if bike.charging() else 'not charging'}")
    except KeyboardInterrupt:
        pass
    finally:
        bus.shutdown()


if __name__ == "__main__":
    main()
