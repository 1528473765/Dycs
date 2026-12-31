// 作品解析二级设置页：界面和功能与 DY778 的「作品解析」页面一致。
#import "DYShareParserSettings.h"
#import "DY778Core.h"
#import "DY778ShareParser.h"
#import "DYNativeSettings.h"
#import <objc/message.h>

@interface DYShareParserSettingsController : UITableViewController
@property(nonatomic, copy) NSArray<NSDictionary *> *sections;
@property(nonatomic, strong) UINavigationBarAppearance *dy_previousStandardAppearance;
@property(nonatomic, strong) UINavigationBarAppearance *dy_previousScrollEdgeAppearance;
@property(nonatomic, strong) UIColor *dy_previousBarTintColor;
@property(nonatomic) UIBarStyle dy_previousBarStyle;
@property(nonatomic) BOOL dy_savedPreviousAppearance;
@end

@implementation DYShareParserSettingsController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"作品解析";
        [self buildSections];
        [NSNotificationCenter.defaultCenter addObserver:self
                                                 selector:@selector(dy_douyinThemeDidChange:)
                                                     name:@"AWEUIThemeChangeNotification"
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)buildSections {
    self.sections = @[
        @{@"title": @"分享栏按钮",
          @"footer": @"关闭开关可隐藏对应按钮，长按任意一行拖动排序，修改立即生效。开启解析按钮后，“解析作品”也可参与排序。",
          @"rows": @[
              @{@"kind": @"action", @"title": @"配置分享栏按钮", @"key": @"shareParser.hiddenTitles"},
              @{@"kind": @"switch", @"title": @"显示解析按钮", @"key": @"shareParser.showParserButton"}
          ]},
        @{@"title": @"分享防误建群",
          @"footer": @"默认关闭。开启后，在分享栏多选联系人私信时移除“建群并发送”，保留原生“分别发送”并使用完整按钮宽度。多人私信、已有群聊以及个人与群混选仍按所选对象正常发送；不修改收件人、附言或其他建群入口。修改后重新打开分享栏生效。",
          @"rows": @[
              @{@"kind": @"switch", @"title": @"分享防误建群", @"key": @"share.hideCreateGroup"}
          ]},
        @{@"title": @"解析接口",
          @"footer": @"需手动填写以 url= 结尾的解析接口地址，作品链接会自动编码附加；留空时不启用作品解析。",
          @"rows": @[
              @{@"kind": @"action", @"title": @"自定义解析接口", @"key": @"shareParser.endpoint"}
          ]},
        @{@"title": @"弹窗外观",
          @"footer": @"三种样式均适配深浅色；宽度、最大高度调整时，文字、胶囊、头像和间距同步适配。内容较少自动收紧，内容较多可滚动；不透明度仅调整背景，保持文字清晰。",
          @"rows": @[
              @{@"kind": @"choice", @"title": @"弹窗样式", @"key": @"shareParser.style",
                @"labels": @[@"彩色胶囊", @"简洁描边", @"柔和浮层"], @"values": @[@0, @1, @2]},
              @{@"kind": @"range", @"title": @"弹窗宽度", @"key": @"shareParser.width", @"min": @.72, @"max": @.94},
              @{@"kind": @"range", @"title": @"弹窗最大高度", @"key": @"shareParser.height", @"min": @.65, @"max": @.95},
              @{@"kind": @"range", @"title": @"弹窗不透明度", @"key": @"shareParser.opacity", @"min": @.65, @"max": @1}
          ]},
        @{@"title": @"自定义显示内容",
          @"footer": @"日常作品仅使用客户端已有资料。无有效返回值时自动隐藏对应信息。开始下载后自动收起弹窗，下载继续进行，可继续浏览视频。",
          @"rows": @[
              @{@"kind": @"switch", @"title": @"显示作者", @"key": @"shareParser.showAuthor"},
              @{@"kind": @"switch", @"title": @"显示作者头像", @"key": @"shareParser.showAvatar"},
              @{@"kind": @"switch", @"title": @"显示作品媒体", @"key": @"shareParser.showVideo"},
              @{@"kind": @"switch", @"title": @"显示作品文案", @"key": @"shareParser.showCaption"},
              @{@"kind": @"switch", @"title": @"显示作品播放量", @"key": @"shareParser.showViews"},
              @{@"kind": @"switch", @"title": @"显示点赞数", @"key": @"shareParser.showLikes"},
              @{@"kind": @"switch", @"title": @"显示评论数", @"key": @"shareParser.showComments"},
              @{@"kind": @"switch", @"title": @"显示收藏数", @"key": @"shareParser.showFavorites"},
              @{@"kind": @"switch", @"title": @"显示分享数", @"key": @"shareParser.showShares"},
              @{@"kind": @"switch", @"title": @"显示下载数", @"key": @"shareParser.showDownloads"},
              @{@"kind": @"switch", @"title": @"显示推荐数", @"key": @"shareParser.showRecommendations"},
              @{@"kind": @"switch", @"title": @"显示发布时间", @"key": @"shareParser.showDate"},
              @{@"kind": @"switch", @"title": @"显示发布 IP 属地", @"key": @"shareParser.showIP"},
              @{@"kind": @"switch", @"title": @"显示背景音乐", @"key": @"shareParser.showMusic"}
          ]}
    ];
}

- (UIUserInterfaceStyle)dy_douyinThemeStyle {
    Class manager = NSClassFromString(@"AWEUIThemeManager");
    id themeManager = manager;
    if ([manager respondsToSelector:@selector(sharedManager)]) {
        themeManager = ((id (*)(id, SEL))objc_msgSend)(manager, @selector(sharedManager)) ?: manager;
    }
    if ([themeManager respondsToSelector:@selector(isDarkTheme)]) {
        BOOL isDark = ((BOOL (*)(id, SEL))objc_msgSend)(themeManager, @selector(isDarkTheme));
        return isDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    }
    if ([themeManager respondsToSelector:@selector(isLightTheme)]) {
        BOOL isLight = ((BOOL (*)(id, SEL))objc_msgSend)(themeManager, @selector(isLightTheme));
        return isLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    }
    if (@available(iOS 13.0, *)) {
        UIUserInterfaceStyle style = DY778ActiveWindow().traitCollection.userInterfaceStyle;
        if (style != UIUserInterfaceStyleUnspecified) return style;
    }
    return UIUserInterfaceStyleDark;
}

- (UIColor *)dy_pageBackgroundColor {
    if ([self dy_douyinThemeStyle] == UIUserInterfaceStyleDark) return [UIColor colorWithRed:0 green:0 blue:0 alpha:1];
    return [UIColor colorWithRed:0.9490196 green:0.9490196 blue:0.96862745 alpha:1];
}

- (UIColor *)dy_primaryTextColor {
    return [self dy_douyinThemeStyle] == UIUserInterfaceStyleDark ? UIColor.whiteColor : UIColor.blackColor;
}

- (void)dy_updateAppearance {
    UIUserInterfaceStyle style = [self dy_douyinThemeStyle];
    if (@available(iOS 13.0, *)) {
        if (self.overrideUserInterfaceStyle != style) self.overrideUserInterfaceStyle = style;
    }
    self.view.backgroundColor = [self dy_pageBackgroundColor];
    self.tableView.backgroundColor = [self dy_pageBackgroundColor];
    self.tableView.separatorColor = [self dy_douyinThemeStyle] == UIUserInterfaceStyleDark
        ? [UIColor colorWithRed:0.22745098 green:0.22745098 blue:0.23137255 alpha:1]
        : [UIColor colorWithRed:0.77647059 green:0.77647059 blue:0.78431373 alpha:1];
    [self dy_updateNavigationBar];
    if (self.view.window) [self dy_applyNavigationBarAppearance];
    [self.tableView reloadData];
}

- (void)dy_douyinThemeDidChange:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self dy_updateAppearance];
    });
}

- (void)dy_updateNavigationBar {
    self.title = @"作品解析";
    UILabel *titleLabel = [UILabel new];
    titleLabel.text = @"作品解析";
    titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    titleLabel.textColor = [self dy_douyinThemeStyle] == UIUserInterfaceStyleDark ? UIColor.whiteColor : UIColor.blackColor;
    [titleLabel sizeToFit];
    self.navigationItem.titleView = titleLabel;
    UIImageSymbolConfiguration *symbolConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightMedium];
    UIImage *chevron = [UIImage systemImageNamed:@"chevron.left" withConfiguration:symbolConfig];
    UIButton *backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    backButton.frame = CGRectMake(0, 0, 36, 36);
    [backButton setImage:chevron forState:UIControlStateNormal];
    backButton.tintColor = [self dy_douyinThemeStyle] == UIUserInterfaceStyleDark ? UIColor.whiteColor : UIColor.blackColor;
    backButton.backgroundColor = UIColor.clearColor;
    backButton.clipsToBounds = YES;
    [backButton addTarget:self action:@selector(dy_backTapped) forControlEvents:UIControlEventTouchUpInside];
    backButton.accessibilityLabel = @"返回";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:backButton];
    self.navigationItem.hidesBackButton = YES;
}

- (void)dy_backTapped {
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    [self dy_updateAppearance];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.navigationController.navigationBarHidden) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!self.dy_savedPreviousAppearance && bar) {
        if (@available(iOS 13.0, *)) {
            self.dy_previousStandardAppearance = bar.standardAppearance;
            self.dy_previousScrollEdgeAppearance = bar.scrollEdgeAppearance;
        }
        self.dy_previousBarTintColor = bar.tintColor;
        self.dy_previousBarStyle = bar.barStyle;
        self.dy_savedPreviousAppearance = YES;
    }
    [self dy_updateAppearance];
    [self dy_applyNavigationBarAppearance];
}

- (void)dy_applyNavigationBarAppearance {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;
    BOOL dark = [self dy_douyinThemeStyle] == UIUserInterfaceStyleDark;
    UIColor *text = dark ? UIColor.whiteColor : UIColor.blackColor;
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = [self dy_pageBackgroundColor];
        appearance.shadowColor = UIColor.clearColor;
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: text};
        bar.standardAppearance = appearance;
        bar.scrollEdgeAppearance = appearance;
        bar.compactAppearance = appearance;
    }
    bar.tintColor = text;
    bar.barStyle = dark ? UIBarStyleBlack : UIBarStyleDefault;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.navigationController.navigationBarHidden) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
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
    if (self.dy_previousBarTintColor) bar.tintColor = self.dy_previousBarTintColor;
    bar.barStyle = self.dy_previousBarStyle;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            [self dy_updateAppearance];
        }
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return (NSInteger)self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSDictionary *info = self.sections[(NSUInteger)section];
    NSArray *rows = info[@"rows"];
    return (NSInteger)rows.count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"title"];
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.sections[(NSUInteger)section][@"footer"];
}

- (NSDictionary *)dy_rowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *info = self.sections[(NSUInteger)indexPath.section];
    NSArray *rows = info[@"rows"];
    return rows[(NSUInteger)indexPath.row];
}

- (NSString *)dy_rangeTextForRow:(NSDictionary *)row value:(double)value {
    NSString *key = row[@"key"];
    if ([key isEqualToString:@"shareParser.opacity"]) return [NSString stringWithFormat:@"%.0f%%", value * 100];
    return [NSString stringWithFormat:@"%.0f%%", value * 100];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = [self dy_rowAtIndexPath:indexPath];
    NSString *kind = row[@"kind"];
    NSString *key = row[@"key"];
    NSString *reuseID = [@"DYShareParser." stringByAppendingString:kind];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseID];
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.text = row[@"title"];
    cell.detailTextLabel.text = nil;

    if ([kind isEqualToString:@"switch"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.on = DY778Bool(key);
        toggle.onTintColor = DY778Accent();
        toggle.accessibilityIdentifier = key;
        [toggle addTarget:self action:@selector(dy_switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([kind isEqualToString:@"action"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if ([key isEqualToString:@"shareParser.endpoint"]) {
            cell.detailTextLabel.text = DY778String(key).length ? @"已设置接口 · 点击修改或清空" : @"未设置 · 点击填写";
        }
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
        cell.detailTextLabel.text = [self dy_rangeTextForRow:row value:value];
        UISlider *slider = [UISlider new];
        slider.minimumValue = [row[@"min"] doubleValue];
        slider.maximumValue = [row[@"max"] doubleValue];
        slider.value = value;
        slider.minimumTrackTintColor = DY778Accent();
        slider.accessibilityIdentifier = key;
        slider.frame = CGRectMake(0, 0, 130, 31);
        [slider addTarget:self action:@selector(dy_rangeChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
    }

    if (@available(iOS 13.0, *)) {
        cell.textLabel.textColor = UIColor.labelColor;
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    } else {
        BOOL dark = [self dy_douyinThemeStyle] == UIUserInterfaceStyleDark;
        cell.textLabel.textColor = dark ? UIColor.whiteColor : UIColor.blackColor;
        cell.detailTextLabel.textColor = cell.textLabel.textColor;
        cell.backgroundColor = dark ? [UIColor colorWithWhite:0.12 alpha:1.0] : UIColor.whiteColor;
    }
    return cell;
}

- (void)dy_switchChanged:(UISwitch *)sender {
    NSString *key = sender.accessibilityIdentifier;
    if (key.length) DY778Set(key, @(sender.isOn));
}

- (void)dy_rangeChanged:(UISlider *)sender {
    NSString *key = sender.accessibilityIdentifier;
    if (!key.length) return;
    DY778Set(key, @(sender.value));
    CGPoint point = [sender convertPoint:CGPointZero toView:self.tableView];
    NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:point];
    UITableViewCell *cell = indexPath ? [self.tableView cellForRowAtIndexPath:indexPath] : nil;
    if (cell) cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f%%", sender.value * 100];
}

- (void)dy_editEndpoint {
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
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *value = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        DY778Set(@"shareParser.endpoint", value);
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)dy_chooseStyleAtIndexPath:(NSIndexPath *)indexPath row:(NSDictionary *)row {
    NSString *key = row[@"key"];
    NSArray *values = row[@"values"], *labels = row[@"labels"];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:row[@"title"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    sheet.view.tintColor = DY778Accent();
    id current = [DY778Preferences() objectForKey:key];
    for (NSUInteger i = 0; i < values.count; i++) {
        NSString *title = [current isEqual:values[i]] ? [labels[i] stringByAppendingString:@"  ✓"] : labels[i];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            DY778Set(key, values[i]);
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = [self dy_rowAtIndexPath:indexPath];
    NSString *kind = row[@"kind"], *key = row[@"key"];
    if ([kind isEqualToString:@"switch"] || [kind isEqualToString:@"range"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:NO];
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([kind isEqualToString:@"action"]) {
        if ([key isEqualToString:@"shareParser.hiddenTitles"]) {
            UIViewController *editor = DY778ShareTextEditorController(key);
            if (@available(iOS 13.0, *)) editor.overrideUserInterfaceStyle = [self dy_douyinThemeStyle];
            if (self.navigationController) [self.navigationController pushViewController:editor animated:YES];
            else [self presentViewController:editor animated:YES completion:nil];
        } else if ([key isEqualToString:@"shareParser.endpoint"]) {
            [self dy_editEndpoint];
        }
        return;
    }
    if ([kind isEqualToString:@"choice"]) {
        [self dy_chooseStyleAtIndexPath:indexPath row:row];
    }
}

@end

UIViewController *DYCreateShareParserSettingsController(void) {
    DYShareParserSettingsController *definition = [DYShareParserSettingsController new];
    UIViewController *page = DYNativeSettingsCreatePage(@"作品解析", definition.sections, ^(NSString *key, UIViewController *presenter) {
        if ([key isEqualToString:@"shareParser.hiddenTitles"]) {
            UIViewController *editor = DY778ShareTextEditorController(key);
            if (@available(iOS 13.0, *)) editor.overrideUserInterfaceStyle = DYNativeSettingsThemeStyle();
            if (presenter.navigationController) [presenter.navigationController pushViewController:editor animated:YES];
            else [presenter presentViewController:editor animated:YES completion:nil];
        }
    }, nil);
    return page ?: [DYShareParserSettingsController new];
}
