// Internal Vulkan 1.1 dual text atlas upload and sampled text-pass module for
// `vulkan_android.c`. All functions are hidden (`STELC_VK_INTERNAL`); callers must
// define `VK_NO_PROTOTYPES` before including this header.
//
// Ownership and synchronization contract:
// - Not internally synchronized; serialize all calls on the owning renderer thread.
// - `stelc_vk_text_prepare` runs after waiting on the frame slot's in-flight fence and
//   before acquiring a swapchain image so OOM never strands an acquired image.
// - `stelc_vk_text_record_upload` must be recorded outside any active render pass
//   (before `vkCmdBeginRenderPass`).
// - `stelc_vk_text_commit_submit` must be called only after `vkQueueSubmit` returns
//   `VK_SUCCESS`; on acquire/record/submit failure, pending dirty rows and the
//   uninitialized-image flag remain intact for the next frame.
#pragma once

#include <jni.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <vulkan/vulkan.h>

#include "../../ui_host_abi.h"

#ifdef __cplusplus
extern "C" {
#endif

#define STELC_VK_TEXT_FRAMES  2u
#define STELC_VK_TEXT_BUCKETS 512u
#ifndef STELC_VK_LOG_TAG
#define STELC_VK_LOG_TAG      "StelcAndroid"
#endif

#if defined(__GNUC__) || defined(__clang__)
#define STELC_VK_INTERNAL __attribute__((visibility("hidden")))
#else
#define STELC_VK_INTERNAL
#endif

#define STELC_VK_TEXT_FNS(X)                                                      \
    X(CreateImage) X(DestroyImage) X(GetImageMemoryRequirements) X(BindImageMemory) \
    X(CreateImageView) X(DestroyImageView) X(CreateSampler) X(DestroySampler)     \
    X(CreateBuffer) X(DestroyBuffer) X(GetBufferMemoryRequirements)               \
    X(AllocateMemory) X(FreeMemory) X(BindBufferMemory) X(MapMemory) X(UnmapMemory) \
    X(CreateDescriptorSetLayout) X(DestroyDescriptorSetLayout)                    \
    X(CreateDescriptorPool) X(DestroyDescriptorPool)                              \
    X(AllocateDescriptorSets) X(UpdateDescriptorSets)                             \
    X(CreatePipelineLayout) X(DestroyPipelineLayout)                              \
    X(CreateShaderModule) X(DestroyShaderModule)                                  \
    X(CreateGraphicsPipelines) X(DestroyPipeline)                                 \
    X(CmdPipelineBarrier) X(CmdCopyBufferToImage)                                 \
    X(CmdBindPipeline) X(CmdPushConstants)                                        \
    X(CmdBindDescriptorSets) X(CmdBindVertexBuffers)

typedef struct StelcVkText StelcVkText;

typedef struct StelcVkTextVk {
    VkDevice device;
    bool encoded;
    VkPhysicalDeviceMemoryProperties mem_props;
#define STELC_VK_TEXT_FIELD(s) PFN_vk##s s;
    STELC_VK_TEXT_FNS(STELC_VK_TEXT_FIELD)
#undef STELC_VK_TEXT_FIELD
} StelcVkTextVk;

typedef struct StelcVkTextPush {
    float viewport_dp[2];
    float scale;
    uint32_t flags;
} StelcVkTextPush;

static_assert(sizeof(StelcVkTextPush) == 16u, "StelcVkTextPush must be 16 bytes");
static_assert(offsetof(StelcVkTextPush, viewport_dp) == 0u, "StelcVkTextPush.viewport_dp");
static_assert(offsetof(StelcVkTextPush, scale) == 8u, "StelcVkTextPush.scale");
static_assert(offsetof(StelcVkTextPush, flags) == 12u, "StelcVkTextPush.flags");

typedef struct VkTextQuadGpu {
    float rect[4], uv[4], color[4], clip[4], clip_radii[4], fade[3], pad;
} VkTextQuadGpu;

typedef struct StelcVkTextFramePrep {
    VkTextQuadGpu *vertices;
    uint64_t mask_generation, color_generation;
    uint32_t total_quads;
    uint32_t band_counts[STELC_VK_TEXT_BUCKETS];
    uint32_t upload_y0;
    uint32_t upload_y1;
    bool has_upload;
    bool device_lost;
} StelcVkTextFramePrep;

// Create the text backend, CPU atlas, R8 GPU texture, descriptors, pipeline layout, and
// (when `render_pass != VK_NULL_HANDLE`) the graphics pipeline. Returns `NULL` on error.
// When non-`NULL`, `*out_device_lost` is cleared on entry and set to `true` if any
// Vulkan creation/allocation call returns `VK_ERROR_DEVICE_LOST`.
STELC_VK_INTERNAL StelcVkText *stelc_vk_text_create(
    JavaVM *vm,
    float scale,
    uint32_t max_image_dim_2d,
    const StelcVkTextVk *vk,
    VkRenderPass render_pass,
    bool *out_device_lost);

// Destroy CPU state always (atlas before text backend), and destroy Vulkan resources
// only when `safe_to_destroy_gpu` is true (device idle or lost). Safe with `NULL`.
STELC_VK_INTERNAL void stelc_vk_text_destroy(StelcVkText *vt, bool safe_to_destroy_gpu);

// Rebuild the text graphics pipeline for `render_pass`. On failure (or when
// `render_pass == VK_NULL_HANDLE`), leaves the internal pipeline as `VK_NULL_HANDLE`.
// When non-`NULL`, `*out_device_lost` is cleared on entry and set to `true` if shader
// module or pipeline creation returns `VK_ERROR_DEVICE_LOST`.
STELC_VK_INTERNAL bool stelc_vk_text_rebuild_pipeline(
    StelcVkText *vt,
    VkRenderPass render_pass,
    bool encoded,
    bool *out_device_lost);

struct StelcAndroidFonts;
STELC_VK_INTERNAL void stelc_vk_text_set_fonts(StelcVkText *vt, struct StelcAndroidFonts *fonts);
// Update the display scale (px/dp). Triggers an atlas clear and dirty-range reset when
// the scale changes.
STELC_VK_INTERNAL void stelc_vk_text_set_scale(StelcVkText *vt, float scale);

// Shape `runs` into `frame_idx`'s vertex buffer and stage any pending dirty atlas rows.
// Zeroes `*out` on entry. Returns `true` when preparation completes (including when `vt` is
// `NULL` or unavailable, `nr == 0`, caller input slices are null, or zero quads are emitted).
// Batches above `STELC_ANDROID_ATLAS_MAX_RUNS` are clamped and logged once on Android rather
// than failing. Returns `false` (leaving `*out` zeroed except `out->device_lost`, and keeping
// any pending dirty atlas rows intact for retry) on invalid `out` or `frame_idx`, transient
// scratch/shaping/staging/vertex-buffer failures, missing atlas pixels, an uninitialized atlas
// with no pending upload for non-empty quads, or `VK_ERROR_DEVICE_LOST` (`out->device_lost`).
STELC_VK_INTERNAL bool stelc_vk_text_prepare(
    StelcVkText *vt,
    uint32_t frame_idx,
    const TextRun *runs,
    uint32_t nr,
    const uint8_t *bytes,
    uint64_t nb,
    const ClipRect *clips,
    uint32_t nc,
    StelcVkTextFramePrep *out);

// Record layout barriers and `vkCmdCopyBufferToImage` for rows `[row_y0, row_y1)`.
// Must be called before `vkCmdBeginRenderPass`.
STELC_VK_INTERNAL void stelc_vk_text_record_upload(
    const StelcVkText *vt,
    VkCommandBuffer cmd,
    uint32_t frame_idx,
    uint32_t row_y0,
    uint32_t row_y1);

// Bind the text pipeline, push constants, atlas descriptor set, and per-frame vertex buffer.
STELC_VK_INTERNAL void stelc_vk_text_bind(
    const StelcVkText *vt,
    VkCommandBuffer cmd,
    uint32_t frame_idx,
    const StelcVkTextPush *pc);

// Color texture uploads use their independent pending span, even if both mask rows are zero.
// Commit an upload after `vkQueueSubmit` succeeds, clearing pending dirty rows and
// recording that the atlas image is in `VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL`.
STELC_VK_INTERNAL void stelc_vk_text_commit_submit(StelcVkText *vt, bool had_upload);

STELC_VK_INTERNAL float stelc_vk_text_measure(
    StelcVkText *vt,
    const uint8_t *p,
    uint64_t n,
    float pt,
    uint32_t weight,
    const uint8_t *family,
    uint64_t len);

STELC_VK_INTERNAL bool stelc_vk_text_font_metrics(
    StelcVkText *vt,
    float size_pt,
    uint32_t face,
    float out[4]);

#ifdef __cplusplus
}
#endif
