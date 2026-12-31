// DYNativeSettings.h — 使用抖音原生设置页（AWESettingBaseViewController）构建 Dycs 设置界面。
// 与 DYKiller 的设置页保持相同的卡片样式、背景配色与导航栏表现。
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (^DYNativeSettingsActionHandler)(NSString *key, UIViewController *presenter);
typedef void (^DYNativeSettingsChangeHandler)(NSString *key);

/// 由字典形式的 sections/rows（支持 switch / choice / range / action）创建原生设置页。
UIViewController *DYNativeSettingsCreatePage(NSString *title, NSArray<NSDictionary *> *sections,
                                             DYNativeSettingsActionHandler actionHandler,
                                             DYNativeSettingsChangeHandler changeHandler);

/// 由已经构建好的 AWESettingSectionModel 列表创建原生设置页。
UIViewController *DYNativeSettingsPageFromSections(NSString *title, NSArray *sections);

/// 原生设置项工厂。
id DYNativeSettingsMakeSwitch(NSString *identifier, NSString *title, BOOL isOn, void (^onChange)(BOOL isOn));
id DYNativeSettingsMakeAction(NSString *identifier, NSString *title, NSString *detail, void (^onTap)(UIViewController *presenter));
id DYNativeSettingsMakeChoice(NSString *identifier, NSString *title, NSArray<NSString *> *labels, NSInteger currentIndex, void (^onSelect)(NSInteger index));
id DYNativeSettingsMakeSection(NSString *header, NSString *footer, NSArray *items);

/// 刷新原生设置页上的行（更新 detail 后调用）。
void DYNativeSettingsRefreshPage(UIViewController *page);

/// 当前原生设置页的卡片配色（供自定义弹出页使用）。
UIUserInterfaceStyle DYNativeSettingsThemeStyle(void);

#ifdef __cplusplus
}
#endif
