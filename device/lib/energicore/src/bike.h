// Decodes the Energica broadcast frames the tracker reports.
// Positions and scales match energiCAN's Resources/energica-starter-signals.json.
#pragma once
#include <math.h>
#include "frame.h"

namespace ec {

struct BikeState {
    float soc = NAN;            // %            0x200 b1
    float packV = NAN;          // V            0x200 b4-5 BE x0.1
    float packA = NAN;          // A, + = charging   0x200 b6-7 BE signed x-0.1
    float battTemp = NAN;       // °C           0x200 b3 signed
    float battTempLow = NAN;    // °C           0x200 b0 signed
    float cellMin = NAN;        // V            0x203 b4-5 BE x0.001
    float cellMax = NAN;        // V            0x203 b6-7 BE x0.001
    float cellAvg = NAN;        // V            0x203 b0-1 BE x0.001
    int cellMinIndex = -1;      //              0x203 b2
    int cellMaxIndex = -1;      //              0x203 b3
    float energyKWh = NAN;      // kWh left     0x10A b3-4 LE, low 15 bits x0.002
    float rangeKm = NAN;        // km           0x412 b2-3 LE
    float odometerKm = NAN;     // km           0x104 b0-3 LE x0.1
    float speedKmh = NAN;       // km/h         0x0A0 b2-3 LE x0.05625
    float mainsV = NAN;         // V            0x306 b2
    uint32_t lastFrameMs = 0;   // any frame
    uint32_t lastBatteryMs = 0; // 0x200

    /// Cell spread in mV, or NAN.
    float spreadMv() const {
        return (isnan(cellMin) || isnan(cellMax)) ? NAN : (cellMax - cellMin) * 1000.0f;
    }
    /// Pack power in kW, + = into the pack, or NAN.
    float packKW() const {
        return (isnan(packV) || isnan(packA)) ? NAN : packV * packA / 1000.0f;
    }
};

/// Generic signal decode, same rules as energiCAN's SignalDefinition.decode.
double decodeSignal(const uint8_t* d, int dataLen, int startByte, int length, bool bigEndian,
                    bool isSigned, double scale, double offset, int bitShift = 0, int bitLength = 0,
                    bool* ok = nullptr);

/// Updates `s` from one frame. Returns true if the frame was one the tracker uses.
bool decodeBike(BikeState& s, const Frame& f, uint32_t nowMs);

}  // namespace ec
