// 直播信息模块所需的直播身份接口桩（当前未移植直播身份/游客进入）。
#import <UIKit/UIKit.h>

FOUNDATION_EXPORT BOOL DY778LiveIdentityGuestForRoom(NSString *roomID);
FOUNDATION_EXPORT BOOL DY778LiveIdentitySetNextRoomGuest(NSString *roomID, BOOL guest);
