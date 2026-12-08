// SIM7080G: LTE-M data, GNSS and network time. GNSS and LTE share one radio and
// take turns; see GNSS_PAUSE_RADIO in config.h.
#pragma once
#include <stdint.h>
#ifndef TINY_GSM_MODEM_SIM7080
#define TINY_GSM_MODEM_SIM7080
#endif
#include <TinyGsmClient.h>

namespace modem {

struct Fix {
    bool valid = false;
    float lat = 0, lon = 0, speedKn = 0, alt = 0, hdop = 0;
    int sats = 0;
    int64_t epoch = 0;   // UTC of the fix
};

TinyGsm& gsm();
bool powerOn();
void powerOff();
bool isOn();
/// Registers on LTE-M and opens the data connection. Safe to call when already attached.
bool attach(uint32_t timeoutMs);
bool attached();
/// Turns GNSS on, waits up to `timeoutMs` for a fix, turns it off again.
bool gnssFix(Fix& out, uint32_t timeoutMs);
/// Current UTC from the network clock or the last GNSS fix, 0 if unknown.
int64_t epoch();
/// Local time offset in minutes (from the network), 0 if unknown.
int tzMinutes();

}  // namespace modem
