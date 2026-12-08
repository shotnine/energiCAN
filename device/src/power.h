// AXP2101 power chip: bike power (VBUS from the bike-side 5 V), the tracker's own
// 18650 cell, charging only between CELL_CHARGE_MIN_C and _MAX_C, modem and GNSS rails.
#pragma once
#include <stdint.h>

namespace power {
bool begin();
/// Bike power is present (5 V on VBUS: key on, or the bike is charging).
bool bikePower();
int cellPct();
float cellVolts();
/// Cell temperature from the NTC, or NAN without one.
float cellTempC();
bool cellCharging();
/// Re-checks the NTC and turns cell charging on or off. Call every few seconds.
void update();
void modemRails(bool on);
/// Clears the chip's IRQs and arms the bike-power-in IRQ for the deep-sleep wake.
void armWake();
}  // namespace power
