# Changelog

Every energiCAN release, newest first. Downloads are on the [releases page](https://github.com/shotnine/energiCAN/releases). Versions not listed here (1.0.4–1.0.6, 1.0.11, 1.0.22, 1.0.26, 1.0.28) were test or TestFlight-only builds.

## 1.0.31 (2026-12-13)

energiCAN 1.0.31 (61), iOS and Android: turn signal clicks that only sound when you've left the signal on.

**New**
- Settings → Turn signals → Click: "Only when left on". The clicks stay silent while you wait at a light, turn or change lanes, and start only once you're riding with the signal still on: left on while riding steadily, or still on after a finished turn or lane change. The clicking itself is the reminder. Stopping resets everything, and slowing down holds it off, so waiting in a turn lane stays quiet.
- "Use the bike's lean angle" (on by default): leaning into a turn towards the signal counts as a turn even without the phone's gyro, and nothing counts as forgotten while the bike is still leaned over.

**Changed**
- The turn-finished and lane-change-finished beeps now only sound when their own alarm is turned on.

The lean angle comes from the bike's tilt sensor, which may read close to 0° in a steady turn. If the Tilt page doesn't show your lean in corners, turn detection still works through the phone's motion sensors.

## 1.0.30 (2026-12-13)

energiCAN 1.0.30 (60), iOS and Android: fixes from a tester's first rides and charges.

**Fixed**
- Rides: top speed and average moving speed were wrong when the phone gave no GPS speed (for example 7 km/h top speed and 6390 km/h average). Both now come from the bike's own speed while the app is live; GPS is only a fallback. Stops no longer count as moving time. Older rides with an impossible average show "–".
- Dash while charging: plugging in no longer makes the Ride screen look like the bike is on. It shows a green "PLUGGED IN · AC CHARGING" badge, and the power reads "kW charging" instead of "kW regen".

**Changed**
- Charge screen: the Current tile follows the Battery / Charger / Wall choice (tap either tile). "Into battery" is the current going into the pack, which is lower than the wall setting (6 A from the wall is about 4.3 A into the battery). "Wall A" shows what the bike measures from the wall.

**New (experimental)**
- Settings → Battery → Hidden reserve. If the gap between the app and your dash grows as the battery empties (for example 1 % apart when full, 3 % at 40 %), try 5 %. Set it first, then use the correction for any gap that's left.

## 1.0.29 (2026-12-13)

energiCAN 1.0.29 (59), iOS and Android: bike setup on first launch, a Your bike page with your VIN, and a service history.

**New in this version**
- Your bike: on first launch, pick your model and year and the battery size follows, or enter the battery size yourself. Or let the app read the VIN from the bike the first time you connect, or type the VIN. You can change it later in Settings → Your bike. This keeps charge times, range and ABRP right from the start.
- Read the VIN from the bike over the dongle (key on), or type it. The app decodes the maker, model and model year and offers the matching battery size. The VIN itself is saved only if you turn on "Keep the VIN in energiCAN", and only on your phone.
- Service history (Settings → Service history): log what was done, when, at what distance and where. Share it as text or a CSV file, with the VIN included only if you choose.

**Changed**
- Settings → Battery size is now Settings → Your bike, with model and year pickers above the battery packs.

(1.0.28 build 58 was a TestFlight-only build with an earlier version of the bike setup.)

Reading the VIN hasn't been tested on a bike yet: if it fails, type the VIN instead.

## 1.0.27 (2026-12-13)

energiCAN 1.0.27 (57), iOS and Android: Siri commands (iPhone), a turn signal alarm after lane changes, and smoother scrolling.

**New in this version**
- Siri (iPhone, TestFlight build only): "Set the bike to Eco mode", "Set the bike regen to High", "Charge the bike to 80 percent" (50 to 100 % in steps of 5) and "Set the bike charging rate" (Siri asks for the amps and checks before sending). "energiCAN" works in place of "the bike". For your own words, tap Shortcuts in Settings → Siri, make a shortcut from one of the actions and name it whatever you like. The same rules apply as for the buttons: the controls must be turned on in Settings, the app must be live with the bike, and modes only change while stopped unless you allow it. Sideloaded builds, including AltStore and SideStore, can't register Siri commands with iOS.
- Turn signals: a new, optional "Alarm when the lane change is finished" (Settings → Turn signals). After you move over about a lane above 30 km/h, if the signal is still on a few seconds later, the alarm sounds. It uses the phone's motion sensors and the bike's speed. It's an estimate: a gentle lane change, or one on a bend, can be missed. The phone must be mounted on the bike.

**Changed**
- The "signal left on" reminder starts over when you stop and pauses while you slow down, so waiting at a light to turn no longer sets it off.
- The turn and lane alarms add up every gyro reading instead of sampling five a second, so they're steadier.

**Fixed**
- Scrolling was choppy, most of all in Settings, even with nothing connected (iPhone). The app redrew whole screens several times a second; now it only redraws what changed.

(1.0.26 build 56 was a TestFlight-only build with an earlier version of the Siri commands.)

The lane change alarm and the Siri commands haven't been tested on a bike yet.

## 1.0.25 (2026-12-12)

energiCAN 1.0.25 (55), iOS and Android: fault code lookup, battery size from your VIN, and easier matching to your dash.

**New in this version**
- Fault codes in plain words: Diagnostics → Look up a fault code lists 153 Energica codes and works without the bike. Codes read from the bike now show their meaning too. The list comes from Energica's 2022 documentation, so newer models such as the Experia may have codes that aren't in it.
- Battery size from your VIN: type the VIN under Settings → Battery → Battery size to see the model and year and set the right battery size. Only the model and year are kept, not the VIN.
- Battery % doesn't match your dash? Tap the battery on the Dash or Charge screen and press − or + until it does. The correction is also in Settings → Battery.
- Landscape has its own layout: hold any block to move, hide or switch its side, without changing portrait. The battery now sits at the bottom right by default.

(1.0.24 build 54 has the same changes; 1.0.25 only renumbers it for TestFlight.)

**Fixed**
- Long fault code lists could be misread and show the wrong codes.
- If the bike didn't answer a fault code request, the app said there were no codes. It now says there was no answer.

**Earlier in 1.0.24**
- Battery size (Settings → Battery): pick your bike (Experia 22.5 kWh, + and RS models 21.5 kWh, small pack 13.4 kWh) or set the capacity by hand. It's used for charge times and ABRP, and for energy left and range when the bike doesn't send its own figure. It doesn't change the battery %; if that differs from the dash, match it as described above. Charge figures for packs other than 21.5 kWh are scaled estimates.
- Landscape: on Dash and Charge one slim bar replaces the title and tab bars. Ride mode, speed and power stay put on the left; everything else scrolls on the right.

**ABRP**
- ABRP button at the top left of the dashboard once ABRP live data is set up (Settings → ABRP; can be hidden).
- Optional "Open ABRP when connected" (off by default): switches to ABRP once per connection, a few seconds after the bike goes live, but not while it's plugged in.
- Demo data still isn't sent to ABRP by default. New option, Send demo data too (Settings → ABRP), sends a running demo's numbers so you can try ABRP without the bike. They replace the real charge level in ABRP until the bike sends again.

**Running in the background**
- When another app is on screen, the app's refresh now runs whenever data arrives from the bike, so ABRP uploads, alerts and the Live Activity keep going.
- A ride you started keeps recording GPS in the background (iOS shows the blue location pill).
- Bluetooth state restoration: if iOS closes energiCAN to free memory while connected, it relaunches it in the background and picks the dongle link back up. This doesn't happen after you swipe the app away.
- Less work in the background (the sniffer list isn't rebuilt).

**Android**: a foreground service ("Connected to the bike" notification, which the range notification replaces when it's on) keeps the dongle link, ABRP uploads and a recorded ride's GPS going while another app is on screen. It runs from connecting until you disconnect or exit.

The new fault code reader hasn't been tested on a bike yet.

## 1.0.24 (2026-12-11)

energiCAN 1.0.24 (54), iOS and Android: fault code lookup, battery size from your VIN, and easier matching to your dash.

**New in this build**
- Fault codes in plain words: Diagnostics → Look up a fault code lists 153 Energica codes and works without the bike. Codes read from the bike now show their meaning too. The list comes from Energica's 2022 documentation, so newer models such as the Experia may have codes that aren't in it.
- Battery size from your VIN: type the VIN under Settings → Battery → Battery size to see the model and year and set the right battery size. Only the model and year are kept, not the VIN.
- Battery % doesn't match your dash? Tap the battery on the Dash or Charge screen and press − or + until it does. The correction is also in Settings → Battery.
- Landscape has its own layout: hold any block to move, hide or switch its side, without changing portrait. The battery now sits at the bottom right by default.

**Fixed**
- Long fault code lists could be misread and show the wrong codes.
- If the bike didn't answer a fault code request, the app said there were no codes. It now says there was no answer.

**Earlier in 1.0.24**
- Battery size (Settings → Battery): pick your bike (Experia 22.5 kWh, + and RS models 21.5 kWh, small pack 13.4 kWh) or set the capacity by hand. It's used for charge times and ABRP, and for energy left and range when the bike doesn't send its own figure. It doesn't change the battery %; if that differs from the dash, match it as described above. Charge figures for packs other than 21.5 kWh are scaled estimates.
- Landscape: on Dash and Charge one slim bar replaces the title and tab bars. Ride mode, speed and power stay put on the left; everything else scrolls on the right.

**ABRP**
- ABRP button at the top left of the dashboard once ABRP live data is set up (Settings → ABRP; can be hidden).
- Optional "Open ABRP when connected" (off by default): switches to ABRP once per connection, a few seconds after the bike goes live, but not while it's plugged in.
- Demo data still isn't sent to ABRP by default. New option, Send demo data too (Settings → ABRP), sends a running demo's numbers so you can try ABRP without the bike. They replace the real charge level in ABRP until the bike sends again.

**Running in the background**
- When another app is on screen, the app's refresh now runs whenever data arrives from the bike, so ABRP uploads, alerts and the Live Activity keep going.
- A ride you started keeps recording GPS in the background (iOS shows the blue location pill).
- Bluetooth state restoration: if iOS closes energiCAN to free memory while connected, it relaunches it in the background and picks the dongle link back up. This doesn't happen after you swipe the app away.
- Less work in the background (the sniffer list isn't rebuilt).

**Android**: a foreground service ("Connected to the bike" notification, which the range notification replaces when it's on) keeps the dongle link, ABRP uploads and a recorded ride's GPS going while another app is on screen. It runs from connecting until you disconnect or exit.

The new fault code reader hasn't been tested on a bike yet.

## 1.0.23 (2026-12-10)

- **ABRP live data** (Settings → Data → ABRP live data): sends the bike's charge level, power, speed, charging/DC/parked state, pack voltage and current, battery temperature, odometer, range and energy left to A Better Route Planner every 5 seconds while connected, so ABRP plans with the bike's real state of charge.
  1. In ABRP: your vehicle's settings → Live data → Generic → copy the token, paste it in energiCAN.
  2. Get a free telemetry API key on the ABRP website (API keys → Telemetry; link in the app) and paste it too.
  - Optional: include the phone's location (while the app is in use) and an ABRP car model code.
  - "Show what would be sent" previews the data; "Send one point now" tests the setup. Demo data is never sent.
- Android: same feature (the app now has the Internet permission, used only for ABRP live data).
- Build 44: Settings now starts with Connection, Ride modes, Charging, Data and ABRP.
- Build 45:
  - ABRP token and API key lock once saved (shown as ••••last 4). Tap Edit to change; a different value asks before replacing.
  - Cell spread logs (Settings → Data): "Log highest cell spread" (on) and the new "Log lowest cell spread" (off; lowest at rest, best and per day). The card is now "Cell spread records".
  - "Show last charge estimate" (Settings → Charging), off by default.

- Build 46:
  - **SOC offset** (Settings → Battery %): the battery's own SOC can read 1–2 % above the dash. Set an offset (−10 to +10 %) and the app's battery bar, Live Activity, alerts, charge estimates and ride stats use it.
  - **Check against the dash**: shows the battery's value next to the app's, lets you enter what the dash shows, sets the offset in one tap, and keeps readings at different charge levels to check the gap is constant. Also from holding the battery bar on the ride screen.
  - **Landscape** (Settings → Screen): Portrait, Turn with phone, or Landscape. The ride screen splits into 1–3 columns in landscape (2 by default).
  - **ABRP**: new "Send SOC with offset" option; off sends the battery's own value as before.

## 1.0.21 (2026-12-09)

- Charge finish card: shows the bike's own estimate ("Bike's estimate to 100 %", DC: to 80 %), without the dash's 9 h 59 min cap. It matches the dash within a couple of minutes on AC (energy ÷ wall power). Hold the card → "Match the dash…" fine-tunes it.
- Charge power cycles Battery → Charger → Wall.
- Last charge estimate also keeps the other rate (current vs average) and the bike's estimate. Tap it to switch rates, hold to clear.
- Charge controls enable within a few seconds of connecting or plugging in (previously up to about a minute). No effect on refresh rates while riding.
- All signals: no longer jumps between Ride and Charge during a snapshot or while open.
- Charge planner: "Slow down near the top" is now optional.
- Turn signal clicks can start only after the signal has been on a set time (Settings).
- 3D bike: two fingers turn the view (twist on iPhone; twist or slide on Android) without changing lean or pitch.
- The safety notice now shows at every launch until you turn that off on the notice.

## 1.0.20 (2026-12-09)

- All signals → Export snapshot: saves a date- and time-stamped file with every signal, the app's charge figures and the latest raw frame of every CAN ID, then opens the share sheet. "With full bus scan" (~30 s) also sweeps every CAN ID the app normally ignores. Handy for comparing with the dash.

## 1.0.19 (2026-12-09)

- Exit energiCAN button (connect sheet and bottom of Settings): disconnects, ends the Live Activity and closes the app. A Live Activity left behind when the app is swiped away is now cleared.
- Charge ETA and planner use the energy a charge really takes, about 19.9 kWh for 0–100 % (adjustable in the planner as "Charge energy"), so the finish time now lines up with the dash. Battery capacity is still used for range.

## 1.0.18 (2026-12-09)

- Charge screen: tap the power figure to switch between Battery (power into the pack) and Charger (the onboard charger's output, AC only). Two decimals now.
- Charge finish card: tap it to base the estimate on the current rate or on the average since the charge started. The other estimate is shown underneath. The Live Activity, Android notification and saved estimate follow your choice.

## 1.0.17 (2026-12-09)

- Charge finish card reacts faster: charge power is now averaged over about 15 s instead of a minute, and it jumps to the new value right after a current change.

## 1.0.16 (2026-12-09)

- Charge screen: new "Charge finish" card with the estimated time the charge reaches its target.
- The last estimate is saved automatically. It stays after you disconnect, close the app or ride away, shown as "Last charge estimate" with when it was made, the SOC then and AC/DC power. Hold the card to clear it. Demo mode doesn't overwrite it.

## 1.0.15 (2026-12-08)

**New in 1.0.15**

- **Charge progress in the Live Activity.** While the bike is charging, the Lock Screen and Dynamic Island switch to a charge view: battery %, a bar to the charge limit, the charge power, and when the charge should be done, with a countdown. The finish time allows for Balance assist's slower stage above its trigger %. It can be turned off in Settings → Live Activity → Charge progress while charging.
- **Android:** while charging, the range notification shows "⚡ Charging 38 % → 100 %" with a progress bar, and the finish time, time left and charge power when expanded.

**Which IPA?**
- `energiCAN-1.0.15.ipa` includes the Live Activity widget. With a free Apple ID it uses one more app ID. With a paid certificate in Feather, the provisioning profile must cover the widget too (a wildcard App ID).
- `energiCAN-1.0.15-no-widget.ipa` is the same app without the widget, so there's no Live Activity. Use it if your signer refuses the version with the widget.
- `energiCAN-1.0.15.apk` is the Android app.
- Also on TestFlight.

## 1.0.14 (2026-12-07)

**New in 1.0.14**

- **Live Activity in the AltStore build.** Range, charge and energy left now show on the Lock Screen and in the Dynamic Island. Until now the AltStore build couldn't include it. Turn it on in Settings → Live Activity → Range on Lock Screen, and make sure Live Activities are allowed for energiCAN in iPhone Settings.
- **Turn signals in the Live Activity.** A glowing orange arrow appears on the side that's signalling, and hazards light both sides (the triangle in the minimal view). It fades in and out as the signal changes. iOS doesn't let Live Activities blink. You can turn it off in Settings → Live Activity.
- **Android:** the range notification shows "◀ Left", "Right ▶" or "⚠ Hazards" while a signal is on.

If you sign with a free Apple ID, the widget uses one more app ID. If AltStore offers to remove app extensions, keep them, or the Live Activity won't appear.

## 1.0.13 (2026-12-07)

**Fixed in 1.0.13**

- Dragging the 3D bike on the tilt page no longer swipes to another ride page. This covers leaning it in the demo and turning the view when live. Swiping elsewhere on the page still changes pages.

Android APK attached as well.

## 1.0.12 (2026-12-07)

**New in 1.0.12 (includes 1.0.11)**

- **Motor rpm on the speedometer**, in a corner of your choice (Settings → Ride screen).
- **Charge has its own tab.** The app switches to it when the bike is plugged in and back to Dash when unplugged.
- **Choose your tabs** (Settings → Tab bar). Screens you turn off are listed at the top of Settings. The Sniffer is there by default.
- **Dash header options:** put Ride/Charge and the live/demo button on one row, and/or hide the header a few seconds after going live so more of the dash fits. Tap the arrow at the top left to bring it back.
- **Demo from the Connect screen:** pick Riding, AC charging or DC fast charging there.
- **Demo throttle and brake** (from 1.0.11): ride the demo bike yourself. Speed, power, consumption and range respond, and ride mode and regen change how it behaves. Tap beside the speed to work the turn signals, or use hazards.
- **3D bike on the tilt page** (from 1.0.11): follows your bike's lean and pitch. In the demo, drag it to lean and pitch it. Turn it off in Settings → Ride screen.

Android APK attached as well.

## 1.0.10 (2026-12-06)

- Smoother scrolling: holding a block now opens a menu (Rearrange screen, Hide, speed source, tile width) instead of a hold gesture that fought with scrolling.
- The turn-signal edge flash is now limited to the speed readout.
- Pinned signals can be full, half, third or quarter width and share rows. Set this from the hold menu or while rearranging. New tiles are half width.



**Android:** `energiCAN-1.0.10.apk` brings all of the above to Android (the Live Activity is an ongoing range notification there).

## 1.0.9 (2026-12-06)

- New bundle ID com.shotnine.energican. This installs as a new app next to older energiCAN builds: set your settings up again, then delete the old one.
- Now available as an AltStore / SideStore source: https://raw.githubusercontent.com/shotnine/energiCAN/main/altstore/source.json
- Same features as 1.0.8: rearrangeable ride screen (hold any block), turn-signal sounds and alarms, trip counters with reminders, battery alerts, cell-spread records and goal, range at set speeds, idle reminder.

## 1.0.8 (2026-12-06)

**New in 1.0.8**
- Hold any block on the ride screen to rearrange it: drag, or use the arrows. Every block can be moved or hidden, including mode buttons, indicators and speed, and each pinned signal is its own block.
- Newly pinned signals and new features appear at the bottom.
- The speed source can be picked while rearranging, or in Settings.

---

iPhone build (IPA). The Android APK is still 1.0.3 — these features aren't ported yet.

**Riding**
- Speed and turn signals now update together, about 3× more often. Hold the speed to choose its source: speedometer, rear wheel, front wheel or GPS.
- Turn signals: flashing arrows, optional screen-edge flash, clicking sound, left-on alert (visual and/or sound), alarm when the turn is finished but the signal is still on (phone gyro).
- Trip counters page: as many named counters as you like (Trip A/B, chain, tyres…) from the odometer, with reminders every N km.
- Range at three set speeds.
- Battery alerts at chosen %, optionally switching ride mode and/or regen.
- Parked-and-idle countdown in place of the speed, then a reminder to turn the bike off.
- Rearrange or hide ride-screen blocks and swipe pages; pin any signal from All signals to the ride screen.
- Highest cell spread records (at rest, under load, daily history).
- Keep screen on (default on).

**Charging**
- Optional: skip the confirmation for current/limit sends (stop always asks).
- Charge view when plugged in is now an option.
- Cell spread goal: notifies, and optionally stops the charge, when the spread stays at or under your goal (5–50 mV).

**App Store build only**
- Live Activity on the Lock Screen and Dynamic Island: range, charge %, optional kWh left.

## 1.0.7 (2026-12-06)

iPhone build (IPA). The Android APK is still 1.0.3 — these features aren't ported yet.

**Riding**
- Speed and turn signals now update together, about 3× more often. Hold the speed to choose its source: speedometer, rear wheel, front wheel or GPS.
- Turn signals: flashing arrows, optional screen-edge flash, clicking sound, left-on alert (visual and/or sound), alarm when the turn is finished but the signal is still on (phone gyro).
- Trip counters page: as many named counters as you like (Trip A/B, chain, tyres…) from the odometer, with reminders every N km.
- Range at three set speeds.
- Battery alerts at chosen %, optionally switching ride mode and/or regen.
- Parked-and-idle countdown in place of the speed, then a reminder to turn the bike off.
- Rearrange or hide ride-screen blocks and swipe pages; pin any signal from All signals to the ride screen.
- Highest cell spread records (at rest, under load, daily history).
- Keep screen on (default on).

**Charging**
- Optional: skip the confirmation for current/limit sends (stop always asks).
- Charge view when plugged in is now an option.
- Cell spread goal: notifies, and optionally stops the charge, when the spread stays at or under your goal (5–50 mV).

**App Store build only**
- Live Activity on the Lock Screen and Dynamic Island: range, charge %, optional kWh left.

## 1.0.3 (2026-12-05)

First public release of energiCAN, an unofficial iPhone and Android dashboard for Energica motorcycles.

> [!WARNING]
> Use at your own risk. energiCAN is not made, endorsed or supported by Energica, and can send commands to your bike. See the README.

**Install**
- **iPhone:** download `energiCAN-1.0.3.ipa` below and sideload it (xtool, AltStore, Sideloadly…).
- **Android 10+:** download `energiCAN-1.0.3.apk` below, open it and allow the install. The Android version is new and hasn't yet been tested against a real dongle; reports welcome.

Needs a BLE ELM327 dongle such as the Veepeak OBDCheck BLE+. Try Settings → Demo mode without one.

**Highlights**
- Ride screen: big speed, power and consumption, ride mode and regen (switchable, opt-in), throttle, turn signals, GO / kickstand / reverse / creep indicators
- Trip and tilt pages (swipe left)
- Charging: AC/DC current, charge limit, stop, balance assist, charge planner (opt-in)
- Sniffer, signal editor, clock sync, conservative range estimate, km/mi and °C/°F
