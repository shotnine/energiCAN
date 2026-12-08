#include "motion.h"
#include <Arduino.h>
#include <Wire.h>
#include "board.h"

namespace motion {

static const uint8_t kAddr = 0x18;
static bool ok = false;

static bool write(uint8_t reg, uint8_t v) {
    Wire.beginTransmission(kAddr);
    Wire.write(reg);
    Wire.write(v);
    return Wire.endTransmission() == 0;
}

static int read(uint8_t reg) {
    Wire.beginTransmission(kAddr);
    Wire.write(reg);
    if (Wire.endTransmission(false) != 0) return -1;
    if (Wire.requestFrom(kAddr, (uint8_t)1) != 1) return -1;
    return Wire.read();
}

bool begin() {
#if HAS_ACCEL
    ok = read(0x0F) == 0x33;   // WHO_AM_I
    if (ok) arm();
    pinMode(PIN_ACCEL_INT, INPUT_PULLDOWN);
#endif
    return ok;
}

void arm() {
    if (!ok) return;
    write(0x20, 0x2F);   // CTRL_REG1: 10 Hz, low-power, XYZ on (~6 uA)
    write(0x21, 0x09);   // CTRL_REG2: high-pass filter on the INT1 path
    write(0x22, 0x40);   // CTRL_REG3: IA1 interrupt on INT1
    write(0x23, 0x00);   // CTRL_REG4: +-2 g
    write(0x24, 0x08);   // CTRL_REG5: latch INT1
    int ths = ACCEL_THRESHOLD_MG / 16;   // 16 mg per step at +-2 g
    write(0x32, uint8_t(ths < 1 ? 1 : (ths > 127 ? 127 : ths)));
    write(0x33, 0x01);   // INT1_DURATION: 1 sample (100 ms)
    read(0x26);          // REFERENCE: resets the high-pass filter
    write(0x30, 0x2A);   // INT1_CFG: X, Y or Z high
    read(0x31);          // clear any latched interrupt
}

bool moved() {
    if (!ok) return false;
    int src = read(0x31);   // INT1_SRC: reading clears the latch
    return src >= 0 && (src & 0x40);
}

}  // namespace motion
