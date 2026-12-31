// 功能增强页：视频全屏、进度条常显、进度条只显示已播段与显示视频时长。
#import "DYEnhancements.h"
#import "DYPlaybackClean.h"
#import "DYNativeSettings.h"
#import "DY778Core.h"

NSString *const DYEnhanceVideoFullscreenKey = @"enhance.videoFullscreen";
NSString *const DYEnhanceProgressAlwaysVisibleKey = @"enhance.progressAlwaysVisible";
NSString *const DYEnhanceProgressPlayedOnlyKey = @"enhance.progressPlayedOnly";
NSString *const DYEnhanceProgressTimeStyleKey = @"enhance.progressTimeStyle";
NSString *const DYEnhanceModernLongPressPanelKey = @"enhance.modernLongPressPanel";
NSString *const DYEnhanceLongPressPanelBlurKey = @"enhance.longPressPanelBlur";
NSString *const DYEnhanceLongPressPanelDarkKey = @"enhance.longPressPanelDark";
NSString *const DYEnhanceOriginalPlaybackKey = @"enhance.originalPlayback";
NSString *const DYEnhanceOriginalParsePlaybackKey = @"enhance.originalParsePlayback";

BOOL DYEnhanceVideoFullscreenOn(void) { return DY778Bool(DYEnhanceVideoFullscreenKey); }
BOOL DYEnhanceProgressAlwaysVisibleOn(void) { return DY778Bool(DYEnhanceProgressAlwaysVisibleKey); }
BOOL DYEnhanceProgressPlayedOnlyOn(void) { return DY778Bool(DYEnhanceProgressPlayedOnlyKey); }
BOOL DYEnhanceModernLongPressPanelOn(void) { return DY778Bool(DYEnhanceModernLongPressPanelKey); }
BOOL DYEnhanceLongPressPanelBlurOn(void) { return DY778Bool(DYEnhanceLongPressPanelBlurKey); }
BOOL DYEnhanceLongPressPanelDarkOn(void) { return DY778Bool(DYEnhanceLongPressPanelDarkKey); }
BOOL DYEnhanceOriginalPlaybackOn(void) { return DY778Bool(DYEnhanceOriginalPlaybackKey); }
BOOL DYEnhanceOriginalParsePlaybackOn(void) { return DY778Bool(DYEnhanceOriginalParsePlaybackKey); }
NSInteger DYEnhanceProgressTimeStyle(void) {
    NSInteger value = (NSInteger)DY778Number(DYEnhanceProgressTimeStyleKey);
    return value > 0 && value <= 5 ? value : 0;
}

UIViewController *DYCreateEnhancementsSettingsController(void) {
    NSArray<NSDictionary *> *sections = @[
        @{@"title": @"界面精简",
          @"rows": @[
              @{@"kind": @"action", @"title": @"播放页精简", @"key": @"enhance.playbackClean", @"detail": @""}
          ]},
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
          ]},
        @{@"title": @"长按面板",
          @"footer": @"启用新版长按面板：强制启用抖音灰度测试的新版长按面板。长按面板玻璃效果、长按面板深色模式：开启任意一项后使用深色玻璃样式；两项都关闭时跟随系统深浅色。原画播放：在抖音原生视频长按菜单（新版/经典均支持）增加「原画播放」，直接换本地原画/最高码率源播放，会先定位回原播放进度再播，避免跳回第1秒。原画解析接口播放：新增长按面板独立入口，调用「作品解析」里已配置的接口地址（需以 url= 结尾）解析无水印/原画 MP4 直链并在原播放器内换源播放，每次点击实时解析避免链接过期；解析或播放失败会自动恢复原清晰度。",
          @"rows": @[
              @{@"kind": @"switch", @"title": @"启用新版长按面板", @"key": DYEnhanceModernLongPressPanelKey},
              @{@"kind": @"switch", @"title": @"长按面板玻璃效果", @"key": DYEnhanceLongPressPanelBlurKey},
              @{@"kind": @"switch", @"title": @"长按面板深色模式", @"key": DYEnhanceLongPressPanelDarkKey},
              @{@"kind": @"switch", @"title": @"原画播放", @"key": DYEnhanceOriginalPlaybackKey},
              @{@"kind": @"switch", @"title": @"原画解析接口播放", @"key": DYEnhanceOriginalParsePlaybackKey}
          ]}
    ];
    return DYNativeSettingsCreatePage(@"功能增强", sections, ^(NSString *key, UIViewController *presenter) {
        if ([key isEqualToString:@"enhance.playbackClean"]) {
            UIViewController *page = DYCreatePlaybackCleanSettingsController();
            if (!page) return;
            if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
            else [presenter presentViewController:page animated:YES completion:nil];
        }
    }, ^(NSString *key) {
        if ([key hasPrefix:@"enhance."]) DYEnhancementsRefresh();
    });
}
