
#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <CoreFoundation/CoreFoundation.h>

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

        // 独立分组，确保新开关在设置列表中清晰可见。
        [a addObject:[PSSpecifier groupSpecifierWithName:@"短视频进度条"]];
        [a addObject:toggle(@"低于30秒只显示已播放进度",
                            @"DYPI_ShowShortVideoPlayedProgress",
                            @"开启后，时长低于30秒的视频只显示红色已播放部分，不显示灰色未播放轨道；关闭后恢复原生进度条。")];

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
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.dy.publishinfo/preferences.changed"), NULL, NULL, YES);
}

@end
