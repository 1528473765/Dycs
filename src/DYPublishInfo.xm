#import "DKPublishRegion.h"
#import "DYVideoInfo.h"
#import "DYVideoBadge.h"
#import "DY778Core.h"
#import "DY778ShareParser.h"
#import "DY778AccountScope.h"
#import "DY778QuietUI.h"
#import "DYShareParserSettings.h"
#import "DYShareLiveInfoSettings.h"
#import "DY778Enhancements.h"
#import "DYEnhancements.h"
#import "DYGlassSettings.h"
#import "DYNativeSettings.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <CoreFoundation/CoreFoundation.h>

// MARK: - Preferences
static NSString * const kTime = @"DYPI_ShowExactTime";
static NSString * const kRelative = @"DYPI_ShowRelativeTime";
static NSString * const kRegion = @"DYPI_ShowRegion";
static NSString * const kResolution = @"DYPI_ShowVideoResolution";
static NSString * const kFrameRate = @"DYPI_ShowVideoFrameRate";
static NSString * const kTextColor = @"DYPI_PublishTextColor";
static NSString * const kBadgeColorSeparate = @"DYPI_BadgeColorSeparate";
static NSString * const kBadgeColor = @"DYPI_BadgeColor";
static NSString * const kOriginalColorScheme = @"DYPI_OriginalColorScheme";
static NSString * const kBadgeVerticalOffset = @"DYPI_BadgeVerticalOffset";
static NSString * const kFontSizeOffset = @"DYPI_FontSizeOffset";
static CFStringRef const kDYPISettingsDomain = CFSTR("com.dy.publishinfo");

// Use CFPreferences rather than writing the global plist directly. This works
// with iOS preference caching and keeps reads/writes consistent in the app process.
static BOOL Pref(NSString *key, BOOL fallback) {
    if (key.length == 0) return fallback;
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, kDYPISettingsDomain);
    if (!value) return fallback;
    BOOL result = NO;
    if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value);
    } else if ([(__bridge id)value respondsToSelector:@selector(boolValue)]) {
        result = [(__bridge id)value boolValue];
    } else {
        result = fallback;
    }
    CFRelease(value);
    return result;
}
static void DYPIWritePref(NSString *key, BOOL value) {
    if (key.length == 0) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             value ? kCFBooleanTrue : kCFBooleanFalse,
                             kDYPISettingsDomain);
    // Persist immediately so leaving and reopening the settings page keeps the value.
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}

static double DYPIDoublePref(NSString *key, double fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, kDYPISettingsDomain);
    if (!value) return fallback;
    double result = [(__bridge id)value respondsToSelector:@selector(doubleValue)]
        ? [(__bridge id)value doubleValue] : fallback;
    CFRelease(value);
    return result;
}
static void DYPIWriteDoublePref(NSString *key, double value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(value),
                             kDYPISettingsDomain);
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}

// One shared text color for the whole publish/video info line.
static NSString *DYPIStoredColor(NSString *key) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, kDYPISettingsDomain);
    if (!value) return nil;
    NSString *result = [(__bridge id)value isKindOfClass:NSString.class] ? [(__bridge NSString *)value copy] : nil;
    CFRelease(value);
    return result;
}
static UIColor *DYPIColorFromHex(NSString *hex) {
    if (![hex isKindOfClass:NSString.class] || hex.length != 7 || ![hex hasPrefix:@"#"]) return nil;
    unsigned int rgb = 0;
    NSScanner *scanner = [NSScanner scannerWithString:[hex substringFromIndex:1]];
    if (![scanner scanHexInt:&rgb]) return nil;
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:1.0];
}
static NSString *DYPIHexFromColor(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return @"#FFFFFF";
    return [NSString stringWithFormat:@"#%02X%02X%02X", (unsigned)lround(r * 255),
            (unsigned)lround(g * 255), (unsigned)lround(b * 255)];
}
static void DYPIWriteColor(NSString *key, NSString *hex) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, hex ? (__bridge CFStringRef)hex : NULL, kDYPISettingsDomain);
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}
static NSString *DYPIStoredTextColor(void) { return DYPIStoredColor(kTextColor); }

// MARK: - Playback information formatting
static NSString *RelativeText(double ts) {
    if (ts > 1e11) ts /= 1000.0;
    if (!isfinite(ts) || ts <= 0) return nil;

    NSDate *publishDate = [NSDate dateWithTimeIntervalSince1970:ts];
    NSDate *now = [NSDate date];
    NSTimeInterval elapsed = MAX(0, [now timeIntervalSinceDate:publishDate]);

    if (elapsed < 60) return @"刚刚";
    if (elapsed < 3600) return [NSString stringWithFormat:@"%ld分钟前", (long)(elapsed / 60)];

    // Less than one calendar day: keep the familiar hours display.
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDate *todayStart = [calendar startOfDayForDate:now];
    NSDate *publishDayStart = [calendar startOfDayForDate:publishDate];
    NSInteger calendarDays = [[calendar components:NSCalendarUnitDay
                                           fromDate:publishDayStart
                                             toDate:todayStart
                                            options:0] day];

    if (elapsed < 24 * 3600) {
        return [NSString stringWithFormat:@"%ld小时前", (long)(elapsed / 3600)];
    }
    if (calendarDays < 30) {
        return [NSString stringWithFormat:@"%ld天前", (long)calendarDays];
    }
    return [NSString stringWithFormat:@"%lu个月前", (unsigned long)MAX(1, (NSUInteger)(elapsed / (30 * 86400)))];
}
static NSString *ExactText(double ts) {
    if (ts > 1e11) ts /= 1000.0;
    if (!isfinite(ts) || ts <= 0) return nil;
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = NSTimeZone.localTimeZone;
    formatter.dateFormat = @"yyyy‐MM‐dd HH:mm:ss";
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]];
}
static NSString *ReadString(id obj, SEL sel) {
    if (![obj respondsToSelector:sel]) return nil;
    id value = ((id(*)(id, SEL))objc_msgSend)(obj, sel);
    return [value isKindOfClass:NSString.class] ? value : nil;
}
static double ReadTime(id model) {
    if (![model respondsToSelector:@selector(createTime)]) return 0;
    id value = ((id(*)(id, SEL))objc_msgSend)(model, @selector(createTime));
    return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0;
}
static NSString *RegionText(id model) {
    NSString *ip = ReadString(model, @selector(ipAttribution));
    NSString *code = ReadString(model, @selector(cityCode));
    NSString *region = ReadString(model, @selector(region));
    return DKPublishRegionName(code, region, ip, nil, nil);
}

// MARK: - Settings entry models
// Douyin's own setting item/section/view-model classes, used to insert the
// entry into Douyin's Settings home page. The settings page itself is our
// own table controller pushed onto Douyin's navigation stack (same push
// animation as DYKiller); it does not subclass AWESettingBaseViewController.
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
@end

@interface AWESettingSectionModel : NSObject
@property (nonatomic, copy) NSString *sectionHeaderTitle;
@property (nonatomic) CGFloat sectionHeaderHeight;
@property (nonatomic) NSInteger type;
@property (nonatomic, copy) NSArray *itemArray;
@end

@interface AWESettingsViewModel : NSObject
@property (nonatomic) NSInteger colorStyle;
@property (nonatomic, copy) NSArray *sectionDataArray;
@property (nonatomic, weak) id controllerDelegate;
@end

// Douyin's own theme manager. Unlike UIKit traits, this reports Douyin's in-app theme.
@interface AWEUIThemeManager : NSObject
+ (BOOL)isLightTheme;
@end

// Fallback UI for Douyin versions where the native settings classes are absent.
@interface DYPISettingsViewController : UITableViewController <UIColorPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, weak) UIViewController *dypi_hostController;
@property (nonatomic, strong) UIColor *dypi_hostBackgroundColor;
@property (nonatomic, strong) UIColor *dypi_hostCellBackgroundColor;
@property (nonatomic, strong) UIColor *dypi_hostTextColor;
@property (nonatomic) BOOL dypi_hostUsesDarkColors;
@property (nonatomic) BOOL dypi_previousNavigationBarHidden;
@property (nonatomic, strong) UINavigationBarAppearance *dypi_previousStandardAppearance;
@property (nonatomic, strong) UINavigationBarAppearance *dypi_previousScrollEdgeAppearance;
@property (nonatomic, strong) UINavigationBarAppearance *dypi_previousCompactAppearance;
@property (nonatomic, strong) UIColor *dypi_previousTintColor;
@property (nonatomic) UIBarStyle dypi_previousBarStyle;
@property (nonatomic) BOOL dypi_savedPreviousAppearance;
@property (nonatomic) BOOL dypi_editingBadgeColor;
- (instancetype)initWithHostController:(UIViewController *)hostController;
- (void)dypi_updateAppearance;
@end

@implementation DYPISettingsViewController
- (instancetype)initWithHostController:(UIViewController *)hostController {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"抖音DIY";
        self.dypi_hostController = hostController;
        // Follow Douyin's theme manager directly; its dark mode may not change
        // the app/window UITraitCollection.
        [NSNotificationCenter.defaultCenter addObserver:self
                                                 selector:@selector(dypi_douyinThemeDidChange:)
                                                     name:@"AWEUIThemeChangeNotification"
                                                   object:nil];
        if (@available(iOS 13.0, *)) self.overrideUserInterfaceStyle = [self dypi_douyinThemeStyle];
    }
    return self;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (UIUserInterfaceStyle)dypi_douyinThemeStyle {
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
    // Fallback only if the private Douyin theme manager is unavailable.
    if (@available(iOS 13.0, *)) {
        UIUserInterfaceStyle style = self.dypi_hostController.viewIfLoaded.traitCollection.userInterfaceStyle;
        if (style != UIUserInterfaceStyleUnspecified) return style;
    }
    return UIUserInterfaceStyleDark;
}
- (void)dypi_updateAppearance {
    UIUserInterfaceStyle style = [self dypi_douyinThemeStyle];
    if (@available(iOS 13.0, *)) {
        if (self.overrideUserInterfaceStyle != style) self.overrideUserInterfaceStyle = style;
        // Deliberately not touching self.navigationController: that is now
        // Douyin's own stack, and restyling it would persist after popping.
        // These are UIKit dynamic colors, but now resolve using Douyin's
        // explicitly applied style rather than the app window's style.
        self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
        self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
        self.tableView.separatorColor = UIColor.separatorColor;
    } else {
        BOOL dark = style == UIUserInterfaceStyleDark;
        self.view.backgroundColor = dark ? [UIColor colorWithWhite:0.07 alpha:1.0] : [UIColor groupTableViewBackgroundColor];
        self.tableView.backgroundColor = self.view.backgroundColor;
        self.tableView.separatorColor = dark ? [UIColor colorWithWhite:0.24 alpha:1.0] : UIColor.lightGrayColor;
    }
    [self dypi_updateNavigationBar];
    [self.tableView reloadData];
}
- (void)dypi_douyinThemeDidChange:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self dypi_updateAppearance];
    });
}
// Use the system navigation bar with a chevron back button and centered
// title, like the reference settings page. A custom header view kept
// overlapping the first table cell, so the bar is left to UIKit layout.
- (void)dypi_updateNavigationBar {
    self.title = @"抖音DIY";
    // Own title view: Douyin's bar keeps recoloring the system title dark.
    UILabel *titleLabel = [UILabel new];
    titleLabel.text = @"抖音DIY";
    titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    titleLabel.textColor = [self dypi_douyinThemeStyle] == UIUserInterfaceStyleDark
        ? UIColor.whiteColor : UIColor.blackColor;
    [titleLabel sizeToFit];
    self.navigationItem.titleView = titleLabel;
    UIImageSymbolConfiguration *symbolConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightMedium];
    UIImage *chevron = [UIImage systemImageNamed:@"chevron.left" withConfiguration:symbolConfig];
    UIButton *backButton = [UIButton buttonWithType:UIButtonTypeSystem];
    backButton.frame = CGRectMake(0, 0, 36, 36);
    [backButton setImage:chevron forState:UIControlStateNormal];
    backButton.tintColor = [self dypi_douyinThemeStyle] == UIUserInterfaceStyleDark
        ? UIColor.whiteColor : UIColor.blackColor;
    backButton.backgroundColor = UIColor.clearColor;
    backButton.clipsToBounds = YES;
    [backButton addTarget:self action:@selector(dypi_backTapped)
         forControlEvents:UIControlEventTouchUpInside];
    backButton.accessibilityLabel = @"返回";
    UIBarButtonItem *backItem = [[UIBarButtonItem alloc] initWithCustomView:backButton];
    self.navigationItem.leftBarButtonItem = backItem;
    self.navigationItem.hidesBackButton = YES;

    if (self.dypi_savedPreviousAppearance && self.navigationController.topViewController == self) {
        [self dypi_applyNavigationBarAppearance];
    }
}
- (void)dypi_applyNavigationBarAppearance {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;
    BOOL dark = [self dypi_douyinThemeStyle] == UIUserInterfaceStyleDark;
    UIColor *text = dark ? UIColor.whiteColor : UIColor.blackColor;
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = dark
            ? UIColor.blackColor
            : [UIColor colorWithRed:.951 green:.965 blue:.966 alpha:1];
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
- (void)dypi_backTapped {
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [self dypi_updateAppearance];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            [self dypi_updateAppearance];
        }
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!self.dypi_savedPreviousAppearance && bar) {
        self.dypi_previousNavigationBarHidden = self.navigationController.navigationBarHidden;
        if (@available(iOS 13.0, *)) {
            self.dypi_previousStandardAppearance = bar.standardAppearance;
            self.dypi_previousScrollEdgeAppearance = bar.scrollEdgeAppearance;
            self.dypi_previousCompactAppearance = bar.compactAppearance;
        }
        self.dypi_previousTintColor = bar.tintColor;
        self.dypi_previousBarStyle = bar.barStyle;
        self.dypi_savedPreviousAppearance = YES;
    }
    if (self.navigationController.navigationBarHidden) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
    [self dypi_updateAppearance];
    [self dypi_applyNavigationBarAppearance];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Restore only when leaving this page to Douyin's own stack; pushing a
    // child keeps our dark navigation appearance in place.
    if (!(self.isMovingFromParentViewController || self.isBeingDismissed)) return;
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (bar) {
        if (@available(iOS 13.0, *)) {
            if (self.dypi_previousStandardAppearance) bar.standardAppearance = self.dypi_previousStandardAppearance;
            if (self.dypi_previousScrollEdgeAppearance) bar.scrollEdgeAppearance = self.dypi_previousScrollEdgeAppearance;
            if (self.dypi_previousCompactAppearance) bar.compactAppearance = self.dypi_previousCompactAppearance;
        }
        if (self.dypi_previousTintColor) bar.tintColor = self.dypi_previousTintColor;
        bar.barStyle = self.dypi_previousBarStyle;
    }
    [self.navigationController setNavigationBarHidden:self.dypi_previousNavigationBarHidden
                                             animated:NO];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : 13;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"分类导航" : @"播放页信息";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"DYPINavigationCell"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"DYPINavigationCell"];
        cell.textLabel.text = indexPath.row == 0 ? @"作品解析" : indexPath.row == 1 ? @"直播信息" : @"功能增强";
        cell.detailTextLabel.text = indexPath.row == 0
            ? @"分享按钮排序、作品下载与弹窗外观"
            : indexPath.row == 1 ? @"直播卡片在线人数、开播时长与浮层样式"
                               : @"视频全屏、进度条常显、只显示已播与视频时长";
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        if (@available(iOS 13.0, *)) {
            cell.textLabel.textColor = UIColor.labelColor;
            cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
            cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        } else {
            BOOL dark = [self dypi_douyinThemeStyle] == UIUserInterfaceStyleDark;
            cell.textLabel.textColor = dark ? UIColor.whiteColor : UIColor.blackColor;
            cell.detailTextLabel.textColor = cell.textLabel.textColor;
            cell.backgroundColor = dark ? [UIColor colorWithWhite:0.12 alpha:1.0] : UIColor.whiteColor;
        }
        return cell;
    }
    BOOL isSwitch = indexPath.row < 7;
    NSString *reuseID = isSwitch ? @"DYPISettingSwitchCell" : @"DYPISettingColorCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseID];
    NSArray *titles = @[ @"显示具体发布时间", @"显示作品几天前发布", @"显示发布地区",
                         @"显示视频分辨率", @"显示视频帧率", @"图标颜色单独设置", @"原版配色" ];
    if (isSwitch) {
        NSArray *keys = @[kTime, kRelative, kRegion, kResolution, kFrameRate, kBadgeColorSeparate, kOriginalColorScheme];
        cell.textLabel.text = titles[indexPath.row];
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        UISwitch *toggle = [UISwitch new];
        toggle.on = Pref(keys[indexPath.row], indexPath.row < 5);
        toggle.tag = indexPath.row;
        [toggle addTarget:self action:@selector(dypi_switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (indexPath.row == 7) {
            cell.textLabel.text = @"修改文字颜色";
            cell.detailTextLabel.text = DYPIStoredTextColor() ?: @"默认";
        } else if (indexPath.row == 9) {
            cell.textLabel.text = @"修改图标颜色";
            cell.detailTextLabel.text = DYPIStoredColor(kBadgeColor) ?: @"默认";
        } else if (indexPath.row == 11) {
            double offset = DYPIDoublePref(kBadgeVerticalOffset, 0);
            cell.textLabel.text = @"图标垂直偏移";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%+.1fpt", offset];
            cell.accessoryType = UITableViewCellAccessoryNone;
            UIStepper *stepper = [UIStepper new];
            stepper.minimumValue = -15.0;
            stepper.maximumValue = 15.0;
            stepper.stepValue = 0.1;
            stepper.value = offset;
            [stepper addTarget:self action:@selector(dypi_badgeOffsetChanged:)
              forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = stepper;
        } else if (indexPath.row == 12) {
            double offset = DYPIDoublePref(kFontSizeOffset, 0.5);
            cell.textLabel.text = @"字体大小调节";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%+.1fpt", offset];
            cell.accessoryType = UITableViewCellAccessoryNone;
            UIStepper *stepper = [UIStepper new];
            stepper.minimumValue = -5.0;
            stepper.maximumValue = 5.0;
            stepper.stepValue = 0.1;
            stepper.value = offset;
            [stepper addTarget:self action:@selector(dypi_fontSizeChanged:)
              forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = stepper;
        } else {
            cell.textLabel.text = indexPath.row == 8 ? @"恢复默认文本颜色" : @"恢复默认图标颜色";
            cell.detailTextLabel.text = nil;
            cell.accessoryType = UITableViewCellAccessoryNone;
        }
    }
    if (@available(iOS 13.0, *)) {
        cell.textLabel.textColor = UIColor.labelColor;
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    } else {
        BOOL dark = [self dypi_douyinThemeStyle] == UIUserInterfaceStyleDark;
        cell.textLabel.textColor = dark ? UIColor.whiteColor : UIColor.blackColor;
        cell.detailTextLabel.textColor = cell.textLabel.textColor;
        cell.backgroundColor = dark ? [UIColor colorWithWhite:0.12 alpha:1.0] : UIColor.whiteColor;
    }
    cell.selectionStyle = isSwitch ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        UIViewController *page = indexPath.row == 0 ? DYCreateShareParserSettingsController()
            : indexPath.row == 1 ? DYCreateLiveInfoSettingsController() : DYCreateEnhancementsSettingsController();
        if (self.navigationController) [self.navigationController pushViewController:page animated:YES];
        else [self presentViewController:page animated:YES completion:nil];
        return;
    }
    if (indexPath.row == 7 || indexPath.row == 9) {
        self.dypi_editingBadgeColor = indexPath.row == 9;
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.delegate = self;
        picker.supportsAlpha = NO;
        picker.selectedColor = DYPIColorFromHex(DYPIStoredColor(self.dypi_editingBadgeColor ? kBadgeColor : kTextColor)) ?: UIColor.labelColor;
        if (@available(iOS 13.0, *)) picker.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
        [self presentViewController:picker animated:YES completion:^{ picker.presentationController.delegate = self; }];
    } else if (indexPath.row == 11 || indexPath.row == 12) {
        BOOL isFont = indexPath.row == 12;
        NSString *key = isFont ? kFontSizeOffset : kBadgeVerticalOffset;
        double limit = isFont ? 5.0 : 15.0;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:isFont ? @"字体大小调节" : @"图标垂直偏移"
            message:[NSString stringWithFormat:@"输入 pt 数值，范围 %+.0f ~ %+.0f%@", -limit, limit, isFont ? @"，正数放大、负数缩小" : @"，正数上移、负数下移"]
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
            textField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
            textField.text = [NSString stringWithFormat:@"%.1f", DYPIDoublePref(key, isFont ? 0.5 : 0)];
            textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            double value = alert.textFields.firstObject.text.doubleValue;
            value = MAX(-limit, MIN(limit, value));
            DYPIWriteDoublePref(key, value);
            [self.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if (indexPath.row == 8 || indexPath.row == 10) {
        BOOL badge = indexPath.row == 10;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:badge ? @"恢复默认图标颜色？" : @"恢复默认文本颜色？"
            message:badge ? @"将清除自定义图标颜色。" : @"将清除自定义颜色，恢复抖音原本的文字颜色。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
            DYPIWriteColor(badge ? kBadgeColor : kTextColor, nil);
            [self.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    DYPIWriteColor(self.dypi_editingBadgeColor ? kBadgeColor : kTextColor, DYPIHexFromColor(viewController.selectedColor));
    [self.tableView reloadData];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    UIColorPickerViewController *picker = (UIColorPickerViewController *)presentationController.presentedViewController;
    if ([picker isKindOfClass:UIColorPickerViewController.class]) {
        DYPIWriteColor(self.dypi_editingBadgeColor ? kBadgeColor : kTextColor, DYPIHexFromColor(picker.selectedColor));
        [self.tableView reloadData];
    }
}
- (void)dypi_badgeOffsetChanged:(UIStepper *)sender {
    DYPIWriteDoublePref(kBadgeVerticalOffset, sender.value);
    [self.tableView reloadRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:11 inSection:1] ]
                          withRowAnimation:UITableViewRowAnimationNone];
}
- (void)dypi_fontSizeChanged:(UIStepper *)sender {
    DYPIWriteDoublePref(kFontSizeOffset, sender.value);
    [self.tableView reloadRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:12 inSection:1] ]
                          withRowAnimation:UITableViewRowAnimationNone];
}
- (void)dypi_switchChanged:(UISwitch *)sender {
    NSArray *keys = @[kTime, kRelative, kRegion, kResolution, kFrameRate, kBadgeColorSeparate, kOriginalColorScheme];
    if (sender.tag >= 0 && sender.tag < (NSInteger)keys.count) {
        DYPIWritePref(keys[sender.tag], sender.isOn);
    }
}
@end

static char kDYPIColorBridgeKey;

@interface DYPIColorPickerBridge : NSObject <UIColorPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, copy) void (^onFinish)(NSString *hex);
@property (nonatomic) BOOL finished;
@end

@implementation DYPIColorPickerBridge
- (void)finishWithPicker:(UIColorPickerViewController *)picker {
    if (self.finished) return;
    self.finished = YES;
    if (self.onFinish) self.onFinish(DYPIHexFromColor(picker.selectedColor));
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    [self finishWithPicker:viewController];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    UIViewController *controller = presentationController.presentedViewController;
    if (![controller isKindOfClass:UIColorPickerViewController.class]) return;
    [self finishWithPicker:(UIColorPickerViewController *)controller];
}
@end

static void DYPIOpenColorPicker(UIViewController *presenter, NSString *title, NSString *currentHex, void (^onFinish)(NSString *hex)) {
    if (!presenter) return;
    UIColorPickerViewController *picker = [UIColorPickerViewController new];
    DYPIColorPickerBridge *bridge = [DYPIColorPickerBridge new];
    bridge.onFinish = onFinish;
    picker.delegate = bridge;
    picker.supportsAlpha = NO;
    picker.title = title;
    picker.selectedColor = DYPIColorFromHex(currentHex) ?: UIColor.labelColor;
    if (@available(iOS 13.0, *)) picker.overrideUserInterfaceStyle = DYNativeSettingsThemeStyle();
    objc_setAssociatedObject(picker, &kDYPIColorBridgeKey, bridge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [presenter presentViewController:picker animated:YES completion:^{
        picker.presentationController.delegate = bridge;
    }];
}

static void DYPIShowNumberEditor(UIViewController *presenter, AWESettingItemModel *item, BOOL isFont) {
    if (!presenter || !item) return;
    double limit = isFont ? 5.0 : 15.0;
    NSString *key = isFont ? kFontSizeOffset : kBadgeVerticalOffset;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:isFont ? @"字体大小调节" : @"图标垂直偏移"
        message:[NSString stringWithFormat:@"输入 pt 数值，范围 %+.0f ~ %+.0f%@", -limit, limit, isFont ? @"，正数放大、负数缩小" : @"，正数上移、负数下移"]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        textField.text = [NSString stringWithFormat:@"%.1f", DYPIDoublePref(key, isFont ? 0.5 : 0)];
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak AWESettingItemModel *weakItem = item;
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        double value = alert.textFields.firstObject.text.doubleValue;
        value = MAX(-limit, MIN(limit, value));
        DYPIWriteDoublePref(key, value);
        weakItem.detail = [NSString stringWithFormat:@"%+.1fpt", value];
        DYNativeSettingsRefreshPage(presenter);
    }]];
    alert.overrideUserInterfaceStyle = DYNativeSettingsThemeStyle();
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DYPIConfirmResetColor(UIViewController *presenter, AWESettingItemModel *item, BOOL badge) {
    if (!presenter || !item) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:badge ? @"恢复默认图标颜色？" : @"恢复默认文本颜色？"
        message:badge ? @"将清除自定义图标颜色。" : @"将清除自定义颜色，恢复抖音原本的文字颜色。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak AWESettingItemModel *weakItem = item;
    [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        DYPIWriteColor(badge ? kBadgeColor : kTextColor, nil);
        weakItem.detail = @"默认";
        DYNativeSettingsRefreshPage(presenter);
    }]];
    alert.overrideUserInterfaceStyle = DYNativeSettingsThemeStyle();
    [presenter presentViewController:alert animated:YES completion:nil];
}

static UIViewController *DYPICreateSettingsController(UIViewController *hostController) {
    NSMutableArray *sections = [NSMutableArray array];

    NSMutableArray *navItems = [NSMutableArray array];
    id parserEntry = DYNativeSettingsMakeAction(@"dypi.parser", @"作品解析", @"", ^(UIViewController *presenter) {
        UIViewController *page = DYCreateShareParserSettingsController();
        if (!page) return;
        if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
        else [presenter presentViewController:page animated:YES completion:nil];
    });
    id liveEntry = DYNativeSettingsMakeAction(@"dypi.live", @"直播信息", @"", ^(UIViewController *presenter) {
        UIViewController *page = DYCreateLiveInfoSettingsController();
        if (!page) return;
        if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
        else [presenter presentViewController:page animated:YES completion:nil];
    });
    id enhanceEntry = DYNativeSettingsMakeAction(@"dypi.enhance", @"功能增强", @"", ^(UIViewController *presenter) {
        UIViewController *page = DYCreateEnhancementsSettingsController();
        if (!page) return;
        if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
        else [presenter presentViewController:page animated:YES completion:nil];
    });
    id glassEntry = DYNativeSettingsMakeAction(@"dypi.glass", @"液态玻璃", @"", ^(UIViewController *presenter) {
        UIViewController *page = DYCreateGlassSettingsController();
        if (!page) return;
        if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
        else [presenter presentViewController:page animated:YES completion:nil];
    });
    for (id entry in @[parserEntry ?: [NSNull null], liveEntry ?: [NSNull null], enhanceEntry ?: [NSNull null],
                       glassEntry ?: [NSNull null]]) {
        if ([entry isKindOfClass:NSNull.class]) continue;
        [navItems addObject:entry];
    }
    id navSection = DYNativeSettingsMakeSection(@"分类导航", nil, navItems);
    if (navSection) [sections addObject:navSection];

    NSMutableArray *infoItems = [NSMutableArray array];
    NSArray<NSString *> *switchTitles = @[ @"显示具体发布时间", @"显示作品几天前发布", @"显示发布地区",
                                           @"显示视频分辨率", @"显示视频帧率", @"图标颜色单独设置", @"原版配色" ];
    NSArray<NSString *> *switchKeys = @[ kTime, kRelative, kRegion, kResolution, kFrameRate, kBadgeColorSeparate, kOriginalColorScheme ];
    for (NSUInteger i = 0; i < switchTitles.count; i++) {
        NSString *key = switchKeys[i];
        BOOL on = Pref(key, i < 5);
        id item = DYNativeSettingsMakeSwitch(key, switchTitles[i], on, ^(BOOL value) {
            DYPIWritePref(key, value);
        });
        if (item) [infoItems addObject:item];
    }

    __block __weak AWESettingItemModel *weakTextColorItem = nil;
    AWESettingItemModel *textColorItem = DYNativeSettingsMakeAction(@"修改文字颜色", @"修改文字颜色", DYPIStoredTextColor() ?: @"默认", ^(UIViewController *presenter) {
        DYPIOpenColorPicker(presenter, @"修改文字颜色", DYPIStoredTextColor(), ^(NSString *hex) {
            DYPIWriteColor(kTextColor, hex);
            weakTextColorItem.detail = hex ?: @"默认";
            DYNativeSettingsRefreshPage(presenter);
        });
    });
    weakTextColorItem = textColorItem;
    if (textColorItem) [infoItems addObject:textColorItem];

    __block __weak AWESettingItemModel *weakResetTextItem = nil;
    AWESettingItemModel *resetTextItem = DYNativeSettingsMakeAction(@"恢复默认文本颜色", @"恢复默认文本颜色", @"", ^(UIViewController *presenter) {
        DYPIConfirmResetColor(presenter, weakResetTextItem, NO);
    });
    weakResetTextItem = resetTextItem;
    if (resetTextItem) [infoItems addObject:resetTextItem];

    __block __weak AWESettingItemModel *weakBadgeColorItem = nil;
    AWESettingItemModel *badgeColorItem = DYNativeSettingsMakeAction(@"修改图标颜色", @"修改图标颜色", DYPIStoredColor(kBadgeColor) ?: @"默认", ^(UIViewController *presenter) {
        DYPIOpenColorPicker(presenter, @"修改图标颜色", DYPIStoredColor(kBadgeColor), ^(NSString *hex) {
            DYPIWriteColor(kBadgeColor, hex);
            weakBadgeColorItem.detail = hex ?: @"默认";
            DYNativeSettingsRefreshPage(presenter);
        });
    });
    weakBadgeColorItem = badgeColorItem;
    if (badgeColorItem) [infoItems addObject:badgeColorItem];

    __block __weak AWESettingItemModel *weakResetBadgeItem = nil;
    AWESettingItemModel *resetBadgeItem = DYNativeSettingsMakeAction(@"恢复默认图标颜色", @"恢复默认图标颜色", @"", ^(UIViewController *presenter) {
        DYPIConfirmResetColor(presenter, weakResetBadgeItem, YES);
    });
    weakResetBadgeItem = resetBadgeItem;
    if (resetBadgeItem) [infoItems addObject:resetBadgeItem];

    __block __weak AWESettingItemModel *weakOffsetItem = nil;
    AWESettingItemModel *offsetItem = DYNativeSettingsMakeAction(@"图标垂直偏移", @"图标垂直偏移",
        [NSString stringWithFormat:@"%+.1fpt", DYPIDoublePref(kBadgeVerticalOffset, 0)], ^(UIViewController *presenter) {
        DYPIShowNumberEditor(presenter, weakOffsetItem, NO);
    });
    weakOffsetItem = offsetItem;
    if (offsetItem) [infoItems addObject:offsetItem];

    __block __weak AWESettingItemModel *weakFontItem = nil;
    AWESettingItemModel *fontItem = DYNativeSettingsMakeAction(@"字体大小调节", @"字体大小调节",
        [NSString stringWithFormat:@"%+.1fpt", DYPIDoublePref(kFontSizeOffset, 0.5)], ^(UIViewController *presenter) {
        DYPIShowNumberEditor(presenter, weakFontItem, YES);
    });
    weakFontItem = fontItem;
    if (fontItem) [infoItems addObject:fontItem];

    id infoSection = DYNativeSettingsMakeSection(@"播放页信息", nil, infoItems);
    if (infoSection) [sections addObject:infoSection];

    UIViewController *page = DYNativeSettingsPageFromSections(@"抖音DIY", sections);
    if (page) return page;

    // Fallback for Douyin versions where the native settings classes are absent.
    DYPISettingsViewController *fallback = [[DYPISettingsViewController alloc] initWithHostController:hostController];
    CGRect hostBounds = hostController.viewIfLoaded.bounds;
    if (!CGRectIsEmpty(hostBounds)) fallback.view.frame = hostBounds;
    [fallback loadViewIfNeeded];
    [fallback dypi_updateAppearance];
    [fallback.view layoutIfNeeded];
    return fallback;
}

@interface AWEPlayInteractionTimestampElement : NSObject
@property (nonatomic, strong) id model;
@property (nonatomic, strong) UILabel *timestampLabel;
@property (nonatomic) BOOL appear;
- (void)layoutElementView;
+ (BOOL)shouldActiveWithData:(id)data context:(id)context;
@end

%hook AWEPlayInteractionTimestampElement
+ (BOOL)shouldActiveWithData:(id)data context:(id)context {
    if (Pref(kTime, YES) || Pref(kRelative, YES) || Pref(kRegion, YES) ||
        Pref(kResolution, YES) || Pref(kFrameRate, YES)) return YES;
    return %orig;
}
- (void)layoutElementView {
    %orig;
    @try {
        id model = self.model;
        UILabel *label = self.timestampLabel;
        if (![label isKindOfClass:UILabel.class] || !model) return;
        NSMutableArray *parts = [NSMutableArray array];
        double ts = ReadTime(model);
        if (Pref(kTime, YES)) { NSString *s = ExactText(ts); if (s) [parts addObject:s]; }
        if (Pref(kRelative, YES)) { NSString *s = RelativeText(ts); if (s) [parts addObject:s]; }
        if (Pref(kRegion, YES)) { NSString *s = RegionText(model); if (s.length) [parts addObject:s]; }
        // Resolution / frame rate render as a split pill badge ([1080P|30fps])
        // attached inline after the publish info text.
        NSString *resolutionName = Pref(kResolution, YES) ? DYVideoResolutionNameText(model) : nil;
        NSString *frameRate = Pref(kFrameRate, YES) ? DYVideoFrameRateText(model) : nil;
        UIColor *customTextColor = DYPIColorFromHex(DYPIStoredTextColor());
        BOOL originalColorScheme = Pref(kOriginalColorScheme, NO);
        if (originalColorScheme) {
            customTextColor = [UIColor colorWithWhite:1.0 alpha:0.8];
        }
        // Badge color: its own setting when the separate-color switch is on,
        // otherwise it follows the publish-info text color.
        UIColor *badgeTint = customTextColor ?: label.textColor;
        if (Pref(kBadgeColorSeparate, NO)) {
            badgeTint = DYPIColorFromHex(DYPIStoredColor(kBadgeColor)) ?: badgeTint;
        }
        if (originalColorScheme) badgeTint = [UIColor colorWithWhite:1.0 alpha:0.8];
        UIImage *badge = DYVideoBadgeImage(resolutionName, frameRate, badgeTint);
        if (parts.count || badge) {
            if (badge) {
                NSMutableAttributedString *text = [[NSMutableAttributedString alloc]
                    initWithString:[parts componentsJoinedByString:@" "]
                        attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:(label.font ? label.font.pointSize + DYPIDoublePref(kFontSizeOffset, 0.5) : 13 + DYPIDoublePref(kFontSizeOffset, 0.5)) weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: customTextColor ?: label.textColor ?: UIColor.whiteColor}];
                if (text.length) {
                    [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
                }
                NSTextAttachment *attachment = [NSTextAttachment new];
                attachment.image = badge;
                CGFloat badgeY = round((([UIFont systemFontOfSize:(label.font ? label.font.pointSize + DYPIDoublePref(kFontSizeOffset, 0.5) : 13 + DYPIDoublePref(kFontSizeOffset, 0.5)) weight:UIFontWeightMedium].capHeight) - badge.size.height) / 2.0) + DYPIDoublePref(kBadgeVerticalOffset, 0);
                attachment.bounds = CGRectMake(0, badgeY, badge.size.width, badge.size.height);
                [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                label.attributedText = text;
            } else {
                label.attributedText = [[NSAttributedString alloc]
                    initWithString:[parts componentsJoinedByString:@" "]
                        attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:(label.font ? label.font.pointSize + DYPIDoublePref(kFontSizeOffset, 0.5) : 13 + DYPIDoublePref(kFontSizeOffset, 0.5)) weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: customTextColor ?: label.textColor ?: UIColor.whiteColor}];
            }
            // The native label frame is sized for Douyin's short timestamp;
            // widen it so the badge at the end is not truncated with "...".
            label.numberOfLines = 1;
            label.lineBreakMode = NSLineBreakByClipping;
            label.adjustsFontSizeToFitWidth = NO;
            label.minimumScaleFactor = 0.75;
            UIView *container = label.superview;
            if (container) {
                CGRect frame = label.frame;
                CGFloat available = container.bounds.size.width - frame.origin.x - 12;
                if (available > frame.size.width) {
                    frame.size.width = available;
                    label.frame = frame;
                }
            }
            self.appear = YES;
        }
    } @catch (NSException *exception) {
        NSLog(@"[DYPublishInfo] playback label error: %@", exception);
    }
}
%end

// Insert one entry into Douyin's Settings home page, following DYKiller's AWESettingsViewModel pattern.
%hook AWESettingsViewModel
- (NSArray *)sectionDataArray {
    NSArray *sections = %orig;
    if (![sections isKindOfClass:NSArray.class]) return sections;

    BOOL isMainSettingsPage = NO;
    BOOL alreadyInserted = NO;
    for (id section in sections) {
        NSString *header = nil;
        @try { header = [section valueForKey:@"sectionHeaderTitle"]; } @catch (__unused NSException *e) {}
        if ([header isEqualToString:@"账号"]) isMainSettingsPage = YES;
        if ([header isEqualToString:@"抖音DIY"]) alreadyInserted = YES;
    }
    if (!isMainSettingsPage || alreadyInserted) return sections;

    Class itemClass = %c(AWESettingItemModel);
    Class sectionClass = %c(AWESettingSectionModel);
    if (!itemClass || !sectionClass) return sections;

    AWESettingItemModel *entry = [[itemClass alloc] init];
    entry.identifier = @"DYPublishInfo_Settings";
    entry.title = @"抖音DIY";
    entry.detail = @"";
    entry.type = 0;
    entry.svgIconImageName = @"ic_gearsimplify_outlined_20";
    entry.cellType = 26;
    // Fallbacks only: below, both are overwritten with the values most of
    // Douyin's own setting items use (a hardcoded colorStyle 0 rendered as
    // a bluish cell that stood out).
    entry.colorStyle = 2;
    NSMutableDictionary *styleCounts = [NSMutableDictionary dictionary];
    NSMutableDictionary *cellTypeCounts = [NSMutableDictionary dictionary];
    for (id section in sections) {
        NSArray *items = nil;
        @try { items = [section valueForKey:@"itemArray"]; } @catch (__unused NSException *e) {}
        for (id item in items) {
            @try {
                id style = [item valueForKey:@"colorStyle"];
                if ([style respondsToSelector:@selector(integerValue)]) {
                    NSNumber *key = @([style integerValue]);
                    styleCounts[key] = @([styleCounts[key] integerValue] + 1);
                }
                id cellType = [item valueForKey:@"cellType"];
                if ([cellType respondsToSelector:@selector(integerValue)]) {
                    NSNumber *key = @([cellType integerValue]);
                    cellTypeCounts[key] = @([cellTypeCounts[key] integerValue] + 1);
                }
            } @catch (__unused NSException *e) {}
        }
    }
    NSInteger bestCellCount = -1;
    for (NSNumber *cellType in cellTypeCounts) {
        NSInteger count = [cellTypeCounts[cellType] integerValue];
        if (count > bestCellCount) {
            bestCellCount = count;
            entry.cellType = cellType.integerValue;
        }
    }
    NSInteger bestCount = -1;
    for (NSNumber *style in styleCounts) {
        NSInteger count = [styleCounts[style] integerValue];
        if (count > bestCount || (count == bestCount && style.integerValue != 0)) {
            bestCount = count;
            entry.colorStyle = style.integerValue;
        }
    }
    entry.isEnable = YES;
    __weak AWESettingsViewModel *weakModel = self;
    entry.cellTappedBlock = ^{
        AWESettingsViewModel *strongModel = weakModel;
        UIViewController *settingsController = (UIViewController *)strongModel.controllerDelegate;
        if (!settingsController) return;
        UIViewController *page = DYPICreateSettingsController(settingsController);
        [settingsController.navigationController pushViewController:page animated:YES];
    };

    AWESettingSectionModel *newSection = [[sectionClass alloc] init];
    newSection.itemArray = @[entry];
    newSection.type = 0;
    newSection.sectionHeaderHeight = 40;
    newSection.sectionHeaderTitle = @"抖音DIY";

    NSMutableArray *result = [sections mutableCopy];
    [result insertObject:newSection atIndex:0];
    return result;
}
%end

%ctor {
    @autoreleasepool {
        %init;
        DY778RegisterDefaults();
        dispatch_async(dispatch_get_main_queue(), ^{
            DY778RegisterDefaults();
            DY778InstallAccountScope();
            DY778InstallShareParser();
            DY778InstallLiveInfoHooks();
            DY778InstallQuietUI();
        });
        if (!NSClassFromString(@"AWEPlayInteractionTimestampElement"))
            NSLog(@"[DYPublishInfo] playback timestamp element class not found");
        if (!NSClassFromString(@"AWESettingsViewModel"))
            NSLog(@"[DYPublishInfo] settings view model class not found");
    }
}
