#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreFoundation/CoreFoundation.h>

// Douyin 41.4.0: AWEFeedProgressSlider.progressSliderDelegate is
// AWEDProgressCoreContainer; videoDuration is reported in milliseconds.
@interface AWEFeedProgressSlider : UIView
@property (nonatomic, weak) id progressSliderDelegate;
@property (nonatomic, strong) UIView *sliderRightView;
@end

static CFStringRef const kDYPIProgressDomain = CFSTR("com.dy.publishinfo");
static NSString * const kDYPIShortProgressKey = @"DYPI_ShowShortVideoPlayedProgress";
static const void *kDYPIOriginalTrackAlphaKey = &kDYPIOriginalTrackAlphaKey;
static NSHashTable<AWEFeedProgressSlider *> *gDYPIProgressSliders;

static BOOL DYPIShortProgressEnabled(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)kDYPIShortProgressKey,
                                                         kDYPIProgressDomain);
    if (!value) return YES;
    BOOL enabled = YES;
    if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
        enabled = CFBooleanGetValue((CFBooleanRef)value);
    } else if ([(__bridge id)value respondsToSelector:@selector(boolValue)]) {
        enabled = [(__bridge id)value boolValue];
    }
    CFRelease(value);
    return enabled;
}

static double DYPIShortVideoDurationMilliseconds(AWEFeedProgressSlider *slider) {
    id core = slider.progressSliderDelegate;
    SEL durationSelector = NSSelectorFromString(@"videoDuration");
    if (!core || ![core respondsToSelector:durationSelector]) return 0;
    double (*sendDouble)(id, SEL) = (double (*)(id, SEL))objc_msgSend;
    return sendDouble(core, durationSelector);
}

static void DYPIApplyShortProgress(AWEFeedProgressSlider *slider) {
    UIView *unplayedTrack = slider.sliderRightView;
    if (!unplayedTrack) return;

    NSNumber *savedAlpha = objc_getAssociatedObject(unplayedTrack, kDYPIOriginalTrackAlphaKey);
    if (!savedAlpha) {
        savedAlpha = @(unplayedTrack.alpha);
        objc_setAssociatedObject(unplayedTrack, kDYPIOriginalTrackAlphaKey,
                                 savedAlpha, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    double durationMs = DYPIShortVideoDurationMilliseconds(slider);
    BOOL shouldHideUnplayedTrack = DYPIShortProgressEnabled() && durationMs > 0.0 && durationMs < 30000.0;
    unplayedTrack.alpha = shouldHideUnplayedTrack ? 0.0 : savedAlpha.doubleValue;
}

static void DYPIRefreshShortProgress(void) {
    for (AWEFeedProgressSlider *slider in gDYPIProgressSliders.allObjects) {
        DYPIApplyShortProgress(slider);
    }
}

%hook AWEFeedProgressSlider

- (void)layoutSubviews {
    %orig;
    if (!gDYPIProgressSliders) gDYPIProgressSliders = [NSHashTable weakObjectsHashTable];
    [gDYPIProgressSliders addObject:self];
    DYPIApplyShortProgress(self);
}

%end

static void DYPIShortProgressPreferenceChanged(CFNotificationCenterRef center,
                                                void *observer,
                                                CFStringRef name,
                                                const void *object,
                                                CFDictionaryRef userInfo) {
    DYPIRefreshShortProgress();
}

%ctor {
    %init;
    // Preference changes are also applied immediately while the feed is visible.
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        DYPIShortProgressPreferenceChanged,
        CFSTR("com.dy.publishinfo/preferences.changed"), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}
