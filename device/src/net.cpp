#include "net.h"
#include <ArduinoHttpClient.h>
#include "board.h"
#include "modem.h"

namespace net {

namespace {
struct Url { char host[80]; uint16_t port; char path[512]; bool tls; };

bool parse(const char* url, Url& u) {
    u.tls = !strncmp(url, "https://", 8);
    if (!u.tls && strncmp(url, "http://", 7)) return false;
    const char* p = url + (u.tls ? 8 : 7);
    const char* slash = strchr(p, '/');
    size_t hl = slash ? size_t(slash - p) : strlen(p);
    if (hl == 0 || hl >= sizeof u.host) return false;
    memcpy(u.host, p, hl);
    u.host[hl] = 0;
    u.port = u.tls ? 443 : 80;
    char* colon = strchr(u.host, ':');
    if (colon) { *colon = 0; u.port = uint16_t(atoi(colon + 1)); }
    snprintf(u.path, sizeof u.path, "%s", slash ? slash : "/");
    return true;
}

// Keep-alive connections, one per host: a TLS handshake costs ~5 kB of data, a request
// on an open connection well under 1 kB. Mux 1 is the ntfy stream.
struct Slot { char host[80] = ""; bool tls = false; Client* client = nullptr; };
Slot slots[3];
const uint8_t kMux[3] = {0, 2, 3};

Client* clientFor(const Url& u) {
    for (auto& s : slots) if (s.client && s.tls == u.tls && !strcmp(s.host, u.host)) return s.client;
    for (int i = 0; i < 3; i++) {
        Slot& s = slots[i];
        if (!s.client || !s.client->connected()) {
            delete s.client;
            if (u.tls) s.client = new TinyGsmClientSecure(modem::gsm(), kMux[i]);
            else s.client = new TinyGsmClient(modem::gsm(), kMux[i]);
            s.tls = u.tls;
            snprintf(s.host, sizeof s.host, "%s", u.host);
            return s.client;
        }
    }
    // All busy: recycle the first.
    slots[0].client->stop();
    delete slots[0].client;
    slots[0].client = u.tls ? (Client*)new TinyGsmClientSecure(modem::gsm(), kMux[0]) : (Client*)new TinyGsmClient(modem::gsm(), kMux[0]);
    slots[0].tls = u.tls;
    snprintf(slots[0].host, sizeof slots[0].host, "%s", u.host);
    return slots[0].client;
}
}  // namespace

String encode(const char* s) {
    String out;
    static const char* hex = "0123456789ABCDEF";
    for (; *s; s++) {
        unsigned char c = *s;
        if (isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') out += char(c);
        else { out += '%'; out += hex[c >> 4]; out += hex[c & 15]; }
    }
    return out;
}

int request(const char* method, const char* url, const char* body, const char* contentType,
            const char* auth, String* response, const char* extraHeaders[][2], int extraCount) {
    if (!modem::attached()) return -1;
    Url u;
    if (!parse(url, u)) return -1;
    Client* c = clientFor(u);
    HttpClient http(*c, u.host, u.port);
    http.connectionKeepAlive();
    http.setHttpResponseTimeout(20000);
    http.beginRequest();
    int err = !strcmp(method, "POST") ? http.post(u.path) : http.get(u.path);
    if (err != 0) { c->stop(); return -1; }
    if (auth && *auth) http.sendHeader("Authorization", auth);
    for (int i = 0; i < extraCount; i++) http.sendHeader(extraHeaders[i][0], extraHeaders[i][1]);
    if (body) {
        http.sendHeader("Content-Type", contentType ? contentType : "text/plain");
        http.sendHeader("Content-Length", strlen(body));
        http.beginBody();
        http.print(body);
    }
    http.endRequest();
    int status = http.responseStatusCode();
    if (status < 0) { c->stop(); return -1; }
    String b = http.responseBody();
    if (response) *response = b;
    return status;
}

// MARK: - ntfy stream

static Client* streamClient = nullptr;

bool Stream::isOpen() { return streamClient && streamClient->connected(); }

bool Stream::open(const char* url, const char* since, const char* auth) {
    if (isOpen()) return true;
    if (!modem::attached()) return false;
    Url u;
    if (!parse(url, u)) return false;
    delete streamClient;
    streamClient = u.tls ? (Client*)new TinyGsmClientSecure(modem::gsm(), 1) : (Client*)new TinyGsmClient(modem::gsm(), 1);
    if (!streamClient->connect(u.host, u.port)) return false;
    // HTTP/1.0: the server streams the body without chunked encoding.
    streamClient->printf("GET %s%csince=%s HTTP/1.0\r\nHost: %s\r\n", u.path, strchr(u.path, '?') ? '&' : '?', since, u.host);
    if (auth && *auth) streamClient->printf("Authorization: %s\r\n", auth);
    streamClient->print("\r\n");
    len_ = 0;
    headers_ = true;
    return true;
}

bool Stream::poll(void (*fn)(const char*, void*), void* ctx) {
    if (!streamClient) return false;
    while (streamClient->available()) {
        int ch = streamClient->read();
        if (ch < 0) break;
        if (ch == '\r') continue;
        if (ch != '\n') {
            if (len_ < sizeof line_ - 1) line_[len_++] = char(ch);
            continue;
        }
        line_[len_] = 0;
        if (headers_) {
            if (len_ == 0) headers_ = false;   // blank line ends the headers
            else if (!strncmp(line_, "HTTP/", 5) && !strstr(line_, " 200")) { close(); return false; }
        } else if (len_) {
            fn(line_, ctx);
        }
        len_ = 0;
    }
    return streamClient->connected();
}

void Stream::close() {
    if (streamClient) streamClient->stop();
}

void closeAll() {
    for (auto& s : slots) if (s.client) { s.client->stop(); delete s.client; s.client = nullptr; s.host[0] = 0; }
    if (streamClient) { streamClient->stop(); delete streamClient; streamClient = nullptr; }
}

}  // namespace net
