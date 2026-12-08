// energiCAN Tracker configuration. Copy to config.h (gitignored) and fill in.
#pragma once

// --- Identity and servers -------------------------------------------------
#define DEVICE_ID          "energica-REPLACE"           // Traccar "Identifier" of the device
#define APN                "iot.1nce.net"                 // your SIM's APN

// Traccar OsmAnd endpoint (port 5055), behind a TLS reverse proxy (see README).
// https:// URLs use TLS; http:// works too and uses less data, but sends everything in the clear.
#define TRACCAR_REPORT_URL "https://track.example.com/osmand/"
// Traccar web/API base, and a token for a user that can only see this device
// (Traccar: Settings > Preferences > Token).
#define TRACCAR_API_URL    "https://track.example.com"
#define TRACCAR_TOKEN      ""

// ntfy: notifications go to NTFY_TOPIC, commands are read from NTFY_CMD_TOPIC.
// Anyone who knows a topic name on ntfy.sh can read/post it: use long random names
// (e.g. `openssl rand -hex 12`), or a self-hosted ntfy with an access token.
#define NTFY_URL           "https://ntfy.sh"
#define NTFY_TOPIC         "energica-REPLACE-WITH-RANDOM"
#define NTFY_CMD_TOPIC     "energica-cmd-REPLACE-WITH-RANDOM"
#define NTFY_TOKEN         ""                             // "tk_..." for a protected server

// --- Charge control -------------------------------------------------------
// 0: the firmware can never put a frame on the bike's bus (monitor only).
// 1: charge commands are allowed when the Traccar attribute chargeControl is also true.
#define ALLOW_CHARGE_CONTROL 0

// --- Hardware -------------------------------------------------------------
#define PIN_CAN_TX     11     // to the SN65HVD230 D (TXD)
#define PIN_CAN_RX     10     // to the SN65HVD230 R (RXD)
#define HAS_ACCEL      1      // LIS3DH on the board's I2C bus (SDA 15, SCL 7), address 0x18
#define PIN_ACCEL_INT  9      // LIS3DH INT1; must be an RTC GPIO (0-21) to wake from sleep
#define ACCEL_THRESHOLD_MG 128
#define HAS_NTC        1      // 10k B3950 NTC on the cell, wired to the AXP2101 TS pin
#define CELL_CHARGE_MIN_C 0
#define CELL_CHARGE_MAX_C 45

// --- Behaviour ------------------------------------------------------------
// Bike power has to be gone this long before the tracker goes to sleep.
#define POWER_OFF_GRACE_S  20
// After a motion wake: report every MOVING_REPORT_S until still for MOVING_STILL_S.
#define MOVING_REPORT_S    120
#define MOVING_STILL_S     300
// Below this cell %, parked heartbeats are four times further apart; below 5 % they stop.
#define LOW_CELL_PCT       20
// Some SIM7080G firmware won't get a GNSS fix while LTE is attached. Set to 1 to
// switch the radio off for each fix (slower: it re-attaches afterwards).
#define GNSS_PAUSE_RADIO   0
