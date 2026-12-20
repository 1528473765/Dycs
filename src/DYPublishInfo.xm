#import "DKPublishRegion.h"
#import "DYVideoInfo.h"
#import "DYVideoBadge.h"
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

    if (calendarDays <= 0) {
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
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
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

// MARK: - Douyin-native settings page
// Use Douyin's own settings controller/model so its internal theme system
// (including app-specific dark mode) controls the page appearance.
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

@interface AWESettingBaseViewController : UIViewController
@property (nonatomic, strong) id viewModel;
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
@property (nonatomic) BOOL dypi_editingBadgeColor;
- (instancetype)initWithHostController:(UIViewController *)hostController;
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
    SEL selector = @selector(isLightTheme);
    if (manager && [manager respondsToSelector:selector]) {
        BOOL isLight = ((BOOL (*)(id, SEL))objc_msgSend)(manager, selector);
        return isLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    }
    // Fallback only if the private Douyin theme manager is unavailable.
    if (@available(iOS 13.0, *)) {
        UIUserInterfaceStyle style = self.dypi_hostController.viewIfLoaded.traitCollection.userInterfaceStyle;
        if (style != UIUserInterfaceStyleUnspecified) return style;
    }
    return UIUserInterfaceStyleLight;
}
- (void)dypi_updateAppearance {
    UIUserInterfaceStyle style = [self dypi_douyinThemeStyle];
    if (@available(iOS 13.0, *)) {
        if (self.overrideUserInterfaceStyle != style) self.overrideUserInterfaceStyle = style;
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
    UIImageSymbolConfiguration *symbolConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
    UIImage *chevron = [UIImage systemImageNamed:@"chevron.left" withConfiguration:symbolConfig];
    UIBarButtonItem *backItem = [[UIBarButtonItem alloc] initWithImage:chevron
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(dypi_backTapped)];
    backItem.accessibilityLabel = @"返回";
    self.navigationItem.leftBarButtonItem = backItem;
    self.navigationItem.hidesBackButton = YES;

    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar) return;
    BOOL dark = [self dypi_douyinThemeStyle] == UIUserInterfaceStyleDark;
    UIColor *background = dark ? [UIColor colorWithWhite:0.07 alpha:1.0]
                               : UIColor.systemGroupedBackgroundColor;
    UIColor *foreground = dark ? UIColor.whiteColor : UIColor.blackColor;
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = background;
        appearance.shadowColor = UIColor.clearColor;
        appearance.titleTextAttributes = @{
            NSForegroundColorAttributeName: foreground,
            NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold],
        };
        bar.standardAppearance = appearance;
        bar.scrollEdgeAppearance = appearance;
        bar.tintColor = foreground;
    } else {
        bar.barTintColor = background;
        bar.tintColor = foreground;
        bar.titleTextAttributes = @{NSForegroundColorAttributeName: foreground};
    }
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
    self.dypi_previousNavigationBarHidden = self.navigationController.navigationBarHidden;
    if (@available(iOS 13.0, *)) {
        self.dypi_previousStandardAppearance = self.navigationController.navigationBar.standardAppearance;
        self.dypi_previousScrollEdgeAppearance = self.navigationController.navigationBar.scrollEdgeAppearance;
    }
    [self.navigationController setNavigationBarHidden:NO animated:animated];
    // Re-read the actual Douyin theme whenever the page is shown.
    [self dypi_updateAppearance];
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (@available(iOS 13.0, *)) {
        self.navigationController.navigationBar.standardAppearance = self.dypi_previousStandardAppearance;
        self.navigationController.navigationBar.scrollEdgeAppearance = self.dypi_previousScrollEdgeAppearance;
    }
    [self.navigationController setNavigationBarHidden:self.dypi_previousNavigationBarHidden
                                             animated:animated];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 11; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL isSwitch = indexPath.row < 7;
    NSString *reuseID = isSwitch ? @"DYPISettingSwitchCell" : @"DYPISettingColorCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseID];
    NSArray *titles = @[ @"显示具体发布时间", @"显示作品几天前发布", @"显示发布地区",
                         @"显示视频分辨率", @"显示视频帧率", @"徽标颜色单独设置", @"原版配色" ];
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
            cell.textLabel.text = @"修改徽标颜色";
            cell.detailTextLabel.text = DYPIStoredColor(kBadgeColor) ?: @"默认";
        } else {
            cell.textLabel.text = indexPath.row == 8 ? @"恢复默认颜色" : @"恢复默认徽标颜色";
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
    if (indexPath.row == 7 || indexPath.row == 9) {
        self.dypi_editingBadgeColor = indexPath.row == 9;
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.delegate = self;
        picker.supportsAlpha = NO;
        picker.selectedColor = DYPIColorFromHex(DYPIStoredColor(self.dypi_editingBadgeColor ? kBadgeColor : kTextColor)) ?: UIColor.labelColor;
        if (@available(iOS 13.0, *)) picker.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
        [self presentViewController:picker animated:YES completion:^{ picker.presentationController.delegate = self; }];
    } else if (indexPath.row == 8 || indexPath.row == 10) {
        BOOL badge = indexPath.row == 10;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:badge ? @"恢复默认徽标颜色？" : @"恢复默认颜色？"
            message:badge ? @"将清除自定义徽标颜色。" : @"将清除自定义颜色，恢复抖音原本的文字颜色。" preferredStyle:UIAlertControllerStyleAlert];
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
- (void)dypi_switchChanged:(UISwitch *)sender {
    NSArray *keys = @[kTime, kRelative, kRegion, kResolution, kFrameRate, kBadgeColorSeparate, kOriginalColorScheme];
    if (sender.tag >= 0 && sender.tag < (NSInteger)keys.count) {
        DYPIWritePref(keys[sender.tag], sender.isOn);
    }
}
@end

static UIViewController *DYPICreateSettingsController(UIViewController *hostController) {
    // Keep the reliable UIKit table (so all switches render), but inherit the
    // real colors from Douyin's current settings screen, including app-only dark mode.
    return [[DYPISettingsViewController alloc] initWithHostController:hostController];
}

static NSTimeInterval DYPILastVCUpdate = 0;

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
    // Primary path is the play-interaction view controller hook below; this
    // element hook only fills in when that hook has not run recently.
    if (NSDate.date.timeIntervalSince1970 - DYPILastVCUpdate < 2.0) {
        self.timestampLabel.hidden = YES;
        return;
    }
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
        if (originalColorScheme) customTextColor = [UIColor colorWithWhite:1.0 alpha:0.8];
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
                        attributes:@{NSFontAttributeName: label.font ?: [UIFont systemFontOfSize:13],
                                     NSForegroundColorAttributeName: customTextColor ?: label.textColor ?: UIColor.whiteColor}];
                if (text.length) {
                    [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
                }
                NSTextAttachment *attachment = [NSTextAttachment new];
                attachment.image = badge;
                CGFloat badgeY = round((label.font.capHeight - badge.size.height) / 2.0);
                attachment.bounds = CGRectMake(0, badgeY, badge.size.width, badge.size.height);
                [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                label.attributedText = text;
            } else {
                label.text = [parts componentsJoinedByString:@" "];
                if (customTextColor) label.textColor = customTextColor;
            }
            // The native label frame is sized for Douyin's short timestamp;
            // widen it so the badge at the end is not truncated with "...".
            label.numberOfLines = 1;
            label.lineBreakMode = NSLineBreakByClipping;
            label.adjustsFontSizeToFitWidth = YES;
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
    entry.colorStyle = 0;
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


// MARK: - Play-interaction view controller hook (primary path)
// Like the reference plugin, render our own label from the view controller's
// awemeModel during layout, anchored to the native timestamp plugin's frame
// so it sits exactly where the publish-time line already is.
extern "C" void MSHookMessageEx(Class _class, SEL sel, IMP imp, IMP *result);

static id DYPIValueForKey(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    @try { return [object valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static UIView *DYPIPluginAnchorView(UIViewController *vc, NSString *pluginClassName,
                                    NSArray<NSString *> *viewKeys) {
    id pluginManager = DYPIValueForKey(vc, @"pluginManager");
    Class pluginClass = NSClassFromString(pluginClassName);
    if (!pluginManager || !pluginClass) return nil;
    SEL sel = NSSelectorFromString(@"pluginWithClass:");
    if (![pluginManager respondsToSelector:sel]) return nil;
    id plugin = ((id (*)(id, SEL, Class))objc_msgSend)(pluginManager, sel, pluginClass);
    if (!plugin) return nil;
    for (NSString *key in viewKeys) {
        id view = DYPIValueForKey(plugin, key);
        if ([view isKindOfClass:UIView.class]) return view;
    }
    return [plugin isKindOfClass:UIView.class] ? plugin : nil;
}

static void DYPIUpdatePlayInteractionLabel(UIViewController *vc) {
    @try {
        if (!vc.isViewLoaded) return;
        id model = DYPIValueForKey(vc, @"awemeModel") ?: DYPIValueForKey(vc, @"model");
        static const void *kLabelKey = &kLabelKey;
        UILabel *label = objc_getAssociatedObject(vc.view, kLabelKey);
        if (!model) { label.hidden = YES; return; }

        NSMutableArray *parts = [NSMutableArray array];
        double ts = ReadTime(model);
        if (Pref(kTime, YES)) { NSString *t = ExactText(ts); if (t) [parts addObject:t]; }
        if (Pref(kRelative, YES)) { NSString *t = RelativeText(ts); if (t) [parts addObject:t]; }
        if (Pref(kRegion, YES)) { NSString *t = RegionText(model); if (t.length) [parts addObject:t]; }
        NSString *resolutionName = Pref(kResolution, YES) ? DYVideoResolutionNameText(model) : nil;
        NSString *frameRate = Pref(kFrameRate, YES) ? DYVideoFrameRateText(model) : nil;
        UIColor *customTextColor = DYPIColorFromHex(DYPIStoredTextColor());
        BOOL originalColorScheme = Pref(kOriginalColorScheme, NO);
        if (originalColorScheme) customTextColor = [UIColor colorWithWhite:1.0 alpha:0.8];
        UIColor *textColor = customTextColor ?: UIColor.whiteColor;
        UIColor *badgeTint = textColor;
        if (Pref(kBadgeColorSeparate, NO)) {
            badgeTint = DYPIColorFromHex(DYPIStoredColor(kBadgeColor)) ?: badgeTint;
        }
        if (originalColorScheme) badgeTint = [UIColor colorWithWhite:1.0 alpha:0.8];
        UIImage *badge = DYVideoBadgeImage(resolutionName, frameRate, badgeTint);
        if (!parts.count && !badge) { label.hidden = YES; return; }

        if (!label) {
            label = [UILabel new];
            label.numberOfLines = 1;
            label.lineBreakMode = NSLineBreakByClipping;
            label.adjustsFontSizeToFitWidth = YES;
            label.minimumScaleFactor = 0.75;
            label.userInteractionEnabled = NO;
            objc_setAssociatedObject(vc.view, kLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [vc.view addSubview:label];
        }

        // Anchor to the native timestamp plugin so the line stays exactly
        // where Douyin puts the publish time; fall back to below the author
        // name, then to a bottom-left position above the progress bar.
        UIView *timestampView = DYPIPluginAnchorView(vc, @"AWEPlayInteractionStandardAuthorTimestampPlugin",
                                                     @[ @"timestampLabel", @"elementView", @"view", @"contentView" ]);
        UIFont *font = [UIFont systemFontOfSize:13];
        CGRect anchor = CGRectZero;
        if (timestampView && timestampView.superview) {
            anchor = [timestampView.superview convertRect:timestampView.frame toView:vc.view];
            if ([timestampView isKindOfClass:UILabel.class]) {
                font = ((UILabel *)timestampView).font ?: font;
                if (!customTextColor) textColor = ((UILabel *)timestampView).textColor ?: textColor;
                timestampView.hidden = YES;
            }
        }
        if (CGRectIsEmpty(anchor) || anchor.origin.y <= 0) {
            UIView *authorView = DYPIPluginAnchorView(vc, @"AWEPlayInteractionStandardAuthorNamePlugin",
                                                      @[ @"elementView", @"view", @"contentView" ]);
            if (authorView && authorView.superview) {
                CGRect authorFrame = [authorView.superview convertRect:authorView.frame toView:vc.view];
                anchor = CGRectMake(authorFrame.origin.x, CGRectGetMaxY(authorFrame) + 4,
                                    authorFrame.size.width, 18);
            }
        }
        if (CGRectIsEmpty(anchor) || anchor.origin.y <= 0) {
            CGFloat bottom = vc.view.bounds.size.height - vc.view.safeAreaInsets.bottom;
            anchor = CGRectMake(12, bottom - 96, vc.view.bounds.size.width - 24, 18);
        }
        label.font = font;
        label.frame = CGRectMake(anchor.origin.x, anchor.origin.y,
                                 vc.view.bounds.size.width - anchor.origin.x - 12,
                                 MAX(anchor.size.height, 18));

        NSMutableAttributedString *text = [[NSMutableAttributedString alloc]
            initWithString:[parts componentsJoinedByString:@" "]
                attributes:@{NSFontAttributeName: font,
                             NSForegroundColorAttributeName: textColor}];
        if (badge) {
            if (text.length) {
                [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
            }
            NSTextAttachment *attachment = [NSTextAttachment new];
            attachment.image = badge;
            attachment.bounds = CGRectMake(0, round((font.capHeight - badge.size.height) / 2.0),
                                           badge.size.width, badge.size.height);
            [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
        }
        label.attributedText = text;
        label.hidden = NO;
        [vc.view bringSubviewToFront:label];
        DYPILastVCUpdate = NSDate.date.timeIntervalSince1970;
    } @catch (NSException *exception) {
        NSLog(@"[DYPublishInfo] play interaction label error: %@", exception);
    }
}

static void (*DYPIOrigViewDidLayoutSubviews)(UIViewController *, SEL);
static void DYPIViewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (DYPIOrigViewDidLayoutSubviews) DYPIOrigViewDidLayoutSubviews(self, _cmd);
    DYPIUpdatePlayInteractionLabel(self);
}

%ctor {
    @autoreleasepool {
        %init;
        if (!NSClassFromString(@"AWEPlayInteractionTimestampElement"))
            NSLog(@"[DYPublishInfo] playback timestamp element class not found");
        if (!NSClassFromString(@"AWESettingsViewModel"))
            NSLog(@"[DYPublishInfo] settings view model class not found");
        Class playVC = NSClassFromString(@"AWEPlayInteractionViewController");
        if (playVC) {
            MSHookMessageEx(playVC, @selector(viewDidLayoutSubviews),
                            (IMP)DYPIViewDidLayoutSubviews,
                            (IMP *)&DYPIOrigViewDidLayoutSubviews);
        } else {
            NSLog(@"[DYPublishInfo] play interaction view controller class not found");
        }
    }
}
