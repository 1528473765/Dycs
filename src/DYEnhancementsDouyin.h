// 功能增强模块用到的抖音私有类最小声明（移植自 DYKiller）。
#import <UIKit/UIKit.h>

@interface AWEElementStackView : UIStackView
@end
@interface AWEVideoModel : NSObject
@property (nonatomic, strong) NSNumber *width;
@property (nonatomic, strong) NSNumber *height;
@end
@interface AWEAwemeModel : NSObject
@property (nonatomic, strong) AWEVideoModel *video;
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, assign) long long awemeType;
@end

@interface AWEDPlayerViewController_Merge : UIViewController
@property (nonatomic, strong) AWEAwemeModel *model;
@property (nonatomic, assign) BOOL hasInlandscape;
@property (nonatomic, strong) UIView *gradientBackgroundView;
@property (nonatomic, copy) NSString *referString;
- (BOOL)isInLandscapeFeedStatus;
- (void)videoDidShrink;
@end

@interface AWEPlayVideoViewController : UIViewController
@property (nonatomic, strong) UIView *playerBackgroundView;
- (UIView *)getPlayerBackgroundView;
- (void)updatePlayerBackgroundViewIfNeededWhenLandscape:(BOOL)landscape fromHomepageHot:(BOOL)fromHomepageHot;
@end

@interface AWEPlayInteractionViewController : UIViewController
@property (nonatomic, readonly, strong) UIView *bottomContainerView;
- (BOOL)isCommentVCShowing;
- (BOOL)pureMode;
- (void)setPureMode:(BOOL)pureMode;
@end

@interface AWEDPlayerProgressContainerView : UIView
@end
@interface AWEFeedProgressSlider : UIView
@property (nonatomic, weak) id progressSliderDelegate;
@property (nonatomic, strong) UIView *sliderRightView;
@end
@interface AWEDProgressChapterContainer : NSObject
- (AWEFeedProgressSlider *)progressSlider;
- (double)progressWidth;
- (BOOL)shouldFollowSliderWidthForChapterPoints;
- (BOOL)isChapterStyle;
- (void)progressTimingViewDidLayoutSubviews;
@end
@interface AWEArchEventDataController : NSObject
- (id)sharedDataOfID:(id)dataID;
@end
@interface AWEDProgressCoreDataID : NSObject
+ (id)progressStatusVideoDuration;
@end
@interface AWEDProgressLayoutFeedStrategy : NSObject
- (AWEArchEventDataController *)edc;
- (double)posAdjustY;
- (double)progressSliderLeftRightArea;
@end
@class AWEDProgressStateChangeContainer;
@interface AWEDProgressCoreContainer : NSObject
- (AWEFeedProgressSlider *)progressSlider;
- (AWEDProgressChapterContainer *)chapterContainer;
- (AWEDProgressStateChangeContainer *)stateChangeContainer;
- (AWEArchEventDataController *)edc;
- (double)videoDuration;
- (double)lastProgressDuration;
- (BOOL)shouldTransparentProgressSliderOnStableState;
- (void)updateProgressSliderWithTime:(double)time totalDuration:(double)duration;
- (void)setProgressState:(long long)state;
@end
@interface AWEDProgressHidePluginContainer : NSObject
- (BOOL)shouldTransparentProgressSliderOnStableState;
@end
@interface AWEDProgressFeedContainer : NSObject
- (UIView *)progressSliderUnderView;
@end
@interface AWEDProgressStateChangeContainer : NSObject
- (long long)currentState;
- (AWEFeedProgressSlider *)progressSlider;
- (BOOL)shouldTransparentProgressSliderOnStableState;
- (void)reapplyCurrentStateAppearance;
- (UIView *)progressSliderUnderView;
- (void)updateProgressSliderUnderView;
@end

@interface AWEAwemeDetailTableView : UITableView
@end
@interface AWEFeedDataSafeTableView : UITableView
@end
@interface AWEFeedTableView : AWEFeedDataSafeTableView
@end
@interface AWEFeedTableViewController : UIViewController
@property (nonatomic, strong) AWEFeedTableView *tableView;
@end
@interface AWEAwemeDetailTableViewController : UIViewController
@property (nonatomic, strong) AWEAwemeDetailTableView *tableView;
- (void)setupDetailTableView;
- (id)liveCardLayoutController;
- (double)fixedCellHeight;
- (double)cellHeightAtIndex:(long long)index;
- (double)contentOffsetYForCellAtIndex:(long long)index;
- (void)adjustTableViewHeightForTargetIndex:(long long)index;
@end
@interface AWELivePostWorkLiveCardLayoutController : NSObject
- (id)dataLayer;
@end
@interface AWELivePostWorkLiveCardLayoutDataLayer : NSObject
- (double)normalHeight;
@end
@interface AWEDetailFeedPageInfoData : NSObject
@property (nonatomic, weak) AWEAwemeDetailTableViewController *tmp_containerVC;
@end
@interface AWEDetailFeedListContainer : NSObject
@property (nonatomic, strong) AWEAwemeDetailTableView *tableView;
@property (nonatomic, strong) AWEDetailFeedPageInfoData *pageInfo;
- (double)heightForRowAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface AWENormalModeTabBar : UITabBar
@end

@interface AFDPureModePageContainerViewController : UIViewController
- (CGRect)getPureModeContainerFrame;
@end
@interface AFDFastSpeedView : UIView
@property (nonatomic, strong) UIView *bottomBlackView;
@property (nonatomic, strong) UIView *bottomBackGroundView;
@property (nonatomic, strong) UIView *foldableBottomTextBackgroundView;
@end
@interface AFDRoundRectangleBoxView : UIView
@property (nonatomic, strong) UIVisualEffectView *blurView;
@end
@interface AFDRoundRectangleButton : UIButton
@end

@interface AWECommentInputBackgroundView : UIView
@end
@interface AWEAwemeDetailBottomBarCoordinator : NSObject
@property (nonatomic, weak) UIView *bottomBarBackgroundView;
- (void)updateBottomBarBackgroundViewWithBottomBarView:(UIView *)bottomBarView;
@end
@interface AWEIMFeedVideoQuickReplayInputViewController : UIViewController
@end
