#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>

static CFStringRef const kDYDomain = CFSTR("com.dy.publishinfo");
static NSString * const kSmartKey = @"DYPI_SmartProgress";
static NSString * const kDurationKey = @"DYPI_ShowVideoDuration";
static NSString * const kDurationStyleKey = @"DYPI_VideoDurationStyle";
static NSString * const kPlayedOnlyKey = @"DYPI_PlayedOnly";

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
static void DYWriteBool(NSString *key, BOOL value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, value ? kCFBooleanTrue : kCFBooleanFalse, kDYDomain);
    CFPreferencesAppSynchronize(kDYDomain);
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
    // Douyin's videoDuration is milliseconds (same source used by DYKiller).
    return duration > 0 ? duration / 1000.0 : 0;
}

%hook AWEDProgressHidePluginContainer
- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (DYBool(kSmartKey, YES)) return NO;
    return %orig;
}
%end

%hook AWEDProgressStateChangeContainer
- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (DYBool(kSmartKey, YES)) return NO;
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
    // Unknown duration: do not hide the track; this avoids falsely treating
    // a long video as a short one during feed-cell reuse / async model binding.
    BOOL hideUnplayed = duration > 0 && duration <= 30.0 && DYBool(kPlayedOnlyKey, YES);
    unplayed.alpha = hideUnplayed ? 0.0 : 1.0;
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
    NSInteger style = DYInteger(kDurationStyleKey, 0);
    if (!DYBool(kDurationKey, NO) || style < 1 || style > 5 || total <= 0) {
        UILabel *l = objc_getAssociatedObject(host, kDYDurationLabelLeft), *r = objc_getAssociatedObject(host, kDYDurationLabelRight);
        l.hidden = YES; r.hidden = YES; return;
    }
    UILabel *left = DYLabel(host, kDYDurationLabelLeft), *right = DYLabel(host, kDYDurationLabelRight);
    left.hidden = NO; right.hidden = NO;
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
