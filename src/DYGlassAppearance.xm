// DYGlassAppearance.xm — 底栏外观定制（移植自 DYKiller）：底栏图标模式与拍摄按钮覆盖层，玻璃底栏与原生底栏共用。

#import "DYGlassAppearance.h"
#import "DYGlassTabBarIcons.h"
#import "DYGlassDouyin.h"
#import "DY778Core.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const DYGlassTabBarKey = @"glass.tabBar";
NSString *const DYGlassTabBarClearKey = @"glass.tabBarClear";
NSString *const DYGlassTabBarHeightKey = @"glass.tabBarHeight";
NSString *const DYGlassTabBarStyleKey = @"glass.tabBarStyle";
NSString *const DYGlassPlusStyleKey = @"glass.plusStyle";

static const CGFloat kDYGlassIconOnlySide = 28.0;
static const CGFloat kDYGlassIconTextSide = 24.0;
static const CGFloat kDYGlassIconTextGap = 2.0;
static const CGFloat kDYGlassIconTextFontSize = 10.0;
static const CGFloat kDYGlassIconTextLineHeight = 12.0;
static const CGFloat kDYGlassPlusCameraSide = 34.0;
static const CGFloat kDYGlassPlusCustomSide = 36.0;
// 抖音按钮选中态枚举值。
static const long long kDYGlassSelectedStatus = 2;

static NSString *const kDYGlassTabMapClass = @"AWENormalModeTabBarItemConfigsMap";
static NSString *const kDYGlassTabMapShared = @"sharedMap";
static NSString *const kDYGlassTabMapLookup = @"getTabIdWithTabBarItemType:";

static char kDYGlassOverlayKey;
static char kDYGlassMaskKey;

static __weak AWENormalModeTabBar *gDYGlassAppearanceBar = nil;

static id DYGlassAppearanceValue(id object, NSString *key) {
    if (!object) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

#pragma mark - 取值

DYGlassTabBarStyle DYGlassTabBarStyleCurrent(void) {
    NSInteger value = (NSInteger)DY778Number(DYGlassTabBarStyleKey);
    return value >= DYGlassTabBarStyleDefault && value <= DYGlassTabBarStyleIconText
        ? (DYGlassTabBarStyle)value : DYGlassTabBarStyleDefault;
}

DYGlassPlusStyle DYGlassPlusStyleCurrent(void) {
    NSInteger value = (NSInteger)DY778Number(DYGlassPlusStyleKey);
    if (value < DYGlassPlusStyleDefault || value > DYGlassPlusStyleCustom) return DYGlassPlusStyleDefault;
    if (value == DYGlassPlusStyleCustom && !DYGlassPlusIconCustom()) return DYGlassPlusStyleDefault;
    return (DYGlassPlusStyle)value;
}

// type → tabID 是抖音启动时注册的固定对应，按 type 缓存；取不到不缓存，配置可能尚未就绪。
NSString *DYGlassTabBarButtonTabID(id button) {
    static NSMutableDictionary<NSNumber *, NSString *> *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];

    NSNumber *type = DYGlassAppearanceValue(button, @"type");
    if (![type isKindOfClass:NSNumber.class]) return nil;
    NSString *cached = cache[type];
    if (cached) return cached;

    Class mapClass = NSClassFromString(kDYGlassTabMapClass);
    SEL shared = NSSelectorFromString(kDYGlassTabMapShared);
    SEL lookup = NSSelectorFromString(kDYGlassTabMapLookup);
    if (!mapClass) return nil;
    if (![mapClass respondsToSelector:shared]) return nil;
    id map = ((id (*)(id, SEL))objc_msgSend)(mapClass, shared);
    if (![map isKindOfClass:NSObject.class] || ![map respondsToSelector:lookup]) return nil;
    id value = ((id (*)(id, SEL, long long))objc_msgSend)(map, lookup, type.longLongValue);
    if (![value isKindOfClass:NSString.class] || [value length] == 0) return nil;
    cache[type] = value;
    return value;
}

#pragma mark - 空 mask

// 挂上或摘掉自己的空 mask；摘时只摘自己挂的，已有的其他 mask 不覆盖。
static void DYGlassSetMasked(UIView *view, BOOL masked) {
    if (!view) return;
    CALayer *ours = objc_getAssociatedObject(view, &kDYGlassMaskKey);
    if (!masked) {
        if (!ours) return;
        if (view.layer.mask == ours) view.layer.mask = nil;
        objc_setAssociatedObject(view, &kDYGlassMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (view.layer.mask && view.layer.mask != ours) return;
    if (!ours) {
        ours = [CALayer layer];
        objc_setAssociatedObject(view, &kDYGlassMaskKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.layer.mask != ours) view.layer.mask = ours;
}

#pragma mark - 原生图标模式

@interface DYGlassTabIconOverlay : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@end

@implementation DYGlassTabIconOverlay
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_iconView];
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:kDYGlassIconTextFontSize weight:UIFontWeightSemibold];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_titleLabel];
    }
    return self;
}
@end

static void DYGlassRemoveOverlay(UIView *host, UIView *masked) {
    UIView *overlay = objc_getAssociatedObject(host, &kDYGlassOverlayKey);
    [overlay removeFromSuperview];
    objc_setAssociatedObject(host, &kDYGlassOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DYGlassSetMasked(masked, NO);
}

static void DYGlassSetFrame(UIView *view, CGRect frame) {
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
}

// 优先读取同步更新的 config.textColor，label.textColor 仅作兜底。
static UIColor *DYGlassInnerTitleColor(UIView *inner) {
    UIColor *color = DYGlassAppearanceValue(DYGlassAppearanceValue(inner, @"config"), @"textColor");
    if ([color isKindOfClass:UIColor.class]) return color;
    UILabel *label = DYGlassAppearanceValue(inner, @"label");
    return [label isKindOfClass:UILabel.class] ? label.textColor : nil;
}

static void DYGlassApplyIconOverlay(UIView *button) {
    UIView *inner = DYGlassAppearanceValue(button, @"innerView");
    if (![inner isKindOfClass:UIView.class]) inner = nil;
    NSString *tabID = DYGlassTabBarButtonTabID(button);
    DYGlassTabBarStyle style = DYGlassTabBarStyleCurrent();
    if (style == DYGlassTabBarStyleDefault || !inner || !DYGlassTabBarHasIcon(tabID)) {
        DYGlassRemoveOverlay(button, inner);
        return;
    }

    DYGlassTabIconOverlay *overlay = objc_getAssociatedObject(button, &kDYGlassOverlayKey);
    if (!overlay) {
        overlay = [[DYGlassTabIconOverlay alloc] initWithFrame:button.bounds];
        objc_setAssociatedObject(button, &kDYGlassOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 紧贴在文字视图之上：仍在角标容器之下。
    if (inner.superview == button) {
        NSUInteger innerIndex = [button.subviews indexOfObjectIdenticalTo:inner];
        if (overlay.superview != button || [button.subviews indexOfObjectIdenticalTo:overlay] != innerIndex + 1) {
            [button insertSubview:overlay aboveSubview:inner];
        }
    } else if (overlay.superview != button) {
        [button addSubview:overlay];
    }
    DYGlassSetMasked(inner, YES);

    // 抖音隐藏文字视图（显示运营图、刷新动画等）时让位。
    BOOL visible = !inner.isHidden && inner.alpha > 0.01;
    if (overlay.isHidden == visible) overlay.hidden = !visible;

    UILabel *source = DYGlassAppearanceValue(inner, @"label");
    UIColor *color = DYGlassInnerTitleColor(inner) ?: UIColor.whiteColor;
    BOOL selected = [DYGlassAppearanceValue(button, @"status") longLongValue] == kDYGlassSelectedStatus;
    BOOL withText = style == DYGlassTabBarStyleIconText;

    CGRect bounds = button.bounds;
    DYGlassSetFrame(overlay, bounds);
    CGFloat side = withText ? kDYGlassIconTextSide : kDYGlassIconOnlySide;
    CGFloat contentHeight = withText ? side + kDYGlassIconTextGap + kDYGlassIconTextLineHeight : side;
    CGFloat top = floor((CGRectGetHeight(bounds) - contentHeight) / 2.0);
    DYGlassSetFrame(overlay.iconView, CGRectMake(floor((CGRectGetWidth(bounds) - side) / 2.0), top, side, side));

    UIImage *image = DYGlassTabBarIconTemplate(tabID, selected, side);
    if (overlay.iconView.image != image) overlay.iconView.image = image;
    if (![overlay.iconView.tintColor isEqual:color]) overlay.iconView.tintColor = color;

    overlay.titleLabel.hidden = !withText;
    if (withText) {
        NSString *title = [source isKindOfClass:UILabel.class] ? source.text : nil;
        if (![overlay.titleLabel.text isEqualToString:title]) overlay.titleLabel.text = title;
        if (![overlay.titleLabel.textColor isEqual:color]) overlay.titleLabel.textColor = color;
        DYGlassSetFrame(overlay.titleLabel, CGRectMake(0, top + side + kDYGlassIconTextGap, CGRectGetWidth(bounds), kDYGlassIconTextLineHeight));
    }
}

#pragma mark - 原生拍摄按钮

@interface DYGlassPlusOverlay : UIView
@property (nonatomic, strong) UIImageView *accentView;
@property (nonatomic, strong) UIImageView *bodyView;
@end

@implementation DYGlassPlusOverlay
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _accentView = [[UIImageView alloc] init];
        _bodyView = [[UIImageView alloc] init];
        _accentView.contentMode = UIViewContentModeScaleAspectFit;
        _bodyView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_accentView];
        [self addSubview:_bodyView];
    }
    return self;
}
@end

// 选中 tab 的文字色（alpha 拉满）：抖音按页面底色算好的前景色，拍摄图标与它同色。
static UIColor *DYGlassSelectedTitleColor(AWENormalModeTabBar *bar) {
    for (id button in DYGlassAppearanceValue(bar, @"tabBarButtons")) {
        if ([DYGlassAppearanceValue(button, @"status") longLongValue] != kDYGlassSelectedStatus) continue;
        UIColor *color = DYGlassInnerTitleColor(DYGlassAppearanceValue(button, @"innerView"));
        if (color) return [color colorWithAlphaComponent:1.0];
    }
    return UIColor.whiteColor;
}

// 抖音的拍摄图标视图：按钮下第一个 UIImageView（覆盖层是普通 UIView，不会被认成它）。
static UIImageView *DYGlassPlusSourceImageView(UIView *button) {
    for (UIView *subview in button.subviews) {
        if ([subview isKindOfClass:UIImageView.class]) return (UIImageView *)subview;
    }
    return nil;
}

static void DYGlassApplyPlusOverlay(UIView *button, AWENormalModeTabBar *bar) {
    UIImageView *source = DYGlassPlusSourceImageView(button);
    DYGlassPlusStyle style = DYGlassPlusStyleCurrent();
    if (style == DYGlassPlusStyleDefault || !source) {
        DYGlassRemoveOverlay(button, source);
        return;
    }

    DYGlassPlusOverlay *overlay = objc_getAssociatedObject(button, &kDYGlassOverlayKey);
    if (!overlay) {
        overlay = [[DYGlassPlusOverlay alloc] initWithFrame:button.bounds];
        objc_setAssociatedObject(button, &kDYGlassOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != button) [button insertSubview:overlay aboveSubview:source];
    DYGlassSetMasked(source, YES);

    CGRect bounds = button.bounds;
    DYGlassSetFrame(overlay, bounds);
    CGFloat side = style == DYGlassPlusStyleCustom ? kDYGlassPlusCustomSide : kDYGlassPlusCameraSide;
    CGRect frame = CGRectMake(floor((CGRectGetWidth(bounds) - side) / 2.0), floor((CGRectGetHeight(bounds) - side) / 2.0), side, side);
    DYGlassSetFrame(overlay.accentView, frame);
    DYGlassSetFrame(overlay.bodyView, frame);

    UIImage *accent = style == DYGlassPlusStyleBrand ? DYGlassTabBarCameraAccent(side) : nil;
    if (overlay.accentView.image != accent) overlay.accentView.image = accent;
    UIImage *body = style == DYGlassPlusStyleCustom ? DYGlassPlusIconCustom() : DYGlassTabBarCameraTemplate(side);
    if (overlay.bodyView.image != body) overlay.bodyView.image = body;
    if (style != DYGlassPlusStyleCustom) {
        UIColor *ink = DYGlassSelectedTitleColor(bar);
        if (![overlay.bodyView.tintColor isEqual:ink]) overlay.bodyView.tintColor = ink;
    }
}

#pragma mark - 应用

static BOOL DYGlassIsPlusButton(id button) {
    Class plusClass = NSClassFromString(@"AWENormalModeTabBarGeneralPlusInnerButton");
    return (plusClass && [button isKindOfClass:plusClass]) ||
           [DYGlassTabBarButtonTabID(button) isEqualToString:@"homepage_publish"];
}

static void DYGlassApplyBar(AWENormalModeTabBar *bar) {
    if (!bar) return;
    for (id button in DYGlassAppearanceValue(bar, @"tabBarButtons")) {
        if (![button isKindOfClass:UIView.class]) continue;
        if (DYGlassIsPlusButton(button)) DYGlassApplyPlusOverlay(button, bar);
        else DYGlassApplyIconOverlay(button);
    }
}

// 某个文字配置换了颜色：刷新持有它的按钮；选中项的颜色还决定拍摄图标着色，拍摄按钮一并刷新。
static void DYGlassApplyConfigColor(AWENormalModeTabBarInnerViewUIConfig *config) {
    AWENormalModeTabBar *bar = gDYGlassAppearanceBar;
    if (!bar) return;
    for (id button in DYGlassAppearanceValue(bar, @"tabBarButtons")) {
        if (![button isKindOfClass:UIView.class]) continue;
        if (DYGlassIsPlusButton(button)) DYGlassApplyPlusOverlay(button, bar);
        else if (DYGlassAppearanceValue(DYGlassAppearanceValue(button, @"innerView"), @"config") == config) DYGlassApplyIconOverlay(button);
    }
}

void DYGlassTabBarAppearanceRefresh(void) {
    AWENormalModeTabBar *bar = gDYGlassAppearanceBar;
    if (!bar) return;
    for (id button in DYGlassAppearanceValue(bar, @"tabBarButtons")) {
        UIView *inner = DYGlassAppearanceValue(button, @"innerView");
        if ([inner isKindOfClass:UIView.class]) [inner setNeedsLayout];
        if ([button isKindOfClass:UIView.class]) [(UIView *)button setNeedsLayout];
    }
    DYGlassApplyBar(bar);
    [bar setNeedsLayout];
    DYGlassTabBarRefresh();
}

#pragma mark - Hook

%hook AWENormalModeTabBar

- (void)layoutSubviews {
    %orig;
    gDYGlassAppearanceBar = self;
    DYGlassApplyBar(self);
}

// 首页与其他页之间的明暗渐变逐帧改写文字色，图标跟着同步。
- (void)switchToLightModeWithProgress:(double)progress businessID:(id)businessID {
    %orig;
    DYGlassApplyBar(self);
}

%end

%hook AWENormalModeTabBarGeneralButton

- (void)layoutSubviews {
    %orig;
    DYGlassApplyIconOverlay((UIView *)self);
}

- (void)switchToLightModeWithProgress:(double)progress {
    %orig;
    DYGlassApplyIconOverlay((UIView *)self);
}

%end

%hook AWENormalModeTabBarGeneralPlusInnerButton

- (void)layoutSubviews {
    %orig;
    DYGlassApplyPlusOverlay((UIView *)self, gDYGlassAppearanceBar);
}

- (void)setLightMode:(BOOL)lightMode {
    %orig;
    DYGlassApplyPlusOverlay((UIView *)self, gDYGlassAppearanceBar);
}

%end

// 抖音换文字色的写入点：切页时选中状态与明暗进度分两步到达，每一步都同步写这里。
%hook AWENormalModeTabBarInnerViewUIConfig

- (void)setTextColor:(UIColor *)textColor {
    %orig;
    DYGlassApplyConfigColor(self);
}

%end

%hook AWENormalModeTabBarTextView

- (void)textColorChangedWithSelectedStatus:(BOOL)selected {
    %orig;
    DYGlassApplyBar(gDYGlassAppearanceBar);
}

- (void)tabbarStatusDidChanged:(long long)status animated:(BOOL)animated {
    %orig;
    DYGlassApplyBar(gDYGlassAppearanceBar);
}

%end
