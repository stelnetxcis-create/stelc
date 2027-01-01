// Per-event queue of validated UTF-8 screen-reader announcements for StelcView.
// Accessed only on the owning host's render thread; drained via takeAnnouncements.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "../../ui_ime.h"

// Wire record: [polite: u8 (0 or 1)][len: u32 LE][utf8: len bytes].
#define STELC_ANDROID_ANNOUNCE_HEADER_BYTES 5u
// Keep UTF-16 AccessibilityEvent parcels well below Android's ~1 MiB Binder buffer.
#define STELC_ANDROID_MAX_ANNOUNCE_BYTES    (64u * 1024u)
#define STELC_ANDROID_MAX_ANNOUNCE_QUEUE    16u

typedef struct StelcAndroidAnnouncements {
    uint8_t *buf;
    size_t   len;
    size_t   cap;
    size_t   payload_bytes;
    uint32_t count;
} StelcAndroidAnnouncements;

static inline bool stelc_android_announce_push(
    StelcAndroidAnnouncements *q, const uint8_t *text, uint64_t len, bool polite) {
    if (q == NULL || text == NULL || len == 0uLL) return false;
    if (q->count >= STELC_ANDROID_MAX_ANNOUNCE_QUEUE) return false;
    if (q->payload_bytes > STELC_ANDROID_MAX_ANNOUNCE_BYTES) return false;
    if (len > STELC_ANDROID_MAX_ANNOUNCE_BYTES - q->payload_bytes) return false;
    size_t n = (size_t)len;
    if (ui_utf8_clamp(text, n, n) != n) return false;

    const size_t max_buf =
        (size_t)STELC_ANDROID_MAX_ANNOUNCE_QUEUE * STELC_ANDROID_ANNOUNCE_HEADER_BYTES +
        (size_t)STELC_ANDROID_MAX_ANNOUNCE_BYTES;
    size_t entry = STELC_ANDROID_ANNOUNCE_HEADER_BYTES + n;
    if (q->len > max_buf || entry > max_buf - q->len) return false;
    size_t need = q->len + entry;
    if (need > q->cap) {
        size_t new_cap = q->cap == 0u ? 128u : q->cap;
        while (new_cap < need) {
            new_cap = new_cap > max_buf / 2u ? max_buf : new_cap * 2u;
        }
        uint8_t *grown = realloc(q->buf, new_cap);
        if (grown == NULL) return false;
        q->buf = grown;
        q->cap = new_cap;
    }

    uint8_t *dst = q->buf + q->len;
    uint32_t ulen = (uint32_t)n;
    dst[0] = polite ? 1u : 0u;
    dst[1] = (uint8_t)(ulen & 0xFFu);
    dst[2] = (uint8_t)((ulen >> 8u) & 0xFFu);
    dst[3] = (uint8_t)((ulen >> 16u) & 0xFFu);
    dst[4] = (uint8_t)((ulen >> 24u) & 0xFFu);
    memcpy(dst + STELC_ANDROID_ANNOUNCE_HEADER_BYTES, text, n);
    q->len = need;
    q->payload_bytes += n;
    q->count += 1u;
    return true;
}

static inline void stelc_android_announce_clear(StelcAndroidAnnouncements *q) {
    if (q == NULL) return;
    q->len = 0u;
    q->payload_bytes = 0u;
    q->count = 0u;
}

static inline void stelc_android_announce_close(StelcAndroidAnnouncements *q) {
    if (q == NULL) return;
    free(q->buf);
    *q = (StelcAndroidAnnouncements){ 0 };
}
