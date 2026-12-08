# energiCAN Tracker

A small battery-powered box that lives under the Energica's tank cover, plugs into the
OBD port, and reports the bike's charging and location over LTE-M. It can also run the
same charging features as the energiCAN app remotely:
- set the AC/DC current;
- balance assist (drop the current at a chosen %);
- balance goal;
- the charge planner ("100 % by 07:00");
- charge limit;
- stop charging.

The charge logic runs **on the device**, so assist, goal and planner keep working when the
garage has no signal. Your phone only changes settings and sends one-off commands.

> **Status:** the firmware builds and the charge logic passes 29 unit tests on a PC.
> It hasn't run on hardware or on a bike yet. Follow the phases below and keep
> `ALLOW_CHARGE_CONTROL 0` until the monitor-only phase checks out.

## How it behaves

| Bike | Tracker |
|---|---|
| **Key on / riding** | Reads CAN and reports every `ridingSec` (30 s): position, speed, SoC, range, energy, odometer. |
| **Charging** (AC or DC) | Reports every `chargingSec` (120 s): SoC, kW, set current, ETA and finish time, cable lock, cell spread, assist/goal/plan status. Takes commands instantly. Sends notifications for: charge started/ended, assist applied, goal reached, plan applied/failed, cable unplugged. |
| **Off** | Deep sleep. Wakes every `parkedMin` (6 h) to report its position. |
| **Moved while off** | Waits 30 s for the key, then sends **"Bike moved while parked!"** and reports every 2 min until the bike has been still for 5 min. |

**Power:**
- The tracker runs from its own 18650 cell.
- The cell **charges only while bike power is present** (key on or bike charging), and only between 0 and 45 °C (NTC on the cell).
- With the key off, the tracker draws nothing from the bike.

## Parts (about $100–150)

| Part | Notes |
|---|---|
| LilyGO **T-SIM7080G-S3** + LTE and GNSS antennas | ESP32-S3, SIM7080G (LTE-M/NB-IoT + GNSS), AXP2101 power chip, 18650 holder |
| SN65HVD230 3.3 V CAN transceiver board | Remove its 120 Ω terminator (the bike's bus is already terminated) |
| MCP1700-3.3 (or AMS1117-3.3) LDO | Powers the transceiver from the bike-side 5 V |
| 18650 cell, protected, 3000–3500 mAh | Samsung 35E / Molicel P28A class |
| 10 kΩ B3950 NTC | Taped to the cell, wired to the AXP2101 **TS** pin |
| LIS3DH accelerometer board | Address 0x18 (SDO to GND) |
| 12 V → 5 V buck converter, ≥ 1 A | Must survive 16 V input; feeds the board's 5 V pad |
| 1 A inline fuse, SMBJ18A TVS diode | On the 12 V input |
| Bike-on switch: P-MOSFET high-side switch + µA comparator/supervisor | Turns the buck on only above about 13.2 V (key on or charging); see Phase 0 |
| OBD-II Y-splitter + OBD pigtail | Shares the port with the Bluetooth dongle |
| IP67 box, about 120×65×40 mm | Foam, Velcro, strain relief. Antennas against the plastic, not under carbon or metal |
| IoT SIM with LTE-M | See **Data use** below |
| Bench only: CANable 2 (USB-CAN) | Plays the bike with `tools/fake_vcu.py` |

## Wiring

```
OBD pin 16 (12 V) ─ fuse ─ TVS ─ bike-on switch ─ buck 5 V ─► board 5 V pad (VBUS)
                                                        └───► 3.3 V LDO ─► SN65HVD230 VCC*
OBD pin 4/5 (GND) ─────────────────────────────────────► board GND, transceiver GND
OBD pin 6 (CAN-H) ─► SN65HVD230 CANH
OBD pin 14 (CAN-L) ─► SN65HVD230 CANL
SN65HVD230 D (TX) ◄─ GPIO 11        SN65HVD230 R (RX) ─► GPIO 10
LIS3DH SDA/SCL ─ board I2C (GPIO 15 / 7), 3.3 V   LIS3DH INT1 ─► GPIO 9
NTC ─ AXP2101 TS pad and GND
```
\* Powering the transceiver from the bike side means it's dead when the bike is off,
so the tracker can never disturb a sleeping bike.

The board's 5 V input feeds the AXP2101's VBUS. VBUS present means "bike power". It
charges the cell, and the chip's IRQ (GPIO 6) wakes the ESP32 when it appears.

The pin choices live in `include/config.h`. Without a camera, every header GPIO on the
board is free (GPIO 35–37 belong to the PSRAM).

## Phase 0: measure the bike first

With a multimeter on OBD pin 16, note the voltage key off, key on, AC charging and DC charging.
- **Expected:** about 12.5 V off, 13.5–14.4 V on or charging. Set the bike-on switch threshold between the two (about 13.2 V).
- **If pin 16 is dead with the key off:** it's already switched and you can skip the switch.

## Software setup

### 1. Traccar (map, history, settings)
1. Run Traccar on a small VPS (Docker: `traccar/traccar`), behind Caddy for TLS:
   ```
   track.example.com {
       handle_path /osmand/* {
           reverse_proxy localhost:5055
       }
       reverse_proxy localhost:8082
   }
   ```
2. Add a device whose **Identifier** is `DEVICE_ID`.
3. Create a second user that can see only this device. Under that user, **Settings → Preferences → Token**, generate a token and put it in `TRACCAR_TOKEN`.
4. Settings are **device attributes** (Device → Attributes). The tracker re-reads them with each report and at most every 5 minutes:

| Attribute | Default | Meaning |
|---|---|---|
| `chargeControl` | false | Allow charge commands (the firmware must also be built with `ALLOW_CHARGE_CONTROL 1`) |
| `assistEnabled` | false | Balance assist |
| `assistPct` | 80 | At this %, lower the current… |
| `assistAcA` / `assistDcA` | 4 / 20 | …to this AC / DC current |
| `goalEnabled` | false | Balance goal |
| `goalMv` | 20 | Cell spread to reach (5–50 mV), held for 2 min above `assistPct` |
| `stopAtGoal` | false | Stop charging when the goal is reached |
| `planReadyBy` | off | `"07:00"`: plan every charge to finish by then (`"off"` to disable) |
| `planFinal` | 100 | Plan target %, and the charge limit the plan sets |
| `planBalanceHour` | false | Add an hour at the top for balancing |
| `planWindowH` | 14 | Skip the plan when the ready time is further away (a daytime top-up) |
| `capacityKWh` | 21.5 | Usable pack energy, for the planner and ETA |
| `ridingSec` / `chargingSec` / `parkedMin` | 30 / 120 / 360 | Report intervals |

5. **What reports contain.** Each report sends these values as attributes:
   - `soc`, `range`, `energy`, `packV`, `packA`, `kW`
   - `setA`, `chargeSession`, `cableLocked`, `limit`
   - `etaMin`, `etaAt`, `spreadMv`, `cellMin`, `cellMax`, `battTemp`
   - `assist`, `goal`, `plan`, `lastCmd`
   - `batt` and `cellTemp`, which are the tracker's own cell
   - `ignition`, `alarm` (`movement`, `lowBattery`)

   Traccar can show these values and raise notifications from them.

### 2. ntfy (notifications and commands)
1. Install the **ntfy** app (iOS / Android) and subscribe to `NTFY_TOPIC`. Notifications arrive there.
2. Also subscribe to `NTFY_CMD_TOPIC`. Use the app's **publish** button there to send commands:

| Command | Does |
|---|---|
| `set 6` (or `6a`) | Set the charge current to 6 A (AC or DC, whichever is charging) |
| `stop` | Stop charging |
| `limit 90` | Set the bike's charge limit (50–100 %) |
| `plan 07:00` | Plan this charge (or the next, if sent up to 12 h before plugging in) to be done by 07:00 |
| `plan off` | No plan for this charge |
| `status` | Reply with SoC, kW, current and ETA |

The tracker replies to each command on `NTFY_TOPIC`.
- **Expiry:** commands older than 10 minutes are ignored (`plan` lasts 12 hours), so a command queued while the bike had no signal can't fire hours later.
- **Topic names:** anyone who knows a topic name on ntfy.sh can post to it. Use long random names (`openssl rand -hex 12`), or self-host ntfy with an access token (`NTFY_TOKEN`).

### 3. Build and flash
```sh
python3 -m venv ~/.local/share/pio-venv && ~/.local/share/pio-venv/bin/pip install platformio
cd device
cp include/config.example.h include/config.h     # fill in APN, URLs, token, topics
~/.local/share/pio-venv/bin/pio test -e native   # unit tests, no hardware
~/.local/share/pio-venv/bin/pio run -e tracker -t upload
~/.local/share/pio-venv/bin/pio device monitor
```

## Bench testing (no bike)
- `tools/fake_vcu.py`:
  - plays an Energica on AC (or `--dc`) charge through a CANable;
  - answers commands the way energiCAN's demo VCU does;
  - prints every command it receives.

  Run it at `--rate 60` to watch balance assist fire at 80 %, the goal trip, or a plan set the current.
- `tools/replay.py <can-….csv>` replays a recording from the energiCAN Sniffer. The tracker should show the values energiCAN showed.

## Safety
- **Two switches:** `ALLOW_CHARGE_CONTROL` in the firmware, plus `chargeControl` in Traccar. With the first at 0, the code that switches the CAN controller out of listen-only never runs.
- **Charge sessions only:** the tracker sends nothing unless the bike reports an active charge session. It never sends while riding.
- **Same commands as the app:** these are the frames energiCAN's Charging tab sends, with the same limit checks:
  - AC 1 A up to the bike's ceiling (15 A until the bike says otherwise);
  - DC 1 A up to the 0x625 ceiling;
  - charge limit 50–100 %.

  Balance assist and the planner retry an unacknowledged send at most 3 times, 30 s apart.
- **Listen-only otherwise:** the CAN controller doesn't even ACK frames, and it returns to listen-only straight after each command.
- **No bus power when off:** the transceiver is powered from the bike side, so it's unpowered when the bike is off.

These are reverse-engineered commands, not an Energica interface. Use at your own risk.

## Data use
These figures are estimates; check your SIM's usage page after the first week. With TLS and keep-alive connections:

| Activity | Data |
|---|---|
| A report | About 1 kB |
| A TLS handshake | About 5 kB |
| A 6 h AC charge at 2-minute reports | About 250 kB |
| An hour of riding at 30 s | 150–600 kB (GNSS can drop the connection between fixes) |
| Parked heartbeats every 6 h | About 1 MB a month |

**Expect 5–15 MB a month.**
- 1NCE's 500 MB / 10 years allows about 4 MB a month, so it's too small at these settings. Use a plan with ≥ 20 MB a month, or raise the intervals.
- Plain `http://` URLs cut the overhead a lot, but they send location in the clear.

## Layout
```
lib/energicore/   decoding, charge control, planner, settings: plain C++, unit-tested
src/              ESP32 side: CAN task, modem/GNSS, AXP2101, LIS3DH, HTTP/ntfy, main state machine
test/test_core/   29 native tests (fake VCU included)
tools/            replay.py, fake_vcu.py
```
