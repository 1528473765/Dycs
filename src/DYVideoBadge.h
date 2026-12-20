#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

// Renders the split pill badge shown next to the publish info, e.g.
// [ 1080P | 30fps ] with a light resolution segment and a dark frame-rate
// segment. Either text may be nil to render a single-segment badge.
// Returns nil when both are empty. Results are cached by text pair.
UIImage *DYVideoBadgeImage(NSString *resolutionName, NSString *frameRateText);

#ifdef __cplusplus
}
#endif
