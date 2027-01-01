// Owned by one Android host across window recreation. Register on the UI thread
// before the first layout: the width and atlas caches key by slot, not file.
#pragma once

#include <jni.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct StelcFontAsset {
    jobject typeface;
    uint16_t weight;
    bool italic, tried;
    size_t len;
    uint8_t path[];
} StelcFontAsset;

typedef struct StelcAndroidFonts {
    jobject context; // borrowed for the host lifetime
    StelcFontAsset *slots[256];
} StelcAndroidFonts;

static inline bool stelc_android_font_asset(StelcAndroidFonts *fonts, jobject context,
    uint64_t face, const uint8_t *path, uint64_t len, uint64_t style) {
    if (!context || face > 255 || fonts->slots[face] || !path || !len || len > 4096 ||
        memchr(path, 0, len) || style > 2047 || (style & 1023) > 1000) return false;
    StelcFontAsset *asset = calloc(1, sizeof *asset + len);
    if (!asset) return false;
    asset->weight = (uint16_t)(style & 1023);
    asset->italic = (style & 1024) != 0;
    asset->len = len;
    memcpy(asset->path, path, len);
    fonts->context = context;
    fonts->slots[face] = asset;
    return true;
}

static inline void stelc_android_fonts_close(StelcAndroidFonts *fonts, JNIEnv *env) {
    for (size_t i = 0; i < 256; ++i) {
        StelcFontAsset *asset = fonts->slots[i];
        if (!asset) continue;
        if (asset->typeface) (*env)->DeleteGlobalRef(env, asset->typeface);
        free(asset);
        fonts->slots[i] = NULL;
    }
}
