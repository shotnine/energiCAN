// LIS3DH accelerometer: wakes the tracker when the parked bike is moved.
#pragma once

namespace motion {
bool begin();
/// Latched interrupt on INT1 above ACCEL_THRESHOLD_MG (high-pass filtered, so gravity doesn't count).
void arm();
/// Whether it moved since the last call (reads and clears the latch).
bool moved();
}  // namespace motion
