// DYPI 智能视频进度条：>30 秒完整轨道常显；<=30 秒仅显示已播放段。
// 参考 DYKiller 的 AWEDProgressStateChangeContainer / AWEFeedProgressSlider 实现。
// 视频时长单位为毫秒（AWEDProgressCoreContainer.videoDuration）。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Forward declaration for the return type used below.
@class AWEFeedProgressSlider;

// Give Logos/Clang a complete Objective-C type. The original forward declaration
// made `[self respondsToSelector:]` invalid inside the generated hook method.
@interface AWEDProgressStateChangeContainer : NSObject
- (AWEFeedProgressSlider *)progressSlider;
- (BOOL)shouldTransparentProgressSliderOnStableState;
@end

@interface AWEFeedProgressSlider : UIView
@property (nonatomic, weak) id progressSliderDelegate;
@property (nonatomic, strong) UIView *sliderRightView;
@end

static const double kDYPIProgressThresholdMS = 30000.0;

static double DYPIProgressDurationForSlider(id slider) {
    if (!slider) return 0;
    id core = nil;
    SEL delegateSel = NSSelectorFromString(@"progressSliderDelegate");
    if ([slider respondsToSelector:delegateSel]) {
        core = ((id (*)(id, SEL))objc_msgSend)(slider, delegateSel);
    }
    SEL durationSel = NSSelectorFromString(@"videoDuration");
    if (core && [core respondsToSelector:durationSel]) {
        return ((double (*)(id, SEL))objc_msgSend)(core, durationSel);
    }
    return 0;
}

static void DYPIApplySmartProgressTrack(id slider) {
    if (![slider isKindOfClass:UIView.class]) return;

    // DYKiller 头文件确认 sliderRightView 是整条未播放轨道；
    // 已播放段与拇指绘制在其上方，因此仅隐藏该轨道即可保留已播放部分。
    SEL rightViewSel = NSSelectorFromString(@"sliderRightView");
    if (![slider respondsToSelector:rightViewSel]) return;

    UIView *rightTrack = ((id (*)(id, SEL))objc_msgSend)(slider, rightViewSel);
    if (![rightTrack isKindOfClass:UIView.class]) return;

    double durationMS = DYPIProgressDurationForSlider(slider);
    if (durationMS <= 0) {
        rightTrack.alpha = 1.0;
        return;
    }

    // >30s：显示完整轨道；<=30s：只隐藏未播放轨道。
    rightTrack.alpha = durationMS > kDYPIProgressThresholdMS ? 1.0 : 0.0;
}

%hook AWEDProgressStateChangeContainer

- (BOOL)shouldTransparentProgressSliderOnStableState {
    id slider = nil;
    SEL sliderSel = NSSelectorFromString(@"progressSlider");
    if ([self respondsToSelector:sliderSel]) {
        slider = ((id (*)(id, SEL))objc_msgSend)(self, sliderSel);
    }
    double durationMS = DYPIProgressDurationForSlider(slider);

    // 时长已知时强制保持进度条本体可见：
    // 长视频显示完整轨道；短视频由下方 hook 隐藏未播放轨道。
    if (durationMS > 0) {
        return NO;
    }
    return %orig;
}

%end

%hook AWEFeedProgressSlider

- (void)layoutSubviews {
    %orig;
    DYPIApplySmartProgressTrack(self);
}

%end

%ctor {
    %init;
}
