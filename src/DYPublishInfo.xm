#import "DKPublishRegion.h"
#import "DYLiveOverlayManager.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import <CoreFoundation/CoreFoundation.h>

// MARK: - Preferences
static NSString * const kTime = @"DYPI_ShowExactTime";
static NSString * const kRelative = @"DYPI_ShowRelativeTime";
static NSString * const kRegion = @"DYPI_ShowRegion";
static NSString * const kTextColor = @"DYPI_PublishTextColor";
static NSString * const kLiveViewerMode = @"DYPI_LiveViewerMode";
static NSString * const kLiveDurationMode = @"DYPI_LiveDurationMode";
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

// Three-state live pill modes: 0 = off, 1 = standard liquid, 2 = clear liquid.
static NSInteger PrefInt(NSString *key, NSInteger fallback) {
    if (key.length == 0) return fallback;
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key, kDYPISettingsDomain);
    if (!value) return fallback;
    NSInteger result = fallback;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        result = [(__bridge NSNumber *)value integerValue];
    } else if ([(__bridge id)value respondsToSelector:@selector(integerValue)]) {
        result = [(__bridge id)value integerValue];
    }
    CFRelease(value);
    return result;
}
static void DYPIWritePrefInt(NSString *key, NSInteger value) {
    if (key.length == 0) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)@(value), kDYPISettingsDomain);
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}

// One shared text color for exact time, relative time and publish region.
static NSString *DYPIStoredTextColor(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)kTextColor, kDYPISettingsDomain);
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
static void DYPIWriteTextColor(NSString *hex) {
    CFPreferencesSetAppValue((__bridge CFStringRef)kTextColor, hex ? (__bridge CFStringRef)hex : NULL, kDYPISettingsDomain);
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}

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
    [self.tableView reloadData];
}
- (void)dypi_douyinThemeDidChange:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self dypi_updateAppearance];
    });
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
    // Re-read the actual Douyin theme whenever the page is shown.
    [self dypi_updateAppearance];
    CFPreferencesAppSynchronize(kDYPISettingsDomain);
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 7; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *titles = @[
        @"显示具体发布时间", @"显示作品几天前发布", @"显示发布地区",
        @"直播外液态显示实时人数", @"直播外液态显示已开播时长",
        @"修改文字颜色", @"恢复默认颜色"
    ];
    NSString *reuseID;
    if (indexPath.row < 3) reuseID = @"DYPISettingSwitchCell";
    else if (indexPath.row < 5) reuseID = @"DYPISettingSegmentCell";
    else reuseID = @"DYPISettingColorCell";

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseID];
    cell.textLabel.text = titles[indexPath.row];
    cell.detailTextLabel.text = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;

    if (indexPath.row < 3) {
        NSArray *keys = @[kTime, kRelative, kRegion];
        UISwitch *toggle = [UISwitch new];
        toggle.on = Pref(keys[indexPath.row], YES);
        toggle.tag = indexPath.row;
        [toggle addTarget:self action:@selector(dypi_switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.row < 5) {
        NSArray *keys = @[kLiveViewerMode, kLiveDurationMode];
        UISegmentedControl *segment = [[UISegmentedControl alloc] initWithItems:@[@"关", @"标准", @"清透"]];
        segment.selectedSegmentIndex = PrefInt(keys[indexPath.row - 3], 0);
        segment.tag = indexPath.row - 3;
        [segment addTarget:self action:@selector(dypi_segmentChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = segment;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        if (indexPath.row == 5) {
            cell.detailTextLabel.text = DYPIStoredTextColor() ?: @"默认";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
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
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 5) {
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.delegate = self;
        picker.supportsAlpha = NO;
        picker.selectedColor = DYPIColorFromHex(DYPIStoredTextColor()) ?: UIColor.labelColor;
        if (@available(iOS 13.0, *)) picker.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
        [self presentViewController:picker animated:YES completion:^{ picker.presentationController.delegate = self; }];
    } else if (indexPath.row == 6) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"恢复默认颜色？"
            message:@"将清除自定义颜色，恢复抖音原本的文字颜色。" preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
            DYPIWriteTextColor(nil);
            [self.tableView reloadData];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    DYPIWriteTextColor(DYPIHexFromColor(viewController.selectedColor));
    [self.tableView reloadData];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    UIColorPickerViewController *picker = (UIColorPickerViewController *)presentationController.presentedViewController;
    if ([picker isKindOfClass:UIColorPickerViewController.class]) {
        DYPIWriteTextColor(DYPIHexFromColor(picker.selectedColor));
        [self.tableView reloadData];
    }
}
- (void)dypi_switchChanged:(UISwitch *)sender {
    NSArray *keys = @[kTime, kRelative, kRegion];
    if (sender.tag >= 0 && sender.tag < (NSInteger)keys.count) {
        DYPIWritePref(keys[sender.tag], sender.isOn);
    }
}
- (void)dypi_segmentChanged:(UISegmentedControl *)sender {
    NSArray *keys = @[kLiveViewerMode, kLiveDurationMode];
    if (sender.tag >= 0 && sender.tag < (NSInteger)keys.count) {
        DYPIWritePrefInt(keys[sender.tag], sender.selectedSegmentIndex);
    }
}
@end

static UIViewController *DYPICreateSettingsController(UIViewController *hostController) {
    // Keep the reliable UIKit table (so all switches render), but inherit the
    // real colors from Douyin's current settings screen, including app-only dark mode.
    return [[DYPISettingsViewController alloc] initWithHostController:hostController];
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
    if (Pref(kTime, YES) || Pref(kRelative, YES) || Pref(kRegion, YES)) return YES;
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
        if (parts.count) {
            label.text = [parts componentsJoinedByString:@" "];
            UIColor *customTextColor = DYPIColorFromHex(DYPIStoredTextColor());
            if (customTextColor) label.textColor = customTextColor;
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

// MARK: - Live overlay: attach on appear, detach on disappear (version-tolerant)
static IMP DYOrigVCAppear;
static IMP DYOrigVCDisappear;

static void DYVCAppearIMP(id self, SEL _cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))DYOrigVCAppear)(self, _cmd, animated);
    @try {
        [DYLiveOverlayManager.sharedManager attachIfLiveToViewController:(UIViewController *)self];
    } @catch (NSException *exception) {
        NSLog(@"[DYPublishInfo] live overlay appear error: %@", exception);
    }
}

static void DYVCDisappearIMP(id self, SEL _cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))DYOrigVCDisappear)(self, _cmd, animated);
    @try {
        [DYLiveOverlayManager.sharedManager handleViewControllerDidDisappear:(UIViewController *)self];
    } @catch (NSException *exception) {
        NSLog(@"[DYPublishInfo] live overlay disappear error: %@", exception);
    }
}

// Preview VM (AWELiveNewPreStreamViewModel) update entry points, verified in
// AwemeCore 41.4.0: setRoom: / updateAwemeModel: / onEnterLiveRoom.
// Refresh immediately once the App's own signed/IM-updated room model lands,
// rather than waiting for the 1s poll.
static IMP DYOrigSetRoom;
static IMP DYOrigUpdateModel;
static IMP DYOrigOnEnter;

static void DYSetRoomTrampoline(id self, SEL _cmd, id room) {
    ((void (*)(id, SEL, id))DYOrigSetRoom)(self, _cmd, room);
    @try { [DYLiveOverlayManager.sharedManager refresh]; } @catch (__unused NSException *e) {}
}
static void DYUpdateModelTrampoline(id self, SEL _cmd, id model) {
    ((void (*)(id, SEL, id))DYOrigUpdateModel)(self, _cmd, model);
    @try { [DYLiveOverlayManager.sharedManager refresh]; } @catch (__unused NSException *e) {}
}
static void DYOnEnterTrampoline(id self, SEL _cmd) {
    ((void (*)(id, SEL))DYOrigOnEnter)(self, _cmd);
    @try { [DYLiveOverlayManager.sharedManager refresh]; } @catch (__unused NSException *e) {}
}

static void DYSwizzlePreviewViewModel(void) {
    Class vmClass = NSClassFromString(@"AWELiveNewPreStreamViewModel");
    if (!vmClass) return;

    SEL setRoom = @selector(setRoom:);
    Method setRoomMethod = class_getInstanceMethod(vmClass, setRoom);
    if (setRoomMethod) {
        DYOrigSetRoom = method_getImplementation(setRoomMethod);
        class_replaceMethod(vmClass, setRoom, (IMP)DYSetRoomTrampoline,
                            method_getTypeEncoding(setRoomMethod));
    }

    SEL updateModel = @selector(updateAwemeModel:);
    Method updateModelMethod = class_getInstanceMethod(vmClass, updateModel);
    if (updateModelMethod) {
        DYOrigUpdateModel = method_getImplementation(updateModelMethod);
        class_replaceMethod(vmClass, updateModel, (IMP)DYUpdateModelTrampoline,
                            method_getTypeEncoding(updateModelMethod));
    }

    SEL onEnter = @selector(onEnterLiveRoom);
    Method onEnterMethod = class_getInstanceMethod(vmClass, onEnter);
    if (onEnterMethod) {
        DYOrigOnEnter = method_getImplementation(onEnterMethod);
        class_replaceMethod(vmClass, onEnter, (IMP)DYOnEnterTrampoline,
                            method_getTypeEncoding(onEnterMethod));
    }
}

static void DYInstallLiveOverlayHooks(void) {
    Class vcClass = [UIViewController class];

    SEL appear = @selector(viewDidAppear:);
    Method appearMethod = class_getInstanceMethod(vcClass, appear);
    if (appearMethod) {
        DYOrigVCAppear = method_getImplementation(appearMethod);
        class_replaceMethod(vcClass, appear, (IMP)DYVCAppearIMP,
                            method_getTypeEncoding(appearMethod));
    }

    SEL disappear = @selector(viewDidDisappear:);
    Method disappearMethod = class_getInstanceMethod(vcClass, disappear);
    if (disappearMethod) {
        DYOrigVCDisappear = method_getImplementation(disappearMethod);
        class_replaceMethod(vcClass, disappear, (IMP)DYVCDisappearIMP,
                            method_getTypeEncoding(disappearMethod));
    }

    DYSwizzlePreviewViewModel();
}

%ctor {
    @autoreleasepool {
        %init;
        if (!NSClassFromString(@"AWEPlayInteractionTimestampElement"))
            NSLog(@"[DYPublishInfo] playback timestamp element class not found");
        if (!NSClassFromString(@"AWESettingsViewModel"))
            NSLog(@"[DYPublishInfo] settings view model class not found");
        DYInstallLiveOverlayHooks();
    }
}
