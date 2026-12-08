// The ESP32's CAN controller (TWAI), owned by one FreeRTOS task.
// It runs listen-only: the controller doesn't even ACK, so the tracker is invisible on
// the bus. For a charge command it switches to normal mode, sends, collects the VCU's
// replies and goes straight back to listen-only.
#pragma once
#include "frame.h"

namespace can {

/// Starts the receive task. Call once the transceiver has power (bike power present).
bool begin();
void end();
bool running();

/// Calls `fn` for every frame received since the last call, oldest first per ID:
/// the latest frame of each ID the tracker uses, with its receive time (millis).
void drain(void (*fn)(const ec::Frame&, uint32_t ms, void* ctx), void* ctx);

/// When the last frame arrived (millis), 0 if none yet.
uint32_t lastFrameMs();

class TwaiBus : public ec::Bus {
public:
    bool transmit(const ec::Frame* frames, int count, uint32_t listenId, int waitMs,
                  ec::Frame* replies, int maxReplies, int& replyCount) override;
};

}  // namespace can
