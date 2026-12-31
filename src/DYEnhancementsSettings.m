// 功能增强页：视频全屏、进度条常显、进度条只显示已播段与显示视频时长。
#import "DYEnhancements.h"
#import "DY778Core.h"
#import <objc/message.h>

NSString *const DYEnhanceVideoFullscreenKey = @"enhance.videoFullscreen";
NSString *const DYEnhanceProgressAlwaysVisibleKey = @"enhance.progressAlwaysVisible";
NSString *const DYEnhanceProgressPlayedOnlyKey = @"enhance.progressPlayedOnly";
NSString *const DYEnhanceProgressTimeStyleKey = @"enhance.progressTimeStyle";

BOOL DYEnhanceVideoFullscreenOn(void) { return DY778Bool(DYEnhanceVideoFullscreenKey); }
BOOL DYEnhanceProgressAlwaysVisibleOn(void) { return DY778Bool(DYEnhanceProgressAlwaysVisibleKey); }
BOOL DYEnhanceProgressPlayedOnlyOn(void) { return DY778Bool(DYEnhanceProgressPlayedOnlyKey); }
NSInteger DYEnhanceProgressTimeStyle(void) {
    NSInteger value = (NSInteger)DY778Number(DYEnhanceProgressTimeStyleKey);
    return value > 0 && value <= 5 ? value : 0;
}

@interface DYEnhancementsSettingsController : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *sections;
@property (nonatomic, strong) UINavigationBarAppearance *dy_previousStandardAppearance;
@property (nonatomic, strong) UINavigationBarAppearance *dy_previousScrollEdgeAppearance;
@property (nonatomic, strong) UINavigationBarAppearance *dy_previousCompactAppearance;
@property (nonatomic, strong) UIColor *dy_previousTintColor;
@property (nonatomic) UIBarStyle dy_previousBarStyle;
@property (nonatomic) BOOL dy_savedPreviousAppearance;
@end

@implementation DYEnhancementsSettingsController
- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"功能增强";
        self.sections = @[
            @{@"title": @"视频播放",
              @"footer": @"视频全屏：首页、朋友页、好友聊天页、搜索页、用户作品页的竖屏视频统一铺满整屏，其他比例视频的背景延伸到下方，底栏背景随视频透明。",
              @"rows": @[
                  @{@"kind": @"switch", @"title": @"视频全屏", @"key": DYEnhanceVideoFullscreenKey},
                  @{@"kind": @"switch", @"title": @"进度条常显", @"key": DYEnhanceProgressAlwaysVisibleKey}
              ]},
            @{@"title": @"进度条",
              @"footer": @"进度条只显示已播时长：只隐藏未播放的轨道，拖动时仍显示完整进度条；短视频需同时开启「进度条常显」。显示视频时长：在进度条旁显示已播时长和总时长，不依赖「进度条常显」。",
              @"rows": @[
                  @{@"kind": @"switch", @"title": @"进度条只显示已播时长", @"key": DYEnhanceProgressPlayedOnlyKey},
                  @{@"kind": @"choice", @"title": @"显示视频时长", @"key": DYEnhanceProgressTimeStyleKey,
                    @"labels": @[@"关闭", @"两端", @"右端 · 上方", @"右端 · 下方", @"两端 · 上方", @"两端 · 下方"],
                    @"values": @[@0, @1, @2, @3, @4, @5]}
              ]}
        ];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dy_themeChanged:)
            name:@"AWEUIThemeChangeNotification" object:nil];
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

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
    titleLabel.text = @"功能增强";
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
            self.dy_previousCompactAppearance = bar.compactAppearance;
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
        if (self.dy_previousCompactAppearance) bar.compactAppearance = self.dy_previousCompactAppearance;
    }
    if (self.dy_previousTintColor) bar.tintColor = self.dy_previousTintColor;
    bar.barStyle = self.dy_previousBarStyle;
}
- (void)dy_themeChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{ [self dy_applyAppearance]; [self.tableView reloadData]; });
}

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
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = self.sections[(NSUInteger)indexPath.section][@"rows"][(NSUInteger)indexPath.row];
    NSString *kind = row[@"kind"], *key = row[@"key"];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = row[@"title"];
    cell.textLabel.numberOfLines = 0;
    BOOL dark = DY778InterfaceStyle() == UIUserInterfaceStyleDark;
    cell.backgroundColor = DY778CardBackground();
    cell.textLabel.textColor = dark ? UIColor.whiteColor : UIColor.blackColor;
    cell.detailTextLabel.textColor = dark ? [UIColor colorWithWhite:1 alpha:.62] : [UIColor colorWithWhite:0 alpha:.55];
    if ([kind isEqualToString:@"switch"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [UISwitch new];
        toggle.on = DY778Bool(key);
        toggle.onTintColor = DY778Accent();
        toggle.accessibilityIdentifier = key;
        [toggle addTarget:self action:@selector(dy_switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if ([kind isEqualToString:@"choice"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        NSInteger current = (NSInteger)DY778Number(key);
        NSArray *labels = row[@"labels"];
        cell.detailTextLabel.text = current >= 0 && current < (NSInteger)labels.count ? labels[(NSUInteger)current] : labels.firstObject;
    }
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = self.sections[(NSUInteger)indexPath.section][@"rows"][(NSUInteger)indexPath.row];
    if (![row[@"kind"] isEqualToString:@"choice"]) return;
    NSString *key = row[@"key"];
    NSArray<NSString *> *labels = row[@"labels"];
    NSArray<NSNumber *> *values = row[@"values"];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:row[@"title"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger i = 0; i < labels.count; i++) {
        [sheet addAction:[UIAlertAction actionWithTitle:labels[i] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            DY778Set(key, values[i]);
            DYEnhancementsRefresh();
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)dy_switchChanged:(UISwitch *)toggle {
    DY778Set(toggle.accessibilityIdentifier, @(toggle.isOn));
    DYEnhancementsRefresh();
}
@end

UIViewController *DYCreateEnhancementsSettingsController(void) { return [DYEnhancementsSettingsController new]; }
