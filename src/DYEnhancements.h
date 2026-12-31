// 功能增强：移植自 DYKiller 的视频全屏、进度条常显、进度条只显示已播段与视频时长显示。
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT NSString *const DYEnhanceVideoFullscreenKey;
FOUNDATION_EXPORT NSString *const DYEnhanceProgressAlwaysVisibleKey;
FOUNDATION_EXPORT NSString *const DYEnhanceProgressPlayedOnlyKey;
FOUNDATION_EXPORT NSString *const DYEnhanceProgressTimeStyleKey;

FOUNDATION_EXPORT BOOL DYEnhanceVideoFullscreenOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceProgressAlwaysVisibleOn(void);
FOUNDATION_EXPORT BOOL DYEnhanceProgressPlayedOnlyOn(void);
FOUNDATION_EXPORT NSInteger DYEnhanceProgressTimeStyle(void);
FOUNDATION_EXPORT void DYEnhancementsRefresh(void);

FOUNDATION_EXPORT UIViewController *DYCreateEnhancementsSettingsController(void);
