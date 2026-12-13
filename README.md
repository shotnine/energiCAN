# energiCAN

<img src="Support/AppIcon.png" width="120" align="right" alt="energiCAN icon">

An unofficial iPhone and Android dashboard and toolkit for **Energica** electric motorcycles. It reads the
bike's CAN bus through a Bluetooth LE OBD dongle (built for the **Veepeak OBDCheck BLE+**, an
ELM327-compatible adapter) and works fully offline.

> [!WARNING]
> **Use at your own risk.** energiCAN is unofficial and is not made, endorsed or supported by
> Energica. It can send commands to your motorcycle that change charging, ride mode, regen and
> the clock. These are based on community research, not official documentation, and may behave
> differently on your bike. You are responsible for your bike, your safety and anyone around you.
> The authors accept no liability for damage, injury or warranty issues, and Energica may not
> support bikes that have been controlled by third-party tools. Don't operate the app while riding.
>
> Command features are off by default, ask for confirmation, and are logged.

## Features

**Ride screen** (swipe left for more pages; every page and indicator can be turned off)
- Large speed, with power (kW, regen in green) and live consumption side by side
- Ride mode and regen level, read live from the bike, and **switchable from the app** (opt-in)
- Throttle % and motor rpm in corners of your choice; turn signal and hazard arrows with a "signal still on?" nudge after a turn, a lane change or a set time (quiet while you're stopped or slowing to turn)
- GO / kickstand down / reverse / creep-forward indicators, each showing how fresh the reading is; a PLUGGED IN badge (and "kW charging") while a charge is running
- Optional disc-lock reminder at every key-on
- Range: the bike's estimate, or a conservative estimate based on your speed and recent riding
- Cell spread, lowest/highest cell, battery and motor temperatures
- **Trip page:** consumption graph, now/average consumption, torque, power, trip, since-charge and ride distances
- **Tilt page:** roll and pitch from the bike's attitude sensor, on a 3D bike you can turn

**Charge screen**
- AC/DC session, cable lock status, power, current and pack voltage. Tap power or current to switch between the battery (what goes into the pack), the charger output and the wall (what the bike draws from the socket)
- **Charge finish:** the app's estimate plus the bike's own estimate to 100 % (DC: 80 %), uncapped
- **Charging controls** (opt-in): set AC or DC current, set the charge limit, stop charging
- **Balance assist:** drop to a low current near the top so the pack can balance
- **Charge planner:** "100 % in 12 hours" with an optional balancing hour; works out the current and the timeline

**Battery %**
- If the app's battery % differs from your dash, tap the battery bar and step it to what the dash shows; the correction applies everywhere in the app
- **Hidden reserve** (experimental, Settings → Battery): for bikes where the gap to the dash grows as the battery empties
- Compare readings at several charge levels, and keep records of the highest and lowest cell spread

**Rides and ABRP**
- Record rides: distance from GPS; top speed and moving time from the bike's own speed; net energy, regen, Wh/km and charge used
- **ABRP live data** (opt-in): sends battery %, power, speed and (optionally) location to A Better Routeplanner with your own token and free API key, so route plans use the bike's real charge. A button on the Ride screen opens ABRP
- Battery alerts at levels you choose, optionally switching ride mode or regen

**Also**
- Charge gets its own tab; choose which screens sit in the tab bar and which move into Settings (the Sniffer lives there by default)
- **Live Activity** (iPhone) / ongoing notification (Android): range, charge and energy left on the Lock Screen and in the Dynamic Island, with a glowing turn-signal or hazard indicator. While charging it can switch to a charge view: battery % with a bar to the charge limit, charge power, and when it should finish (allowing for Balance assist)
- Optional one-row dash header, and a header that tucks itself away a few seconds after going live
- Sniffer with filters, byte-change highlighting, CSV recording and a signal editor
- Signal map import/export (`signals.json`) with a starter map for Energica
- Bike clock sync, ride history, AT terminal
- Fault codes: read-only, explained in plain words, with an offline lookup of 153 Energica codes
- Service history (optional, Settings): record services, repairs and software updates with date, odometer and notes; share as text or a CSV spreadsheet
- Your bike: on first launch, pick your model and year (the battery size follows) or enter the battery size yourself; or read the VIN from the bike when you first connect, or type it. Settings → Your bike shows the model, year and battery; the VIN itself is kept only if you turn that on
- km/mi and °C/°F (tap a reading to switch), first-launch unit choice
- **Siri** (iPhone, TestFlight build only): "Set the bike to Eco mode", "Set the bike regen to High", "Charge the bike to 80 percent", "Set the bike charging rate" ("energiCAN" works in place of "the bike", and any action can be a shortcut with your own name); same opt-ins and limits as the buttons
- **Demo mode**: a simulated bike, so you can explore everything without a dongle. Ride it with a virtual throttle and brake (power, consumption and range respond), tap beside the speed to work the turn signals, and drag the 3D bike to lean and pitch it

## Install

What's new: see the [changelog](CHANGELOG.md).


**iPhone, AltStore or SideStore (recommended):** add this source, then install energiCAN from it.
Updates show up in the app automatically.

```
https://raw.githubusercontent.com/shotnine/altstore/main/source.json
```

In AltStore or SideStore: **Browse → Sources → +**, paste the URL above. That's the shotnine source, with all of shotnine's apps. For energiCAN on its own, use `https://raw.githubusercontent.com/shotnine/energiCAN/main/altstore/source.json` instead.

> [!NOTE]
> The AltStore / SideStore source installs `energiCAN-<version>-no-widget.ipa`: the app without the
> Lock Screen Live Activity, whose widget extension needs a second app ID and made installs fail on
> free Apple IDs. Everything else is the same. For the Live Activity, use TestFlight or sideload the
> full `energiCAN-<version>.ipa`.

**iPhone, other sideloading:** download the latest `.ipa` from [Releases](../../releases) and
sideload it (for example with [xtool](https://github.com/xtool-org/xtool) or Sideloadly). With a
free Apple ID the app must be re-signed every 7 days.

Builds before 1.0.9 used a different bundle ID, so 1.0.9 installs as a separate app: set it up
again, then delete the old one.

**Android (10 or later):** download the latest `.apk` from [Releases](../../releases), open it and
allow installing from your browser or file manager when Android asks. Allow **Nearby devices**
when the app asks (on Android 10–11 this is the location permission; the app doesn't track you).

1. Plug the dongle into the bike's OBD port and turn the key on.
2. Open energiCAN and tap **Connect** (don't pair the dongle in the phone's Bluetooth settings).
3. The dashboard goes live automatically. No dongle yet? Tap **Connect** and pick a demo.

## Commands the app can send

Everything else is listen-only (`ATCSM1` silent monitoring). Each write is confirmed in the app
and logged to `Documents/charge-writes.log`.

| Action | Frames (11-bit, 500 kbit/s) | Gate |
|---|---|---|
| AC current | `0x120 9A FF <A> 00…`, then `0x121 1A FF <A> 01 <ceiling> 00 00 00` | Charging controls, live AC session |
| DC current | `0x120 98 FF <A> 00…`, then `0x121 18 FF <A> 01 <ceiling> 00 00 00` | Charging controls, live DC session |
| Stop charging | `0x120 96 FF 01 00…`, then `0x121 16 FF 01 00…` (the dash's two-press stop) | Charging controls |
| Charge limit | write `0x120 AC FF <pct>`; read `0x120 2C FF 00` → `0x121 2C FF <pct>` | Charging controls |
| Ride mode | `0x120 81 FF <map>` (0 Urban, 1 Sport, 2 Eco, 3 Rain) | Mode controls; parked unless allowed |
| Regen level | `0x120 82 FF <level>` (0 Off … 3 High) | Mode controls; parked unless allowed |
| Clock | `0x120 94 FF` + 5 bit-packed bytes of UTC | Settings button |

Mode changes are verified against the bike's own broadcast (`0x109`) afterwards.

## Signals read (beyond the starter map)

| What | Where |
|---|---|
| Ride mode / regen | `0x109` b6 / b7, bits 1–5 |
| Throttle % | `0x109` b0–1, LE, ×0.1 |
| Motor rpm | `0x104` bits 47–61, ×4 |
| Torque (delivered) | `0x02C` b2–3, LE signed, ×0.1 Nm |
| VCU substate (reverse `0x34`, creep `0x35`, riding `0x2B`, parked `0x3E`) | `0x101` b0 |
| Key on / Go / kickstand | `0x102` b1 bits 4 / 3 / 5 (1 = stand up) |
| Turn signal lamps (L / R) | `0x102` b2 bits 2 / 3 |
| Roll / pitch (0.1°, accelerometer only) | `0x102` b4–5 / b6–7, LE signed |
| Charge session, cable present / locked | `0x610` b7, b0 bits 3 / 4 |

## Starter signal map

`Sources/energiCAN/Resources/energica-starter-signals.json`: 34 signals on 16 CAN IDs (SOC/SOH,
pack V/A, cells, temperatures, energy, range, consumption, speed, odometer and more). All start
**unverified**; check each against your dash. Mostly confirmed on an Eva Ribelle; other models
probably share most frames.

Notes: pack current is sign-flipped so + means discharging; speed uses the ABS rear wheel
(`0x0A0`). The bus carries ~1300 frames/s, more than BLE can, so the dashboard rotates small
filter groups and revisits the important ones every second.

### Mapping more signals

1. Settings → Sniffer (or add it to the tab bar) → set a filter (e.g. `200` mask `700`) → Monitor.
2. Change one thing on the bike and watch which bytes light up.
3. Tap the ID → `+` next to the byte(s) → set length, endianness, scale, role.
4. Compare with the dash and mark it **Verified**. Export `signals.json` to share.

## Building from source (Linux)

Uses [xtool](https://github.com/xtool-org/xtool) and a Swift 6 toolchain (via swiftly). You need
an Xcode `.xip` from Apple to build the iOS SDK (`xtool setup`).

```sh
./build.sh          # bumps the version, builds a release IPA → xtool/energiCAN-<version>.ipa
./build.sh --same   # rebuild without bumping
./release.sh notes.md   # GitHub release with the IPA + no-widget IPA, update altstore/source.json
xtool dev           # build and install on a USB-connected iPhone
```

The bundle ID is `com.shotnine.energican` (in `xtool.yml`); if you build your own copy and xtool
says it's taken, change `bundleID` there.

### Android

Kotlin and Jetpack Compose, in `android/`. Needs JDK 17+ and the Android SDK (platform 36).

```sh
cd android
./gradlew testDebugUnitTest   # unit tests for the decoding, planner, trip and clock logic
./gradlew assembleRelease     # → app/build/outputs/apk/release/app-release.apk
```

Release builds are signed with the key named in `android/keystore.properties` (not in the repo:
`storeFile`, `storePassword`, `keyAlias`, `keyPassword`). Without that file they're signed with
your debug key.

```
Package.swift, xtool.yml, build.sh
Support/            Info.plist, icon.svg → AppIcon.png
Sources/energiCAN/
  BLE/              CoreBluetooth link, ELM327 driver (monitor, filters, transmit)
  Model/            signals, charging, ride modes, trip, range, planner, demo bike, clock
  Views/            SwiftUI screens
android/app/src/main/java/io/github/shotnine/energican/
  ble/              Android BLE link, ELM327 driver
  model/            the same models, ported to Kotlin
  ui/               Compose screens
```

## energiCAN Tracker (experimental hardware)

[`device/`](device/) holds the firmware for a battery-powered box that lives under the tank cover on the OBD port. It's built on a LilyGO T-SIM7080G-S3 (ESP32-S3 + LTE-M + GNSS) with a CAN transceiver.
- **Reports:** charging and location over mobile data to Traccar, with push notifications through ntfy.
- **Remote charging control:** current, balance assist, balance goal, the charge planner, charge limit and stop, all using the app's own command frames. The logic runs on the device, so it keeps working without signal.
- **Power:** it runs from its own 18650 cell, which charges only while the bike is on or charging.

See [device/README.md](device/README.md) for parts, wiring and setup. It hasn't been tested on a bike yet.

## Credits

- CAN layouts and command frames come from the research published by
  [cool-eva](https://github.com/danieltroger/cool-eva), plus the owner's own captures.
  Only facts (IDs, byte positions, scales, frame formats) were used; no code was copied.
- Built with [xtool](https://github.com/xtool-org/xtool).

## License

GPL-3.0. See [LICENSE](LICENSE).
