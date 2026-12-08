// HTTP(S) over the modem: Traccar reports and settings, ntfy notifications and commands.
#pragma once
#include <Arduino.h>

namespace net {

/// One request; returns the HTTP status, or -1 when it couldn't connect.
/// `auth` is a full header value ("Bearer ..."), or null.
int request(const char* method, const char* url, const char* body, const char* contentType,
            const char* auth, String* response, const char* extraHeaders[][2] = nullptr, int extraCount = 0);

/// Builds an application/x-www-form-urlencoded value.
String encode(const char* s);

/// Long-lived ntfy subscription (HTTP/1.0, one JSON object per line).
class Stream {
public:
    /// Opens the subscription unless it's open. `since` is a message id or "10m".
    bool open(const char* url, const char* since, const char* auth);
    /// Reads what has arrived; calls `fn` for each complete line. Returns false if closed.
    bool poll(void (*fn)(const char* line, void* ctx), void* ctx);
    void close();
    bool isOpen();
private:
    char line_[768];
    size_t len_ = 0;
    bool headers_ = false;
};

void closeAll();

}  // namespace net
