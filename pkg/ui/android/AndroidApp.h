// C23 ABI contract between a Stelc app cdylib and an Android ANativeActivity host
// driving `ui.android.Surface<Msg>` (main / UI thread only).
//
// Coordinates are encoded in 1/16 logical density-independent points (dp); timestamps
// are monotonic nanoseconds. `handle` is an opaque, non-zero generational ID (never a
// raw pointer); 0 denotes open failure or an invalid handle.
//
// The native ANativeActivity / ALooper / Vulkan C23 host implementation lives
// beside this header under host/.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Wire HostEvent.kind constants (matching pkg/ui/window/core.stelc,
// pkg/ui/ios/StelcViewController.m, and pkg/ui/ui_host_abi.h).
#define STELC_ANDROID_EV_TICK        1u
#define STELC_ANDROID_EV_RESIZE      2u
#define STELC_ANDROID_EV_MOVE        3u
#define STELC_ANDROID_EV_DOWN        4u
#define STELC_ANDROID_EV_UP          5u
#define STELC_ANDROID_EV_SCROLL      6u
#define STELC_ANDROID_EV_KEY         7u
#define STELC_ANDROID_EV_TEXT        8u
#define STELC_ANDROID_EV_MENU        9u
#define STELC_ANDROID_EV_QUIT        10u
#define STELC_ANDROID_EV_HOTKEY      11u
#define STELC_ANDROID_EV_BLUR        12u
#define STELC_ANDROID_EV_FOCUS       13u
#define STELC_ANDROID_EV_MODS        14u
#define STELC_ANDROID_EV_PREEDIT     15u
#define STELC_ANDROID_EV_COMMIT      16u
#define STELC_ANDROID_EV_A11Y_ACTION 17u
#define STELC_ANDROID_EV_KEY_UP      18u

// Request bitfield returned by stelc_android_event (matching ui.android.Surface.requests).
// Bits 8..31 carry the active editor's UTF-8 byte budget (0 closes the IME session).
#define STELC_ANDROID_REQ_WANTS_FRAME    1u
#define STELC_ANDROID_REQ_WANTS_KEYBOARD 2u
#define STELC_ANDROID_REQ_SNAPSHOT       4u
// NativeActivity reads this on STELC_ANDROID_EV_KEY: the app used the key. Back arrives as
// UI_KEY_ESCAPE; without this bit the host leaves it to Android, which finishes the activity.
#define STELC_ANDROID_REQ_HANDLED        8u
// Active View.on_drag gesture on the surface (matching ui.ios.REQ_DRAGGING).
#define STELC_ANDROID_REQ_DRAGGING       16u
// StelcView can close a page or overlay with Escape.
#define STELC_ANDROID_REQ_BACK           32u
// A DOWN reply (or a TICK reply before scrolling starts) can claim both axes.
#define STELC_ANDROID_REQ_CAPTURE        64u
// A SCROLL reply can absorb momentum independently of frame requests.
#define STELC_ANDROID_REQ_STOP_FLING     STELC_ANDROID_REQ_CAPTURE
#define STELC_ANDROID_REQ_BACK_PREVIEW   128u
#define STELC_ANDROID_EDITOR_BYTES_SHIFT 8u
#define STELC_ANDROID_MAX_EDITOR_BYTES   0x00FFFFFFu

// Open a surface instance, optionally restoring from `snapshot[0..snapshot_len]`.
// Pass `(NULL, 0)` when no snapshot is provided. Returns an opaque non-zero generational
// handle, or 0 on failure (inspect trap helpers).
uint64_t stelc_android_open(const uint8_t *snapshot, size_t snapshot_len);

// Close and release the surface identified by `handle`. Returns true if it was active.
bool stelc_android_close(uint64_t handle);

// Deliver one wire HostEvent to `handle`. Pass `(NULL, 0)` for `text` when no UTF-8 payload
// is attached. Returns packed STELC_ANDROID_REQ_* bits with the editor UTF-8 byte budget
// shifted left by STELC_ANDROID_EDITOR_BYTES_SHIFT.
uint32_t stelc_android_event(
    uint64_t handle,
    uint32_t kind,
    uint32_t mods,
    int32_t a,
    int32_t b,
    uint64_t now_ns,
    bool reduce_motion,
    const uint8_t *text,
    size_t text_len);

// Write a serialized state snapshot for `handle` into `out[0..cap]`. Pass `(NULL, 0)` to
// query the required byte length. Returns the required byte length (if > cap, resize `out`
// and retry), or 0 on error.
uint64_t stelc_android_snapshot(uint64_t handle, uint8_t *out, size_t cap);

// Thread-local trap record emitted by Stelc cdylibs: 1-based trap kind, or 0 for none
// (inspect after a 0 handle or failed call; cleared on the next trap-checked entrypoint).
int32_t stelc_last_trap_code(void);

// Thread-local NUL-terminated trap message (never null; empty when no trap occurred).
const char *stelc_last_trap_msg(void);

#ifdef __cplusplus
}
#endif
