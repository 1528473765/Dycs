// DYGlassSettings.m — 液态玻璃设置页：悬浮玻璃底栏、修改底栏高度、底栏样式与拍摄按钮。

#import "DYGlassSettings.h"
#import "DYGlassAppearance.h"
#import "DYGlassTabBar.h"
#import "DYNativeSettings.h"
#import "DY778Core.h"

#import <math.h>
#import <objc/runtime.h>

@interface AWESettingItemModel : NSObject
@property (nonatomic, copy) NSString *detail;
@end

@interface DYGlassSliderRelay : NSObject
@property (nonatomic, copy) void (^block)(UISlider *slider);
- (void)changed:(UISlider *)sender;
@end

@implementation DYGlassSliderRelay
- (void)changed:(UISlider *)sender {
    if (self.block) self.block(sender);
}
@end

static char kDYGlassSliderRelayKey;

static NSString *DYGlassHeightText(CGFloat value) {
    if (fabs(value) < 0.5) return @"默认";
    if (value > 0) return [NSString stringWithFormat:@"增高 %.0fpt", value];
    return [NSString stringWithFormat:@"压低 %.0fpt", -value];
}

static NSString *DYGlassHeightCurrentText(void) {
    CGFloat delta = (CGFloat)DY778Number(DYGlassTabBarHeightKey);
    if (!isfinite(delta)) delta = 0;
    delta = round(MAX(DYGlassTabBarHeightDeltaMinimum, MIN(DYGlassTabBarHeightDeltaMaximum, delta)));
    return DYGlassHeightText(delta);
}

// 选项弹层可能还在收起、顶部仍是 UIAlertController；取它下面的设置页来承接相册与裁剪页。
static UIViewController *DYGlassPickHost(void) {
    UIViewController *top = DY778TopController();
    if ([top isKindOfClass:UIAlertController.class]) {
        top = top.presentingViewController;
        if ([top isKindOfClass:UINavigationController.class]) top = ((UINavigationController *)top).topViewController;
    }
    return top;
}

static NSString *DYGlassPlusStyleLabel(DYGlassPlusStyle style) {
    switch (style) {
        case DYGlassPlusStyleCamera: return @"新图标";
        case DYGlassPlusStyleBrand: return @"新双色图标";
        case DYGlassPlusStyleCustom: return @"自定义图片";
        case DYGlassPlusStyleDefault: break;
    }
    return @"默认";
}

static void DYGlassShowHeightEditor(UIViewController *presenter, id item) {
    if (!presenter) return;
    CGFloat current = (CGFloat)DY778Number(DYGlassTabBarHeightKey);
    if (!isfinite(current)) current = 0;
    current = round(MAX(DYGlassTabBarHeightDeltaMinimum, MIN(DYGlassTabBarHeightDeltaMaximum, current)));

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"修改底栏高度"
                                                                   message:@"向左压低 / 向右增高"
                                                            preferredStyle:UIAlertControllerStyleAlert];

    UIViewController *box = [[UIViewController alloc] init];
    box.preferredContentSize = CGSizeMake(300.0, 104.0);

    UILabel *rowLabel = [[UILabel alloc] init];
    rowLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    rowLabel.textColor = UIColor.labelColor;
    rowLabel.text = @"修改底栏高度";
    rowLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *valueLabel = [[UILabel alloc] init];
    valueLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
    valueLabel.textColor = UIColor.secondaryLabelColor;
    valueLabel.textAlignment = NSTextAlignmentRight;
    valueLabel.text = DYGlassHeightText(current);
    valueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [valueLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [valueLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UISlider *slider = [[UISlider alloc] init];
    slider.minimumValue = (float)DYGlassTabBarHeightDeltaMinimum;
    slider.maximumValue = (float)DYGlassTabBarHeightDeltaMaximum;
    slider.value = (float)current;
    slider.continuous = YES;
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    slider.accessibilityLabel = @"修改底栏高度";

    UILabel *hintLabel = [[UILabel alloc] init];
    hintLabel.font = [UIFont systemFontOfSize:12.0];
    hintLabel.textColor = UIColor.secondaryLabelColor;
    hintLabel.numberOfLines = 0;
    hintLabel.text = @"中间 0 为抖音默认高度；向左压低，向右增高。";
    hintLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *content = box.view;
    [content addSubview:rowLabel];
    [content addSubview:valueLabel];
    [content addSubview:slider];
    [content addSubview:hintLabel];

    [NSLayoutConstraint activateConstraints:@[
        [rowLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:4.0],
        [rowLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [rowLabel.heightAnchor constraintEqualToConstant:22.0],

        [valueLabel.centerYAnchor constraintEqualToAnchor:rowLabel.centerYAnchor],
        [valueLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:rowLabel.trailingAnchor constant:8.0],
        [valueLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],

        [slider.topAnchor constraintEqualToAnchor:rowLabel.bottomAnchor constant:6.0],
        [slider.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [slider.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [slider.heightAnchor constraintEqualToConstant:30.0],

        [hintLabel.topAnchor constraintEqualToAnchor:slider.bottomAnchor constant:4.0],
        [hintLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [hintLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [hintLabel.bottomAnchor constraintLessThanOrEqualToAnchor:content.bottomAnchor constant:-4.0]
    ]];
    [alert setValue:box forKey:@"contentViewController"];

    __weak id weakItem = item;
    __weak UIViewController *weakPresenter = presenter;
    __weak UILabel *weakValue = valueLabel;
    void (^applyValue)(float) = ^(float raw) {
        NSInteger next = (NSInteger)lroundf(raw);
        next = MAX((NSInteger)DYGlassTabBarHeightDeltaMinimum,
                   MIN((NSInteger)DYGlassTabBarHeightDeltaMaximum, next));
        DY778Set(DYGlassTabBarHeightKey, @(next));
        weakValue.text = DYGlassHeightText((CGFloat)next);
        DYGlassTabBarRefresh();
    };

    DYGlassSliderRelay *relay = [[DYGlassSliderRelay alloc] init];
    relay.block = ^(UISlider *sender) { applyValue(sender.value); };
    objc_setAssociatedObject(slider, &kDYGlassSliderRelayKey, relay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [slider addTarget:relay action:@selector(changed:) forControlEvents:UIControlEventValueChanged];

    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel
                                            handler:^(__unused UIAlertAction *action) {
        AWESettingItemModel *strongItem = weakItem;
        if (strongItem) strongItem.detail = DYGlassHeightCurrentText();
        UIViewController *strongPresenter = weakPresenter;
        if (strongPresenter) DYNativeSettingsRefreshPage(strongPresenter);
    }]];
    alert.overrideUserInterfaceStyle = DYNativeSettingsThemeStyle();
    [presenter presentViewController:alert animated:YES completion:nil];
}

UIViewController *DYCreateGlassSettingsController(void) {
    BOOL glassAvailable = DYGlassOSAvailable();
    NSMutableArray *sections = [NSMutableArray array];

    // 液态玻璃底栏
    NSArray<NSString *> *glassLabels = @[ @"关闭", @"模糊玻璃", @"清透玻璃" ];
    NSInteger glassIndex = DY778Bool(DYGlassTabBarKey) ? (DY778Bool(DYGlassTabBarClearKey) ? 2 : 1) : 0;
    id glassItem = DYNativeSettingsMakeChoice(DYGlassTabBarKey, @"悬浮玻璃底栏", glassLabels, glassIndex, ^(NSInteger index) {
        DY778Set(DYGlassTabBarKey, @(index > 0));
        DY778Set(DYGlassTabBarClearKey, @(index == 2));
        DYGlassTabBarRefresh();
    });

    __block __weak id weakHeightItem = nil;
    id heightItem = DYNativeSettingsMakeAction(@"glass.tabBarHeight", @"修改底栏高度", DYGlassHeightCurrentText(),
                                               ^(UIViewController *presenter) {
        DYGlassShowHeightEditor(presenter, weakHeightItem);
    });
    weakHeightItem = heightItem;

    NSMutableArray *barItems = [NSMutableArray array];
    if (glassItem) [barItems addObject:glassItem];
    if (heightItem) [barItems addObject:heightItem];
    NSString *barFooter = glassAvailable
        ? @"悬浮底栏、右侧拍摄圆键与抖音底栏共用液态玻璃材质；模糊玻璃使用系统 Regular，清透玻璃显示更多背后内容。修改底栏高度：中间 0 为抖音默认位置，向左压低（整条底栏下移）、向右增高（整条底栏上移），胶囊与拍摄圆键一起移动。"
        : @"液态玻璃底栏需要 iOS 26 及以上系统，当前系统版本不支持，开关不会生效。";
    id barSection = DYNativeSettingsMakeSection(@"液态玻璃底栏", barFooter, barItems);
    if (barSection) [sections addObject:barSection];

    // 底栏样式
    DYGlassTabBarStyle style = DYGlassTabBarStyleCurrent();
    id styleItem = DYNativeSettingsMakeChoice(DYGlassTabBarStyleKey, @"底栏样式",
                                              @[ @"默认", @"单图标", @"图标 + 文字" ], (NSInteger)style,
                                              ^(NSInteger index) {
        DY778Set(DYGlassTabBarStyleKey, @(index));
        DYGlassTabBarAppearanceRefresh();
    });
    NSMutableArray *styleItems = [NSMutableArray array];
    if (styleItem) [styleItems addObject:styleItem];
    id styleSection = DYNativeSettingsMakeSection(@"底栏样式",
        @"首页、朋友或商城、消息、我四项的显示方式：默认为抖音原样文字；单图标只显示图标；图标 + 文字在图标下方显示一行小字。悬浮玻璃底栏与抖音原生底栏都生效。",
        styleItems);
    if (styleSection) [sections addObject:styleSection];

    // 拍摄按钮
    __block __weak id weakPlusItem = nil;
    __block __weak id weakIconItem = nil;
    DYGlassPlusStyle plusStyle = DYGlassPlusStyleCurrent();
    id plusItem = DYNativeSettingsMakeChoice(DYGlassPlusStyleKey, @"拍摄按钮",
                                             @[ @"默认", @"新图标", @"新双色图标", @"自定义图片" ], (NSInteger)plusStyle,
                                             ^(NSInteger index) {
        if (index == (NSInteger)DYGlassPlusStyleCustom && !DYGlassPlusIconCustom()) {
            // 还没有自定义图片时先选图，写盘成功才切过去；取消则保持原选项。
            // 退一拍再开相册：等选项弹层收完，避免压在 dismiss 动画上。
            dispatch_async(dispatch_get_main_queue(), ^{
                DYGlassPlusIconPick(DYGlassPickHost(), ^(BOOL picked) {
                    if (picked) DY778Set(DYGlassPlusStyleKey, @(DYGlassPlusStyleCustom));
                    AWESettingItemModel *item = weakPlusItem;
                    if (item) item.detail = DYGlassPlusStyleLabel(DYGlassPlusStyleCurrent());
                    DYNativeSettingsRefreshPage(DYGlassPickHost());
                    DYGlassTabBarAppearanceRefresh();
                });
            });
            return;
        }
        DY778Set(DYGlassPlusStyleKey, @(index));
        DYGlassTabBarAppearanceRefresh();
    });
    weakPlusItem = plusItem;

    id iconItem = DYNativeSettingsMakeAction(@"glass.plusIcon", @"更换拍摄图标", DYGlassPlusIconDetail(),
                                             ^(UIViewController *presenter) {
        DYGlassPlusIconShowDialog(presenter, ^{
            AWESettingItemModel *icon = weakIconItem;
            if (icon) icon.detail = DYGlassPlusIconDetail();
            AWESettingItemModel *plus = weakPlusItem;
            if (plus) plus.detail = DYGlassPlusStyleLabel(DYGlassPlusStyleCurrent());
            DYNativeSettingsRefreshPage(DYGlassPickHost());
        });
    });
    weakIconItem = iconItem;

    NSMutableArray *plusItems = [NSMutableArray array];
    if (plusItem) [plusItems addObject:plusItem];
    if (iconItem) [plusItems addObject:iconItem];
    id plusSection = DYNativeSettingsMakeSection(@"拍摄按钮",
        @"底栏中间拍摄按钮的图标：默认为抖音原样；新图标为实心照相机；新双色图标带抖音青红描边；自定义图片使用「更换拍摄图标」里的图片，首次选择时会先打开相册。悬浮玻璃底栏与抖音原生底栏都生效。",
        plusItems);
    if (plusSection) [sections addObject:plusSection];

    return DYNativeSettingsPageFromSections(@"液态玻璃", sections);
}
