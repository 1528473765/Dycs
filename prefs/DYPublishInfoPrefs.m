
#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>

@interface DYPublishInfoPrefs : PSListController
@end

@implementation DYPublishInfoPrefs

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"DYPublishInfo";

    // Follow the appearance inherited from the host application.
    if (@available(iOS 13.0, *)) {
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    }

    [self updateAppearance];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];

    if (@available(iOS 13.0, *)) {
        if (previousTraitCollection == nil ||
            [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            [self updateAppearance];
        }
    }
}

- (void)updateAppearance {
    if (@available(iOS 13.0, *)) {
        // Dynamic system colors automatically resolve to light/dark variants.
        UIColor *backgroundColor = [UIColor systemGroupedBackgroundColor];

        self.view.backgroundColor = backgroundColor;
        self.tableView.backgroundColor = backgroundColor;

        // Keep the navigation bar in the same appearance as the preferences page.
        UINavigationBar *navigationBar = self.navigationController.navigationBar;
        if (navigationBar != nil) {
            UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
            [appearance configureWithDefaultBackground];
            appearance.backgroundColor = backgroundColor;
            appearance.titleTextAttributes = @{
                NSForegroundColorAttributeName: [UIColor labelColor]
            };
            appearance.largeTitleTextAttributes = @{
                NSForegroundColorAttributeName: [UIColor labelColor]
            };

            navigationBar.standardAppearance = appearance;
            navigationBar.scrollEdgeAppearance = appearance;
            navigationBar.compactAppearance = appearance;
            navigationBar.tintColor = [UIColor systemBlueColor];
        }

        // Reconfigure visible preference cells after an appearance change.
        [self.tableView reloadData];
    } else {
        // The deployment target is iOS 14+, so this branch is only defensive.
        self.view.backgroundColor = [UIColor systemGray6Color];
        self.tableView.backgroundColor = [UIColor systemGray6Color];
    }
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *a = [NSMutableArray array];

        PSSpecifier *(^toggle)(NSString *, NSString *, NSString *) =
        ^PSSpecifier *(NSString *title, NSString *key, NSString *desc) {

            PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:title
                target:self
                set:@selector(setPreferenceValue:specifier:)
                get:@selector(readPreferenceValue:)
                detail:nil
                cell:PSSwitchCell
                edit:nil];

            [s setProperty:key forKey:@"key"];
            [s setProperty:@"com.dy.publishinfo" forKey:@"defaults"];
            [s setProperty:@YES forKey:@"default"];
            [s setProperty:desc forKey:@"footerText"];

            return s;
        };

        [a addObject:[PSSpecifier groupSpecifierWithName:@"仅视频播放页面显示"]];

        [a addObject:toggle(@"显示具体发布时间",
                            @"DYPI_ShowExactTime",
                            @"格式：2026-12-16 13:35:24")];

        [a addObject:toggle(@"显示作品几天前发布",
                            @"DYPI_ShowRelativeTime",
                            @"超过30天按每30天显示一个月前")];

        [a addObject:toggle(@"显示发布地区",
                            @"DYPI_ShowRegion",
                            @"优先显示抖音返回的 IP 属地")];

        [a addObject:[PSSpecifier groupSpecifierWithName:@"智能视频进度条"]];
        [a addObject:toggle(@"智能进度条", @"DYPI_SmartProgress",
                            @"开启后播放时常显进度条；30 秒以上显示完整轨道，30 秒及以下只显示已播放部分。关闭后恢复抖音默认行为。")];
        [a addObject:toggle(@"短视频只显示已播放部分", @"DYPI_PlayedOnly",
                            @"仅对 30 秒及以下的视频隐藏未播放轨道；时长读取失败时保留完整轨道，避免长视频进度条消失。")];
        PSSpecifier *durationToggle = toggle(@"显示视频时长", @"DYPI_ShowVideoDuration",
                            @"参考 DYKiller，在进度条附近显示当前播放时间和视频总时长。");
        [durationToggle setProperty:@NO forKey:@"default"];
        [a addObject:durationToggle];

        PSSpecifier *style = [PSSpecifier preferenceSpecifierNamed:@"时长显示位置"
            target:self set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:)
            detail:nil cell:PSSegmentCell edit:nil];
        [style setProperty:@"DYPI_VideoDurationStyle" forKey:@"key"];
        [style setProperty:@"com.dy.publishinfo" forKey:@"defaults"];
        [style setProperty:@0 forKey:@"default"];
        [style setProperty:@[@0, @1, @2, @3, @4, @5] forKey:@"values"];
        [style setProperty:@[@"关闭", @"两端", @"右端上方", @"右端下方", @"两端上方", @"两端下方"] forKey:@"titles"];
        [style setProperty:@"选择视频时长文字的位置，布局方式参考 DYKiller。" forKey:@"footerText"];
        [a addObject:style];

        _specifiers = a;
    }

    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)s {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:
        @"/var/mobile/Library/Preferences/com.dy.publishinfo.plist"];

    return d[s.properties[@"key"]] ?: s.properties[@"default"];
}

- (void)setPreferenceValue:(id)v specifier:(PSSpecifier *)s {
    NSString *p = @"/var/mobile/Library/Preferences/com.dy.publishinfo.plist";

    NSMutableDictionary *d =
        [NSMutableDictionary dictionaryWithContentsOfFile:p] ?:
        [NSMutableDictionary dictionary];

    d[s.properties[@"key"]] = v;

    [d writeToFile:p atomically:YES];
}

@end
