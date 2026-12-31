// DYGlassTabBarIcons.h — 底栏图标出图：按抖音 tabID 取图，模板图与烤色图按尺寸缓存。

#ifndef DYGlassTabBarIcons_h
#define DYGlassTabBarIcons_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 该 tabID 是否有设计好的图标（首页、朋友、商城、消息、我）。
BOOL DYGlassTabBarHasIcon(NSString *tabID);

/// tab 图标模板图：selected 为实心，否则为线框。表外 tabID 返回 nil。只在主线程调用。
UIImage *DYGlassTabBarIconTemplate(NSString *tabID, BOOL selected, CGFloat side);

/// 实心照相机模板图（拍摄按钮「新图标」，也是「新双色图标」的机身层）。
UIImage *DYGlassTabBarCameraTemplate(CGFloat side);

/// 双色照相机的青红彩色层，叠在机身层下面。
UIImage *DYGlassTabBarCameraAccent(CGFloat side);

/// 非透明像素的包围盒，单位为像素（CGImage 坐标，原点在左上）；没有位图或整张透明时为 CGRectNull。
CGRect DYGlassImageOpaquePixelRect(UIImage *image);

#ifdef __cplusplus
}
#endif

#endif /* DYGlassTabBarIcons_h */
