// 新版长按面板（移植自 DYYY）：启用新版长按面板、长按面板玻璃效果、长按面板深色模式。
#import "DYEnhancementsInternal.h"
#import "DY778Core.h"

static NSUInteger DYEnhModernLongPressPanelStyleMode(void) {
    BOOL forceBlur = DYEnhanceLongPressPanelBlurOn();
    BOOL forceDark = DYEnhanceLongPressPanelDarkOn();
    // 同时开启：深色玻璃样式；同时关闭：跟随系统深浅色。
    if (forceBlur && forceDark) return 1;
    if (!forceBlur && !forceDark) {
        return DY778InterfaceStyle() == UIUserInterfaceStyleDark ? 1 : 2;
    }
    // 只开启其中一项时固定为深色玻璃样式，避免返回未定义值。
    return 1;
}

%group DYEnhLongPressHooks
%hook AWELongPressPanelDataManager
+ (BOOL)enableModernLongPressPanelConfigWithSceneIdentifier:(id)identifier {
    return DYEnhanceModernLongPressPanelOn();
}
%end
%hook AWELongPressPanelABSettings
+ (NSUInteger)modernLongPressPanelStyleMode {
    if (!DYEnhanceModernLongPressPanelOn()) return %orig;
    return DYEnhModernLongPressPanelStyleMode();
}
%end
%hook AWEModernLongPressPanelUIConfig
+ (NSUInteger)modernLongPressPanelStyleMode {
    if (!DYEnhanceModernLongPressPanelOn()) return %orig;
    return DYEnhModernLongPressPanelStyleMode();
}
%end
%end

%ctor {
    if (NSClassFromString(@"AWELongPressPanelDataManager") &&
        NSClassFromString(@"AWELongPressPanelABSettings") &&
        NSClassFromString(@"AWEModernLongPressPanelUIConfig")) {
        %init(DYEnhLongPressHooks);
    }
}
