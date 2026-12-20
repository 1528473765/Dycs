#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Read-only helpers that format the resolution / frame rate of the video
// attached to a Douyin aweme model. Both return nil when the model does not
// expose usable values (for example image posts), so callers can simply
// skip the corresponding label segment.
NSString *DYVideoResolutionText(id awemeModel);
// Short-side badge name, e.g. 1080x1920 -> "1080P".
NSString *DYVideoResolutionNameText(id awemeModel);
NSString *DYVideoFrameRateText(id awemeModel);

#ifdef __cplusplus
}
#endif
