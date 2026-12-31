// 功能增强模块内部声明与视图还原工具。
#import <UIKit/UIKit.h>
#import "DYEnhancements.h"

#ifdef __cplusplus
extern "C" {
#endif
void DYEnhanceFade(UIView *view, CGFloat factor, CGSize outset);
void DYEnhanceClearBackground(UIView *view, BOOL clear);
void DYEnhanceSetTransform(UIView *view, CGAffineTransform delta);

void DYEnhanceProgressTimeLayoutContainer(UIView *container);
void DYEnhanceProgressTimeRefresh(void);
void DYEnhanceProgressUnderlineRefresh(void);
void DYEnhanceProgressUnderlineLayoutPureContainer(UIView *container);
void DYEnhancePlaybackOverlayRefresh(void);
void DYEnhancePlaybackOverlayLayoutProgress(UIView *container);
void DYEnhanceTabBarBackdropRefresh(void);
void DYEnhanceVideoRestore(void);
void DYEnhanceProgressAlwaysVisibleRefresh(void);
void DYEnhanceProgressPlayedOnlyRefresh(void);
#ifdef __cplusplus
}
#endif
