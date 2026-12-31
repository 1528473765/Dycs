// DYGlassTabBar.h — 悬浮玻璃底栏的可用性判定与刷新入口。

#ifndef DYGlassTabBar_h
#define DYGlassTabBar_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 当前系统是否具备液态玻璃 API（iOS 26.0+）。进程内只算一次。
BOOL DYGlassOSAvailable(void);

/// 按当前设置重跑一次挂载与几何。给设置页用：改完立刻生效，不必等抖音下一次布局。
void DYGlassTabBarRefresh(void);

/// 液态玻璃底栏整体上下调节的取值范围（pt，0 为抖音默认位置，负数下移/压低、正数上移/增高）。
extern const CGFloat DYGlassTabBarHeightDeltaMinimum;
extern const CGFloat DYGlassTabBarHeightDeltaMaximum;

#ifdef __cplusplus
}
#endif

#endif /* DYGlassTabBar_h */
