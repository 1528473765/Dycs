// DYPlaybackClean.h — 播放页精简（移植自 DYKiller）：播放页元素的显示 / 隐藏 / 移除。
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

void DYPlaybackCleanApplyStack(UIView *stack);
void DYPlaybackCleanRefresh(void);
UIViewController *DYCreatePlaybackCleanSettingsController(void);

#ifdef __cplusplus
}
#endif
