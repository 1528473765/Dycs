// 直播信息模块所需的悬浮入口接口桩（当前未移植悬浮入口/直播工具）。
#import <UIKit/UIKit.h>
#import "DY778Core.h"

FOUNDATION_EXPORT BOOL DY778LiveClockIsCollected(void);
FOUNDATION_EXPORT void DY778LiveEntriesClockReady(void);
FOUNDATION_EXPORT void DY778LiveEntriesUpdateClock(UIViewController *host, NSString *roomID, NSString *digits);
FOUNDATION_EXPORT BOOL DY778LiveEntriesMenuVisible(UIViewController *host);
