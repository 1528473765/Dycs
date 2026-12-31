// DYGlassSettings.m — 液态玻璃设置页：悬浮玻璃底栏、底栏上下位置、底栏样式与拍摄按钮。

#import "DYGlassSettings.h"
#import "DYGlassAppearance.h"
#import "DYGlassTabBar.h"
#import "DYNativeSettings.h"
#import "DY778Core.h"

#import <math.h>

@interface AWESettingItemModel : NSObject
@property (nonatomic, copy) NSString *detail;
@end

static NSString *DYGlassOffsetText(CGFloat value) {
    if (fabs(value) < 0.05) return @"默认";
    if (value > 0) return [NSString stringWithFormat:@"上移 %.0fpt", value];
    return [NSString stringWithFormat:@"下移 %.0fpt", -value];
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

static void DYGlassShowOffsetEditor(UIViewController *presenter, id item) {
    if (!presenter || !item) return;
    CGFloat current = (CGFloat)DY778Number(DYGlassTabBarOffsetKey);
    if (!isfinite(current)) current = 0;
    current = MAX(DYGlassTabBarOffsetMinimum, MIN(DYGlassTabBarOffsetMaximum, current));
    NSString *message = [NSString stringWithFormat:@"输入 pt 数值，范围 %.0f ~ %+.0f，正数上移、负数下移",
                         DYGlassTabBarOffsetMinimum, DYGlassTabBarOffsetMaximum];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"底栏上下位置"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        textField.text = [NSString stringWithFormat:@"%.0f", round(current)];
        textField.placeholder = @"0";
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    __weak id weakItem = item;
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        double value = weakAlert.textFields.firstObject.text.doubleValue;
        if (!isfinite(value)) value = 0;
        value = round(MAX(DYGlassTabBarOffsetMinimum, MIN(DYGlassTabBarOffsetMaximum, value)));
        DY778Set(DYGlassTabBarOffsetKey, @(value));
        AWESettingItemModel *strongItem = weakItem;
        if (strongItem) strongItem.detail = DYGlassOffsetText((CGFloat)value);
        DYNativeSettingsRefreshPage(presenter);
        DYGlassTabBarRefresh();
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

    __weak id weakOffsetItem = nil;
    CGFloat offset = (CGFloat)DY778Number(DYGlassTabBarOffsetKey);
    if (!isfinite(offset)) offset = 0;
    offset = MAX(DYGlassTabBarOffsetMinimum, MIN(DYGlassTabBarOffsetMaximum, offset));
    id offsetItem = DYNativeSettingsMakeAction(@"glass.tabBarOffset", @"底栏上下位置", DYGlassOffsetText(offset),
                                               ^(UIViewController *presenter) {
        DYGlassShowOffsetEditor(presenter, weakOffsetItem);
    });
    weakOffsetItem = offsetItem;

    NSMutableArray *barItems = [NSMutableArray array];
    if (glassItem) [barItems addObject:glassItem];
    if (offsetItem) [barItems addObject:offsetItem];
    NSString *barFooter = glassAvailable
        ? @"悬浮底栏、右侧拍摄圆键与抖音底栏共用液态玻璃材质；模糊玻璃使用系统 Regular，清透玻璃显示更多背后内容。底栏上下位置：正数上移、负数下移，胶囊与拍摄圆键一起移动。"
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
    __weak id weakPlusItem = nil;
    __weak id weakIconItem = nil;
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
