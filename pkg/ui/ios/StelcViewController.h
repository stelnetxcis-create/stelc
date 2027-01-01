#import <UIKit/UIKit.h>
#include "StelcIosAbi.h"

/// One Stelc window per controller. Link the app's generated StelcApp.h and
/// archive (or pass StelcIosCallbacks), this adapter, and mac/metal_mac.m.
/// Main thread only.
@interface StelcViewController : UIViewController
- (instancetype)initWithSnapshotURL:(NSURL *)url;
- (instancetype)initWithCallbacks:(const StelcIosCallbacks *)callbacks;
- (instancetype)initWithSnapshotURL:(NSURL *)url
                          callbacks:(const StelcIosCallbacks *)callbacks;
@end
