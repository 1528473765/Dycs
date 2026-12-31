// 功能增强：移植自 DYKiller 的视频全屏、进度条常显、进度条只显示已播段与视频时长显示。
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const DYEnhanceVideoFullscreenKey;
FOUNDATION_EXPORT NSString *const DYEnhanceProgressAlwaysVisibleKey;
FOUNDATION_EXPORT NSString *const DYEnhanceProgressPlayedOnlyKey;
FOUNDATION_EXPORT NSString *const DYEnhanceProgressTimeStyleKey;
FOUNDATION_EXPORT NSString *const DYEnhanceModernLongPressPanelKey;
FOUNDATION_EXPORT NSString *const DYEnhanceLongPressPanelBlurKey;
FOUNDATION_EXPORT NSString *const DYEnhanceLongPressPanelDarkKey;
FOUNDATION_EXPORT NSString *const DYEnhanceOriginalPlaybackKey;
FOUNDATION_EXPORT NSString *const DYEnhanceOriginalParsePlaybackKey;

FOUNDATION_EXPORT BOOL DYEnhanceVideoFullscreenOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceProgressAlwaysVisibleOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceProgressPlayedOnlyOn(void);
FOUNDATION_EXPORT NSInteger DYEnhanceProgressTimeStyle(void);
FOUNDATION_EXPORT BOOL DYEnhanceModernLongPressPanelOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceLongPressPanelBlurOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceLongPressPanelDarkOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceOriginalPlaybackOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceOriginalParsePlaybackOn(void);
FOUNDATION_EXPORT void DYEnhancementsRefresh(void);

FOUNDATION_EXPORT UIViewController *DYCreateEnhancementsSettingsController(void);
