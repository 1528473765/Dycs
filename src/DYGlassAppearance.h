// DYGlassAppearance.h — 液态玻璃底栏与外观定制取值：底栏样式、拍摄按钮，玻璃底栏与原生底栏共用。

#ifndef DYGlassAppearance_h
#define DYGlassAppearance_h

#import <UIKit/UIKit.h>
#import "DYGlassTabBar.h"

typedef NS_ENUM(NSInteger, DYGlassTabBarStyle) {
    DYGlassTabBarStyleDefault = 0,
    DYGlassTabBarStyleIcon = 1,
    DYGlassTabBarStyleIconText = 2,
};

typedef NS_ENUM(NSInteger, DYGlassPlusStyle) {
    DYGlassPlusStyleDefault = 0,
    DYGlassPlusStyleCamera = 1,
    DYGlassPlusStyleBrand = 2,
    DYGlassPlusStyleCustom = 3,
};

/// 悬浮玻璃底栏总开关与清透档。
FOUNDATION_EXPORT NSString *const DYGlassTabBarKey;
FOUNDATION_EXPORT NSString *const DYGlassTabBarClearKey;
/// 液态玻璃底栏高度调节（pt 整数增量）：0 为抖音默认高度，负数压低、正数增高。
FOUNDATION_EXPORT NSString *const DYGlassTabBarHeightKey;
/// 底栏样式（整数）：0 默认 / 1 单图标 / 2 图标 + 文字。
FOUNDATION_EXPORT NSString *const DYGlassTabBarStyleKey;
/// 拍摄按钮（整数）：0 默认 / 1 新图标 / 2 新双色图标 / 3 自定义图片。
FOUNDATION_EXPORT NSString *const DYGlassPlusStyleKey;

#ifdef __cplusplus
extern "C" {
#endif

/// 底栏样式；越界按默认。
DYGlassTabBarStyle DYGlassTabBarStyleCurrent(void);

/// 拍摄按钮实际生效的样式：选了「自定义图片」但还没有图片时按默认。只在主线程调用。
DYGlassPlusStyle DYGlassPlusStyleCurrent(void);

/// 抖音底栏按钮的 tabID（如 homepage_profile）；映射表不可用或无法识别时返回 nil。
NSString *DYGlassTabBarButtonTabID(id button);

/// 立即按当前设置重排底栏图标与拍摄按钮（玻璃底栏与原生底栏都会跟上）。
void DYGlassTabBarAppearanceRefresh(void);

/// 用户设置的拍摄图标；未设置时为 nil。圆形 alpha 已烘进图内，取到即可直接显示。
UIImage *DYGlassPlusIconCustom(void);

/// 拍摄图标设置行的状态文字：「已自定义」/「抖音默认」。
NSString *DYGlassPlusIconDetail(void);

/// 走相册选图 → 圆形裁剪 → 写盘；completion 只在写盘成功后以 YES 调用，取消或失败为 NO。
void DYGlassPlusIconPick(UIViewController *presenter, void (^completion)(BOOL picked));

/// 拍摄图标更换弹窗（预览 + 清除 / 选择 / 取消）；图片变更后回调 changed。
void DYGlassPlusIconShowDialog(UIViewController *presenter, void (^changed)(void));

#ifdef __cplusplus
}
#endif

#endif /* DYGlassAppearance_h */
