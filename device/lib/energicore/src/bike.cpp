#include "bike.h"

namespace ec {

double decodeSignal(const uint8_t* d, int dataLen, int startByte, int length, bool bigEndian,
                    bool isSigned, double scale, double offset, int bitShift, int bitLength, bool* ok) {
    int len = length < 1 ? 1 : (length > 4 ? 4 : length);
    if (startByte < 0 || startByte + len > dataLen) {
        if (ok) *ok = false;
        return NAN;
    }
    uint64_t raw = 0;
    for (int i = 0; i < len; i++) {
        uint8_t b = bigEndian ? d[startByte + i] : d[startByte + len - 1 - i];
        raw = (raw << 8) | b;
    }
    int width = len * 8;
    if (bitShift > 0 && bitShift < width) {
        raw >>= bitShift;
        width -= bitShift;
    }
    if (bitLength > 0 && bitLength < width) {
        raw &= (uint64_t(1) << bitLength) - 1;
        width = bitLength;
    }
    double v;
    if (isSigned && (raw & (uint64_t(1) << (width - 1)))) {
        v = double(int64_t(raw) - int64_t(uint64_t(1) << width));
    } else {
        v = double(raw);
    }
    if (ok) *ok = true;
    return v * scale + offset;
}

bool decodeBike(BikeState& s, const Frame& f, uint32_t nowMs) {
    if (f.len != 8) return false;
    const uint8_t* d = f.d;
    switch (f.id) {
    case 0x200:
        s.battTempLow = decodeSignal(d, 8, 0, 1, true, true, 1, 0);
        s.soc = decodeSignal(d, 8, 1, 1, true, false, 1, 0);
        s.battTemp = decodeSignal(d, 8, 3, 1, true, true, 1, 0);
        s.packV = decodeSignal(d, 8, 4, 2, true, false, 0.1, 0);
        s.packA = decodeSignal(d, 8, 6, 2, true, true, -0.1, 0);
        s.lastBatteryMs = nowMs;
        break;
    case 0x203:
        s.cellAvg = decodeSignal(d, 8, 0, 2, true, false, 0.001, 0);
        s.cellMinIndex = d[2];
        s.cellMaxIndex = d[3];
        s.cellMin = decodeSignal(d, 8, 4, 2, true, false, 0.001, 0);
        s.cellMax = decodeSignal(d, 8, 6, 2, true, false, 0.001, 0);
        break;
    case 0x10A:
        s.energyKWh = decodeSignal(d, 8, 3, 2, false, false, 0.002, 0, 0, 15);
        break;
    case 0x412:
        s.rangeKm = decodeSignal(d, 8, 2, 2, false, false, 1, 0);
        break;
    case 0x104:
        s.odometerKm = decodeSignal(d, 8, 0, 4, false, false, 0.1, 0);
        break;
    case 0x0A0:
        s.speedKmh = decodeSignal(d, 8, 2, 2, false, false, 0.05625, 0);
        break;
    case 0x306:
        s.mainsV = decodeSignal(d, 8, 2, 1, true, false, 1, 0);
        break;
    default:
        return false;
    }
    s.lastFrameMs = nowMs;
    return true;
}

}  // namespace ec
