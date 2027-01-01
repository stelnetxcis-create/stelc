// Transparent UIScrollView proxy providing native iOS scroll physics,
// rubber-banding, scroll indicators, scrolls-to-top, and interactive keyboard
// dismissal over a Metal-rendered pkg/ui surface.
#pragma once

#import <UIKit/UIKit.h>
#import "StelcSeamFrame.h"

NS_ASSUME_NONNULL_BEGIN

@class StelcScrollProxy;

@protocol StelcScrollProxyDelegate <NSObject>
/// Reports a vertical offset update (phase is STELC_IOS_SCROLL_PHASE_*).
- (void)scrollProxy:(StelcScrollProxy *)proxy
     didSyncOffsetY:(CGFloat)offsetY
              phase:(uint32_t)phase
     offsetRevision:(uint32_t)offsetRevision;
/// Called when the pan gesture takes over; the delegate must cancel any active touch,
/// because subsequent touchMoved/touchEnded/touchCancelled callbacks are suppressed.
- (void)scrollProxyWillBeginDragging:(StelcScrollProxy *)proxy;
/// Returns YES when Stelc captured the pointer (STELC_IOS_REQ_DRAGGING or STELC_IOS_REQ_CAPTURE).
- (BOOL)scrollProxy:(StelcScrollProxy *)proxy touchBegan:(UITouch *)touch atStagePoint:(CGPoint)point;
- (void)scrollProxy:(StelcScrollProxy *)proxy touchMoved:(UITouch *)touch atStagePoint:(CGPoint)point;
- (void)scrollProxy:(StelcScrollProxy *)proxy touchEnded:(UITouch *)touch atStagePoint:(CGPoint)point;
- (void)scrollProxy:(StelcScrollProxy *)proxy touchCancelled:(UITouch *)touch atStagePoint:(CGPoint)point;
@end

@interface StelcScrollProxy : UIScrollView

@property(nonatomic, readonly) uint64_t slotId;
@property(nonatomic, readonly) uint32_t lastOffsetRevision;
@property(nonatomic, weak, nullable) id<StelcScrollProxyDelegate> proxyDelegate;
@property(nonatomic, weak, nullable) UIView *stageView;
/// Stage-space CGRect values (e.g. blocking glass chrome) where touches pass through.
@property(nonatomic, copy) NSArray<NSValue *> *blockingRects;
/// Disables scrolls-to-top while a modal sheet or alert covers the surface.
@property(nonatomic) BOOL modalPresented;

- (instancetype)initWithSlotId:(uint64_t)slotId NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(CGRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

- (void)applySlot:(StelcScrollSlot *)slot
   viewportHeight:(CGFloat)viewportHeight
       safeBottom:(CGFloat)safeBottom
   keyboardBottom:(CGFloat)keyboardBottom;

- (void)updateIndicatorInsetsForViewportHeight:(CGFloat)viewportHeight
                                    safeBottom:(CGFloat)safeBottom
                                keyboardBottom:(CGFloat)keyboardBottom;

@end

NS_ASSUME_NONNULL_END
