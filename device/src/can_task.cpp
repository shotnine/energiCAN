#include "can_task.h"
#include <Arduino.h>
#include <driver/twai.h>
#include "board.h"
#include "charge.h"

namespace can {

namespace {
// IDs whose latest frame is kept (everything bike.cpp and charge.cpp decode).
const uint32_t kIds[] = {0x0A0, 0x104, 0x10A, 0x200, 0x203, 0x306, 0x412, 0x610, 0x615, 0x620, 0x625, 0x121};
constexpr int kN = sizeof(kIds) / sizeof(kIds[0]);

struct Slot { ec::Frame f; uint32_t ms; bool fresh; };
Slot slots[kN];
portMUX_TYPE mux = portMUX_INITIALIZER_UNLOCKED;
volatile uint32_t lastMs = 0;

struct TxJob {
    const ec::Frame* frames; int count; uint32_t listenId; int waitMs;
    ec::Frame* replies; int maxReplies; int replyCount; bool ok;
};
QueueHandle_t jobs = nullptr;
SemaphoreHandle_t done = nullptr;
TaskHandle_t task = nullptr;
volatile bool stopFlag = false;

bool wantedBroadcast(const ec::Frame& f) {
    switch (f.id) {
    case 0x0A0: case 0x104: case 0x200: case 0x203: case 0x306: case 0x412: return f.len == 8;
    default: return ec::ChargeController::wanted(f);
    }
}

bool start(twai_mode_t mode) {
    twai_general_config_t g = TWAI_GENERAL_CONFIG_DEFAULT((gpio_num_t)PIN_CAN_TX, (gpio_num_t)PIN_CAN_RX, mode);
    g.rx_queue_len = 64;
    g.tx_queue_len = 4;
    twai_timing_config_t t = TWAI_TIMING_CONFIG_500KBITS();   // Energica: 500 kbit/s, 11-bit
    twai_filter_config_t f = TWAI_FILTER_CONFIG_ACCEPT_ALL();
    if (twai_driver_install(&g, &t, &f) != ESP_OK) return false;
    if (twai_start() != ESP_OK) { twai_driver_uninstall(); return false; }
    return true;
}

void stop() {
    twai_stop();
    twai_driver_uninstall();
}

bool toFrame(const twai_message_t& m, ec::Frame& f) {
    if (m.extd || m.rtr || m.data_length_code > 8) return false;
    f.id = m.identifier;
    f.len = m.data_length_code;
    memcpy(f.d, m.data, f.len);
    return true;
}

void store(const ec::Frame& f) {
    if (!wantedBroadcast(f)) return;
    for (int i = 0; i < kN; i++) {
        if (kIds[i] != f.id) continue;
        portENTER_CRITICAL(&mux);
        slots[i].f = f;
        slots[i].ms = millis();
        slots[i].fresh = true;
        portEXIT_CRITICAL(&mux);
        return;
    }
}

void runJob(TxJob& j) {
    j.replyCount = 0;
    j.ok = false;
    stop();
    if (!start(TWAI_MODE_NORMAL)) { start(TWAI_MODE_LISTEN_ONLY); return; }
    j.ok = true;
    for (int i = 0; i < j.count && j.ok; i++) {
        twai_message_t m = {};
        m.identifier = j.frames[i].id;
        m.data_length_code = j.frames[i].len;
        memcpy(m.data, j.frames[i].d, j.frames[i].len);
        if (twai_transmit(&m, pdMS_TO_TICKS(100)) != ESP_OK) { j.ok = false; break; }
        uint32_t t0 = millis();
        while (millis() - t0 < uint32_t(j.waitMs)) {
            twai_message_t rx;
            if (twai_receive(&rx, pdMS_TO_TICKS(10)) != ESP_OK) continue;
            ec::Frame f;
            if (!toFrame(rx, f)) continue;
            lastMs = millis();
            if (f.id == j.listenId && j.replyCount < j.maxReplies) j.replies[j.replyCount++] = f;
            store(f);
        }
        twai_status_info_t st;
        if (twai_get_status_info(&st) == ESP_OK && (st.state == TWAI_STATE_BUS_OFF || st.tx_failed_count > 0)) j.ok = false;
    }
    stop();
    start(TWAI_MODE_LISTEN_ONLY);
}

void loop(void*) {
    while (!stopFlag) {
        TxJob* job;
        if (xQueueReceive(jobs, &job, 0) == pdTRUE) {
            runJob(*job);
            xSemaphoreGive(done);
            continue;
        }
        twai_message_t rx;
        if (twai_receive(&rx, pdMS_TO_TICKS(20)) == ESP_OK) {
            ec::Frame f;
            if (toFrame(rx, f)) { lastMs = millis(); store(f); }
        } else {
            // Recover from bus-off (e.g. after a wiring glitch) without a reboot.
            twai_status_info_t st;
            if (twai_get_status_info(&st) == ESP_OK && st.state == TWAI_STATE_BUS_OFF) twai_initiate_recovery();
            else if (st.state == TWAI_STATE_STOPPED) twai_start();
        }
    }
    stop();
    task = nullptr;
    vTaskDelete(nullptr);
}
}  // namespace

bool begin() {
    if (task) return true;
    if (!jobs) jobs = xQueueCreate(1, sizeof(TxJob*));
    if (!done) done = xSemaphoreCreateBinary();
    if (!start(TWAI_MODE_LISTEN_ONLY)) return false;
    stopFlag = false;
    return xTaskCreatePinnedToCore(loop, "can", 4096, nullptr, 5, &task, 0) == pdPASS;
}

void end() {
    if (!task) return;
    stopFlag = true;
    for (int i = 0; i < 50 && task; i++) delay(10);
}

bool running() { return task != nullptr; }

uint32_t lastFrameMs() { return lastMs; }

void drain(void (*fn)(const ec::Frame&, uint32_t, void*), void* ctx) {
    for (int i = 0; i < kN; i++) {
        Slot s;
        portENTER_CRITICAL(&mux);
        s = slots[i];
        slots[i].fresh = false;
        portEXIT_CRITICAL(&mux);
        if (s.fresh) fn(s.f, s.ms, ctx);
    }
}

bool TwaiBus::transmit(const ec::Frame* frames, int count, uint32_t listenId, int waitMs,
                       ec::Frame* replies, int maxReplies, int& replyCount) {
    replyCount = 0;
    if (!task) return false;
    TxJob j{frames, count, listenId, waitMs, replies, maxReplies, 0, false};
    TxJob* p = &j;
    xSemaphoreTake(done, 0);
    if (xQueueSend(jobs, &p, pdMS_TO_TICKS(500)) != pdTRUE) return false;
    if (xSemaphoreTake(done, pdMS_TO_TICKS(5000)) != pdTRUE) return false;   // a job takes < 1 s
    replyCount = j.replyCount;
    return j.ok;
}

}  // namespace can
