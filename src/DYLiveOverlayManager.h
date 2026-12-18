#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Coordinates the two live floating pills (real-time viewer count and elapsed
/// broadcast duration) on the live room / live preview page.
@interface DYLiveOverlayManager : NSObject

+ (instancetype)sharedManager;

/// Resolve the live room model from the view controller, show / refresh the
/// pills that are enabled in preferences. Safe to call on every appear.
- (void)attachToViewController:(UIViewController *)viewController;

/// Attach only if the controller resolves to a live room model; used by the
/// global UIViewController appear swizzle so non-live pages stay untouched.
- (void)attachIfLiveToViewController:(UIViewController *)viewController;

/// Called when a controller disappears; detaches only if it was the host.
- (void)handleViewControllerDidDisappear:(UIViewController *)viewController;

/// Remove all pills and stop the elapsed timer.
- (void)detach;

/// Re-read the current model and refresh pill text / visibility.
- (void)refresh;

@end

NS_ASSUME_NONNULL_END
