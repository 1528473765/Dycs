// Short-video progress: make Douyin's native slider visible for videos under
// 30 seconds, then mask only the unplayed track. The played segment remains
// Douyin's native progress view, so playback and seeking stay native.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>

@interface AWEFeedProgressSlider : UIView
@property (nonatomic, weak) id progressSliderDelegate;
@property (nonatomic, strong) UIView *sliderRightView;
@end

@interface AWEDProgressCoreContainer : NSObject
- (double)videoDuration;
- (id)stateChangeContainer;
- (BOOL)shouldTransparentProgressSliderOnStableState;
@end

@interface AWEDProgressStateChangeContainer : NSObject
- (AWEFeedProgressSlider *)progressSlider;
- (BOOL)shouldTransparentProgressSliderOnStableState;
- (void)reapplyCurrentStateAppearance;
@end

static CFStringRef const kDYPIProgressDomain = CFSTR("com.dy.publishinfo");
static NSString * const kDYPIShortProgressKey = @"DYPI_ShowShortVideoPlayedProgress";
static const void *kDYPITrackMaskKey = &kDYPITrackMaskKey;
static NSHashTable<AWEFeedProgressSlider *> *gDYPIProgressSliders;
static NSHashTable<AWEDProgressStateChangeContainer *> *gDYPIProgressStates;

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

static AWEDProgressCoreContainer *DYPIProgressCore(AWEFeedProgressSlider *slider) {
    id core = slider.progressSliderDelegate;
    if ([core respondsToSelector:@selector(videoDuration)]) return core;
    return nil;
}

static double DYPIShortVideoDurationMs(AWEFeedProgressSlider *slider) {
    AWEDProgressCoreContainer *core = DYPIProgressCore(slider);
    return core ? [core videoDuration] : 0.0;
}

static BOOL DYPIIsTargetShortVideo(AWEFeedProgressSlider *slider) {
    if (!DYPIShortProgressEnabled()) return NO;
    double durationMs = DYPIShortVideoDurationMs(slider);
    return durationMs > 0.0 && durationMs < 30000.0;
}

// Apply a transparent layer mask to the whole unplayed track. Do not change
// alpha/hidden/frame: Douyin rewrites those during playback and seeking.
static void DYPIApplyUnplayedTrackMask(AWEFeedProgressSlider *slider) {
    UIView *track = slider.sliderRightView;
    if (!track) return;

    CALayer *mask = objc_getAssociatedObject(track, kDYPITrackMaskKey);
    BOOL ownsMask = mask && track.layer.mask == mask;
    BOOL hideTrack = DYPIIsTargetShortVideo(slider);

    if (!hideTrack) {
        if (ownsMask) track.layer.mask = nil;
        objc_setAssociatedObject(track, kDYPITrackMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // Respect a mask installed by Douyin or another tweak.
    if (track.layer.mask && !ownsMask) return;
    if (!mask) {
        mask = [CALayer layer];
        objc_setAssociatedObject(track, kDYPITrackMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = track.bounds;
    mask.backgroundColor = [UIColor clearColor].CGColor;
    if (!ownsMask) track.layer.mask = mask;
    [CATransaction commit];
}

static void DYPIRefreshShortProgress(void) {
    for (AWEFeedProgressSlider *slider in gDYPIProgressSliders.allObjects) {
        DYPIApplyUnplayedTrackMask(slider);
    }
    for (AWEDProgressStateChangeContainer *state in gDYPIProgressStates.allObjects) {
        AWEFeedProgressSlider *slider = [state progressSlider];
        if (slider && DYPIIsTargetShortVideo(slider)) {
            // Re-ask Douyin's own state machine to restore the native slider
            // after its normal short-video transparency decision.
            [state reapplyCurrentStateAppearance];
            DYPIApplyUnplayedTrackMask(slider);
        }
    }
}

%hook AWEDProgressCoreContainer

- (BOOL)shouldTransparentProgressSliderOnStableState {
    double durationMs = [self videoDuration];
    if (DYPIShortProgressEnabled() && durationMs > 0.0 && durationMs < 30000.0) {
        return NO;
    }
    return %orig;
}

%end

%hook AWEDProgressStateChangeContainer

- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (!gDYPIProgressStates) gDYPIProgressStates = [NSHashTable weakObjectsHashTable];
    [gDYPIProgressStates addObject:self];

    AWEFeedProgressSlider *slider = [self progressSlider];
    if (slider && DYPIIsTargetShortVideo(slider)) return NO;
    return %orig;
}

- (void)reapplyCurrentStateAppearance {
    %orig;
    AWEFeedProgressSlider *slider = [self progressSlider];
    if (slider) DYPIApplyUnplayedTrackMask(slider);
}

%end

%hook AWEFeedProgressSlider

- (void)layoutSubviews {
    %orig;
    if (!gDYPIProgressSliders) gDYPIProgressSliders = [NSHashTable weakObjectsHashTable];
    [gDYPIProgressSliders addObject:self];

    id core = DYPIProgressCore(self);
    if ([core respondsToSelector:@selector(stateChangeContainer)]) {
        id state = [core stateChangeContainer];
        if (state && [state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) {
            if (!gDYPIProgressStates) gDYPIProgressStates = [NSHashTable weakObjectsHashTable];
            [gDYPIProgressStates addObject:state];
            if (DYPIIsTargetShortVideo(self)) [state reapplyCurrentStateAppearance];
        }
    }
    DYPIApplyUnplayedTrackMask(self);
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
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        DYPIShortProgressPreferenceChanged,
        CFSTR("com.dy.publishinfo/preferences.changed"), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}
