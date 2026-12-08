// energiCAN Tracker: shared types. GPL-3.0, part of energiCAN.
#pragma once
#include <stdint.h>
#include <string.h>
#include <initializer_list>

namespace ec {

/// One classic 11-bit CAN frame.
struct Frame {
    uint32_t id = 0;
    uint8_t len = 0;
    uint8_t d[8] = {0};

    Frame() = default;
    Frame(uint32_t i, std::initializer_list<uint8_t> bytes) : id(i) {
        for (uint8_t b : bytes) if (len < 8) d[len++] = b;
    }
};

/// What sends on the bike's bus. The device switches its CAN controller out of
/// listen-only for the call and back afterwards; tests use a fake VCU.
class Bus {
public:
    virtual ~Bus() = default;
    /// Sends `frames` in order and collects frames seen on `listenId` for
    /// `waitMs` after each one. Returns false if the bus refused to send.
    virtual bool transmit(const Frame* frames, int count, uint32_t listenId, int waitMs,
                          Frame* replies, int maxReplies, int& replyCount) = 0;
};

}  // namespace ec
