// 直播信息二级设置页：移植自 DY778 的「直播信息」（各页面直播卡片 + 直播间开播时长浮层）。
#import "DYShareLiveInfoSettings.h"
#import "DY778Core.h"
#import "DY778Enhancements.h"
#import "DY778LiveAppearance.h"
#import "DY778LiveClockStyle.h"
#import "DYNativeSettings.h"
#import <objc/message.h>

@interface DYShareLiveInfoSettingsController : UITableViewController
@property(nonatomic, copy) NSArray<NSDictionary *> *sections;
@property(nonatomic, strong) UINavigationBarAppearance *dy_previousStandardAppearance;
@property(nonatomic, strong) UINavigationBarAppearance *dy_previousScrollEdgeAppearance;
@property(nonatomic, strong) UIColor *dy_previousTintColor;
@property(nonatomic) UIBarStyle dy_previousBarStyle;
@property(nonatomic) BOOL dy_savedPreviousAppearance;
@end

@implementation DYShareLiveInfoSettingsController
- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"直播信息";
        [self buildSections];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dy_themeChanged:)
            name:@"AWEUIThemeChangeNotification" object:nil];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)buildSections {
    self.sections = @[
        @{@"title": @"各页面直播卡片",
          @"footer": @"人数与时长为一组，与游客／账号身份入口独立拖动、长按固定或解除。两组各自记住位置和固定状态，横竖屏分别保存。卡片停稳且数据齐全后显示；卡片不可见或进入后台暂停刷新。",
          @"rows": @[
              @{@"kind": @"switch", @"title": @"显示在线人数", @"key": @"liveInfo.viewers"},
              @{@"kind": @"choice", @"title": @"人数格式", @"key": @"liveInfo.countFormat",
                @"labels": @[@"简洁 · 1.2万", @"完整 · 12345"], @"values": @[@"compact", @"exact"]},
              @{@"kind": @"range", @"title": @"人数刷新间隔", @"key": @"liveInfo.refresh", @"min": @2, @"max": @10, @"unit": @"秒"},
              @{@"kind": @"switch", @"title": @"显示开播时长", @"key": @"liveInfo.cardDuration"},
              @{@"kind": @"action", @"title": @"卡片胶囊样式", @"key": @"liveCardAppearance"},
              @{@"kind": @"action", @"title": @"恢复直播卡片位置", @"key": @"resetLivePreviewPosition"}
          ]},
        @{@"title": @"直播间浮层",
          @"footer": @"默认显示独立胶囊，可拖动、长按固定，横竖屏分别记忆位置。开启后进入直播间按秒更新开播时长，时长样式在此页独立设置。",
          @"rows": @[
              @{@"kind": @"switch", @"title": @"显示开播时长", @"key": @"liveInfo.duration"},
              @{@"kind": @"action", @"title": @"时长胶囊样式", @"key": @"liveClockAppearance"},
              @{@"kind": @"action", @"title": @"恢复默认位置", @"key": @"resetLiveClockPosition"}
          ]},
        @{@"title": @"显示说明",
          @"footer": @"在线人数以本次可读取的数据为准，可能随直播间刷新节奏变化；开播时长依据房间返回的开播时间计算。小头像自动使用更小、更淡的纯文字胶囊，人数按万/亿简写，时长自适应缩字，拖动位置单独记忆。卡片配色独立于直播间浮层。",
          @"rows": @[]}
    ];
}

- (UIColor *)dy_pageBackgroundColor {
    return DY778InterfaceStyle() == UIUserInterfaceStyleDark
        ? UIColor.blackColor
        : [UIColor colorWithRed:.951 green:.965 blue:.966 alpha:1];
}

- (void)dy_applyAppearance {
    BOOL dark = DY778InterfaceStyle() == UIUserInterfaceStyleDark;
    if (@available(iOS 13.0, *)) {
        UIUserInterfaceStyle style = DY778InterfaceStyle();
        if (self.overrideUserInterfaceStyle != style) self.overrideUserInterfaceStyle = style;
    }
    UIColor *text = dark ? UIColor.whiteColor : UIColor.blackColor;
    UIColor *background = [self dy_pageBackgroundColor];
    self.view.backgroundColor = background;
    self.tableView.backgroundColor = background;
    self.tableView.separatorColor = dark
        ? [UIColor colorWithRed:.22745098 green:.22745098 blue:.23137255 alpha:1]
        : [UIColor colorWithRed:.77647059 green:.77647059 blue:.78431373 alpha:1];
    UILabel *titleLabel = [UILabel new];
    titleLabel.text = @"直播信息";
    titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    titleLabel.textColor = text;
    [titleLabel sizeToFit];
    self.navigationItem.titleView = titleLabel;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightMedium];
    UIButton *back = [UIButton buttonWithType:UIButtonTypeSystem];
    back.frame = CGRectMake(0, 0, 36, 36);
    [back setImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:config] forState:UIControlStateNormal];
    back.tintColor = text;
    [back addTarget:self action:@selector(dy_backTapped) forControlEvents:UIControlEventTouchUpInside];
    back.accessibilityLabel = @"返回";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:back];
    self.navigationItem.hidesBackButton = YES;
    if (self.dy_savedPreviousAppearance && self.navigationController.topViewController == self) {
        [self dy_applyNavigationBarAppearance];
    }
}
- (void)dy_applyNavigationBarAppearance {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;
    BOOL dark = DY778InterfaceStyle() == UIUserInterfaceStyleDark;
    UIColor *text = dark ? UIColor.whiteColor : UIColor.blackColor;
    UIColor *background = [self dy_pageBackgroundColor];
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = background;
        appearance.shadowColor = UIColor.clearColor;
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: text};
        appearance.backButtonAppearance.normal.titleTextAttributes = @{NSForegroundColorAttributeName: text};
        bar.standardAppearance = appearance;
        bar.scrollEdgeAppearance = appearance;
        bar.compactAppearance = appearance;
    }
    bar.tintColor = text;
    bar.barStyle = dark ? UIBarStyleBlack : UIBarStyleDefault;
}
- (void)dy_backTapped {
    if (self.navigationController.viewControllers.count > 1) [self.navigationController popViewControllerAnimated:YES];
    else [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    [self dy_applyAppearance];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.navigationController.navigationBarHidden) [self.navigationController setNavigationBarHidden:NO animated:NO];
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!self.dy_savedPreviousAppearance && bar) {
        if (@available(iOS 13.0, *)) {
            self.dy_previousStandardAppearance = bar.standardAppearance;
            self.dy_previousScrollEdgeAppearance = bar.scrollEdgeAppearance;
        }
        self.dy_previousTintColor = bar.tintColor;
        self.dy_previousBarStyle = bar.barStyle;
        self.dy_savedPreviousAppearance = YES;
    }
    [self dy_applyAppearance];
    [self dy_applyNavigationBarAppearance];
    [self.tableView reloadData];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.navigationController.navigationBarHidden) [self.navigationController setNavigationBarHidden:NO animated:NO];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (!(self.isMovingFromParentViewController || self.isBeingDismissed)) return;
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;
    if (@available(iOS 13.0, *)) {
        if (self.dy_previousStandardAppearance) bar.standardAppearance = self.dy_previousStandardAppearance;
        if (self.dy_previousScrollEdgeAppearance) bar.scrollEdgeAppearance = self.dy_previousScrollEdgeAppearance;
    }
    if (self.dy_previousTintColor) bar.tintColor = self.dy_previousTintColor;
    bar.barStyle = self.dy_previousBarStyle;
}
- (void)dy_themeChanged:(NSNotification *)note { (void)note; dispatch_async(dispatch_get_main_queue(), ^{ [self dy_applyAppearance]; [self.tableView reloadData]; }); }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [(NSArray *)self.sections[(NSUInteger)section][@"rows"] count];
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"title"];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"footer"];
}
- (NSDictionary *)dy_rowAtIndexPath:(NSIndexPath *)indexPath {
    return self.sections[(NSUInteger)indexPath.section][@"rows"][(NSUInteger)indexPath.row];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = [self dy_rowAtIndexPath:indexPath];
    NSString *kind = row[@"kind"], *key = row[@"key"];
    NSString *reuseID = [@"DYLiveInfo." stringByAppendingString:kind];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseID];
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.backgroundColor = DY778CardBackground();
    cell.textLabel.text = row[@"title"];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.text = nil;
    if ([kind isEqualToString:@"switch"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.on = DY778Bool(key);
        toggle.onTintColor = DY778Accent();
        toggle.accessibilityIdentifier = key;
        [toggle addTarget:self action:@selector(dy_switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([kind isEqualToString:@"choice"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        NSArray *values = row[@"values"], *labels = row[@"labels"];
        id current = [DY778Preferences() objectForKey:key] ?: values.firstObject;
        NSInteger index = [values indexOfObject:current];
        if (index == NSNotFound) index = 0;
        cell.detailTextLabel.text = labels[(NSUInteger)index];
    } else if ([kind isEqualToString:@"range"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        double value = DY778Number(key);
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f%@", value, row[@"unit"] ?: @""];
        UISlider *slider = [UISlider new];
        slider.minimumValue = [row[@"min"] doubleValue];
        slider.maximumValue = [row[@"max"] doubleValue];
        slider.value = value;
        slider.minimumTrackTintColor = DY778Accent();
        slider.accessibilityIdentifier = key;
        slider.frame = CGRectMake(0, 0, 130, 31);
        [slider addTarget:self action:@selector(dy_sliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
    } else if ([kind isEqualToString:@"action"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}
- (void)dy_switchChanged:(UISwitch *)toggle {
    DY778Set(toggle.accessibilityIdentifier, @(toggle.on));
}
- (void)dy_sliderChanged:(UISlider *)slider {
    double value = round(slider.value);
    slider.value = value;
    DY778Set(slider.accessibilityIdentifier, @(value));
    NSIndexPath *indexPath = nil;
    for (NSInteger s = 0; s < (NSInteger)self.sections.count; s++) {
        NSArray *rows = self.sections[(NSUInteger)s][@"rows"];
        for (NSInteger r = 0; r < (NSInteger)rows.count; r++) {
            if ([rows[(NSUInteger)r][@"key"] isEqual:slider.accessibilityIdentifier]) indexPath = [NSIndexPath indexPathForRow:r inSection:s];
        }
    }
    if (indexPath) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
        NSDictionary *row = [self dy_rowAtIndexPath:indexPath];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f%@", value, row[@"unit"] ?: @""];
    }
}
- (void)dy_chooseValueForRow:(NSDictionary *)row {
    NSString *key = row[@"key"];
    NSArray *values = row[@"values"], *labels = row[@"labels"];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:row[@"title"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger i = 0; i < values.count; i++) {
        NSString *value = values[i];
        [sheet addAction:[UIAlertAction actionWithTitle:labels[i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            DY778Set(key, value);
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = [self dy_rowAtIndexPath:indexPath];
    if (![row[@"kind"] isEqualToString:@"action"] && ![row[@"kind"] isEqualToString:@"choice"]) return;
    NSString *key = row[@"key"];
    if ([row[@"kind"] isEqualToString:@"choice"]) { [self dy_chooseValueForRow:row]; return; }
    if ([key isEqualToString:@"liveCardAppearance"]) { DY778PresentLiveAppearanceEditor(self); }
    else if ([key isEqualToString:@"resetLivePreviewPosition"]) {
        DY778ResetLivePreviewPosition();
        DY778SuccessToast(@"已恢复直播卡片位置");
    } else if ([key isEqualToString:@"liveClockAppearance"]) { DY778PresentLiveClockStyle(self); }
    else if ([key isEqualToString:@"resetLiveClockPosition"]) {
        DY778ResetLiveClockPosition();
        DY778SuccessToast(@"已恢复开播时长位置");
    }
}
@end

UIViewController *DYCreateLiveInfoSettingsController(void) {
    DYShareLiveInfoSettingsController *definition = [DYShareLiveInfoSettingsController new];
    UIViewController *page = DYNativeSettingsCreatePage(@"直播信息", definition.sections, ^(NSString *key, UIViewController *presenter) {
        if ([key isEqualToString:@"liveCardAppearance"]) { DY778PresentLiveAppearanceEditor(presenter); }
        else if ([key isEqualToString:@"resetLivePreviewPosition"]) {
            DY778ResetLivePreviewPosition();
            DY778SuccessToast(@"已恢复直播卡片位置");
        } else if ([key isEqualToString:@"liveClockAppearance"]) { DY778PresentLiveClockStyle(presenter); }
        else if ([key isEqualToString:@"resetLiveClockPosition"]) {
            DY778ResetLiveClockPosition();
            DY778SuccessToast(@"已恢复开播时长位置");
        }
    }, nil);
    return page ?: [DYShareLiveInfoSettingsController new];
}
