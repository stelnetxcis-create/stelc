#import "StelcSeamFrame.h"
#import "StelcWireReader.h"
#include "../ui_host_abi.h"
#include <limits.h>
#include <math.h>

@implementation StelcScrollSlot
@end

@implementation StelcGlassSlot
@end

@implementation StelcMenuAnchor
- (instancetype)init {
    if ((self = [super init])) {
        _menuWire = [NSData data];
    }
    return self;
}
@end

@implementation StelcEditorSync
- (instancetype)init {
    if ((self = [super init])) {
        _text = @"";
        _placeholder = @"";
        _accessoryLabel = @"";
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<StelcEditorSync id=%llu rev=%llu flags=0x%x kb=%u>",
            (unsigned long long)_editorId, (unsigned long long)_revision,
            (unsigned)_flags, (unsigned)_keyboard];
}
@end

@implementation StelcSheetSpec
- (BOOL)matchesPresentationOf:(nullable StelcSheetSpec *)other {
    if (!other) return NO;
    if (_sheetId != other.sheetId || _detents != other.detents ||
        _selectedDetent != other.selectedDetent || _flags != other.flags ||
        _hasCustomHeight != other.hasCustomHeight) {
        return NO;
    }
    return !_hasCustomHeight || _customHeight == other.customHeight;
}
@end

@implementation StelcAlertSlot
- (instancetype)init {
    if ((self = [super init])) {
        _title = @"";
        _message = @"";
        _confirm = @"";
    }
    return self;
}
@end

static inline bool wr_rgba(StelcWireReader *r, StelcIosRgba8 *out) {
    if (!wr_has(r, 4u)) return false;
    const uint8_t *p = r->data + r->pos;
    out->r = p[0];
    out->g = p[1];
    out->b = p[2];
    out->a = p[3];
    r->pos += 4u;
    return true;
}

static inline bool is_nonneg_finite(float v) {
    return isfinite(v) && v >= 0.0f;
}

static inline bool wr_rect(StelcWireReader *r, CGRect *out) {
    float x = 0, y = 0, w = 0, h = 0;
    if (!wr_f32(r, &x) || !wr_f32(r, &y) || !wr_f32(r, &w) || !wr_f32(r, &h)) return false;
    if (!isfinite(x) || !isfinite(y) || !is_nonneg_finite(w) || !is_nonneg_finite(h)) return false;
    *out = CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
    return true;
}

static const uint16_t kSeamPublicFlags =
    STELC_IOS_SEAM_FLAG_SYNC_TRANSACTION |
    STELC_IOS_SEAM_FLAG_WAKE_PARENT |
    STELC_IOS_SEAM_FLAG_WAKE_SHEET |
    STELC_IOS_SEAM_FLAG_IS_SHEET |
    STELC_IOS_SEAM_FLAG_HAS_EFFECTS;

static const uint16_t kSeamWireFlags =
    kSeamPublicFlags |
    STELC_IOS_SEAM_FLAG_HAS_EDITOR |
    STELC_IOS_SEAM_FLAG_HAS_SHEET |
    STELC_IOS_SEAM_FLAG_HAS_ALERT;

static const uint8_t kScrollFlags =
    STELC_IOS_SCROLL_FLAG_ALWAYS_BOUNCE_VERTICAL |
    STELC_IOS_SCROLL_FLAG_SCROLLS_TO_TOP |
    STELC_IOS_SCROLL_FLAG_SHOW_INDICATOR |
    STELC_IOS_SCROLL_FLAG_OVERLAY;

static const uint8_t kGlassPublicFlags =
    STELC_IOS_GLASS_FLAG_INTERACTIVE |
    STELC_IOS_GLASS_FLAG_CAPSULE |
    STELC_IOS_GLASS_FLAG_BLOCKS_SCROLL |
    STELC_IOS_GLASS_FLAG_PROMINENT;

static const uint8_t kGlassWireFlags =
    kGlassPublicFlags |
    STELC_IOS_GLASS_FLAG_HAS_GROUP |
    STELC_IOS_GLASS_FLAG_HAS_CLIP |
    STELC_IOS_GLASS_FLAG_HAS_TINT;

static const uint8_t kMenuPublicFlags =
    STELC_IOS_MENU_FLAG_PRIMARY_TAP |
    STELC_IOS_MENU_FLAG_CONTEXT_LONG_PRESS |
    STELC_IOS_MENU_FLAG_OVERLAY;

static const uint8_t kMenuWireFlags =
    kMenuPublicFlags |
    STELC_IOS_MENU_FLAG_HAS_CLIP;

static const uint16_t kEditorPublicFlags =
    STELC_IOS_EDITOR_FLAG_SECRET |
    STELC_IOS_EDITOR_FLAG_MULTILINE |
    STELC_IOS_EDITOR_FLAG_AUTOCORRECT |
    STELC_IOS_EDITOR_FLAG_DARK |
    STELC_IOS_EDITOR_FLAG_OVERLAY |
    STELC_IOS_EDITOR_FLAG_SELECT_ALL |
    STELC_IOS_EDITOR_FLAG_ACCESSORY_BAR |
    STELC_IOS_EDITOR_FLAG_ACCESSORY_STEP |
    STELC_IOS_EDITOR_FLAG_ACCESSORY_SIGN |
    STELC_IOS_EDITOR_FLAG_ACCESSORY_NEGATIVE |
    STELC_IOS_EDITOR_FLAG_CLEAR_BUTTON;

static const uint16_t kEditorWireFlags =
    kEditorPublicFlags |
    STELC_IOS_EDITOR_FLAG_HAS_CONTENT_TYPE |
    STELC_IOS_EDITOR_FLAG_HAS_CLIP;

static const uint8_t kDetentFlags =
    STELC_IOS_DETENT_FLAG_MEDIUM |
    STELC_IOS_DETENT_FLAG_LARGE |
    STELC_IOS_DETENT_FLAG_CUSTOM;

static const uint8_t kSheetPublicFlags =
    STELC_IOS_SHEET_FLAG_GRABBER |
    STELC_IOS_SHEET_FLAG_UNDIMMED_MEDIUM |
    STELC_IOS_SHEET_FLAG_SCROLL_EXPANDS |
    STELC_IOS_SHEET_FLAG_GLASS_BACKGROUND;

static const uint8_t kSheetWireFlags =
    kSheetPublicFlags |
    STELC_IOS_SHEET_FLAG_HAS_CUSTOM_HEIGHT;

@implementation StelcSeamFrame

- (instancetype)init {
    if ((self = [super init])) {
        _scrolls = @[];
        _glass = @[];
        _menus = @[];
    }
    return self;
}

+ (nullable instancetype)decodeBytes:(nullable const uint8_t *)bytes length:(size_t)length {
    if (!bytes || length < STELC_IOS_SEAM_HEADER_BYTES) return nil;
    StelcWireReader r = { .data = bytes, .len = length, .pos = 0u };

    uint32_t magic = 0, seq = 0, reserved = 0;
    uint16_t version = 0, hdrFlags = 0, navDepth = 0;
    uint16_t scrollCount = 0, glassCount = 0, menuCount = 0;
    if (!wr_u32(&r, &magic) || !wr_u16(&r, &version) || !wr_u16(&r, &hdrFlags) ||
        !wr_u32(&r, &seq) || !wr_u16(&r, &navDepth) ||
        !wr_u16(&r, &scrollCount) || !wr_u16(&r, &glassCount) || !wr_u16(&r, &menuCount) ||
        !wr_u32(&r, &reserved)) {
        return nil;
    }
    if (magic != STELC_IOS_SEAM_MAGIC || version != STELC_IOS_SEAM_VERSION) return nil;
    if ((hdrFlags & (uint16_t)~kSeamWireFlags) != 0u || reserved != 0u) return nil;

    // Bound-check fixed section sizes before allocating arrays.
    size_t rem = r.len - r.pos;
    if (scrollCount > rem / STELC_IOS_SCROLL_SLOT_BYTES) return nil;
    rem -= (size_t)scrollCount * STELC_IOS_SCROLL_SLOT_BYTES;
    if (glassCount > rem / STELC_IOS_GLASS_SLOT_BYTES) return nil;
    rem -= (size_t)glassCount * STELC_IOS_GLASS_SLOT_BYTES;
    if (menuCount > rem / STELC_IOS_MENU_ANCHOR_HEADER_BYTES) return nil;

    NSMutableArray<StelcScrollSlot *> *scrolls = [NSMutableArray arrayWithCapacity:scrollCount];
    for (uint16_t i = 0; i < scrollCount; i++) {
        uint64_t slotId = 0;
        CGRect rect = CGRectZero;
        float contentH = 0, offsetY = 0, topInset = 0, bottomInset = 0;
        uint32_t offsetRev = 0;
        uint8_t flags = 0, kbDismiss = 0;
        uint16_t pad = 0;
        if (!wr_u64(&r, &slotId) || !wr_rect(&r, &rect) ||
            !wr_f32(&r, &contentH) || !wr_f32(&r, &offsetY) || !wr_u32(&r, &offsetRev) ||
            !wr_f32(&r, &topInset) || !wr_f32(&r, &bottomInset) ||
            !wr_u8(&r, &flags) || !wr_u8(&r, &kbDismiss) || !wr_u16(&r, &pad)) {
            return nil;
        }
        if (slotId == 0u || !is_nonneg_finite(contentH) || !isfinite(offsetY) ||
            !is_nonneg_finite(topInset) || !is_nonneg_finite(bottomInset) ||
            (flags & (uint8_t)~kScrollFlags) != 0u ||
            kbDismiss > STELC_IOS_KB_DISMISS_INTERACTIVE || pad != 0u) {
            return nil;
        }
        StelcScrollSlot *s = [[StelcScrollSlot alloc] init];
        s.slotId = slotId;
        s.rect = rect;
        s.contentHeight = contentH;
        s.offsetY = offsetY;
        s.offsetRevision = offsetRev;
        s.topInset = topInset;
        s.bottomInset = bottomInset;
        s.flags = flags;
        s.keyboardDismiss = kbDismiss;
        [scrolls addObject:s];
    }

    NSMutableArray<StelcGlassSlot *> *glass = [NSMutableArray arrayWithCapacity:glassCount];
    for (uint16_t i = 0; i < glassCount; i++) {
        uint64_t slotId = 0;
        uint32_t groupId = 0;
        CGRect rect = CGRectZero, clip = CGRectZero;
        float radius = 0;
        StelcIosRgba8 tint = {0, 0, 0, 0};
        uint8_t style = 0, appearance = 0, flags = 0, pad = 0;
        if (!wr_u64(&r, &slotId) || !wr_u32(&r, &groupId) ||
            !wr_rect(&r, &rect) || !wr_rect(&r, &clip) ||
            !wr_f32(&r, &radius) || !wr_rgba(&r, &tint) ||
            !wr_u8(&r, &style) || !wr_u8(&r, &appearance) ||
            !wr_u8(&r, &flags) || !wr_u8(&r, &pad)) {
            return nil;
        }
        if (slotId == 0u || !is_nonneg_finite(radius) ||
            style > STELC_IOS_GLASS_STYLE_CLEAR ||
            appearance > STELC_IOS_GLASS_APPEARANCE_LIGHT ||
            (flags & (uint8_t)~kGlassWireFlags) != 0u || pad != 0u) {
            return nil;
        }
        StelcGlassSlot *g = [[StelcGlassSlot alloc] init];
        g.slotId = slotId;
        g.hasGroup = (flags & STELC_IOS_GLASS_FLAG_HAS_GROUP) != 0u;
        g.groupId = g.hasGroup ? groupId : 0u;
        g.rect = rect;
        g.hasClip = (flags & STELC_IOS_GLASS_FLAG_HAS_CLIP) != 0u;
        g.clipRect = g.hasClip ? clip : CGRectZero;
        g.cornerRadius = radius;
        g.hasTint = (flags & STELC_IOS_GLASS_FLAG_HAS_TINT) != 0u;
        g.tint = g.hasTint ? tint : (StelcIosRgba8){0, 0, 0, 0};
        g.style = style;
        g.appearance = appearance;
        g.flags = (uint8_t)(flags & kGlassPublicFlags);
        [glass addObject:g];
    }

    NSMutableArray<StelcMenuAnchor *> *menus = [NSMutableArray arrayWithCapacity:menuCount];
    for (uint16_t i = 0; i < menuCount; i++) {
        uint64_t anchorId = 0, scrollSlotId = 0;
        CGRect rect = CGRectZero, clip = CGRectZero;
        uint32_t wireLen = 0;
        uint8_t flags = 0, pad8 = 0;
        uint16_t pad16 = 0;
        if (!wr_u64(&r, &anchorId) || !wr_u64(&r, &scrollSlotId) ||
            !wr_rect(&r, &rect) || !wr_rect(&r, &clip) ||
            !wr_u32(&r, &wireLen) || !wr_u8(&r, &flags) ||
            !wr_u8(&r, &pad8) || !wr_u16(&r, &pad16)) {
            return nil;
        }
        if (anchorId == 0u || wireLen > STELC_IOS_MAX_MENU_WIRE_BYTES ||
            (flags & (uint8_t)~kMenuWireFlags) != 0u || pad8 != 0u || pad16 != 0u ||
            !wr_has(&r, wireLen)) {
            return nil;
        }
        NSData *wire = wireLen > 0u
            ? [NSData dataWithBytes:r.data + r.pos length:wireLen]
            : [NSData data];
        r.pos += wireLen;

        StelcMenuAnchor *m = [[StelcMenuAnchor alloc] init];
        m.anchorId = anchorId;
        m.scrollSlotId = scrollSlotId;
        m.rect = rect;
        m.hasClip = (flags & STELC_IOS_MENU_FLAG_HAS_CLIP) != 0u;
        m.clipRect = m.hasClip ? clip : CGRectZero;
        m.flags = (uint8_t)(flags & kMenuPublicFlags);
        m.menuWire = wire;
        [menus addObject:m];
    }

    StelcEditorSync *editor = nil;
    if (hdrFlags & STELC_IOS_SEAM_FLAG_HAS_EDITOR) {
        uint64_t editorId = 0, revision = 0;
        CGRect rect = CGRectZero, clip = CGRectZero;
        uint32_t selFrom = 0, selTo = 0, maxBytes = 0;
        float fontPt = 0;
        StelcIosRgba8 textColor = {0, 0, 0, 0}, tintColor = {0, 0, 0, 0};
        uint16_t flags = 0;
        uint8_t keyboard = 0, returnKey = 0;
        uint32_t textLen = 0, phLen = 0, ctLen = 0, accLen = 0;
        if (!wr_u64(&r, &editorId) || !wr_u64(&r, &revision) ||
            !wr_rect(&r, &rect) || !wr_rect(&r, &clip) ||
            !wr_u32(&r, &selFrom) || !wr_u32(&r, &selTo) || !wr_u32(&r, &maxBytes) ||
            !wr_f32(&r, &fontPt) || !wr_rgba(&r, &textColor) || !wr_rgba(&r, &tintColor) ||
            !wr_u16(&r, &flags) || !wr_u8(&r, &keyboard) || !wr_u8(&r, &returnKey) ||
            !wr_u32(&r, &textLen) || !wr_u32(&r, &phLen) ||
            !wr_u32(&r, &ctLen) || !wr_u32(&r, &accLen)) {
            return nil;
        }
        bool hasCt = (flags & STELC_IOS_EDITOR_FLAG_HAS_CONTENT_TYPE) != 0u;
        if (editorId == 0u || !isfinite(fontPt) || !(fontPt > 0.0f) ||
            selFrom > selTo || textLen > maxBytes ||
            (flags & (uint16_t)~kEditorWireFlags) != 0u ||
            keyboard > STELC_IOS_KEYBOARD_PLAIN ||
            returnKey > STELC_IOS_RETURN_KEY_GO ||
            (!hasCt && ctLen != 0u)) {
            return nil;
        }
        NSString *text = wr_utf8(&r, textLen, false);
        NSString *ph = text ? wr_utf8(&r, phLen, false) : nil;
        NSString *ct = (ph && hasCt) ? wr_utf8(&r, ctLen, false) : nil;
        NSString *acc = (ph && (!hasCt || ct)) ? wr_utf8(&r, accLen, false) : nil;
        if (!text || !ph || (hasCt && !ct) || !acc) return nil;

        editor = [[StelcEditorSync alloc] init];
        editor.editorId = editorId;
        editor.revision = revision;
        editor.rect = rect;
        editor.hasClip = (flags & STELC_IOS_EDITOR_FLAG_HAS_CLIP) != 0u;
        editor.clipRect = editor.hasClip ? clip : CGRectZero;
        editor.selectionFromUtf16 = selFrom;
        editor.selectionToUtf16 = selTo;
        editor.maxBytes = maxBytes;
        editor.fontPt = fontPt;
        editor.textColor = textColor;
        editor.tintColor = tintColor;
        editor.flags = (uint16_t)(flags & kEditorPublicFlags);
        editor.keyboard = keyboard;
        editor.returnKey = returnKey;
        editor.text = text;
        editor.placeholder = ph;
        editor.contentType = hasCt ? ct : nil;
        editor.accessoryLabel = acc;
    }

    StelcSheetSpec *sheet = nil;
    if (hdrFlags & STELC_IOS_SEAM_FLAG_HAS_SHEET) {
        uint64_t sheetId = 0;
        float customH = 0;
        uint8_t detents = 0, selected = 0, flags = 0, pad = 0;
        if (!wr_u64(&r, &sheetId) || !wr_f32(&r, &customH) ||
            !wr_u8(&r, &detents) || !wr_u8(&r, &selected) ||
            !wr_u8(&r, &flags) || !wr_u8(&r, &pad)) {
            return nil;
        }
        bool hasCustom = (flags & STELC_IOS_SHEET_FLAG_HAS_CUSTOM_HEIGHT) != 0u;
        if (sheetId == 0u || detents == 0u || (detents & (uint8_t)~kDetentFlags) != 0u ||
            selected > STELC_IOS_DETENT_CUSTOM ||
            (flags & (uint8_t)~kSheetWireFlags) != 0u || pad != 0u) {
            return nil;
        }
        if (selected != STELC_IOS_DETENT_AUTO) {
            uint8_t selBit = (uint8_t)(1u << (selected - 1u));
            if ((detents & selBit) == 0u) return nil;
        }
        if (hasCustom) {
            if (!isfinite(customH) || !(customH > 0.0f)) return nil;
        } else if ((detents & STELC_IOS_DETENT_FLAG_CUSTOM) != 0u || customH != 0.0f) {
            return nil;
        }
        sheet = [[StelcSheetSpec alloc] init];
        sheet.sheetId = sheetId;
        sheet.hasCustomHeight = hasCustom;
        sheet.customHeight = hasCustom ? customH : 0.0f;
        sheet.detents = detents;
        sheet.selectedDetent = selected;
        sheet.flags = (uint8_t)(flags & kSheetPublicFlags);
    }

    StelcAlertSlot *alert = nil;
    if (hdrFlags & STELC_IOS_SEAM_FLAG_HAS_ALERT) {
        uint32_t alertId = 0, flags = 0, titleLen = 0, msgLen = 0;
        uint16_t confirmLen = 0, cancelLen = 0;
        if (!wr_u32(&r, &alertId) || !wr_u32(&r, &flags) ||
            !wr_u32(&r, &titleLen) || !wr_u32(&r, &msgLen) ||
            !wr_u16(&r, &confirmLen) || !wr_u16(&r, &cancelLen)) {
            return nil;
        }
        if (alertId == 0u || alertId > (uint32_t)INT32_MAX ||
            ((uint64_t)flags & ~UI_ALERT_FLAGS_MASK) != 0u ||
            ((uint64_t)flags & UI_ALERT_STYLE_MASK) == 3u ||
            titleLen == 0u || titleLen > UI_ALERT_MAX_TEXT_BYTES ||
            msgLen > UI_ALERT_MAX_TEXT_BYTES ||
            confirmLen == 0u || confirmLen > UI_ALERT_MAX_BUTTON_BYTES ||
            cancelLen > UI_ALERT_MAX_BUTTON_BYTES) {
            return nil;
        }
        NSString *title = wr_utf8(&r, titleLen, true);
        NSString *msg = title ? wr_utf8(&r, msgLen, true) : nil;
        NSString *confirm = msg ? wr_utf8(&r, confirmLen, true) : nil;
        NSString *cancel = (confirm && cancelLen > 0u) ? wr_utf8(&r, cancelLen, true) : nil;
        if (!title || !msg || !confirm || (cancelLen > 0u && !cancel)) return nil;

        alert = [[StelcAlertSlot alloc] init];
        alert.alertId = (int32_t)alertId;
        alert.flags = flags;
        alert.title = title;
        alert.message = msg;
        alert.confirm = confirm;
        alert.cancel = cancelLen > 0u ? cancel : nil;
    }

    if (r.pos != r.len) return nil;

    StelcSeamFrame *frame = [[StelcSeamFrame alloc] init];
    frame.flags = (uint16_t)(hdrFlags & kSeamPublicFlags);
    frame.seq = seq;
    frame.navDepth = navDepth;
    frame.scrolls = scrolls;
    frame.glass = glass;
    frame.menus = menus;
    frame.editor = editor;
    frame.sheet = sheet;
    frame.alert = alert;
    return frame;
}

@end
