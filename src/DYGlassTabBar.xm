// DYGlassTabBar.xm — 悬浮玻璃底栏（移植自 DYKiller）：自建 UITabBar 胶囊 + 独立拍摄圆键，镜像抖音底栏内容、选中态与角标。

#import "DYGlassTabBar.h"
#import "DYGlassAppearance.h"
#import "DYGlassTabBarIcons.h"
#import "DYGlassDouyin.h"
#import "DY778Core.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kDYGlassBadgeContainerClass = @"AWENormalModeTabBarBadgeContainerView";
static NSString *const kDYGlassBadgeClass = @"DUXBadge";
// 悬浮胶囊底板：iOS 26 为该类本身，iOS 27 为其子类 _UITabBarItemPlatterView，isKindOfClass 均匹配。
static NSString *const kDYGlassPlatterClass = @"UIKit._UITabBarPlatterView";
static NSString *const kDYGlassTabButtonClass = @"_UITabButton";
static NSString *const kDYGlassPlusClickSelector = @"plusTabBarButtonDidClick:";
static NSString *const kDYGlassTabClickSelector = @"tabBarButtonDidTouchUpInside:gestureRecognizer:";

// 拍摄按钮的 type，不参与 selectedIndex。
static const long long kDYGlassPlusButtonType = 2;
static const CGFloat kDYGlassTitleFontSize = 15.0;
static const CGFloat kDYGlassPlusKeyGap = 12.0;
static const CGFloat kDYGlassPlusIconInset = 14.0;
static const CGFloat kDYGlassPlusIconCustomInset = 7.0;
static const CGFloat kDYGlassPlusIconCameraInset = 15.0;
static const CGFloat kDYGlassItemIconSide = 26.0;
static const CGFloat kDYGlassItemIconTextSide = 24.0;
static const CGFloat kDYGlassItemIconTextGap = 2.0;
static const CGFloat kDYGlassItemCaptionFontSize = 10.0;
// 标题图最大宽度，超出时缩字以免压到邻项。
static const CGFloat kDYGlassTitleMaxWidth = 64.0;
static const CGFloat kDYGlassTitleMinFontSize = 11.0;
// platter 与 _UITabButton 测量就绪前的兜底几何。
static const CGFloat kDYGlassPlatterFallbackHeight = 62.0;
static const CGFloat kDYGlassPlatterFallbackInset = 21.0;
static const CGFloat kDYGlassTabButtonFallbackWidth = 94.0;
static const CGFloat kDYGlassTabButtonFallbackPad = 4.0;

const CGFloat DYGlassTabBarHeightDeltaMinimum = -20.0;
const CGFloat DYGlassTabBarHeightDeltaMaximum = 40.0;

#pragma mark - 状态

static UITabBar *gBar = nil;
static id gProxy = nil;
// 以下三组与 gBar.items 同序等长：validIndex、对应抖音按钮、tabID（取不到为 NSNull）。
static NSArray<NSNumber *> *gItemKinds = nil;
static NSArray *gItemButtons = nil;
static NSArray *gItemTabIDs = nil;
static NSString *gSignature = nil;
static __weak AWENormalModeTabBar *gDouyinBar = nil;
static __weak UIWindowScene *gObservedScene = nil;

static UIVisualEffectView *gPlusKey = nil;
static UIImageView *gPlusIcon = nil;
// 新双色图标的青红层，垫在 gPlusIcon 下方。
static UIImageView *gPlusAccent = nil;
static DYGlassPlusStyle gPlusStyleApplied = DYGlassPlusStyleDefault;
static UIButton *gPlusHit = nil;
static __weak UIView *gPlusButton = nil;
static UIImage *gPlusSourceIcon = nil;

// 弱引用：UIKit 重建 platter 时自动置 nil。
static __weak UIView *gPlatter = nil;

#pragma mark - 系统可用性
BOOL DYGlassOSAvailable(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (@available(iOS 26.0, *)) {
            available = YES;
        } else {
            available = NO;
        }
    });
    return available;
}

#pragma mark - 小工具

static id DYGlassValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *DYGlassButtonTitle(id button) {
    id inner = DYGlassValue(button, @"innerView");
    NSString *text = DYGlassValue(DYGlassValue(inner, @"label"), @"text");
    if (text.length > 0) return text;

    NSString *current = DYGlassValue(inner, @"currentTitleText");
    if (current.length > 0) return current;

    NSString *label = [button isKindOfClass:UIView.class] ? [(UIView *)button accessibilityLabel] : nil;
    return label.length > 0 ? label : nil;
}

static UITabBarController *DYGlassControllerForView(UIView *view) {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UITabBarController.class]) return (UITabBarController *)responder;
    }
    return nil;
}

#pragma mark - 开关

static BOOL DYGlassTabBarEnabled(void) {
    return DYGlassOSAvailable() && DY778Bool(DYGlassTabBarKey);
}

static BOOL DYGlassTabBarUsesClear(void) {
    return DYGlassOSAvailable() && DY778Bool(DYGlassTabBarClearKey);
}

// 液态玻璃底栏整体上下调节（pt）：0 为抖音默认位置，正数整组上移、负数整组下移，钳在允许范围内。
static CGFloat DYGlassHeightDelta(void) {
    double value = DY778Number(DYGlassTabBarHeightKey);
    if (!isfinite(value)) return 0.0;
    return (CGFloat)MAX(DYGlassTabBarHeightDeltaMinimum, MIN(DYGlassTabBarHeightDeltaMaximum, value));
}

#pragma mark - 材质

static UIColor *DYGlassTintForStyle(UIUserInterfaceStyle style) {
    if (style != UIUserInterfaceStyleDark) return nil;
    return [UIColor colorWithWhite:0.0 alpha:0.30];
}

// 黑系文字色判定：按明度与饱和度区分近黑标题色（如 #161823）与高明度彩色文字。
static BOOL DYGlassColorIsInk(UIColor *color) {
    if (!color) return NO;
    CGFloat hue = 0.0;
    CGFloat saturation = 0.0;
    CGFloat brightness = 0.0;
    CGFloat alpha = 0.0;
    if (![color getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha]) {
        CGFloat white = 0.0;
        if (![color getWhite:&white alpha:&alpha]) return NO;
        saturation = 0.0;
        brightness = white;
    }
    return alpha >= 0.5 && brightness <= 0.35 && saturation <= 0.50;
}

// Clear 不响应 overrideUserInterfaceStyle，深色靠染色；Regular 靠 override，不叠加染色。
static UIGlassEffect *DYGlassMakeGlassEffect(UIUserInterfaceStyle style, BOOL interactive)
    API_AVAILABLE(ios(26.0)) {
    BOOL clear = DYGlassTabBarUsesClear();
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:
        clear ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
    if (clear) effect.tintColor = DYGlassTintForStyle(style);
    effect.interactive = interactive;
    return effect;
}

// 悬浮胶囊材质由 platter.glassEffect 决定（UITabBarAppearance.backgroundEffect 不被悬浮布局读取）。
// glassEffect 为内部 copy 属性，首次探测失败即永久放弃；用关联对象缓存原厂材质与已装档位以便去重和还原。
static NSString *const kDYGlassPlatterGlassKey = @"glassEffect";
static char kDYGlassPlatterOriginalGlassKey;     // 首次接管前的原厂材质（可能 NSNull）
static char kDYGlassPlatterAppliedStyleKey;      // 已装上的深浅档位；存在即本进程接管过这只 platter
static BOOL gPlatterGlassProbed = NO;
static BOOL gPlatterGlassSupported = NO;

static void DYGlassApplyPlatterGlass(UIView *platter, UIUserInterfaceStyle style)
    API_AVAILABLE(ios(26.0)) {
    if (!platter) return;
    NSNumber *applied = objc_getAssociatedObject(platter, &kDYGlassPlatterAppliedStyleKey);

    if (!DYGlassTabBarUsesClear()) {
        if (!applied) return;                       // 没接管过，无需还原
        id original = objc_getAssociatedObject(platter, &kDYGlassPlatterOriginalGlassKey);
        @try {
            [platter setValue:(original == NSNull.null ? nil : original)
                       forKey:kDYGlassPlatterGlassKey];
        } @catch (__unused NSException *exception) {}
        objc_setAssociatedObject(platter, &kDYGlassPlatterAppliedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(platter, &kDYGlassPlatterOriginalGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [platter setNeedsLayout];
        return;
    }

    // 同档跳过，避免重复触发系统重建材质。
    if (applied && applied.integerValue == (NSInteger)style) return;
    if (gPlatterGlassProbed && !gPlatterGlassSupported) return;

    id current = nil;
    @try {
        current = [platter valueForKey:kDYGlassPlatterGlassKey];
    } @catch (__unused NSException *exception) {
        gPlatterGlassProbed = YES;      // 属性不在，永久放弃
        gPlatterGlassSupported = NO;
        return;
    }
    gPlatterGlassProbed = YES;
    gPlatterGlassSupported = YES;

    if (!objc_getAssociatedObject(platter, &kDYGlassPlatterOriginalGlassKey)) {
        objc_setAssociatedObject(platter, &kDYGlassPlatterOriginalGlassKey, current ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 沿用原厂 interactive（默认 YES），保留胶囊按压与高亮动效。
    BOOL interactive = [current isKindOfClass:UIGlassEffect.class]
        ? ((UIGlassEffect *)current).interactive : YES;
    @try {
        [platter setValue:DYGlassMakeGlassEffect(style, interactive) forKey:kDYGlassPlatterGlassKey];
    } @catch (__unused NSException *exception) {
        gPlatterGlassSupported = NO;
        return;
    }
    objc_setAssociatedObject(platter, &kDYGlassPlatterAppliedStyleKey, @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [platter setNeedsLayout];
}

#pragma mark - 深浅色

// 抖音将 window.overrideUserInterfaceStyle 固定为浅色，系统深浅色真值须取自 UIWindowScene.traitCollection。
static UIUserInterfaceStyle gGlassStyle = UIUserInterfaceStyleUnspecified;

static void DYGlassApplyStyle(UIUserInterfaceStyle style) API_AVAILABLE(ios(26.0)) {
    if (style == UIUserInterfaceStyleUnspecified || style == gGlassStyle) return;
    gGlassStyle = style;

    if (gBar) gBar.overrideUserInterfaceStyle = style;
    if (gPlusKey) {
        gPlusKey.overrideUserInterfaceStyle = style;
        gPlusKey.effect = DYGlassMakeGlassEffect(style, YES);
    }
    // trait 变化未必触发布局，主动触发 platter 材质重算。
    [gDouyinBar setNeedsLayout];
}

// 监听场景 trait 变化以即时切换深浅色。
static void DYGlassObserveStyle(UIView *host) API_AVAILABLE(ios(26.0)) {
    UIWindowScene *scene = host.window.windowScene;
    if (!scene || scene == gObservedScene) return;
    gObservedScene = scene;
    [scene registerForTraitChanges:@[ UITraitUserInterfaceStyle.class ]
                       withHandler:^(id<UITraitEnvironment> traitEnvironment, __unused UITraitCollection *previous) {
        if (gBar) DYGlassApplyStyle(traitEnvironment.traitCollection.userInterfaceStyle);
    }];
}

#pragma mark - 内容取色

// 内容黑白极性跟随页面底色（取自抖音选中按钮文字色），选中/未选中以浓度（100% / 60%）区分。
// 颜色直接渲染进 AlwaysOriginal 图，避免悬浮布局忽略 tint API 或继承宿主 tintColor。
static UIImage *DYGlassTitleImage(NSString *title, UIColor *color);

static UIUserInterfaceStyle gInkStyle = UIUserInterfaceStyleUnspecified;
// 宿主文字色指针缓存，避免逐帧重复解析。
static UIColor *gInkHostColor = nil;
static BOOL gInkHostIsLight = NO;
// 已写入拍摄图标的极性档位，避免逐帧重写 tintColor。
static UIUserInterfaceStyle gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;

// 未选中内容浓度（纯黑白 + 60% alpha，保证深浅底色下均有足够对比度）。
static const CGFloat kDYGlassInkSecondaryAlpha = 0.60;

static UIColor *DYGlassInkColor(BOOL selected) {
    CGFloat white = (gInkStyle == UIUserInterfaceStyleDark) ? 1.0 : 0.0;
    return [UIColor colorWithWhite:white alpha:(selected ? 1.0 : kDYGlassInkSecondaryAlpha)];
}

// 颜色改档与图标换样式共用；自定义图片保留原色。
static void DYGlassSyncPlusInk(void) {
    if (!gPlusIcon || DYGlassPlusStyleCurrent() == DYGlassPlusStyleCustom
        || gPlusIconInkStyle == gInkStyle) return;
    gPlusIconInkStyle = gInkStyle;
    gPlusIcon.tintColor = DYGlassInkColor(YES);
}

static UIImage *DYGlassItemImage(NSString *tabID, NSString *title, BOOL selected, UIColor *color);

// 就地更新 image/selectedImage，避免重建 items 打断系统透镜动画。
static void DYGlassApplyItemImages(void) {
    if (!gBar) return;
    UIColor *selected = DYGlassInkColor(YES);
    UIColor *normal = DYGlassInkColor(NO);
    [gBar.items enumerateObjectsUsingBlock:^(UITabBarItem *item, NSUInteger index, __unused BOOL *stop) {
        NSString *title = item.accessibilityLabel;
        if (title.length == 0) return;
        id tabID = index < gItemTabIDs.count ? gItemTabIDs[index] : nil;
        if (![tabID isKindOfClass:NSString.class]) tabID = nil;
        item.image = DYGlassItemImage(tabID, title, NO, normal);
        item.selectedImage = DYGlassItemImage(tabID, title, YES, selected);
    }];
}

// 读取抖音当前选中按钮文字色作为页面底色明暗判据（排除拍摄按钮，未选中按钮可能半透明）。
// 直接遍历按钮数组，以便在 DYGlassSyncItems 渲染标题图前先定极性。
static UIColor *DYGlassHostTitleColor(NSArray *buttons, NSInteger selectedIndex) {
    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        if (!view || view.isHidden || !view.superview) continue;
        if ([DYGlassValue(button, @"type") longLongValue] == kDYGlassPlusButtonType) continue;
        if ([DYGlassValue(button, @"validIndex") integerValue] != selectedIndex) continue;
        id inner = DYGlassValue(button, @"innerView");
        return DYGlassValue(DYGlassValue(inner, @"label"), @"textColor");
    }
    return nil;
}

static UIUserInterfaceStyle DYGlassInkStyleFor(NSArray *buttons, NSInteger selectedIndex,
                                               UIUserInterfaceStyle fallback) {
    UIColor *host = DYGlassHostTitleColor(buttons, selectedIndex);
    if (!host) {
        return gInkStyle != UIUserInterfaceStyleUnspecified ? gInkStyle : fallback;
    }
    if (host == gInkHostColor) return gInkHostIsLight ? UIUserInterfaceStyleLight
                                                      : UIUserInterfaceStyleDark;

    // 宿主给的可能是动态色，按当前场景解析后才是真值。
    UIColor *resolved = [host resolvedColorWithTraitCollection:
        [UITraitCollection traitCollectionWithUserInterfaceStyle:fallback]];
    // 切页淡出过渡帧不作为极性样本。
    if (CGColorGetAlpha(resolved.CGColor) < 0.5) {
        return gInkStyle != UIUserInterfaceStyleUnspecified ? gInkStyle : fallback;
    }

    gInkHostColor = host;
    gInkHostIsLight = DYGlassColorIsInk(resolved);
    return gInkHostIsLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

static void DYGlassApplyInk(UIUserInterfaceStyle style) {
    // 仅在 gBar 存在时记录档位，避免空写后下次同档跳过。
    if (style == UIUserInterfaceStyleUnspecified || !gBar || style == gInkStyle) return;
    gInkStyle = style;
    DYGlassApplyItemImages();
    DYGlassSyncPlusInk();
}

#pragma mark - 标题图

// 悬浮布局按「图标在上、标题在下」排版且忽略 titlePositionAdjustment 与 unselectedItemTintColor；
// 将标题烤色渲染为 AlwaysOriginal 图标（title 置空）以实现居中与双态浓度区分。
static UIImage *DYGlassTitleImage(NSString *title, UIColor *color) {
    UIFont *font = [UIFont systemFontOfSize:kDYGlassTitleFontSize weight:UIFontWeightSemibold];
    CGFloat width = [title sizeWithAttributes:@{ NSFontAttributeName: font }].width;
    if (width > kDYGlassTitleMaxWidth) {
        CGFloat fontSize = MAX(kDYGlassTitleMinFontSize, floor(kDYGlassTitleFontSize * kDYGlassTitleMaxWidth / width));
        font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
    }
    NSDictionary *attributes = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: color
    };
    CGSize size = [title sizeWithAttributes:attributes];
    size.width = ceil(size.width);
    size.height = ceil(size.height);

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [title drawAtPoint:CGPointZero withAttributes:attributes];
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// 「图标+文字」：图标在上、10pt 文字在下合成一张图，交给系统当图标居中；文字宽度同样受邻项间距限制。
static UIImage *DYGlassIconCaptionImage(UIImage *icon, NSString *title, UIColor *color) {
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.alignment = NSTextAlignmentCenter;
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{
        NSFontAttributeName: [UIFont systemFontOfSize:kDYGlassItemCaptionFontSize weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: paragraph
    };
    CGSize textSize = [title sizeWithAttributes:attributes];
    CGFloat side = kDYGlassItemIconTextSide;
    CGFloat width = ceil(MAX(side, MIN(textSize.width, kDYGlassTitleMaxWidth)));
    CGFloat textHeight = ceil(textSize.height);
    CGSize size = CGSizeMake(width, side + kDYGlassItemIconTextGap + textHeight);

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            [icon drawInRect:CGRectMake((width - side) / 2.0, 0, side, side)];
            [title drawWithRect:CGRectMake(0, side + kDYGlassItemIconTextGap, width, textHeight)
                        options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil];
        }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// 按底栏样式出一张 item 图，颜色烤进图里（悬浮 provider 不采纳 tint）。表外 tabID 回落标题图。
static UIImage *DYGlassItemImage(NSString *tabID, NSString *title, BOOL selected, UIColor *color) {
    DYGlassTabBarStyle style = DYGlassTabBarStyleCurrent();
    if (style != DYGlassTabBarStyleDefault && DYGlassTabBarHasIcon(tabID)) {
        CGFloat side = style == DYGlassTabBarStyleIcon ? kDYGlassItemIconSide : kDYGlassItemIconTextSide;
        UIImage *icon = [DYGlassTabBarIconTemplate(tabID, selected, side)
            imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
        return style == DYGlassTabBarStyleIcon ? icon : DYGlassIconCaptionImage(icon, title, color);
    }
    return DYGlassTitleImage(title, color);
}

#pragma mark - 拍摄图标

// 读取抖音拍摄按钮当前显示的源图标。
static UIImage *DYGlassPlusSourceIcon(UIView *button) {
    for (UIView *subview in button.subviews) {
        if (![subview isKindOfClass:UIImageView.class]) continue;
        UIImage *image = ((UIImageView *)subview).image;
        if (image) return image;
    }
    return nil;
}

// 裁掉源图四周透明留白，使字形在圆键内自适应居中。
static UIImage *DYGlassTrimTransparent(UIImage *image) {
    CGRect opaque = DYGlassImageOpaquePixelRect(image);
    if (CGRectIsNull(opaque)) return image;   // 无位图或整张全透明，原样返回

    CGImageRef cropped = CGImageCreateWithImageInRect(image.CGImage, opaque);
    if (!cropped) return image;

    UIImage *result = [UIImage imageWithCGImage:cropped
                                          scale:image.scale
                                    orientation:image.imageOrientation];
    CGImageRelease(cropped);
    return result;
}

// 拍摄图标内缩按拍摄样式分档。
static CGFloat DYGlassPlusIconInset(void) {
    switch (DYGlassPlusStyleCurrent()) {
        case DYGlassPlusStyleCustom: return kDYGlassPlusIconCustomInset;
        case DYGlassPlusStyleCamera:
        case DYGlassPlusStyleBrand: return kDYGlassPlusIconCameraInset;
        case DYGlassPlusStyleDefault: break;
    }
    return kDYGlassPlusIconInset;
}

static void DYGlassSyncPlusIcon(UIView *button) {
    DYGlassPlusStyle style = DYGlassPlusStyleCurrent();
    if (style != gPlusStyleApplied) {
        gPlusStyleApplied = style;
        gPlusSourceIcon = nil;
        gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;
    }
    BOOL brand = style == DYGlassPlusStyleBrand;
    if (gPlusAccent.isHidden == brand) gPlusAccent.hidden = !brand;

    // 自定义圆形图保留原色与既有圆外留白，跳过模板化与裁边。
    if (style == DYGlassPlusStyleCustom) {
        UIImage *custom = DYGlassPlusIconCustom();
        if (custom == gPlusSourceIcon) return;
        gPlusSourceIcon = custom;
        gPlusIcon.image = custom;
        return;
    }

    DYGlassSyncPlusInk();

    if (style == DYGlassPlusStyleCamera || brand) {
        CGFloat side = CGRectGetWidth(gPlusIcon.bounds);
        UIImage *body = DYGlassTabBarCameraTemplate(side);
        if (gPlusIcon.image != body) gPlusIcon.image = body;
        UIImage *accent = brand ? DYGlassTabBarCameraAccent(side) : nil;
        if (gPlusAccent.image != accent) gPlusAccent.image = accent;
        gPlusSourceIcon = nil;
        return;
    }

    UIImage *source = DYGlassPlusSourceIcon(button);
    if (!source || source == gPlusSourceIcon) return;
    gPlusSourceIcon = source;
    gPlusIcon.image = [DYGlassTrimTransparent(source)
        imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

#pragma mark - 点击转发

@interface DYGlassTabBarProxy : NSObject <UITabBarDelegate, UITabBarControllerDelegate>
- (void)plusKeyDidTap;
@end

@implementation DYGlassTabBarProxy

// 拍摄不是页面，走抖音自己的拍摄回调，传它自己的按钮。
- (void)plusKeyDidTap {
    UITabBarController *controller = DYGlassControllerForView(gPlusKey);
    SEL selector = NSSelectorFromString(kDYGlassPlusClickSelector);
    if (controller && gPlusButton && [controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, selector, gPlusButton);
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    [self forwardSelectionAtIndex:[tabBar.items indexOfObjectIdenticalTo:item]];
}

- (void)tabBarController:(UITabBarController *)tabBarController
 didSelectViewController:(UIViewController *)viewController {
    [self forwardSelectionAtIndex:[tabBarController.viewControllers indexOfObjectIdenticalTo:viewController]];
}

- (void)forwardSelectionAtIndex:(NSUInteger)index {
    UITabBarController *controller = gDouyinBar ? DYGlassControllerForView(gDouyinBar) : nil;
    if (!controller || index == NSNotFound || index >= gItemButtons.count) return;

    id button = gItemButtons[index];
    // 必须走抖音按钮点击回调并回传原手势，直接改 selectedIndex 不会切页。
    SEL selector = NSSelectorFromString(kDYGlassTabClickSelector);
    if ([controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(controller, selector, button,
                                                  DYGlassValue(button, @"singleTapGes"));
    }
}

@end

#pragma mark - 未读角标镜像

// 读抖音按钮当前的角标。走子视图扫描而不是 badge / badgeContainerView 属性：那两个 getter
// 可能懒建对象，而这里是逐帧路径，只读不建才安全。
static NSString *DYGlassBadgeValue(id button) {
    if (![button isKindOfClass:UIView.class]) return nil;

    UIView *badge = nil;
    for (UIView *container in ((UIView *)button).subviews) {
        if (![NSStringFromClass(container.class) isEqualToString:kDYGlassBadgeContainerClass]
            || container.isHidden || container.alpha < 0.01) {
            continue;
        }
        for (UIView *candidate in container.subviews) {
            // 尺寸也要判：抖音会把角标留在树里收成零尺寸，那不算「有角标」。
            if ([NSStringFromClass(candidate.class) isEqualToString:kDYGlassBadgeClass]
                && !candidate.isHidden && candidate.alpha >= 0.01
                && !CGRectIsEmpty(candidate.bounds)) {
                badge = candidate;
                break;
            }
        }
        if (badge) break;
    }
    if (!badge) return nil;

    NSString *text = DYGlassValue(badge, @"badgeText");
    if (text.length > 0) return text;                      // 抖音自己给的文案，如 "99+"
    unsigned long long count = [DYGlassValue(badge, @"badgeNumber") unsignedLongLongValue];
    if (count > 0) return @(count).stringValue;
    return @"";                                            // 有角标但无数字 → 纯红点
}

// badgeValue 交给系统渲染即得 iOS 26 悬浮胶囊里的原生红点，badgeColor 留 nil 用系统默认色。
static void DYGlassSyncBadges(void) {
    NSUInteger count = MIN(gItemButtons.count, gBar.items.count);
    for (NSUInteger i = 0; i < count; i++) {
        UITabBarItem *item = gBar.items[i];
        NSString *value = DYGlassBadgeValue(gItemButtons[i]);
        NSString *current = item.badgeValue;
        if (current != value && ![current isEqualToString:value]) item.badgeValue = value;
    }
}

#pragma mark - 内容镜像

// 抖音的按钮数组就是视觉顺序：拍摄入口按 type 单独交给圆键，其余按 validIndex 映射到 tab。
// 先算内容签名，没变就不碰 items——渲染标题图不便宜，而本函数每次底栏布局都跑。
// 返回值表示 items 是否真的重建过。
static BOOL DYGlassSyncItems(UITabBarController *controller, NSArray *buttons) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *kinds = [NSMutableArray array];
    NSMutableArray *mirrored = [NSMutableArray array];
    NSMutableArray *tabIDs = [NSMutableArray array];
    // 底栏样式进签名：换样式即重建 items、重新出图。
    NSMutableString *signature = [NSMutableString stringWithFormat:@"style%ld|", (long)DYGlassTabBarStyleCurrent()];
    UIView *plus = nil;

    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        // 源按钮的 opacity 会被本功能置零，不能作为存在性信号；显隐与父视图关系保留原始语义。
        if (!view || view.isHidden || !view.superview) continue;

        if ([DYGlassValue(button, @"type") longLongValue] == kDYGlassPlusButtonType) {
            plus = view;
            continue;                  // 拍摄不进胶囊，见 DYGlassMakePlusKey
        }

        NSString *title = DYGlassButtonTitle(button);
        if (title.length == 0) continue;

        NSInteger kind = [DYGlassValue(button, @"validIndex") integerValue];
        NSString *tabID = DYGlassTabBarButtonTabID(button);
        [titles addObject:title];
        [kinds addObject:@(kind)];
        [mirrored addObject:button];
        [tabIDs addObject:tabID ?: (id)NSNull.null];
        // tabID 取没取到也进签名：映射表晚于首轮布局就绪时，取到后要补出图标。
        [signature appendFormat:@"%@:%ld:%@|", title, (long)kind, tabID ?: @"-"];
    }

    gPlusButton = plus;

    if (mirrored.count == 0) return NO;
    // 按钮引用每次都刷新：抖音可能重建出标题相同的新按钮，签名察觉不到，
    // 拿着旧对象转发点击就会落空。items 与它同序等长，只在签名变化时才重建。
    gItemButtons = mirrored;

    BOOL rebuilt = ![signature isEqualToString:gSignature];
    if (rebuilt) {
        NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:titles.count];
        [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger index, __unused BOOL *stop) {
            // 标题走 image 槽（见 DYGlassTitleImage），title 置空，否则系统还会再排一行标签。
            // 图交给 DYGlassApplyItemImages 按极性统一渲染，选中与未选中各一张。
            UITabBarItem *item = [[UITabBarItem alloc] initWithTitle:nil image:nil
                                                                 tag:(NSInteger)index];
            item.accessibilityLabel = title;   // 标题不再是文字，旁白靠它认人
            [items addObject:item];
        }];
        gBar.items = items;
        gItemKinds = kinds;
        gItemTabIDs = tabIDs;
        gSignature = [signature copy];
        DYGlassApplyItemImages();
    }

    NSUInteger current = [gItemKinds indexOfObject:@((NSInteger)controller.selectedIndex)];
    if (current != NSNotFound && current < gBar.items.count) {
        UITabBarItem *item = gBar.items[current];
        if (gBar.selectedItem != item) gBar.selectedItem = item;
    }

    DYGlassSyncBadges();
    return rebuilt;
}

// 外部写标题、隐红点发生在按钮的子视图里，而 UIKit 布局遍历父先子后，底栏那一轮读到的必是
// 改写前的旧值；改标题本身不触发重排，不补读就会一直停在旧内容。延到主队列、等整轮布局
// 结束再读，避免依赖外部 hook 的加载顺序；gPendingMirror 让一轮布局最多排一次。
static BOOL gPendingMirror = NO;

static void DYGlassScheduleMirror(void) {
    if (gPendingMirror || !gBar) return;
    gPendingMirror = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gPendingMirror = NO;
        AWENormalModeTabBar *bar = gDouyinBar;
        UITabBarController *controller = bar ? DYGlassControllerForView(bar) : nil;
        if (!gBar || !controller) return;
        // 内容没变时纯空转；变了才重建 items，并要求底栏重排一次几何——胶囊宽度归 UIKit 算，
        // 圆键位置得跟着它走。签名收敛后不再标脏，不会形成布局环。
        // 取色排在同步之前：标题图要按极性渲染，极性得先定下来。
        NSArray *buttons = DYGlassValue(bar, @"tabBarButtons");
        DYGlassApplyInk(DYGlassInkStyleFor(buttons, (NSInteger)controller.selectedIndex, gGlassStyle));
        if (DYGlassSyncItems(controller, buttons)) [bar setNeedsLayout];
    });
}

#pragma mark - 拍摄圆键

// interactive 是玻璃自带的按压反馈，无需自绘；capsuleConfiguration 作用在正方形 frame 上即为正圆。
// 触发用铺满的透明 UIButton：touchUpInside 同时满足轻点触发与长按后松手仍触发。
// 材质必须与胶囊同档，否则会出现胶囊清透、圆键磨砂的割裂。
static UIVisualEffectView *DYGlassMakePlusKey(id target) API_AVAILABLE(ios(26.0)) {
    UIVisualEffectView *key =
        [[UIVisualEffectView alloc] initWithEffect:DYGlassMakeGlassEffect(gGlassStyle, YES)];
    key.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];

    gPlusAccent = [[UIImageView alloc] init];
    gPlusAccent.contentMode = UIViewContentModeScaleAspectFit;
    gPlusAccent.hidden = YES;
    [key.contentView addSubview:gPlusAccent];

    gPlusIcon = [[UIImageView alloc] init];
    gPlusIcon.contentMode = UIViewContentModeScaleAspectFit;
    [key.contentView addSubview:gPlusIcon];

    gPlusHit = [UIButton buttonWithType:UIButtonTypeCustom];
    [gPlusHit addTarget:target action:@selector(plusKeyDidTap)
       forControlEvents:UIControlEventTouchUpInside];
    [key.contentView addSubview:gPlusHit];
    return key;
}

static UIView *DYGlassFindKind(UIView *root, Class cls) {
    for (UIView *subview in root.subviews) {
        if ([subview isKindOfClass:cls]) return subview;
        UIView *found = DYGlassFindKind(subview, cls);
        if (found) return found;
    }
    return nil;
}

static Class DYGlassPlatterClass(void) {
    static Class platterClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ platterClass = NSClassFromString(kDYGlassPlatterClass); });
    return platterClass;
}

static UIView *DYGlassFindPlatter(UIView *root) {
    Class platterClass = DYGlassPlatterClass();
    if (!platterClass) return nil;
    return DYGlassFindKind(root, platterClass);
}

#pragma mark - 几何

// 悬浮胶囊几何：胶囊宽 = min(自然宽, UITabBar 宽 − 2×内缩)，在 UITabBar 内居中。
// 每颗 _UITabButton 宽 b、首颗距胶囊左缘 pad，自然排布时相邻间距为 b − 2·pad，压缩时线性收窄。
// 这些量从实际布局测量，测量就绪前用兜底值。
typedef struct {
    CGFloat buttonWidth;   // b
    CGFloat buttonPad;     // pad
    CGFloat height;        // 胶囊高，即圆键的默认直径
    CGFloat top;           // 胶囊在 UITabBar 内的 y
    CGFloat inset;         // UITabBar 左右到胶囊的内缩
} DYGlassMetrics;

static const DYGlassMetrics kDYGlassFallbackMetrics = {
    kDYGlassTabButtonFallbackWidth, kDYGlassTabButtonFallbackPad, kDYGlassPlatterFallbackHeight, 0.0, kDYGlassPlatterFallbackInset
};
static DYGlassMetrics gMetrics = kDYGlassFallbackMetrics;
// 量这些值时抖音底栏的宽度；宽度变了全部作废，重新量。
static CGFloat gMetricsBarWidth = 0.0;

static void DYGlassCollectTabButtons(UIView *root, NSMutableArray<UIView *> *result) {
    for (UIView *subview in root.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:kDYGlassTabButtonClass]) [result addObject:subview];
        else DYGlassCollectTabButtons(subview, result);
    }
}

static BOOL DYGlassMetricChanged(CGFloat a, CGFloat b) {
    return fabs(a - b) > 0.5;
}

// 从 platter 实物量出各项；返回 YES 表示有量变了，需要按新值重算一轮。
// 胶囊里每颗按钮画两份（选中 / 未选中），frame 相同，取 minX 最小与次小的两个不同值即可。
// 内缩只在压缩态量：此时胶囊两侧各让出一个内缩；自然态胶囊比可用宽度窄，读数偏大不可信。
static BOOL DYGlassMeasure(UIView *platter, NSUInteger count) {
    if (!platter || CGRectGetHeight(platter.bounds) <= 0.0) return NO;
    CGRect frame = [platter convertRect:platter.bounds toView:gBar];
    DYGlassMetrics metrics = gMetrics;
    metrics.height = CGRectGetHeight(frame);
    metrics.top = CGRectGetMinY(frame);

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    DYGlassCollectTabButtons(platter, buttons);
    CGFloat first = CGFLOAT_MAX, second = CGFLOAT_MAX, width = 0.0;
    for (UIView *button in buttons) {
        CGRect rect = [button convertRect:button.bounds toView:platter];
        CGFloat x = CGRectGetMinX(rect);
        if (x < first - 0.5) {
            if (first < CGFLOAT_MAX) second = first;
            first = x;
            width = CGRectGetWidth(rect);
        } else if (x > first + 0.5 && x < second - 0.5) {
            second = x;
        }
    }
    if (first < CGFLOAT_MAX && width > 0.0) {
        metrics.buttonPad = first;
        metrics.buttonWidth = width;
    }
    CGFloat naturalPitch = metrics.buttonWidth - 2.0 * metrics.buttonPad;
    if (count >= 2 && second < CGFLOAT_MAX && second - first < naturalPitch - 0.5) {
        metrics.inset = (CGRectGetWidth(gBar.bounds) - CGRectGetWidth(frame)) / 2.0;
    }

    BOOL changed = DYGlassMetricChanged(metrics.buttonWidth, gMetrics.buttonWidth) ||
                   DYGlassMetricChanged(metrics.buttonPad, gMetrics.buttonPad) ||
                   DYGlassMetricChanged(metrics.height, gMetrics.height) ||
                   DYGlassMetricChanged(metrics.inset, gMetrics.inset);
    gMetrics = metrics;
    return changed;
}

// 胶囊宽度跟着 4+1 参考态走：参考态是 reference 个项目、右侧有拍摄圆键、整组占满两侧内缩之间。
// 由参考态得出相邻间距，少几项就少几个间距，每项大小与位置间隔都不变、不拉长。
static CGFloat DYGlassCapsuleWidth(NSUInteger count, NSUInteger reference, CGFloat barWidth) {
    CGFloat single = gMetrics.buttonWidth + 2.0 * gMetrics.buttonPad;
    CGFloat naturalPitch = MAX(gMetrics.buttonWidth - 2.0 * gMetrics.buttonPad, 0.0);
    reference = MAX(reference, count);
    if (count <= 1 || reference <= 1) return single;

    CGFloat available = barWidth - gMetrics.height - kDYGlassPlusKeyGap - 2.0 * gMetrics.inset;
    CGFloat referenceWidth = MIN(available, single + (reference - 1) * naturalPitch);
    CGFloat pitch = MIN(MAX((referenceWidth - single) / (reference - 1), 0.0), naturalPitch);
    return single + (count - 1) * pitch;
}

#pragma mark - 淡出

static char kDYGlassFadeMaskKey;

// 整个视图按系数（0–1）淡出：挂半透明 mask，不改 alpha / hidden，命中不受影响；宿主自带 mask 时不覆盖。
static void DYGlassFade(UIView *view, CGFloat factor, CGSize outset) {
    if (!view) return;
    factor = MIN(1.0, MAX(0.0, factor));

    CALayer *mask = objc_getAssociatedObject(view, &kDYGlassFadeMaskKey);
    BOOL owned = mask && view.layer.mask == mask;
    if (factor >= 0.9999) {
        if (owned) view.layer.mask = nil;
        objc_setAssociatedObject(view, &kDYGlassFadeMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (view.layer.mask && !owned) return;

    if (!mask) {
        mask = [CALayer layer];
        objc_setAssociatedObject(view, &kDYGlassFadeMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = CGRectInset(view.bounds, -outset.width, -outset.height);
    mask.backgroundColor = [UIColor colorWithWhite:1.0 alpha:factor].CGColor;
    if (!owned) view.layer.mask = mask;
    [CATransaction commit];
}

static CGFloat DYGlassFadeFactor(UIView *view) {
    CALayer *mask = objc_getAssociatedObject(view, &kDYGlassFadeMaskKey);
    if (!mask || view.layer.mask != mask) return 1.0;
    return CGColorGetAlpha(mask.backgroundColor);
}

#pragma mark - 布局

// 胶囊与圆键作为一组水平居中，项目少了只缩短胶囊。UITabBar 宽度按目标胶囊宽 + 两侧内缩写入后立即布局再量。
// 带变换后 UITabBar 的 frame 无定义，宽度写 bounds、位置写 center；写入先比较，避免形成布局环。
// 底栏上下调节：整条底栏（胶囊与拍摄圆键）一起上移或下移。
static void DYGlassLayoutGlass(AWENormalModeTabBar *douyinBar, NSUInteger reference) API_AVAILABLE(ios(26.0)) {
    CGSize size = douyinBar.bounds.size;
    if (DYGlassMetricChanged(size.width, gMetricsBarWidth)) {
        gMetrics = kDYGlassFallbackMetrics;
        gMetricsBarWidth = size.width;
    }

    // 拍摄按钮被移除时圆键一并隐藏。
    BOOL available = gPlusButton != nil;
    if (gPlusKey.isHidden == available) gPlusKey.hidden = !available;

    NSUInteger count = gBar.items.count;
    UIView *host = gBar;
    UIView *platterView = nil;
    CGFloat target = 0.0;
    for (NSUInteger pass = 0; pass < 2; pass++) {
        target = DYGlassCapsuleWidth(count, reference, size.width);
        CGFloat barWidth = target + 2.0 * gMetrics.inset;
        CGRect barBounds = host.bounds;
        if (fabs(CGRectGetWidth(barBounds) - barWidth) > 0.01 || CGRectGetHeight(barBounds) != size.height) {
            host.bounds = CGRectMake(0.0, 0.0, barWidth, size.height);
        }
        [host layoutIfNeeded];
        platterView = DYGlassFindPlatter(gBar);
        if (!DYGlassMeasure(platterView, count)) break;
    }
    gPlatter = platterView;
    // 找到 platter 就顺手把它的玻璃换成 Clear。放在所有提前 return 之前：
    // 拍摄按钮被移除时下面会早退，但胶囊材质照样要生效。
    DYGlassApplyPlatterGlass(platterView, gGlassStyle);

    // 实测量都在 UITabBar 自身坐标里，不受它的缩放影响。
    CGRect platter = platterView ? [platterView convertRect:platterView.bounds toView:gBar] : CGRectZero;
    BOOL measured = CGRectGetWidth(platter) > 0.0;
    CGFloat capsule = measured ? CGRectGetWidth(platter) : target;
    CGFloat capsuleX = measured ? CGRectGetMinX(platter) : gMetrics.inset;
    // 上下调节：offset 为正时整组上移（胶囊与圆键一起），为负时整组下移。
    CGFloat offset = DYGlassHeightDelta();
    CGFloat bottom = gMetrics.top + gMetrics.height - offset;
    CGFloat diameter = gMetrics.height;
    CGFloat group = capsule + (available ? kDYGlassPlusKeyGap + diameter : 0.0);
    CGFloat left = floor((size.width - group) / 2.0);
    // 水平方向以胶囊左缘对齐 left；竖直方向整条底栏（含胶囊）上移 offset。
    CGRect barBounds = host.bounds;
    CGPoint center = CGPointMake(left - (capsuleX - CGRectGetMidX(barBounds)),
                                 CGRectGetMidY(barBounds) - offset);
    if (!CGPointEqualToPoint(host.center, center)) host.center = center;
    if (!available) return;

    CGRect keyFrame = CGRectMake(left + capsule + kDYGlassPlusKeyGap, bottom - diameter, diameter, diameter);
    if (!CGRectEqualToRect(gPlusKey.frame, keyFrame)) gPlusKey.frame = keyFrame;

    CGRect bounds = gPlusKey.bounds;
    CGFloat iconInset = DYGlassPlusIconInset();
    CGRect iconFrame = CGRectInset(bounds, iconInset, iconInset);
    if (!CGRectEqualToRect(gPlusIcon.frame, iconFrame)) gPlusIcon.frame = iconFrame;
    if (!CGRectEqualToRect(gPlusAccent.frame, iconFrame)) gPlusAccent.frame = iconFrame;
    if (!CGRectEqualToRect(gPlusHit.frame, bounds)) gPlusHit.frame = bounds;

    DYGlassSyncPlusIcon(gPlusButton);
}

// 隐去抖音自绘底栏的内容（背景层与按钮不可见、不接收触摸），交互交给覆盖其上的玻璃底栏。
// 只动内容，不动底栏自身的 hidden/alpha——那是抖音的显隐状态，玻璃底栏靠继承跟随。
// 本函数每帧由底栏 layoutSubviews 驱动，写入必须先比较：值没变照写会反复重排，冲掉选中态与长按拖动。
static void DYGlassSetDouyinContentVisible(AWENormalModeTabBar *douyinBar, NSArray *buttons, BOOL visible) {
    float opacity = visible ? 1.0f : 0.0f;
    NSArray *backdrops = @[ DYGlassValue(douyinBar, @"backgroundView") ?: NSNull.null,
                            DYGlassValue(douyinBar, @"awe_blurView") ?: NSNull.null,
                            DYGlassValue(douyinBar, @"separatorLine") ?: NSNull.null,
                            DYGlassValue(douyinBar, @"skinContainerView") ?: NSNull.null ];
    for (id backdrop in backdrops) {
        if (![backdrop isKindOfClass:UIView.class]) continue;
        CALayer *layer = ((UIView *)backdrop).layer;
        if (layer.opacity != opacity) layer.opacity = opacity;
    }
    for (id button in buttons) {
        if (![button isKindOfClass:UIView.class]) continue;
        UIView *view = button;
        if (view.layer.opacity != opacity) view.layer.opacity = opacity;
        // 抖音切换首页键内容时对整颗按钮做 alpha 0→1 动画（fillMode both），写回 model 值盖不住
        // presentation；全透明 mask 不随动画变化。宿主自带 mask 时 DYGlassFade 不覆盖。
        if (DYGlassFadeFactor(view) != opacity) DYGlassFade(view, opacity, CGSizeZero);
        if (view.userInteractionEnabled != visible) view.userInteractionEnabled = visible;
    }
}

// 4+1 参考态里胶囊的项目数：当前在镜像的项目，加上被隐藏的。
static NSUInteger DYGlassReferenceCount(NSArray *buttons) {
    NSUInteger count = 0;
    for (id button in buttons) {
        UIView *view = [button isKindOfClass:UIView.class] ? button : nil;
        if (!view.superview) continue;
        if ([DYGlassValue(button, @"type") longLongValue] == kDYGlassPlusButtonType) continue;
        if (!view.isHidden) count++;
    }
    return count;
}

#pragma mark - 挂载与拆除

static void DYGlassTeardown(AWENormalModeTabBar *douyinBar, NSArray *buttons) {
    DYGlassSetDouyinContentVisible(douyinBar, buttons, YES);
    [gBar removeFromSuperview];
    [gPlusKey removeFromSuperview];
    gBar = nil;
    gPlatter = nil;
    gPlusKey = nil;
    gPlusIcon = nil;
    gPlusAccent = nil;
    gPlusStyleApplied = DYGlassPlusStyleDefault;
    gPlusHit = nil;
    gPlusButton = nil;
    gPlusSourceIcon = nil;
    gProxy = nil;
    gItemKinds = nil;
    gItemButtons = nil;
    gItemTabIDs = nil;
    gSignature = nil;
    // 重新开启时材质要能重新装上；platter 玻璃的记录挂在 platter 上，随新底栏一起重建。
    // 探测结果不复位，那是设备能力，一次为准。
    gGlassStyle = UIUserInterfaceStyleUnspecified;
    gInkStyle = UIUserInterfaceStyleUnspecified;
    gInkHostColor = nil;
    gPlusIconInkStyle = UIUserInterfaceStyleUnspecified;
}

// 不写 UITabBar 的 delegate / items 前先建代理：独立 UITabBar 的 items 可直接写。
static void DYGlassMakeBar(CGRect frame) API_AVAILABLE(ios(26.0)) {
    gBar = [[UITabBar alloc] initWithFrame:frame];
    gBar.delegate = gProxy;
}

// 整个功能只在 iOS 26 及以上成立——低版本没有 UIGlassEffect，装上去只是一条没有玻璃的
// UITabBar 盖住抖音底栏，比原生还差。故在此一处挡住，各 helper 用 API_AVAILABLE 标注。
static void DYGlassUpdate(AWENormalModeTabBar *douyinBar) API_AVAILABLE(ios(26.0)) {
    // 抖音换过底栏实例时，先把旧那条的内容还原——玻璃底栏只会跟着新实例走，
    // 旧实例的按钮若停在 opacity=0，它再次出现时就是一条空底栏。
    AWENormalModeTabBar *previousBar = gDouyinBar;
    if (previousBar && previousBar != douyinBar && gBar) {
        DYGlassSetDouyinContentVisible(previousBar, DYGlassValue(previousBar, @"tabBarButtons"), YES);
    }
    gDouyinBar = douyinBar;

    NSArray *buttons = DYGlassValue(douyinBar, @"tabBarButtons");
    if (!DYGlassTabBarEnabled()) {
        if (!gBar) return;
        DYGlassTeardown(douyinBar, buttons);
        return;
    }

    UITabBarController *controller = DYGlassControllerForView(douyinBar);
    if (!controller) return;

    if (!gBar) {
        gProxy = [[DYGlassTabBarProxy alloc] init];
        // 不碰 appearance：材质统一由 DYGlassApplyPlatterGlass 决定。
        DYGlassMakeBar(douyinBar.bounds);
        gPlusKey = DYGlassMakePlusKey(gProxy);
    }

    // 作为子视图挂在抖音底栏内：显隐/透明度/位置全部随父视图继承。
    if (gBar.superview != douyinBar) [douyinBar addSubview:gBar];
    if (gPlusKey.superview != douyinBar) [douyinBar addSubview:gPlusKey];
    // 置顶兜底——其他插件遍历底栏子视图后可能改动层级。圆键在胶囊之上。
    if (douyinBar.subviews.lastObject != gPlusKey) {
        [douyinBar bringSubviewToFront:gBar];
        [douyinBar bringSubviewToFront:gPlusKey];
    }

    DYGlassObserveStyle(douyinBar);
    // 监听之外再逐帧比对一次：冷启动首帧与刚挂上时都没有 trait 变化事件可等。
    DYGlassApplyStyle(douyinBar.window.windowScene.traitCollection.userInterfaceStyle);
    // 取色排在最前：标题图按极性渲染，拍摄图标着色也要用这一步定下的极性。
    DYGlassApplyInk(DYGlassInkStyleFor(buttons, (NSInteger)controller.selectedIndex, gGlassStyle));
    DYGlassSyncItems(controller, buttons);
    DYGlassLayoutGlass(douyinBar, DYGlassReferenceCount(buttons));
    DYGlassSetDouyinContentVisible(douyinBar, buttons, NO);
}

void DYGlassTabBarRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYGlassTabBarRefresh(); });
        return;
    }
    AWENormalModeTabBar *bar = gDouyinBar;
    if (!bar) return;
    // 材质改了但深浅色没变时 DYGlassApplyStyle 会因档位相同而空转；
    // 复位它，让拍摄圆键的玻璃材质也跟着重建。
    gGlassStyle = UIUserInterfaceStyleUnspecified;
    if (@available(iOS 26.0, *)) DYGlassUpdate(bar);
}

#pragma mark - Hook

%group DYGlassTabBarHooks

%hook AWENormalModeTabBar

- (void)layoutSubviews {
    %orig;
    if (@available(iOS 26.0, *)) DYGlassUpdate(self);
}

%end

// 角标变化不一定伴随底栏重新布局（收到推送时就不会），故在抖音写入角标的两个入口上
// 立即重跑一次同步。逐帧同步只兜稳态。
%hook AWENormalModeTabBarGeneralButton

- (id)p_showBadgeWithStyle:(unsigned long long)style count:(long long)count text:(id)text config:(id)config {
    id result = %orig;
    if (gBar) DYGlassSyncBadges();
    return result;
}

- (void)hideBadge {
    %orig;
    if (gBar) DYGlassSyncBadges();
}

%end

// 这两个子视图是外部改写底栏内容的落点：TextView 里写 label.text 改标题，
// BadgeContainerView 里隐掉 DUXBadge；改动后都需 DYGlassScheduleMirror 补读一次。
%hook AWENormalModeTabBarTextView

- (void)layoutSubviews {
    %orig;
    DYGlassScheduleMirror();
}

// 抖音写文字色的两个入口；布局时读到的是写入前的旧值（写色不触发布局），%orig 之后补读一次。
- (void)textColorChangedWithSelectedStatus:(BOOL)selected {
    %orig;
    DYGlassScheduleMirror();
}

- (void)tabbarStatusDidChanged:(long long)status animated:(BOOL)animated {
    %orig;
    DYGlassScheduleMirror();
}

%end

%hook AWENormalModeTabBarBadgeContainerView

- (void)layoutSubviews {
    %orig;
    DYGlassScheduleMirror();
}

%end

%end

%ctor {
    if (DYGlassOSAvailable()) {
        %init(DYGlassTabBarHooks);
    }
}
