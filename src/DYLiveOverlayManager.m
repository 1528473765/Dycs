#import "DYLiveOverlayManager.h"
#import "DYLiveLiquidPillView.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <CoreFoundation/CoreFoundation.h>

// MARK: - Preferences (same domain as the rest of the tweak)
static NSString * const kDYPIDomain = @"com.dy.publishinfo";
static NSString * const kLiveViewerMode = @"DYPI_LiveViewerMode";
static NSString * const kLiveDurationMode = @"DYPI_LiveDurationMode";

static NSInteger PrefInt(NSString *key, NSInteger fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kDYPIDomain);
    if (!value) return fallback;
    NSInteger result = fallback;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        result = [(__bridge NSNumber *)value integerValue];
    } else if ([(__bridge id)value respondsToSelector:@selector(integerValue)]) {
        result = [(__bridge id)value integerValue];
    }
    CFRelease(value);
    return result;
}

// MARK: - Model reading helpers
static NSNumber *DYCoerceNumber(id value) {
    if ([value isKindOfClass:NSNumber.class]) return value;
    if ([value isKindOfClass:NSString.class]) {
        double d = [(NSString *)value doubleValue];
        return @(d);
    }
    if ([value isKindOfClass:NSValue.class]) {
        const char *type = [value objCType];
        if (type && (type[0] == 'q' || type[0] == 'Q' || type[0] == 'i' || type[0] == 'I' ||
                     type[0] == 'f' || type[0] == 'd' || type[0] == 'l' || type[0] == 'L')) {
            return value;
        }
    }
    return nil;
}

// Validate a msgSend result before treating it as an ObjC object; a scalar
// returned through an object-typed selector would otherwise look like a garbage
// pointer and crash on -isKindOfClass:.
static BOOL DYIsObject(id v) {
    if (!v) return NO;
    if ((uintptr_t)v < 0x100000000ULL) return NO;
    @try { return [v isKindOfClass:NSObject.class]; } @catch (__unused NSException *e) { return NO; }
}

// Verified against AwemeCore 41.4.0:
// AWELiveNewPreStreamViewController.viewModel (AWELiveNewPreStreamViewModel)
//   -> room (HTSLiveRoom)
// HTSLiveRoom: userCount / stats.totalUser, startTime / createTime.
static id DYLiveRoomModelInObject(id obj) {
    if (!DYIsObject(obj)) return nil;

    NSArray *roomSelectors = @[@"room", @"model", @"liveRoomModel", @"roomModel",
                               @"rawDataRoomModel", @"rawHTSLiveRoomModel", @"rawDyliteRoomModel"];
    for (NSString *name in roomSelectors) {
        SEL sel = NSSelectorFromString(name);
        if ([obj respondsToSelector:sel]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
            if (DYIsObject(value)) {
                // `model` is AWEAwemeModel, which itself nests an AWELiveRoom.
                id deeper = DYLiveRoomModelInObject(value);
                if (deeper) return deeper;
                return value;
            }
        }
    }

    // ViewModel layer (VC -> viewModel -> room).
    if ([obj respondsToSelector:@selector(viewModel)]) {
        id viewModel = ((id (*)(id, SEL))objc_msgSend)(obj, @selector(viewModel));
        id deeper = DYLiveRoomModelInObject(viewModel);
        if (deeper) return deeper;
    }

    // Some controllers expose another live audience controller first.
    NSArray *controllerSelectors = @[@"audienceVC", @"audienceViewController", @"liveViewController"];
    for (NSString *name in controllerSelectors) {
        SEL sel = NSSelectorFromString(name);
        if ([obj respondsToSelector:sel]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
            id deeper = DYLiveRoomModelInObject(value);
            if (deeper) return deeper;
        }
    }
    return nil;
}

static id DYLiveFindModel(UIViewController *vc) {
    if (!vc) return nil;
    id model = DYLiveRoomModelInObject(vc);
    if (model) return model;
    for (UIViewController *child in vc.childViewControllers) {
        model = DYLiveRoomModelInObject(child);
        if (model) return model;
    }
    if (vc.navigationController) {
        for (UIViewController *child in vc.navigationController.childViewControllers) {
            model = DYLiveRoomModelInObject(child);
            if (model) return model;
        }
    }
    return nil;
}

// A real live room model carries live-specific markers; a normal video
// AWEAwemeModel only has a publish createTime and must NOT be treated as a room.
static BOOL DYLiveIsRoomModel(id model) {
    if (!DYIsObject(model)) return NO;
    NSArray *markers = @[@"userCount", @"totalUser", @"stats", @"roomID",
                         @"ownerUserId", @"popularity", @"onlineCount", @"memberCount"];
    for (NSString *name in markers) {
        if ([model respondsToSelector:NSSelectorFromString(name)]) return YES;
    }
    return NO;
}

// Preview-page (prestream) controllers seen in AwemeCore 41.4.0.
static BOOL DYLiveIsPreviewViewController(UIViewController *vc) {
    if (!vc) return NO;
    NSString *className = NSStringFromClass(vc.class);
    NSArray *known = @[
        @"AWELiveNewPreStreamViewController",
        @"AWELiveTabPreStreamViewController",
        @"AWEFeedLiveMultiTabPreviewStreamViewController",
        @"AWELandscapeFeedLiveController",
        @"AWELiveRevenuePreStreamController",
        @"IESLiveBigPartyPreStreamController",
        @"IESLiveInnoPreStreamController",
        @"IESLiveKTVPreStreamController",
    ];
    if ([known containsObject:className]) return YES;
    return [className containsString:@"PreStream"] || [className containsString:@"Prestream"] ||
           [className containsString:@"FeedLive"] || [className containsString:@"LivePreview"];
}

// The prestream "进入直播间" tappable CTA is an AWELivePrestreamGuideView
// (its centerLabel is an AWELiveFeedStatusLabel). Some multi-linker /
// distribute prestream pages use AWELivePreStreamLiveCommonGuideView instead.
// Recursively locate whichever guide view exists inside the host VC's view so
// the pill stack can be pinned above the button.
static NSArray<NSString *> *DYLiveAnchorGuideClassNames(void) {
    return @[ @"AWELivePrestreamGuideView", @"AWELivePreStreamLiveCommonGuideView" ];
}

static UIView *DYLiveFindAnchorGuideView(UIView *root) {
    if (!DYIsObject(root)) return nil;
    NSString *className = NSStringFromClass(((UIView *)root).class);
    if ([DYLiveAnchorGuideClassNames() containsObject:className]) return root;
    for (UIView *sub in [((UIView *)root) subviews]) {
        UIView *hit = DYLiveFindAnchorGuideView(sub);
        if (hit) return hit;
    }
    return nil;
}

// Fallback: match the status label and lift its container view instead.
static UIView *DYLiveFindAnchorLabel(UIView *root) {
    if (!DYIsObject(root)) return nil;
    NSString *className = NSStringFromClass(((UIView *)root).class);
    if ([className isEqualToString:@"AWELiveFeedStatusLabel"]) {
        return ((UIView *)root).superview ?: root;
    }
    for (UIView *sub in [((UIView *)root) subviews]) {
        UIView *hit = DYLiveFindAnchorLabel(sub);
        if (hit) return hit;
    }
    return nil;
}

static UIView *DYLiveAnchorView(UIView *hostView) {
    UIView *anchor = DYLiveFindAnchorGuideView(hostView);
    if (anchor) return anchor;
    return DYLiveFindAnchorLabel(hostView);
}

static NSInteger DYLiveReadViewerCount(id model) {
    if (!model) return 0;
    // Nested stats first, then the room model itself.
    NSArray *countSelectors = @[@"userCount", @"totalUser", @"onlineCount", @"memberCount",
                                @"onlineUserCount", @"onlineUserForAnchor", @"watchCount",
                                @"audienceCount"];
    for (NSString *name in countSelectors) {
        SEL sel = NSSelectorFromString(name);
        if ([model respondsToSelector:sel]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(model, sel);
            NSNumber *number = DYCoerceNumber(value);
            if (number && number.integerValue > 0) return number.integerValue;
        }
    }
    // Nested HTSLiveRoomStats: totalUser / userCount.
    if ([model respondsToSelector:@selector(stats)]) {
        id stats = ((id (*)(id, SEL))objc_msgSend)(model, @selector(stats));
        NSInteger nested = DYLiveReadViewerCount(stats);
        if (nested > 0) return nested;
    }
    SEL audiences = @selector(audiences);
    if ([model respondsToSelector:audiences]) {
        id list = ((id (*)(id, SEL))objc_msgSend)(model, audiences);
        if ([list isKindOfClass:NSArray.class]) return ((NSArray *)list).count;
    }
    return 0;
}

// Prefer the app's own display string (e.g. totalUserStr / popularityStr) when present.
static NSString *DYLiveReadViewerDisplay(id model) {
    if (!model) return nil;
    NSArray *stringSelectors = @[@"totalUserStr", @"userCountStr", @"popularityStr",
                                 @"onlineUserForAnchor", @"upRightStatsStrComplete"];
    for (NSString *name in stringSelectors) {
        SEL sel = NSSelectorFromString(name);
        if ([model respondsToSelector:sel]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(model, sel);
            if ([value isKindOfClass:NSString.class] && [(NSString *)value length] > 0) {
                return (NSString *)value;
            }
        }
    }
    if ([model respondsToSelector:@selector(stats)]) {
        id stats = ((id (*)(id, SEL))objc_msgSend)(model, @selector(stats));
        return DYLiveReadViewerDisplay(stats);
    }
    return nil;
}

static NSTimeInterval DYLiveReadStartTime(id model) {
    if (!model) return 0;
    NSArray *timeSelectors = @[@"startTime", @"createTime", @"serverCreateTime",
                               @"beginTime", @"liveStartTime"];
    for (NSString *name in timeSelectors) {
        SEL sel = NSSelectorFromString(name);
        if ([model respondsToSelector:sel]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(model, sel);
            NSNumber *number = DYCoerceNumber(value);
            if (number) {
                double ts = number.doubleValue;
                if (ts > 1e11) ts /= 1000.0;   // milliseconds -> seconds
                if (isfinite(ts) && ts > 0) return ts;
            }
        }
    }
    return 0;
}

// MARK: - Formatting
static NSString *DYLiveFormatCount(NSInteger count) {
    if (count <= 0) return nil;
    NSString *number;
    if (count >= 10000) {
        number = [NSString stringWithFormat:@"%.1f万", count / 10000.0];
    } else {
        number = [NSString stringWithFormat:@"%ld", (long)count];
    }
    return [NSString stringWithFormat:@"%@ 人在线", number];
}

static NSString *DYLiveFormatElapsed(NSTimeInterval start) {
    if (!isfinite(start) || start <= 0) return nil;
    NSInteger total = (NSInteger)MAX(0, [[NSDate date] timeIntervalSince1970] - start);
    NSInteger hours = total / 3600;
    NSInteger minutes = (total % 3600) / 60;
    NSInteger seconds = total % 60;
    if (hours >= 24) {
        NSInteger days = hours / 24;
        hours = hours % 24;
        return [NSString stringWithFormat:@"已开播 %lld天%02ld:%02ld:%02ld",
                (long long)days, (long)hours, (long)minutes, (long)seconds];
    }
    return [NSString stringWithFormat:@"已开播 %02ld:%02ld:%02ld",
            (long)hours, (long)minutes, (long)seconds];
}

// MARK: - Manager
@interface DYLiveOverlayManager ()
@property (nonatomic, weak) UIViewController *hostViewController;
@property (nonatomic, strong) DYLiveLiquidPillView *viewerPill;
@property (nonatomic, strong) DYLiveLiquidPillView *durationPill;
@property (nonatomic, strong) id liveModel;
@property (nonatomic, assign) NSTimeInterval liveStartTime;
@property (nonatomic, strong) NSTimer *tickTimer;
@end

@implementation DYLiveOverlayManager

+ (instancetype)sharedManager {
    static DYLiveOverlayManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (void)dealloc {
    [self stopTimer];
}

- (void)attachToViewController:(UIViewController *)viewController {
    self.hostViewController = viewController;
    id model = DYLiveFindModel(viewController);
    // Only keep a genuine room model; a plain video model must not drive pills.
    self.liveModel = DYLiveIsRoomModel(model) ? model : nil;
    self.liveStartTime = DYLiveReadStartTime(self.liveModel);
    [self updatePills];
    if (self.viewerPill.superview || self.durationPill.superview) {
        [self startTimer];
    } else {
        [self stopTimer];
    }
}

- (void)detach {
    [self stopTimer];
    [self.viewerPill removeFromSuperview];
    [self.durationPill removeFromSuperview];
    self.hostViewController = nil;
    self.liveModel = nil;
    self.liveStartTime = 0;
}

- (void)attachIfLiveToViewController:(UIViewController *)viewController {
    id model = DYLiveFindModel(viewController);
    // Attach on a known preview VC even before its room model arrives;
    // pills stay hidden until a valid count / start time is read back.
    if (!model && !DYLiveIsPreviewViewController(viewController)) return;
    [self attachToViewController:viewController];
}

- (void)handleViewControllerDidDisappear:(UIViewController *)viewController {
    if (self.hostViewController == viewController) [self detach];
}

- (void)refresh {
    if (!self.hostViewController) return;
    @try {
        id model = DYLiveFindModel(self.hostViewController);
        self.liveModel = DYLiveIsRoomModel(model) ? model : nil;
        self.liveStartTime = DYLiveReadStartTime(self.liveModel);
        [self updatePills];
    } @catch (__unused NSException *e) {}
}

- (void)startTimer {
    if (self.tickTimer) return;
    self.tickTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                      target:self
                                                    selector:@selector(handleTick)
                                                    userInfo:nil
                                                     repeats:YES];
}

- (void)stopTimer {
    [self.tickTimer invalidate];
    self.tickTimer = nil;
}

- (void)handleTick {
    if (!self.hostViewController) return;
    @try {
        id model = DYLiveFindModel(self.hostViewController);
        self.liveModel = DYLiveIsRoomModel(model) ? model : nil;
        self.liveStartTime = DYLiveReadStartTime(self.liveModel);
        [self updatePills];
    } @catch (__unused NSException *e) {}
}

- (DYLiveLiquidPillView *)viewerPill {
    if (!_viewerPill) {
        _viewerPill = [[DYLiveLiquidPillView alloc] initWithStyle:DYLiquidPillStyleStandard];
        // Viewer count: green leading dot.
        _viewerPill.dotColor = [UIColor colorWithRed:0.19 green:0.82 blue:0.35 alpha:1.0];
        _viewerPill.draggable = YES;
    }
    return _viewerPill;
}

- (DYLiveLiquidPillView *)durationPill {
    if (!_durationPill) {
        _durationPill = [[DYLiveLiquidPillView alloc] initWithStyle:DYLiquidPillStyleStandard];
        // Elapsed duration: red leading dot.
        _durationPill.dotColor = [UIColor colorWithRed:1.00 green:0.27 blue:0.23 alpha:1.0];
        _durationPill.draggable = YES;
    }
    return _durationPill;
}

- (void)updatePills {
    UIView *hostView = self.hostViewController.view;
    if (!hostView) { [self detach]; return; }

    NSInteger viewerMode = PrefInt(kLiveViewerMode, 0);
    NSInteger durationMode = PrefInt(kLiveDurationMode, 0);

    // Viewer count pill
    if (viewerMode != DYLiquidPillStyleOff) {
        NSString *display = DYLiveReadViewerDisplay(self.liveModel);
        NSString *text;
        if (display) {
            BOOL hasSuffix = [display containsString:@"人"] || [display containsString:@"在线"] || [display containsString:@"看过"];
            text = hasSuffix ? display : [NSString stringWithFormat:@"%@ 人在线", display];
        } else {
            text = DYLiveFormatCount(DYLiveReadViewerCount(self.liveModel));
        }
        if (text) {
            self.viewerPill.style = (DYLiquidPillStyle)viewerMode;
            [self.viewerPill applyStyle];
            [self.viewerPill setText:text];
            if (self.viewerPill.superview != hostView) [hostView addSubview:self.viewerPill];
        } else {
            [self.viewerPill removeFromSuperview];
        }
    } else {
        [self.viewerPill removeFromSuperview];
    }

    // Duration pill
    if (durationMode != DYLiquidPillStyleOff) {
        NSString *text = DYLiveFormatElapsed(self.liveStartTime);
        if (text) {
            self.durationPill.style = (DYLiquidPillStyle)durationMode;
            [self.durationPill applyStyle];
            [self.durationPill setText:text];
            if (self.durationPill.superview != hostView) [hostView addSubview:self.durationPill];
        } else {
            [self.durationPill removeFromSuperview];
        }
    } else {
        [self.durationPill removeFromSuperview];
    }

    [self layoutPills];
}

- (void)layoutPills {
    UIView *hostView = self.hostViewController.view;
    if (!hostView) return;
    [self.viewerPill sizeToFit];
    [self.durationPill sizeToFit];

    // Resolve the anchor CTA (AWELivePrestreamGuideView) in host coordinates.
    UIView *anchor = DYLiveAnchorView(hostView);
    CGRect anchorRect = CGRectZero;
    if (anchor) {
        anchorRect = [hostView convertRect:anchor.bounds fromView:anchor];
    }
    BOOL hasAnchor = CGRectGetWidth(anchorRect) > 0 && CGRectGetHeight(anchorRect) > 0 &&
                     !CGRectIsEmpty(anchorRect);

    CGFloat centerX;
    CGFloat cursorY;
    if (hasAnchor) {
        // Pin the stack just above the button, horizontally centered on it.
        centerX = CGRectGetMidX(anchorRect);
        cursorY = CGRectGetMinY(anchorRect) - 10.0;
    } else {
        // Fallback: keep the previous lower-center stack when no CTA is found.
        centerX = hostView.bounds.size.width / 2.0;
        cursorY = hostView.bounds.size.height - hostView.safeAreaInsets.bottom - 140.0;
    }

    // Viewer pill sits lower (closer to the button), duration pill above it,
    // matching the reference (red duration on top, green viewer below).
    if (self.viewerPill.superview) {
        self.viewerPill.center = CGPointMake(centerX, cursorY - self.viewerPill.bounds.size.height / 2.0);
        cursorY = CGRectGetMinY(self.viewerPill.frame) - 6.0;
    }
    if (self.durationPill.superview) {
        self.durationPill.center = CGPointMake(centerX, cursorY - self.durationPill.bounds.size.height / 2.0);
    }
}

@end
