// 进度条增强（移植自 DYKiller）：常显、只显示已播段、在进度条旁显示已播与总时长。
#import "DYEnhancementsInternal.h"
#import "DYEnhancementsDouyin.h"
#import "DYPlaybackClean.h"
#import <objc/runtime.h>
#import <math.h>

static NSHashTable<AWEDProgressStateChangeContainer *> *gDYEnhProgressStates;
static NSHashTable<AWEFeedProgressSlider *> *gDYEnhSliders;

@class DYEnhTimeView;
static CGFloat DYEnhTimeOverlapLift(UIView *stack, id owner);

void DYEnhanceProgressAlwaysVisibleRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhanceProgressAlwaysVisibleRefresh(); });
        return;
    }
    for (AWEDProgressStateChangeContainer *state in gDYEnhProgressStates.allObjects) {
        if ([state respondsToSelector:@selector(reapplyCurrentStateAppearance)])
            [state reapplyCurrentStateAppearance];
    }
}
static void DYEnhApplyPlayedOnly(AWEFeedProgressSlider *slider) {
    UIView *track = [slider respondsToSelector:@selector(sliderRightView)] ? slider.sliderRightView : nil;
    DYEnhanceFade(track, DYEnhanceProgressPlayedOnlyOn() ? 0.0 : 1.0, CGSizeZero);
}
void DYEnhanceProgressPlayedOnlyRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhanceProgressPlayedOnlyRefresh(); });
        return;
    }
    for (AWEFeedProgressSlider *slider in gDYEnhSliders.allObjects) DYEnhApplyPlayedOnly(slider);
}

#pragma mark - 视频时长读数

typedef NS_ENUM(NSInteger, DYEnhTimeStyle) {
    DYEnhTimeStyleOff = 0,
    DYEnhTimeStyleInline = 1,
    DYEnhTimeStyleTrailingAbove = 2,
    DYEnhTimeStyleTrailingBelow = 3,
    DYEnhTimeStyleSplitAbove = 4,
    DYEnhTimeStyleSplitBelow = 5,
};
static const CGFloat DYEnhTimeAboveGap = 7;
static const CGFloat DYEnhTimeBelowGap = 4;
static const CGFloat DYEnhTimeInlineGap = 8;
static const CGFloat DYEnhTimeInlineCenter = 1;
static const long long DYEnhProgressStateWakeup = 2;
static const void *DYEnhTimeViewKey = &DYEnhTimeViewKey;
static const void *DYEnhTimeAppliedInsetKey = &DYEnhTimeAppliedInsetKey;
static const void *DYEnhTimeRequestedInsetKey = &DYEnhTimeRequestedInsetKey;
static const void *DYEnhTimeKnownTotalKey = &DYEnhTimeKnownTotalKey;
static NSHashTable<UIView *> *gDYEnhTimeContainers;

static DYEnhTimeStyle DYEnhTimeCurrentStyle(void) {
    NSInteger value = DYEnhanceProgressTimeStyle();
    return value > 0 && value <= 5 ? (DYEnhTimeStyle)value : DYEnhTimeStyleOff;
}
static BOOL DYEnhTimeStyleAbove(DYEnhTimeStyle style) {
    return style == DYEnhTimeStyleTrailingAbove || style == DYEnhTimeStyleSplitAbove;
}
static BOOL DYEnhTimeStyleSplit(DYEnhTimeStyle style) {
    return style == DYEnhTimeStyleSplitAbove || style == DYEnhTimeStyleSplitBelow || style == DYEnhTimeStyleInline;
}
static NSString *DYEnhTimeText(NSInteger seconds) {
    NSInteger h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60;
    return h > 0 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)s]
                 : [NSString stringWithFormat:@"%ld:%02ld", (long)m, (long)s];
}
static NSString *DYEnhTimeTextMatching(NSInteger seconds, NSInteger total) {
    NSInteger h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60;
    NSInteger totalHours = total / 3600, totalMinutes = total % 3600 / 60;
    if (totalHours > 0) {
        int digits = (int)[NSString stringWithFormat:@"%ld", (long)totalHours].length;
        return [NSString stringWithFormat:@"%0*ld:%02ld:%02ld", digits, (long)h, (long)m, (long)s];
    }
    return [NSString stringWithFormat:@"%0*ld:%02ld", totalMinutes >= 10 ? 2 : 1, (long)m, (long)s];
}
static UIFont *DYEnhTimeFont(void) {
    static UIFont *font;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold]; });
    return font;
}
static NSAttributedString *DYEnhTimeRun(NSString *text, CGFloat white) {
    static NSShadow *shadow;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shadow = [NSShadow new];
        shadow.shadowColor = [UIColor colorWithWhite:0 alpha:0.4];
        shadow.shadowOffset = CGSizeMake(0, 0.5);
        shadow.shadowBlurRadius = 2;
    });
    return [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: DYEnhTimeFont(),
        NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:white],
        NSShadowAttributeName: shadow,
    }];
}
static CGFloat DYEnhTimeInlineInset(NSInteger total) {
    static CGFloat cache[32];
    NSString *text = DYEnhTimeText(MAX(total, 0));
    NSUInteger length = MIN(text.length, (NSUInteger)31);
    if (cache[length] <= 0) {
        CGFloat width = [text sizeWithAttributes:@{ NSFontAttributeName: DYEnhTimeFont() }].width;
        cache[length] = ceil(width) + DYEnhTimeInlineGap;
    }
    return cache[length];
}
static AWEFeedProgressSlider *DYEnhTimeSliderIn(UIView *container) {
    Class sliderClass = NSClassFromString(@"AWEFeedProgressSlider");
    for (UIView *subview in container.subviews) {
        if ([subview isKindOfClass:sliderClass]) return (AWEFeedProgressSlider *)subview;
    }
    return nil;
}
static AWEDProgressCoreContainer *DYEnhTimeCore(AWEFeedProgressSlider *slider) {
    id delegate = slider.progressSliderDelegate;
    return [delegate isKindOfClass:NSClassFromString(@"AWEDProgressCoreContainer")] ? delegate : nil;
}
static AWEArchEventDataController *DYEnhTimeEDC(AWEDProgressCoreContainer *core) {
    return [core respondsToSelector:@selector(edc)] ? [core edc] : nil;
}
static NSInteger DYEnhTimeTotal(AWEDProgressCoreContainer *core, double playerDuration) {
    double ms = [core videoDuration];
    return (NSInteger)floor(ms > 0 ? ms / 1000.0 : playerDuration);
}
static NSInteger DYEnhTimeTotalOfEDC(AWEArchEventDataController *edc) {
    Class dataIDs = NSClassFromString(@"AWEDProgressCoreDataID");
    if ([dataIDs respondsToSelector:@selector(progressStatusVideoDuration)] && [edc respondsToSelector:@selector(sharedDataOfID:)]) {
        id duration = [edc sharedDataOfID:[dataIDs progressStatusVideoDuration]];
        double ms = [duration respondsToSelector:@selector(doubleValue)] ? [duration doubleValue] : 0;
        if (ms > 0) return (NSInteger)floor(ms / 1000.0);
    }
    return [objc_getAssociatedObject(edc, DYEnhTimeKnownTotalKey) integerValue];
}

#pragma mark - iPad 原生约束让位

@interface DYEnhPadInsets : NSObject
@property (nonatomic, weak) NSLayoutConstraint *left;
@property (nonatomic, weak) NSLayoutConstraint *right;
@property (nonatomic) CGFloat baseLeft, baseRight, lastLeft, lastRight, inset;
@end
@implementation DYEnhPadInsets
@end
static char kDYEnhPadInsetsKey;
static BOOL DYEnhTimeEqual(CGFloat a, CGFloat b) { return fabs(a - b) < 0.001; }
static void DYEnhPadRestore(DYEnhPadInsets *state) {
    if (state.left && DYEnhTimeEqual(state.left.constant, state.lastLeft)) state.left.constant = state.baseLeft;
    if (state.right && DYEnhTimeEqual(state.right.constant, state.lastRight)) state.right.constant = state.baseRight;
}
static BOOL DYEnhPadSync(UIView *slider, CGFloat inset, BOOL wakeup) {
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad || !slider) return NO;
    DYEnhPadInsets *state = objc_getAssociatedObject(slider, &kDYEnhPadInsetsKey);
    NSLayoutConstraint *left = nil, *right = nil;
    UIView *parent = slider.superview;
    if (!slider.translatesAutoresizingMaskIntoConstraints) {
        for (NSLayoutConstraint *c in parent.constraints) {
            if (!c.active || c.firstItem != slider || c.secondItem != parent || c.relation != NSLayoutRelationEqual
                || c.multiplier != 1 || c.firstAttribute != c.secondAttribute) continue;
            if (c.firstAttribute == NSLayoutAttributeLeft) left = c;
            if (c.firstAttribute == NSLayoutAttributeRight) right = c;
        }
    }
    if (state && (state.left != left || state.right != right || inset <= 0)) {
        DYEnhPadRestore(state);
        objc_setAssociatedObject(slider, &kDYEnhPadInsetsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state = nil;
    }
    if (!left || !right) return NO;
    if (inset <= 0) return YES;
    if (wakeup && (!state || !DYEnhTimeEqual(state.inset, inset))) return YES;
    if (!state) {
        state = [DYEnhPadInsets new];
        state.left = left; state.right = right;
        state.baseLeft = state.lastLeft = left.constant;
        state.baseRight = state.lastRight = right.constant;
        objc_setAssociatedObject(slider, &kDYEnhPadInsetsKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!DYEnhTimeEqual(left.constant, state.lastLeft)) state.baseLeft = left.constant;
    if (!DYEnhTimeEqual(right.constant, state.lastRight)) state.baseRight = right.constant;
    state.lastLeft = state.baseLeft + inset;
    state.lastRight = state.baseRight - inset;
    state.inset = inset;
    if (!DYEnhTimeEqual(left.constant, state.lastLeft)) left.constant = state.lastLeft;
    if (!DYEnhTimeEqual(right.constant, state.lastRight)) right.constant = state.lastRight;
    return YES;
}

#pragma mark - 上方时长让位

static const CGFloat DYEnhTimeLiftHeight = 12;
static const CGFloat DYEnhTimeOverlapLiftMax = 160;
static char kDYEnhStackLiftedKey;
static char kDYEnhStackLiftValueKey;
static NSHashTable<UIView *> *gDYEnhStackViews;
static NSHashTable<UIView *> *gDYEnhRightStacks;
static BOOL gDYEnhOverlapRefreshPending;

static BOOL DYEnhViewTreeContainsClass(UIView *view, Class cls, NSUInteger depth) {
    if (!view || !cls) return NO;
    if ([view isKindOfClass:cls]) return YES;
    if (depth == 0) return NO;
    for (UIView *subview in view.subviews) {
        if (DYEnhViewTreeContainsClass(subview, cls, depth - 1)) return YES;
    }
    return NO;
}

static NSUInteger DYEnhViewTreeCountClass(UIView *view, Class cls) {
    if (!view || !cls) return 0;
    NSUInteger count = [view isKindOfClass:cls] ? 1 : 0;
    for (UIView *subview in view.subviews) count += DYEnhViewTreeCountClass(subview, cls);
    return count;
}

static id DYEnhInteractionOwner(UIView *view) {
    Class cls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (!cls) return nil;
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:cls]) return responder;
    }
    return nil;
}

static BOOL DYEnhStackInPlayInteraction(UIView *stack) {
    return DYEnhInteractionOwner(stack) != nil;
}

static BOOL DYEnhIsRightStack(UIView *stack) {
    if (!DYEnhStackInPlayInteraction(stack)) return NO;
    if ([stack.accessibilityLabel isEqualToString:@"right"]) return YES;
    if (DYEnhViewTreeContainsClass(stack, NSClassFromString(@"AWEPlayInteractionUserProfileContainerView"), 4)) return YES;
    if (DYEnhViewTreeContainsClass(stack, NSClassFromString(@"AWEPlayInteractionListenFeedView"), 4)) return YES;
    NSUInteger buttons = DYEnhViewTreeCountClass(stack, NSClassFromString(@"AWEFeedVideoButton"));
    BOOL hasLeftAnchor = DYEnhViewTreeContainsClass(stack, NSClassFromString(@"AWEFeedAnchorContainerView"), 4);
    return buttons >= 2 && !hasLeftAnchor;
}

static BOOL DYEnhIsInfoStack(UIView *stack) {
    if (!DYEnhStackInPlayInteraction(stack)) return NO;
    Class rowClass = NSClassFromString(@"AWEBaseElementView");
    Class leftClass = NSClassFromString(@"AWEPlayInteractionLeftElement");
    if (!rowClass || !leftClass) return NO;
    for (UIView *row in stack.subviews) {
        if (![row isKindOfClass:rowClass]) continue;
        id element = nil;
        @try { element = [row valueForKey:@"element"]; } @catch (__unused NSException *exception) { element = nil; }
        if ([element isKindOfClass:leftClass]) return YES;
    }
    return NO;
}

static void DYEnhApplyStackLift(UIView *stack) {
    BOOL above = DYEnhTimeStyleAbove(DYEnhTimeCurrentStyle());
    BOOL right = above && DYEnhIsRightStack(stack);
    BOOL target = right || (above && DYEnhIsInfoStack(stack));
    BOOL owned = objc_getAssociatedObject(stack, &kDYEnhStackLiftedKey) != nil;
    if (!target) {
        if (owned) {
            DYEnhanceSetTransform(stack, CGAffineTransformIdentity);
            objc_setAssociatedObject(stack, &kDYEnhStackLiftedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(stack, &kDYEnhStackLiftValueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!gDYEnhStackViews) gDYEnhStackViews = [NSHashTable weakObjectsHashTable];
    [gDYEnhStackViews addObject:stack];
    if (right) {
        if (!gDYEnhRightStacks) gDYEnhRightStacks = [NSHashTable weakObjectsHashTable];
        [gDYEnhRightStacks addObject:stack];
    }
    // 按增量叠加位移，不直接覆写 transform：别的插件（如「抖音优化」）对同一个栈也有位移时互不覆盖。
    // 右列（拍同款/头像等）和上方时长标签实际重叠时，按重叠量多抬一点让开，标签始终留在进度条右端。
    CGFloat lift = right ? DYEnhTimeOverlapLift(stack, DYEnhInteractionOwner(stack)) : DYEnhTimeLiftHeight;
    DYEnhanceSetTransform(stack, CGAffineTransformMakeTranslation(0, -lift));
    objc_setAssociatedObject(stack, &kDYEnhStackLiftedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(stack, &kDYEnhStackLiftValueKey, @(lift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// 进度条被外部插件（如「抖音优化」的进度条位移/玻璃底栏联动）顶高后，布局早已结束，右列不会自动重新排版。
// 这里统一按「当前窗口坐标」重算右列应抬多少，并在进度容器布局/移动后延迟补算几次，直到不再重叠。
static void DYEnhanceProgressReapplyStackLifts(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhanceProgressReapplyStackLifts(); });
        return;
    }
    if (!gDYEnhStackViews || DYEnhTimeStyleAbove(DYEnhTimeCurrentStyle()) == NO) return;
    for (UIView *stack in gDYEnhStackViews.allObjects) {
        id owner = DYEnhInteractionOwner(stack);
        if (!owner) continue;
        BOOL right = DYEnhIsRightStack(stack);
        if (!right && !DYEnhIsInfoStack(stack)) continue;
        CGFloat lift = right ? DYEnhTimeOverlapLift(stack, owner) : DYEnhTimeLiftHeight;
        NSNumber *stored = objc_getAssociatedObject(stack, &kDYEnhStackLiftValueKey);
        if (stored && fabs(stored.doubleValue - lift) < 0.5) continue;
        DYEnhanceSetTransform(stack, CGAffineTransformMakeTranslation(0, -lift));
        objc_setAssociatedObject(stack, &kDYEnhStackLiftValueKey, @(lift), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(stack, &kDYEnhStackLiftedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void DYEnhanceProgressScheduleOverlapRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhanceProgressScheduleOverlapRefresh(); });
        return;
    }
    if (gDYEnhOverlapRefreshPending) return;
    gDYEnhOverlapRefreshPending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gDYEnhOverlapRefreshPending = NO;
        DYEnhanceProgressReapplyStackLifts();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DYEnhanceProgressReapplyStackLifts();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DYEnhanceProgressReapplyStackLifts();
        });
    });
}

static void DYEnhanceProgressStackLiftRefresh(void) {
    for (UIView *stack in gDYEnhStackViews.allObjects) {
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

#pragma mark - 读数视图

static CGFloat DYEnhTimeMarginInset(AWEArchEventDataController *edc) {
    if (!edc) return 0;
    CGFloat inset = DYEnhTimeCurrentStyle() == DYEnhTimeStyleInline
        ? DYEnhTimeInlineInset(DYEnhTimeTotalOfEDC(edc)) : 0;
    objc_setAssociatedObject(edc, DYEnhTimeAppliedInsetKey, @(inset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return inset;
}
static void DYEnhTimeReapplyBar(AWEFeedProgressSlider *slider) {
    __weak AWEFeedProgressSlider *weakSlider = slider;
    dispatch_async(dispatch_get_main_queue(), ^{
        AWEDProgressCoreContainer *core = DYEnhTimeCore(weakSlider);
        AWEDProgressStateChangeContainer *state = [core respondsToSelector:@selector(stateChangeContainer)]
            ? [core stateChangeContainer] : nil;
        if ([state respondsToSelector:@selector(reapplyCurrentStateAppearance)]) [state reapplyCurrentStateAppearance];
        AWEDProgressChapterContainer *chapter = [core respondsToSelector:@selector(chapterContainer)]
            ? [core chapterContainer] : nil;
        if ([chapter respondsToSelector:@selector(progressTimingViewDidLayoutSubviews)])
            [chapter progressTimingViewDidLayoutSubviews];
    });
}
static void DYEnhTimeSyncMargin(AWEFeedProgressSlider *slider, CGFloat desired, BOOL wakeup) {
    if (DYEnhPadSync(slider, desired, wakeup)) return;
    AWEArchEventDataController *edc = DYEnhTimeEDC(DYEnhTimeCore(slider));
    if (!edc) return;
    CGFloat applied = [objc_getAssociatedObject(edc, DYEnhTimeAppliedInsetKey) doubleValue];
    if (applied == desired) {
        objc_setAssociatedObject(edc, DYEnhTimeRequestedInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSNumber *requested = objc_getAssociatedObject(edc, DYEnhTimeRequestedInsetKey);
    if (wakeup || (requested && requested.doubleValue == desired)) return;
    objc_setAssociatedObject(edc, DYEnhTimeRequestedInsetKey, @(desired), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DYEnhTimeReapplyBar(slider);
}

@interface DYEnhTimeView : UIView
@property (nonatomic, weak) AWEFeedProgressSlider *slider;
@property (nonatomic, readonly) NSInteger elapsed;
@property (nonatomic, readonly) NSInteger total;
@property (nonatomic) BOOL wakeup;
@property (nonatomic, readonly) BOOL inlineFits;
@property (nonatomic, readonly) UILabel *leadingLabel;
@property (nonatomic, readonly) UILabel *trailingLabel;
- (void)setElapsed:(NSInteger)elapsed total:(NSInteger)total;
- (void)syncVisibility;
- (void)refresh;
- (void)layoutLabels;
- (CGRect)visibleLabelsRect;
@end
@implementation DYEnhTimeView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _leadingLabel = [UILabel new];
        _trailingLabel = [UILabel new];
        [self addSubview:_leadingLabel];
        [self addSubview:_trailingLabel];
    }
    return self;
}
- (void)setElapsed:(NSInteger)elapsed total:(NSInteger)total {
    if (elapsed == _elapsed && total == _total) return;
    if (total != _total) {
        AWEArchEventDataController *edc = DYEnhTimeEDC(DYEnhTimeCore(self.slider));
        if (edc) objc_setAssociatedObject(edc, DYEnhTimeKnownTotalKey, @(total), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    _elapsed = elapsed;
    _total = total;
    [self refresh];
}
- (void)setWakeup:(BOOL)wakeup {
    if (wakeup == _wakeup) return;
    _wakeup = wakeup;
    [self syncVisibility];
    [UIView transitionWithView:self duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ [self refresh]; } completion:nil];
}
- (void)syncVisibility {
    AWEFeedProgressSlider *slider = self.slider;
    if (!slider) return;
    BOOL stableTransparent = !_wakeup && [DYEnhTimeCore(slider) shouldTransparentProgressSliderOnStableState];
    self.alpha = stableTransparent ? 1 : slider.alpha;
    self.hidden = slider.hidden;
}
- (CGFloat)pixelAligned:(CGFloat)value {
    CGFloat scale = MAX(self.traitCollection.displayScale, 1);
    return round(value * scale) / scale;
}
- (void)refresh {
    AWEFeedProgressSlider *slider = self.slider;
    DYEnhTimeStyle style = DYEnhTimeCurrentStyle();
    if (!slider || style == DYEnhTimeStyleOff) return;
    NSInteger shownElapsed = _total > 0 ? MIN(_elapsed, _total) : _elapsed;
    NSString *elapsed = style == DYEnhTimeStyleInline ? DYEnhTimeTextMatching(shownElapsed, _total) : DYEnhTimeText(shownElapsed);
    NSString *total = DYEnhTimeText(_total);
    CGFloat elapsedWhite = _wakeup ? 1.0 : 0.92, totalWhite = _wakeup ? 0.72 : 0.55;
    BOOL split = DYEnhTimeStyleSplit(style);
    if (split) {
        _leadingLabel.attributedText = DYEnhTimeRun(elapsed, elapsedWhite);
        _trailingLabel.attributedText = DYEnhTimeRun(total, totalWhite);
    } else {
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
        [text appendAttributedString:DYEnhTimeRun(elapsed, elapsedWhite)];
        [text appendAttributedString:DYEnhTimeRun(@" / ", 0.35)];
        [text appendAttributedString:DYEnhTimeRun(total, totalWhite)];
        _trailingLabel.attributedText = text;
    }
    _leadingLabel.hidden = !split;
    CGFloat desired = style == DYEnhTimeStyleInline ? DYEnhTimeInlineInset(_total) : 0;
    DYEnhTimeSyncMargin(slider, desired, _wakeup);
    [self layoutLabels];
}
- (void)layoutLabels {
    AWEFeedProgressSlider *slider = self.slider;
    DYEnhTimeStyle style = DYEnhTimeCurrentStyle();
    if (!slider || style == DYEnhTimeStyleOff) return;
    UIFont *font = DYEnhTimeFont();
    CGRect bar = [self convertRect:slider.bounds fromView:slider];
    BOOL split = DYEnhTimeStyleSplit(style);
    CGFloat trailingWidth = ceil([_trailingLabel sizeThatFits:CGSizeZero].width);
    CGFloat leadingWidth = split ? ceil([_leadingLabel sizeThatFits:CGSizeZero].width) : 0;
    _inlineFits = style == DYEnhTimeStyleInline
        && CGRectGetMinX(bar) - DYEnhTimeInlineGap - leadingWidth >= -0.5
        && CGRectGetMaxX(bar) + DYEnhTimeInlineGap + trailingWidth <= CGRectGetWidth(self.bounds) + 0.5;
    CGFloat baseline;
    if (_inlineFits) baseline = CGRectGetMaxY(bar) - DYEnhTimeInlineCenter + font.capHeight / 2;
    else if (DYEnhTimeStyleAbove(style)) baseline = CGRectGetMaxY(bar) - DYEnhTimeAboveGap;
    else baseline = CGRectGetMaxY(bar) + DYEnhTimeBelowGap + font.capHeight;
    CGFloat top = [self pixelAligned:baseline - font.ascender];
    CGFloat height = ceil(font.lineHeight);
    CGFloat trailingX = _inlineFits ? CGRectGetMaxX(bar) + DYEnhTimeInlineGap : CGRectGetMaxX(bar) - trailingWidth;
    _trailingLabel.frame = CGRectMake([self pixelAligned:trailingX], top, trailingWidth, height);
    if (split) {
        CGFloat leadingX = _inlineFits ? CGRectGetMinX(bar) - DYEnhTimeInlineGap - leadingWidth : CGRectGetMinX(bar);
        _leadingLabel.frame = CGRectMake([self pixelAligned:leadingX], top, leadingWidth, height);
    }
}
- (CGRect)visibleLabelsRect {
    CGRect rect = CGRectNull;
    if (!_leadingLabel.hidden) rect = CGRectUnion(rect, _leadingLabel.frame);
    if (!_trailingLabel.hidden) rect = CGRectUnion(rect, _trailingLabel.frame);
    return rect;
}
@end
static DYEnhTimeView *DYEnhTimeViewOf(UIView *container) {
    return container ? objc_getAssociatedObject(container, DYEnhTimeViewKey) : nil;
}
static DYEnhTimeView *DYEnhTimeViewForOwner(id owner) {
    if (!owner || !gDYEnhTimeContainers) return nil;
    for (UIView *container in gDYEnhTimeContainers.allObjects) {
        DYEnhTimeView *view = DYEnhTimeViewOf(container);
        if (!view || !view.slider) continue;
        if (DYEnhInteractionOwner(view) != owner) continue;
        if (!CGRectEqualToRect(view.frame, container.bounds)) view.frame = container.bounds;
        return view;
    }
    return nil;
}
// 右列栈与上方时长标签的实际重叠量：正常情况正好等于基础抬升量；进度条被别的插件整体顶高时，
// 按「当前实际窗口矩形」增量多抬一点让开，标签仍固定在进度条右端，不再横向漂移。
static CGFloat DYEnhTimeOverlapLift(UIView *stack, id owner) {
    NSNumber *stored = stack ? objc_getAssociatedObject(stack, &kDYEnhStackLiftValueKey) : nil;
    CGFloat current = stored ? stored.doubleValue : 0;
    if (current < 0) current = 0;
    if (!stack || !stack.superview || !stack.window || !gDYEnhRightStacks) return DYEnhTimeLiftHeight;
    if (!DYEnhTimeStyleAbove(DYEnhTimeCurrentStyle())) return DYEnhTimeLiftHeight;
    DYEnhTimeView *view = DYEnhTimeViewForOwner(owner);
    if (!view || !view.window) return DYEnhTimeLiftHeight;
    [view layoutLabels];
    CGRect label = [view visibleLabelsRect];
    if (CGRectIsEmpty(label)) return DYEnhTimeLiftHeight;
    CGRect labelWindow = [view convertRect:label toView:nil];
    if (CGRectIsEmpty(labelWindow)) return DYEnhTimeLiftHeight;
    CGRect stackWindow = [stack convertRect:stack.bounds toView:nil];
    if (CGRectGetWidth(stackWindow) <= 0.0 || CGRectGetHeight(stackWindow) <= 0.0)
        return MAX(current, DYEnhTimeLiftHeight);
    if (CGRectGetMaxX(labelWindow) <= CGRectGetMinX(stackWindow) + 4.0) return DYEnhTimeLiftHeight;
    if (CGRectGetMinX(labelWindow) >= CGRectGetMaxX(stackWindow) - 4.0) return DYEnhTimeLiftHeight;
    CGFloat needed = CGRectGetMaxY(stackWindow) + 2.0 - CGRectGetMinY(labelWindow);
    if (needed <= 0.0) return MAX(current, DYEnhTimeLiftHeight);
    return MIN(MAX(current + needed, DYEnhTimeLiftHeight), DYEnhTimeOverlapLiftMax);
}
static void DYEnhTimeSync(UIView *container) {
    DYEnhTimeView *view = DYEnhTimeViewOf(container);
    AWEFeedProgressSlider *slider = DYEnhTimeCurrentStyle() != DYEnhTimeStyleOff ? DYEnhTimeSliderIn(container) : nil;
    if (!slider) {
        if (!view) return;
        [view removeFromSuperview];
        objc_setAssociatedObject(container, DYEnhTimeViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (view.slider) DYEnhTimeSyncMargin(view.slider, 0, view.wakeup);
        return;
    }
    if (!view) {
        view = [[DYEnhTimeView alloc] initWithFrame:container.bounds];
        objc_setAssociatedObject(container, DYEnhTimeViewKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [container addSubview:view];
        view.slider = slider;
        AWEDProgressCoreContainer *core = DYEnhTimeCore(slider);
        [view setElapsed:(NSInteger)floor([core lastProgressDuration]) total:DYEnhTimeTotal(core, 0)];
    }
    view.slider = slider;
    view.frame = container.bounds;
    [view syncVisibility];
    [view refresh];
}
void DYEnhanceProgressTimeLayoutContainer(UIView *container) {
    if (!gDYEnhTimeContainers) gDYEnhTimeContainers = [NSHashTable weakObjectsHashTable];
    [gDYEnhTimeContainers addObject:container];
    DYEnhTimeSync(container);
}
void DYEnhanceProgressTimeRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhanceProgressTimeRefresh(); });
        return;
    }
    for (UIView *container in gDYEnhTimeContainers.allObjects) DYEnhTimeSync(container);
    DYEnhanceProgressStackLiftRefresh();
}

#pragma mark - Hooks

%group DYEnhStackHook
%hook AWEElementStackView
- (void)layoutSubviews {
    DYPlaybackCleanApplyStack(self);
    %orig;
    DYEnhApplyStackLift(self);
}
%end
%end

%group DYEnhProgressAlwaysHooks
%hook AWEDProgressHidePluginContainer
- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (DYEnhanceProgressAlwaysVisibleOn()) return NO;
    return %orig;
}
%end
%end

%group DYEnhProgressStateHook
%hook AWEDProgressStateChangeContainer
- (BOOL)shouldTransparentProgressSliderOnStableState {
    if (!gDYEnhProgressStates) gDYEnhProgressStates = [NSHashTable weakObjectsHashTable];
    [gDYEnhProgressStates addObject:self];
    return %orig;
}
%end
%end

%group DYEnhProgressSliderHook
%hook AWEFeedProgressSlider
- (void)layoutSubviews {
    %orig;
    if (!gDYEnhSliders) gDYEnhSliders = [NSHashTable weakObjectsHashTable];
    [gDYEnhSliders addObject:self];
    DYEnhApplyPlayedOnly(self);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    [DYEnhTimeViewOf(self.superview) layoutLabels];
    DYEnhanceProgressScheduleOverlapRefresh();
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    [DYEnhTimeViewOf(self.superview) syncVisibility];
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    [DYEnhTimeViewOf(self.superview) syncVisibility];
}
- (void)setValue:(float)value {
    %orig;
    if (value != 0) return;
    DYEnhTimeView *view = DYEnhTimeViewOf(self.superview);
    if (view) [view setElapsed:0 total:DYEnhTimeTotal(DYEnhTimeCore(self), 0)];
}
%end
%end

%group DYEnhProgressCoreHook
%hook AWEDProgressCoreContainer
- (void)updateProgressSliderWithTime:(double)time totalDuration:(double)duration {
    %orig;
    [DYEnhTimeViewOf(self.progressSlider.superview) setElapsed:(NSInteger)floor(time) total:DYEnhTimeTotal(self, duration)];
}
- (void)setProgressState:(long long)state {
    %orig;
    DYEnhTimeView *view = DYEnhTimeViewOf(self.progressSlider.superview);
    view.wakeup = state == DYEnhProgressStateWakeup;
}
%end
%end

%group DYEnhProgressStrategyHook
%hook AWEDProgressLayoutFeedStrategy
- (double)progressSliderLeftRightArea {
    double area = %orig;
    return area + DYEnhTimeMarginInset([self respondsToSelector:@selector(edc)] ? [self edc] : nil);
}
%end
%end

%group DYEnhProgressChapterHook
%hook AWEDProgressChapterContainer
- (BOOL)shouldFollowSliderWidthForChapterPoints {
    return DYEnhTimeCurrentStyle() == DYEnhTimeStyleInline || %orig;
}
- (double)progressWidth {
    DYEnhPadInsets *state = objc_getAssociatedObject([self progressSlider], &kDYEnhPadInsetsKey);
    if (state.left && state.right && state.left.active && state.right.active) {
        UIView *slider = (UIView *)[self progressSlider];
        CGFloat width = MAX(0, CGRectGetWidth(slider.superview.bounds) - state.left.constant + state.right.constant);
        if (width > 0) return width;
    }
    return %orig;
}
%end
%end

%group DYEnhProgressContainerHook
%hook AWEDPlayerProgressContainerView
- (void)layoutSubviews {
    %orig;
    DYEnhancePlaybackOverlayLayoutProgress(self);
    DYEnhanceProgressUnderlineLayoutPureContainer(self);
    DYEnhanceProgressTimeLayoutContainer(self);
    DYEnhanceProgressScheduleOverlapRefresh();
}
- (void)setFrame:(CGRect)frame {
    %orig;
    DYEnhanceProgressScheduleOverlapRefresh();
}
- (void)setCenter:(CGPoint)center {
    %orig;
    DYEnhanceProgressScheduleOverlapRefresh();
}
- (void)setTransform:(CGAffineTransform)transform {
    %orig;
    DYEnhanceProgressScheduleOverlapRefresh();
}
%end
%end

%ctor {
    gDYEnhProgressStates = [NSHashTable weakObjectsHashTable];
    gDYEnhSliders = [NSHashTable weakObjectsHashTable];
    if (NSClassFromString(@"AWEDProgressHidePluginContainer")) %init(DYEnhProgressAlwaysHooks);
    if (NSClassFromString(@"AWEDProgressStateChangeContainer")) %init(DYEnhProgressStateHook);
    if (NSClassFromString(@"AWEFeedProgressSlider")) %init(DYEnhProgressSliderHook);
    if (NSClassFromString(@"AWEDProgressCoreContainer")) %init(DYEnhProgressCoreHook);
    if (NSClassFromString(@"AWEDProgressLayoutFeedStrategy")) %init(DYEnhProgressStrategyHook);
    if (NSClassFromString(@"AWEDProgressChapterContainer")) %init(DYEnhProgressChapterHook);
    if (NSClassFromString(@"AWEDPlayerProgressContainerView")) %init(DYEnhProgressContainerHook);
    if (NSClassFromString(@"AWEElementStackView")) %init(DYEnhStackHook);
}
