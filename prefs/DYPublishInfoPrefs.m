#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <CoreFoundation/CoreFoundation.h>

@interface DYPublishInfoPrefs : PSListController
@end

static NSString * const kDYPrefsDomain = @"com.dy.publishinfo";
static NSString * const kDYPrefsPath = @"/var/mobile/Library/Preferences/com.dy.publishinfo.plist";

@implementation DYPublishInfoPrefs

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"DYPublishInfo";
    if (@available(iOS 13.0, *)) {
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
        self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    }
}

- (PSSpecifier *)dyToggle:(NSString *)title key:(NSString *)key defaultValue:(BOOL)defaultValue footer:(NSString *)footer {
    PSSpecifier *specifier = [PSSpecifier preferenceSpecifierNamed:title
        target:self
        set:@selector(setPreferenceValue:specifier:)
        get:@selector(readPreferenceValue:)
        detail:nil
        cell:PSSwitchCell
        edit:nil];
    [specifier setProperty:key forKey:@"key"];
    [specifier setProperty:kDYPrefsDomain forKey:@"defaults"];
    [specifier setProperty:@(defaultValue) forKey:@"default"];
    if (footer.length) [specifier setProperty:footer forKey:@"footerText"];
    return specifier;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [NSMutableArray array];

        [items addObject:[PSSpecifier groupSpecifierWithName:@"作品信息（仅视频播放页面）"]];
        [items addObject:[self dyToggle:@"显示具体发布时间"
            key:@"DYPI_ShowExactTime" defaultValue:YES footer:@"显示作品的完整发布时间。"]];
        [items addObject:[self dyToggle:@"显示作品相对发布时间"
            key:@"DYPI_ShowRelativeTime" defaultValue:YES footer:@"按分钟、小时、天数显示距离发布时间的时间。"]];
        [items addObject:[self dyToggle:@"显示发布地区"
            key:@"DYPI_ShowRegion" defaultValue:YES footer:@"显示作品发布地区。"]];

        [items addObject:[PSSpecifier groupSpecifierWithName:@"智能视频进度条"]];
        [items addObject:[self dyToggle:@"智能进度条（默认开启）"
            key:@"DYPI_SmartProgress" defaultValue:YES footer:@"开启后：视频时长超过 30 秒时强制常显；30 秒及以下自动隐藏未播放轨道。"]];
        [items addObject:[self dyToggle:@"只显示已播时间"
            key:@"DYPI_PlayedOnly" defaultValue:NO footer:@"独立开关：隐藏进度条中尚未播放的部分。"]];
        [items addObject:[self dyToggle:@"显示视频时长"
            key:@"DYPI_ShowVideoDuration" defaultValue:NO footer:@"开启后显示当前播放时间和视频总时长。"]];
        [items addObject:[self dyToggle:@"进度条常显"
            key:@"DYPI_AlwaysShowProgressBar" defaultValue:NO footer:@"独立强制常显开关，不依赖智能进度条。"]];

        PSSpecifier *style = [PSSpecifier preferenceSpecifierNamed:@"时长显示位置"
            target:self
            set:@selector(setPreferenceValue:specifier:)
            get:@selector(readPreferenceValue:)
            detail:nil
            cell:PSSegmentCell
            edit:nil];
        [style setProperty:@"DYPI_VideoDurationStyle" forKey:@"key"];
        [style setProperty:kDYPrefsDomain forKey:@"defaults"];
        [style setProperty:@1 forKey:@"default"];
        [style setProperty:@[@0, @1, @2, @3, @4, @5] forKey:@"values"];
        [style setProperty:@[@"关闭", @"两端", @"右端上方", @"右端下方", @"两端上方", @"两端下方"] forKey:@"titles"];
        [style setProperty:@"选择当前时间和总时长的显示位置；需先开启“显示视频时长”。" forKey:@"footerText"];
        [items addObject:style];

        _specifiers = [items copy];
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:kDYPrefsPath];
    id value = prefs[specifier.properties[@"key"]];
    return value ?: specifier.properties[@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithContentsOfFile:kDYPrefsPath];
    if (!prefs) prefs = [NSMutableDictionary dictionary];
    prefs[specifier.properties[@"key"]] = value;
    [prefs writeToFile:kDYPrefsPath atomically:YES];
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDYPrefsDomain);
}

@end
