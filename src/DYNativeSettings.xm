// DYNativeSettings.xm — 使用抖音原生设置页组件渲染 Dycs 设置界面（与 DYKiller 相同的卡片样式与配色）。
#import "DYNativeSettings.h"
#import "DY778Core.h"
#import <objc/runtime.h>

@interface AWESettingItemModel : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, copy) NSString *svgIconImageName;
@property (nonatomic) NSInteger type;
@property (nonatomic) NSInteger cellType;
@property (nonatomic) NSInteger colorStyle;
@property (nonatomic) BOOL isEnable;
@property (nonatomic) BOOL isSwitchOn;
@property (nonatomic, copy) void (^cellTappedBlock)(void);
@property (nonatomic, copy) void (^switchChangedBlock)(void);
- (void)refreshCell;
@end

@interface AWESettingSectionModel : NSObject
@property (nonatomic, copy) NSString *sectionHeaderTitle;
@property (nonatomic) CGFloat sectionHeaderHeight;
@property (nonatomic) NSInteger type;
@property (nonatomic, strong) NSArray *itemArray;
@property (nonatomic, copy) NSString *sectionFooterTitle;
@property (nonatomic) BOOL useNewFooterLayout;
@end

@interface AWESettingBaseViewModel : NSObject
@end

@interface AWESettingsViewModel : AWESettingBaseViewModel
@property (nonatomic) NSInteger colorStyle;
@property (nonatomic, strong) NSArray *sectionDataArray;
@property (nonatomic, weak) id controllerDelegate;
@end

@interface AWESettingBaseViewController : UIViewController
@property (nonatomic) NSInteger colorStyle;
@property (nonatomic) BOOL useCardUIStyle;
@property (nonatomic, strong, readonly) UITableView *tableView;
- (AWESettingBaseViewModel *)viewModel;
@end

@interface AWENavigationBar : UIView
@property (nonatomic, strong) UILabel *titleLabel;
@end

@interface AWESettingsTableViewCell : UITableViewCell
@property (nonatomic, strong, readonly) AWESettingItemModel *itemModel;
@property (nonatomic, strong, readonly) UILabel *titleLabel;
@property (nonatomic, strong, readonly) UILabel *detailLabel;
@property (nonatomic, strong, readonly) UIImageView *iconImageView;
@property (nonatomic, strong, readonly) UIView *lineView;
@property (nonatomic, strong, readonly) UIView *containerView;
- (void)setItemModel:(id)model;
@end

@interface AWEUIThemeManager : NSObject
+ (BOOL)isLightTheme;
@end

static char kDYNSViewModelKey;
static char kDYNSPageTitleKey;
static char kDYNSOwnItemKey;
static __weak UIViewController *gDYNSActivePage = nil;
static NSHashTable<UIViewController *> *gDYNSPages = nil;
static BOOL gDYNSObserverInstalled = NO;

static UIUserInterfaceStyle DYNSResolvedTheme(UIView *view) {
    id manager = NSClassFromString(@"AWEUIThemeManager");
    if (manager && [manager respondsToSelector:@selector(isLightTheme)]) {
        return [manager isLightTheme] ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    }
    UIUserInterfaceStyle style = view.window.windowScene.traitCollection.userInterfaceStyle;
    return style == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

UIUserInterfaceStyle DYNativeSettingsThemeStyle(void) {
    return DYNSResolvedTheme(nil);
}

static UIViewController *DYNSActivePage(void) {
    if (gDYNSActivePage) return gDYNSActivePage;
    return DY778TopController();
}

static void DYNSSetTitle(UIViewController *page, NSString *title) {
    if (!page || !title.length) return;
    for (UIView *sub in page.view.subviews) {
        if (![sub isKindOfClass:NSClassFromString(@"AWENavigationBar")]) continue;
        AWENavigationBar *bar = (AWENavigationBar *)sub;
        if ([bar respondsToSelector:@selector(titleLabel)]) bar.titleLabel.text = title;
        return;
    }
}

static void DYNSApplyTheme(UIViewController *page, BOOL reload) {
    if (!page) return;
    UIUserInterfaceStyle style = DYNSResolvedTheme(page.viewIfLoaded);
    if (page.overrideUserInterfaceStyle != style) page.overrideUserInterfaceStyle = style;
    UIViewController *presented = page.presentedViewController;
    if (presented && presented.overrideUserInterfaceStyle != style) presented.overrideUserInterfaceStyle = style;
    if (reload && [page isKindOfClass:NSClassFromString(@"AWESettingBaseViewController")]) {
        UITableView *table = ((AWESettingBaseViewController *)page).tableView;
        if ([table isKindOfClass:UITableView.class]) [table reloadData];
    }
}

static void DYNSInstallThemeObserver(void) {
    if (gDYNSObserverInstalled) return;
    gDYNSObserverInstalled = YES;
    [NSNotificationCenter.defaultCenter addObserverForName:@"AWEUIThemeChangeNotification"
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        for (UIViewController *page in gDYNSPages.allObjects) {
            DYNSApplyTheme(page, YES);
        }
    }];
}

void DYNativeSettingsRefreshPage(UIViewController *page) {
    if (!page) return;
    id vm = objc_getAssociatedObject(page, &kDYNSViewModelKey);
    if (!vm && [page respondsToSelector:@selector(viewModel)]) vm = [(id)page viewModel];
    for (AWESettingSectionModel *section in [vm valueForKey:@"sectionDataArray"]) {
        for (AWESettingItemModel *item in section.itemArray) {
            if ([item respondsToSelector:@selector(refreshCell)]) [item refreshCell];
        }
    }
    if ([page isKindOfClass:NSClassFromString(@"AWESettingBaseViewController")]) {
        UITableView *table = ((AWESettingBaseViewController *)page).tableView;
        if ([table isKindOfClass:UITableView.class]) [table reloadData];
    }
}

static AWESettingItemModel *DYNSBaseItem(NSString *identifier, NSString *title, NSInteger cellType) {
    Class itemClass = NSClassFromString(@"AWESettingItemModel");
    if (!itemClass) return nil;
    AWESettingItemModel *item = [[itemClass alloc] init];
    item.identifier = identifier ?: @"";
    item.title = title ?: @"";
    item.detail = @"";
    item.type = 0;
    item.cellType = cellType;
    item.colorStyle = 2;
    item.isEnable = YES;
    objc_setAssociatedObject(item, &kDYNSOwnItemKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return item;
}

// 本插件的行不显示图标：隐藏图标并把标题左移到原图标位，分隔线同步左移。
static void DYNSAdaptOwnCellLayout(AWESettingsTableViewCell *cell) {
    if (!cell || ![cell isKindOfClass:NSClassFromString(@"AWESettingsTableViewCell")]) return;
    AWESettingItemModel *item = [cell respondsToSelector:@selector(itemModel)] ? cell.itemModel : nil;
    if (!item || !objc_getAssociatedObject(item, &kDYNSOwnItemKey)) return;
    UILabel *title = [cell respondsToSelector:@selector(titleLabel)] ? cell.titleLabel : nil;
    if (!title || !title.superview) return;
    UIView *host = title.superview;
    UIImageView *icon = [cell respondsToSelector:@selector(iconImageView)] ? cell.iconImageView : nil;
    if (icon) icon.hidden = YES;

    CGRect titleFrame = title.frame;
    CGFloat targetX = titleFrame.origin.x;
    CGRect iconRect = icon ? [icon convertRect:icon.bounds toView:host] : CGRectZero;
    if (icon && CGRectGetWidth(iconRect) > 0.5) targetX = CGRectGetMinX(iconRect);
    else if (titleFrame.origin.x > 32.5) targetX = titleFrame.origin.x - 32.0;
    if (targetX < 0) targetX = 0;
    if (targetX >= titleFrame.origin.x - 0.5) return;

    CGFloat maxX = CGRectGetMaxX(titleFrame);
    CGFloat width = maxX - targetX;
    UILabel *detail = [cell respondsToSelector:@selector(detailLabel)] ? cell.detailLabel : nil;
    if (detail && !detail.hidden && detail.text.length > 0 && detail.superview) {
        CGRect detailRect = [detail convertRect:detail.bounds toView:host];
        if (CGRectGetWidth(detailRect) > 0.5) {
            CGFloat limit = CGRectGetMinX(detailRect) - 8.0;
            if (limit > targetX + 20.0 && limit < maxX) width = limit - targetX;
        }
    }
    title.frame = CGRectMake(targetX, titleFrame.origin.y, width, titleFrame.size.height);

    UIView *line = [cell respondsToSelector:@selector(lineView)] ? cell.lineView : nil;
    if (line && line.superview == host && !line.hidden) {
        CGRect lineFrame = line.frame;
        CGFloat delta = targetX - titleFrame.origin.x;
        if (delta < 0 && lineFrame.origin.x > titleFrame.origin.x - 4.0) {
            lineFrame.origin.x += delta;
            lineFrame.size.width = MAX(0, lineFrame.size.width - delta);
            line.frame = lineFrame;
        }
    }
}

id DYNativeSettingsMakeSwitch(NSString *identifier, NSString *title, BOOL isOn, void (^onChange)(BOOL isOn)) {
    AWESettingItemModel *item = DYNSBaseItem(identifier, title, 6);
    if (!item) return nil;
    item.isSwitchOn = isOn;
    __weak AWESettingItemModel *weakItem = item;
    item.switchChangedBlock = ^{
        AWESettingItemModel *strongItem = weakItem;
        if (!strongItem) return;
        BOOL value = !strongItem.isSwitchOn;
        strongItem.isSwitchOn = value;
        if (onChange) onChange(value);
    };
    return item;
}

id DYNativeSettingsMakeAction(NSString *identifier, NSString *title, NSString *detail, void (^onTap)(UIViewController *presenter)) {
    AWESettingItemModel *item = DYNSBaseItem(identifier, title, 26);
    if (!item) return nil;
    item.detail = detail ?: @"";
    item.cellTappedBlock = ^{
        UIViewController *presenter = DYNSActivePage();
        if (presenter && onTap) onTap(presenter);
    };
    return item;
}

static void DYNSPresentChoices(AWESettingItemModel *item, NSString *title, NSArray<NSString *> *labels,
                               NSInteger currentIndex, void (^onSelect)(NSInteger index)) {
    UIViewController *presenter = DYNSActivePage();
    if (!presenter) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title ?: item.title
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [labels enumerateObjectsUsingBlock:^(NSString *label, NSUInteger index, __unused BOOL *stop) {
        NSString *actionTitle = ((NSInteger)index == currentIndex) ? [label stringByAppendingString:@"  ✓"] : label;
        [sheet addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            if (onSelect) onSelect((NSInteger)index);
            item.detail = label;
            DYNativeSettingsRefreshPage(DYNSActivePage() ?: presenter);
        }]];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.overrideUserInterfaceStyle = DYNSResolvedTheme(presenter.view);
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    popover.sourceView = presenter.view;
    popover.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
    [presenter presentViewController:sheet animated:YES completion:nil];
}

id DYNativeSettingsMakeChoice(NSString *identifier, NSString *title, NSArray<NSString *> *labels, NSInteger currentIndex, void (^onSelect)(NSInteger index)) {
    if (currentIndex < 0 || currentIndex >= (NSInteger)labels.count) currentIndex = 0;
    AWESettingItemModel *item = DYNSBaseItem(identifier, title, 26);
    if (!item) return nil;
    item.detail = labels.count ? labels[(NSUInteger)currentIndex] : @"";
    __weak AWESettingItemModel *weakItem = item;
    item.cellTappedBlock = ^{
        AWESettingItemModel *strongItem = weakItem;
        if (!strongItem) return;
        NSInteger index = [labels indexOfObject:strongItem.detail];
        if (index == NSNotFound) index = currentIndex;
        DYNSPresentChoices(strongItem, title, labels, index, onSelect);
    };
    return item;
}

id DYNativeSettingsMakeSection(NSString *header, NSString *footer, NSArray *items) {
    Class sectionClass = NSClassFromString(@"AWESettingSectionModel");
    if (!sectionClass) return nil;
    AWESettingSectionModel *section = [[sectionClass alloc] init];
    section.sectionHeaderTitle = header;
    section.sectionHeaderHeight = 40;
    section.type = 0;
    section.itemArray = items ?: @[];
    if (footer.length && [section respondsToSelector:@selector(setSectionFooterTitle:)]) {
        section.sectionFooterTitle = footer;
        if ([section respondsToSelector:@selector(setUseNewFooterLayout:)]) section.useNewFooterLayout = YES;
    }
    return section;
}

UIViewController *DYNativeSettingsPageFromSections(NSString *title, NSArray *sections) {
    Class pageClass = NSClassFromString(@"AWESettingBaseViewController");
    if (!pageClass) return nil;
    DYNSInstallThemeObserver();
    if (!gDYNSPages) gDYNSPages = [NSHashTable weakObjectsHashTable];

    AWESettingBaseViewController *page = [[pageClass alloc] init];
    [gDYNSPages addObject:page];
    if (@available(iOS 13.0, *)) page.overrideUserInterfaceStyle = DYNSResolvedTheme(nil);
    if ([page respondsToSelector:@selector(setUseCardUIStyle:)]) page.useCardUIStyle = YES;
    if ([page respondsToSelector:@selector(setColorStyle:)]) page.colorStyle = 2;

    Class vmClass = NSClassFromString(@"AWESettingsViewModel");
    if (!vmClass) vmClass = NSClassFromString(@"AWESettingBaseViewModel");
    if (vmClass) {
        id vm = [[vmClass alloc] init];
        if ([vm respondsToSelector:@selector(setColorStyle:)]) [vm setValue:@2 forKey:@"colorStyle"];
        if ([vm respondsToSelector:@selector(setSectionDataArray:)]) [vm setValue:(sections ?: @[]) forKey:@"sectionDataArray"];
        objc_setAssociatedObject(page, &kDYNSViewModelKey, vm, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(page, &kDYNSPageTitleKey, title, OBJC_ASSOCIATION_COPY_NONATOMIC);
    dispatch_async(dispatch_get_main_queue(), ^{
        DYNSSetTitle(page, title);
    });
    page.hidesBottomBarWhenPushed = YES;
    return page;
}

#pragma mark - 滑条弹窗

@interface DYNativeSliderViewController : UIViewController
@property (nonatomic, copy) NSString *itemTitle;
@property (nonatomic) double minimumValue;
@property (nonatomic) double maximumValue;
@property (nonatomic) double currentValue;
@property (nonatomic) BOOL integerOnly;
@property (nonatomic, copy) NSString *(^formatter)(double value);
@property (nonatomic, copy) void (^onApply)(double value, BOOL finished);
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UIButton *doneButton;
@end

@implementation DYNativeSliderViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.titleLabel = [UILabel new];
    self.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.titleLabel.textColor = UIColor.labelColor;
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.text = self.itemTitle;
    [self.view addSubview:self.titleLabel];

    self.valueLabel = [UILabel new];
    self.valueLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.valueLabel.textColor = UIColor.secondaryLabelColor;
    self.valueLabel.textAlignment = NSTextAlignmentCenter;
    self.valueLabel.text = self.formatter ? self.formatter(self.currentValue) : [NSString stringWithFormat:@"%.1f", self.currentValue];
    [self.view addSubview:self.valueLabel];

    self.slider = [UISlider new];
    self.slider.minimumValue = (float)self.minimumValue;
    self.slider.maximumValue = (float)self.maximumValue;
    self.slider.value = (float)self.currentValue;
    self.slider.minimumTrackTintColor = DY778Accent();
    [self.slider addTarget:self action:@selector(dy_sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.slider];

    self.doneButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.doneButton setTitle:@"完成" forState:UIControlStateNormal];
    self.doneButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.doneButton.tintColor = DY778Accent();
    [self.doneButton addTarget:self action:@selector(dy_doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.doneButton];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.view.bounds.size.width;
    self.titleLabel.frame = CGRectMake(16, 20, width - 32, 24);
    self.valueLabel.frame = CGRectMake(16, 50, width - 32, 20);
    self.slider.frame = CGRectMake(24, 82, width - 48, 31);
    self.doneButton.frame = CGRectMake(16, 126, width - 32, 40);
}
- (double)dy_normalized:(float)value {
    if (self.integerOnly) return round(value);
    return value;
}
- (void)dy_sliderChanged:(UISlider *)slider {
    double value = [self dy_normalized:slider.value];
    if (self.integerOnly) slider.value = (float)value;
    self.currentValue = value;
    self.valueLabel.text = self.formatter ? self.formatter(value) : [NSString stringWithFormat:@"%.1f", value];
    if (self.onApply) self.onApply(value, NO);
}
- (void)dy_doneTapped {
    if (self.onApply) self.onApply(self.currentValue, YES);
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

static void DYNSPresentSlider(UIViewController *presenter, NSString *title, double minimum, double maximum,
                              double value, BOOL integerOnly, NSString *(^formatter)(double),
                              void (^apply)(double value, BOOL finished)) {
    if (!presenter) return;
    DYNativeSliderViewController *slider = [DYNativeSliderViewController new];
    slider.itemTitle = title;
    slider.minimumValue = minimum;
    slider.maximumValue = maximum;
    slider.currentValue = value;
    slider.integerOnly = integerOnly;
    slider.formatter = formatter;
    slider.onApply = apply;
    slider.overrideUserInterfaceStyle = DYNSResolvedTheme(presenter.view);
    slider.modalPresentationStyle = UIModalPresentationPageSheet;
    slider.preferredContentSize = CGSizeMake(320, 180);
    [presenter presentViewController:slider animated:YES completion:nil];
}

static void DYNSPresentEndpointEditor(UIViewController *presenter, AWESettingItemModel *item) {
    if (!presenter) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"自定义解析接口"
        message:@"接口基址需以 url= 结尾，作品链接会自动编码附加；留空则不启用解析。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = DY778String(@"shareParser.endpoint");
        field.placeholder = @"https://example/api?url=";
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.keyboardType = UIKeyboardTypeURL;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak AWESettingItemModel *weakItem = item;
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *value = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        DY778Set(@"shareParser.endpoint", value ?: @"");
        AWESettingItemModel *strongItem = weakItem;
        strongItem.detail = value.length ? @"已设置" : @"未设置";
        DYNativeSettingsRefreshPage(presenter);
    }]];
    alert.overrideUserInterfaceStyle = DYNSResolvedTheme(presenter.view);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static NSString *DYNSRangeText(NSString *key, NSString *unit, double value) {
    if ([key isEqualToString:@"shareParser.opacity"] || [key isEqualToString:@"shareParser.width"] ||
        [key isEqualToString:@"shareParser.height"]) {
        return [NSString stringWithFormat:@"%.0f%%", value * 100.0];
    }
    if (unit.length) return [NSString stringWithFormat:@"%.0f%@", value, unit];
    return [NSString stringWithFormat:@"%.1f", value];
}

#pragma mark - 字典驱动建页

UIViewController *DYNativeSettingsCreatePage(NSString *title, NSArray<NSDictionary *> *sections,
                                             DYNativeSettingsActionHandler actionHandler,
                                             DYNativeSettingsChangeHandler changeHandler) {
    NSMutableArray *nativeSections = [NSMutableArray array];
    for (NSDictionary *sectionInfo in sections) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *row in sectionInfo[@"rows"]) {
            NSString *kind = row[@"kind"];
            NSString *key = row[@"key"];
            NSString *rowTitle = row[@"title"];
            if (![kind isKindOfClass:NSString.class] || ![key isKindOfClass:NSString.class]) continue;
            if ([kind isEqualToString:@"switch"]) {
                BOOL on = DY778Bool(key);
                id item = DYNativeSettingsMakeSwitch(key, rowTitle, on, ^(BOOL value) {
                    DY778Set(key, @(value));
                    if (changeHandler) changeHandler(key);
                });
                if (item) [items addObject:item];
            } else if ([kind isEqualToString:@"choice"]) {
                NSArray *labels = row[@"labels"] ?: @[];
                NSArray *values = row[@"values"] ?: @[];
                id current = [DY778Preferences() objectForKey:key];
                NSInteger index = current ? (NSInteger)[values indexOfObject:current] : 0;
                if (index == NSNotFound || index < 0 || index >= (NSInteger)labels.count) index = 0;
                id item = DYNativeSettingsMakeChoice(key, rowTitle, labels, index, ^(NSInteger selected) {
                    if (selected >= 0 && selected < (NSInteger)values.count) DY778Set(key, values[(NSUInteger)selected]);
                    if (changeHandler) changeHandler(key);
                });
                if (item) [items addObject:item];
            } else if ([kind isEqualToString:@"range"]) {
                double minimum = [row[@"min"] doubleValue];
                double maximum = [row[@"max"] doubleValue];
                double value = DY778Number(key);
                if (value <= 0) value = minimum;
                NSString *unit = row[@"unit"];
                BOOL integerOnly = unit.length > 0;
                NSString *display = DYNSRangeText(key, unit, value);
                AWESettingItemModel *item = DYNSBaseItem(key, rowTitle, 26);
                if (!item) continue;
                item.detail = display;
                __weak AWESettingItemModel *weakItem = item;
                item.cellTappedBlock = ^{
                    UIViewController *presenter = DYNSActivePage();
                    double current = DY778Number(key);
                    if (current <= 0) current = minimum;
                    DYNSPresentSlider(presenter, rowTitle, minimum, maximum, current, integerOnly,
                                      ^NSString *(double current) { return DYNSRangeText(key, unit, current); },
                                      ^(double current, BOOL finished) {
                        DY778Set(key, @(current));
                        if (changeHandler) changeHandler(key);
                        AWESettingItemModel *strongItem = weakItem;
                        strongItem.detail = DYNSRangeText(key, unit, current);
                        if (finished) DYNativeSettingsRefreshPage(DYNSActivePage() ?: presenter);
                    });
                };
                [items addObject:item];
            } else if ([kind isEqualToString:@"action"]) {
                if ([key isEqualToString:@"shareParser.endpoint"]) {
                    NSString *value = DY778String(key);
                    AWESettingItemModel *item = DYNSBaseItem(key, rowTitle, 26);
                    if (!item) continue;
                    item.detail = value.length ? @"已设置" : @"未设置";
                    __weak AWESettingItemModel *weakItem = item;
                    item.cellTappedBlock = ^{
                        UIViewController *presenter = DYNSActivePage();
                        DYNSPresentEndpointEditor(presenter, weakItem);
                    };
                    [items addObject:item];
                } else {
                    id item = DYNativeSettingsMakeAction(key, rowTitle, @"", ^(UIViewController *presenter) {
                        if (actionHandler) actionHandler(key, presenter);
                    });
                    if (item) [items addObject:item];
                }
            }
        }
        id nativeSection = DYNativeSettingsMakeSection(sectionInfo[@"title"], sectionInfo[@"footer"], items);
        if (nativeSection) [nativeSections addObject:nativeSection];
    }
    return DYNativeSettingsPageFromSections(title, nativeSections);
}

#pragma mark - 原生设置页 hook

%hook AWESettingBaseViewController
- (AWESettingBaseViewModel *)viewModel {
    AWESettingBaseViewModel *orig = %orig;
    if (!orig) return objc_getAssociatedObject(self, &kDYNSViewModelKey);
    return orig;
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (!objc_getAssociatedObject(self, &kDYNSViewModelKey)) return;
    gDYNSActivePage = self;
    DYNSApplyTheme(self, NO);
    NSString *pageTitle = objc_getAssociatedObject(self, &kDYNSPageTitleKey);
    dispatch_async(dispatch_get_main_queue(), ^{
        DYNSSetTitle(self, pageTitle);
    });
}
%end

%hook AWESettingsTableViewCell
- (void)setItemModel:(id)model {
    %orig;
    DYNSAdaptOwnCellLayout(self);
}
- (void)layoutSubviews {
    %orig;
    DYNSAdaptOwnCellLayout(self);
}
%end
