#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

// Renders the split pill badge shown next to the publish info, e.g.
// [ 1080P | 30fps ] with a translucent resolution segment and a transparent
// frame-rate segment. tintColor is the user's publish-info text color, so
// the badge follows the same color setting; nil means white. Either text
// may be nil to render a single-segment badge. Returns nil when both are
// empty. Results are cached by text pair and color.
UIImage *DYVideoBadgeImage(NSString *resolutionName, NSString *frameRateText, UIColor *tintColor);

#ifdef __cplusplus
}
#endif
