// 直播信息最小移植：未移植悬浮入口、直播工具与直播身份，提供安全桩。
#import "DY778LiveEntries.h"
#import "DY778LiveTools.h"
#import "DY778LiveIdentity.h"
#import "DY778LiveGuest.h"

BOOL DY778LiveClockIsCollected(void) { return NO; }
void DY778LiveEntriesClockReady(void) {}
void DY778LiveEntriesUpdateClock(UIViewController *host, NSString *roomID, NSString *digits) {
    (void)host; (void)roomID; (void)digits;
}
BOOL DY778LiveEntriesMenuVisible(UIViewController *host) { (void)host; return NO; }
BOOL DY778LiveToolsOwnerIsCurrent(UIViewController *owner, NSString *roomID) {
    (void)owner; (void)roomID; return YES;
}
BOOL DY778LiveIdentityGuestForRoom(NSString *roomID) { (void)roomID; return NO; }
BOOL DY778LiveIdentitySetNextRoomGuest(NSString *roomID, BOOL guest) {
    (void)roomID; (void)guest; return NO;
}
NSString *DY778LiveGuestConfigurationProblem(void) { return nil; }
