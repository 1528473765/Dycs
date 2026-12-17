#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>

static CFStringRef const kDYDomain = CFSTR("com.dy.publishinfo");
static NSString * const kSmartKey = @"DYPI_SmartProgress";
static NSString * const kDurationKey = @"DYPI_ShowVideoDuration";
static NSString * const kDurationStyleKey = @"DYPI_VideoDurationStyle";
static NSString * const kPlayedOnlyKey = @"DYPI_PlayedOnly";
static NSString * const kAlwaysShowKey = @"DYPI_AlwaysShowProgressBar";

static id DYReadValue(NSString *key) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, kDYDomain);
    return value ? CFBridgingRelease(value) : nil;
}
static BOOL DYBool(NSString *key, BOOL fallback) {
    id v = DYReadValue(key); return v ? [v boolValue] : fallback;
}
static NSInteger DYInteger(NSString *key, NSInteger fallback) {
    id v = DYReadValue(key); return v ? [v integerValue] : fallback;
}

@interface AWEFeedProgressSlider : UIView
@property(nonatomic, weak) id progressSliderDelegate;
@property(nonatomic, strong) UIView *sliderRightView;
@end
@interface AWEDProgressCoreContainer : NSObject
@property(nonatomic, strong) AWEFeedProgressSlider *progressSlider;
- (double)videoDuration;
@end
@interface AWEDProgressHidePluginContainer : NSObject
- (BOOL)shouldTransparentProgressSliderOnStableState;
@end
@interface AWEDProgressStateChangeContainer : NSObject
- (BOOL)shouldTransparentProgressSliderOnStableState;
- (void)reapplyCurrentStateAppearance;
@end

static AWEDProgressCoreContainer *DYCoreForSlider(AWEFeedProgressSlider *slider) {
    id delegate = slider.progressSliderDelegate;
    Class cls = NSClassFromString(@"AWEDProgressCoreContainer");
    return (cls && [delegate isKindOfClass:cls]) ? delegate : nil;
}
static double DYDurationForSlider(AWEFeedProgressSlider *slider) {
    AWEDProgressCoreContainer *core = DYCoreForSlider(slider);
    if (!core || ![core respondsToSelector:@selector(videoDuration)]) return 0;
    double duration = [core videoDuration];
    // Douyin's videoDuration is milliseconds.
    return duration > 0 ? duration / 1000.0 : 0;
}

// The hide/state plugins do not expose a stable public slider property in all
// Douyin 41.4.0 builds. Resolve the currently visible slider from the view tree.
static AWEFeedProgressSlider *DYFindSliderInView(UIView *view) {
    if ([view isKindOfClass:NSClassFromString(@"AWEFeedProgressSlider")])
        return (AWEFeedProgressSlider *)view;
    for (UIView *child in view.subviews) {
        AWEFeedProgressSlider *found = DYFindSliderInView(child);
        if (found) return found;
    }
    return nil;
}
static AWEFeedProgressSlider *DYCurrentSlider(void) {
    UIApplication *app = UIApplication.sharedApplication;
    for (UIWindow *window in app.windows) {
        if (window.hidden || window.alpha < 0.01) continue;
        AWEFeedProgressSlider *slider = DYFindSliderInView(window);
        if (slider) return slider;
    }
    return nil;
}
static BOOL DYShouldKeepProgressVisible(void) {
    if (DYBool(kAlwaysShowKey, NO)) return YES;
    if (!DYBool(kSmartKey, YES)) return NO;
    double duration = DYDurationForSlider(DYCurrentSlider());
    // Smart mode only pins long videos. Unknown duration falls back to Douyin.
    return duration > 30.0;
}

%hook AWEDProgressHidePluginContainer
- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (DYShouldKeepProgressVisible()) return NO;
    return %orig;
}
%end

%hook AWEDProgressStateChangeContainer
- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (DYShouldKeepProgressVisible()) return NO;
    return %orig;
}
%end

%hook AWEFeedProgressSlider
- (void)layoutSubviews {
    %orig;
    if (!DYBool(kSmartKey, YES)) return;
    UIView *unplayed = [self respondsToSelector:@selector(sliderRightView)] ? self.sliderRightView : nil;
    if (!unplayed) return;
    double duration = DYDurationForSlider(self);
    BOOL smartShortVideo = DYBool(kSmartKey, YES) && duration > 0 && duration <= 30.0;
    // Played-only is an independent option; smart mode applies the same visual
    // treatment automatically to videos of 30 seconds or less.
    BOOL hideUnplayed = DYBool(kPlayedOnlyKey, NO) || smartShortVideo;
    unplayed.alpha = hideUnplayed ? 0.0 : 1.0;
    unplayed.hidden = hideUnplayed;
}
%end

// A small, independent duration readout. Placement values mirror DYKiller:
// 0 off, 1 inline, 2 trailing-above, 3 trailing-below, 4 split-above, 5 split-below.
static const void *kDYDurationLabelLeft = &kDYDurationLabelLeft;
static const void *kDYDurationLabelRight = &kDYDurationLabelRight;
static NSString *DYTimeString(double seconds) {
    NSInteger s = MAX(0, (NSInteger)floor(seconds));
    NSInteger h = s / 3600, m = (s % 3600) / 60, r = s % 60;
    return h ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)r]
             : [NSString stringWithFormat:@"%ld:%02ld", (long)m, (long)r];
}
static UILabel *DYLabel(UIView *host, const void *key) {
    UILabel *label = objc_getAssociatedObject(host, key);
    if (!label) {
        label = [UILabel new]; label.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightSemibold];
        label.textColor = UIColor.whiteColor; label.shadowColor = [UIColor colorWithWhite:0 alpha:0.55];
        label.shadowOffset = CGSizeMake(0, 1); label.userInteractionEnabled = NO;
        [host addSubview:label]; objc_setAssociatedObject(host, key, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return label;
}
static void DYUpdateDurationLabels(AWEFeedProgressSlider *slider, double elapsed, double total) {
    UIView *host = slider.superview; if (!host) return;
    NSInteger style = DYInteger(kDurationStyleKey, 1);
    if (!DYBool(kDurationKey, NO) || style < 1 || style > 5 || total <= 0) {
        UILabel *l = objc_getAssociatedObject(host, kDYDurationLabelLeft), *r = objc_getAssociatedObject(host, kDYDurationLabelRight);
        l.hidden = YES; r.hidden = YES; return;
    }
    UILabel *left = DYLabel(host, kDYDurationLabelLeft), *right = DYLabel(host, kDYDurationLabelRight);
    left.hidden = NO; right.hidden = NO;
    // Some builds report progress in milliseconds while others report seconds.
    if (elapsed > total * 2.0) elapsed /= 1000.0;
    elapsed = MIN(MAX(elapsed, 0.0), total);
    NSString *now = DYTimeString(elapsed), *end = DYTimeString(total);
    left.text = style == 2 || style == 3 ? [NSString stringWithFormat:@"%@ / %@", now, end] : now;
    right.text = (style == 2 || style == 3) ? @"" : end;
    CGFloat y = CGRectGetMinY(slider.frame);
    BOOL above = (style == 2 || style == 4), below = (style == 3 || style == 5);
    CGFloat labelY = above ? y - 15 : (below ? CGRectGetMaxY(slider.frame) + 1 : y - 1);
    CGFloat h = 13;
    if (style == 1) {
        left.frame = CGRectMake(CGRectGetMinX(slider.frame), labelY, 52, h);
        right.frame = CGRectMake(CGRectGetMaxX(slider.frame) - 52, labelY, 52, h);
        left.textAlignment = NSTextAlignmentLeft; right.textAlignment = NSTextAlignmentRight;
    } else if (style == 2 || style == 3) {
        left.frame = CGRectMake(CGRectGetMinX(slider.frame), labelY, CGRectGetWidth(slider.frame), h);
        left.textAlignment = NSTextAlignmentRight; right.frame = CGRectZero;
    } else {
        left.frame = CGRectMake(CGRectGetMinX(slider.frame), labelY, 52, h);
        right.frame = CGRectMake(CGRectGetMaxX(slider.frame) - 52, labelY, 52, h);
        left.textAlignment = NSTextAlignmentLeft; right.textAlignment = NSTextAlignmentRight;
    }
    [host bringSubviewToFront:left]; [host bringSubviewToFront:right];
}

%hook AWEDProgressCoreContainer
- (void)updateProgressSliderWithTime:(double)time totalDuration:(double)duration {
    %orig;
    AWEFeedProgressSlider *slider = [self respondsToSelector:@selector(progressSlider)] ? self.progressSlider : nil;
    double total = [self respondsToSelector:@selector(videoDuration)] ? [self videoDuration] / 1000.0 : duration;
    DYUpdateDurationLabels(slider, time, total);
}
%end

%hook AWEFeedProgressSlider
- (void)setFrame:(CGRect)frame { %orig; UILabel *l = objc_getAssociatedObject(self.superview, kDYDurationLabelLeft); if (l) DYUpdateDurationLabels(self, 0, DYDurationForSlider(self)); }
- (void)setAlpha:(CGFloat)alpha { %orig; UIView *host = self.superview; UILabel *l = objc_getAssociatedObject(host, kDYDurationLabelLeft); UILabel *r = objc_getAssociatedObject(host, kDYDurationLabelRight); l.hidden = alpha <= 0.01; r.hidden = alpha <= 0.01; }
- (void)setHidden:(BOOL)hidden { %orig; UIView *host = self.superview; UILabel *l = objc_getAssociatedObject(host, kDYDurationLabelLeft); UILabel *r = objc_getAssociatedObject(host, kDYDurationLabelRight); l.hidden = hidden; r.hidden = hidden; }
%end
