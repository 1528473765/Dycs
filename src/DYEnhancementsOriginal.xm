// 原画播放（参考抖音优化的长按面板入口）：视频长按面板新增「原画播放」，点击后手动切换到最高码率（原画）源播放。
#import "DYEnhancementsInternal.h"
#import "DY778Core.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <math.h>

static char kDYOrigGroupMarkerKey;
static id DYOrigForcedVideoModel = nil;
static id DYOrigForcedBSModel = nil;

@class DYOrigPlayerController;
static void DYOrigPlayAweme(id aweme);
static void DYOrigDismissLongPressPanel(void);
static void DYOrigPresentFallback(NSString *urlString, double startTime);

#pragma mark - 基础工具

static id DYOrigCallObject(id obj, NSString *selectorName) {
    if (!obj || selectorName.length == 0) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, selector);
}

static id DYOrigReadValue(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try {
        if ([obj respondsToSelector:NSSelectorFromString(key)]) return [obj valueForKey:key];
    } @catch (NSException *exception) {
        (void)exception;
    }
    return nil;
}

static NSNumber *DYOrigNumberValue(id obj, NSString *key) {
    id value = DYOrigReadValue(obj, key);
    if ([value isKindOfClass:NSNumber.class]) return (NSNumber *)value;
    if ([value isKindOfClass:NSString.class]) return @([(NSString *)value doubleValue]);
    return nil;
}

static BOOL DYOrigSameBSModel(id a, id b) {
    if (!a || !b) return NO;
    if (a == b) return YES;
    NSString *ga = DYOrigReadValue(a, @"gearName");
    NSString *gb = DYOrigReadValue(b, @"gearName");
    if ([ga isKindOfClass:NSString.class] && [gb isKindOfClass:NSString.class] && [ga isEqualToString:gb]) {
        NSNumber *ba = DYOrigNumberValue(a, @"bitrate");
        NSNumber *bb = DYOrigNumberValue(b, @"bitrate");
        if (ba && bb && [ba isEqualToNumber:bb]) return YES;
    }
    return NO;
}

static void DYOrigAppendURLStrings(id value, NSMutableArray<NSString *> *urls) {
    if (!value || value == NSNull.null) return;
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length > 3 && ![urls containsObject:text]) [urls addObject:text];
        return;
    }
    if ([value isKindOfClass:NSURL.class]) {
        NSString *text = [(NSURL *)value absoluteString];
        if (text.length > 3 && ![urls containsObject:text]) [urls addObject:text];
        return;
    }
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value) DYOrigAppendURLStrings(item, urls);
        return;
    }
    for (NSString *name in @[@"originURLList", @"originUrlList", @"playURLList", @"urlList", @"URI", @"uri", @"playURL"]) {
        id nested = name.length ? DYOrigCallObject(value, name) : nil;
        if (nested) {
            NSUInteger before = urls.count;
            DYOrigAppendURLStrings(nested, urls);
            if (urls.count > before) return;
        }
    }
}

static NSArray<NSString *> *DYOrigURLStringsForModel(id model) {
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    if (!model) return urls;
    DYOrigAppendURLStrings(DYOrigCallObject(model, @"playURLList"), urls);
    if (urls.count == 0) DYOrigAppendURLStrings(DYOrigReadValue(model, @"playURLList"), urls);
    id playAddr = DYOrigReadValue(model, @"playAddr");
    if (playAddr && playAddr != NSNull.null) {
        DYOrigAppendURLStrings(DYOrigCallObject(playAddr, @"originURLList"), urls);
        if (urls.count == 0) DYOrigAppendURLStrings(DYOrigReadValue(playAddr, @"originURLList"), urls);
        if (urls.count == 0) DYOrigAppendURLStrings(DYOrigCallObject(playAddr, @"URI"), urls);
        if (urls.count == 0) DYOrigAppendURLStrings(DYOrigReadValue(playAddr, @"uri"), urls);
    }
    return urls;
}

static double DYOrigBSScore(id bs) {
    if (!bs) return 0;
    double score = 0;
    for (NSString *key in @[@"realBitrate", @"bitrate", @"videoBitrate"]) {
        NSNumber *number = DYOrigNumberValue(bs, key);
        if (number && number.doubleValue > score) score = number.doubleValue;
    }
    return score;
}

static id DYOrigBestBSModel(id videoModel) {
    if (!videoModel) return nil;
    Class bsClass = NSClassFromString(@"AWEVideoBSModel");
    id best = nil;
    double bestScore = -1;
    NSMutableArray *candidates = [NSMutableArray array];
    for (NSString *key in @[@"bitrateModels_origin", @"bitrateModels", @"manualBitrateModels"]) {
        id value = DYOrigReadValue(videoModel, key);
        if ([value isKindOfClass:NSArray.class]) [candidates addObjectsFromArray:(NSArray *)value];
    }
    for (id bs in candidates) {
        if (!bs || bs == NSNull.null) continue;
        if (bsClass && ![bs isKindOfClass:bsClass]) continue;
        if (DYOrigURLStringsForModel(bs).count == 0) continue;
        double score = DYOrigBSScore(bs);
        if (score > bestScore) {
            bestScore = score;
            best = bs;
        }
    }
    return best;
}

#pragma mark - 原画播放流程

static void DYOrigDismissLongPressPanel(void) {
    Class managerClass = NSClassFromString(@"AWELongPressPanelManager");
    if (!managerClass) return;
    id manager = DYOrigCallObject(managerClass, @"shareInstance");
    SEL selector = NSSelectorFromString(@"dismissWithAnimation:completion:");
    if (manager && [manager respondsToSelector:selector]) {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(manager, selector, YES, nil);
    }
}

static void DYOrigCollectControllers(UIViewController *controller, NSMutableArray<UIViewController *> *out) {
    if (!controller) return;
    [out addObject:controller];
    for (UIViewController *child in controller.childViewControllers) DYOrigCollectControllers(child, out);
}

static id DYOrigFindPlayVCForVideo(id videoModel) {
    Class playClass = NSClassFromString(@"AWEPlayVideoViewController");
    if (!playClass) return nil;
    NSMutableArray<UIViewController *> *controllers = [NSMutableArray array];
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (!window || window.hidden) continue;
        DYOrigCollectControllers(window.rootViewController, controllers);
    }
    id fallback = nil;
    for (UIViewController *controller in controllers) {
        if (![controller isKindOfClass:playClass]) continue;
        if (controller.isViewLoaded && controller.view.window == nil) continue;
        id vm = DYOrigReadValue(controller, @"videoModel");
        if (!vm) vm = DYOrigReadValue(controller, @"video");
        if (videoModel && vm == videoModel) return controller;
        if (!fallback) fallback = controller;
    }
    return fallback;
}

static void DYOrigPresentFallback(NSString *urlString, double startTime) {
    if (urlString.length == 0) return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = DY778TopController();
        if (!top) top = DY778ActiveWindow().rootViewController;
        if (!top) return;
        if ([top isKindOfClass:[DYOrigPlayerController class]]) return;
        if (top.isBeingDismissed && top.presentingViewController) top = top.presentingViewController;
        DYOrigPlayerController *player = [[DYOrigPlayerController alloc] initWithURL:url startTime:startTime];
        player.modalPresentationStyle = UIModalPresentationFullScreen;
        [top presentViewController:player animated:YES completion:nil];
    });
}

static void DYOrigPlayAweme(id aweme) {
    if (!DYEnhanceOriginalPlaybackOn() || !aweme) return;
    id video = DYOrigReadValue(aweme, @"video");
    if (!video || video == NSNull.null) {
        DY778Toast(@"当前作品没有可播放的视频");
        return;
    }
    id best = DYOrigBestBSModel(video);
    NSArray<NSString *> *urls = best ? DYOrigURLStringsForModel(best) : nil;
    NSString *urlString = urls.firstObject;
    if (!best || urlString.length == 0) {
        NSArray<NSString *> *fallbackURLs = DYOrigURLStringsForModel(DYOrigReadValue(video, @"playURL"));
        if (fallbackURLs.count == 0) fallbackURLs = DYOrigURLStringsForModel(video);
        NSString *fallbackURL = fallbackURLs.firstObject;
        if (fallbackURL.length > 0) {
            DYOrigPresentFallback(fallbackURL, 0);
        } else {
            DY778Toast(@"当前作品没有可用的原画源");
        }
        return;
    }

    id currentBS = DYOrigReadValue(video, @"playBSModel");
    if (DYOrigSameBSModel(currentBS, best)) {
        DY778Toast(@"正在播放原画");
        return;
    }

    DYOrigForcedVideoModel = video;
    DYOrigForcedBSModel = best;

    id playVC = DYOrigFindPlayVCForVideo(video);
    if (!playVC) {
        DYOrigPresentFallback(urlString, 0);
        return;
    }

    double resume = 0;
    SEL currentTimeSelector = NSSelectorFromString(@"currentPlaybackTime");
    if ([playVC respondsToSelector:currentTimeSelector]) {
        resume = ((double (*)(id, SEL))objc_msgSend)(playVC, currentTimeSelector);
        if (!isfinite(resume) || resume < 0) resume = 0;
    }
    SEL manualSelector = NSSelectorFromString(@"setManualBSModel:");
    if ([playVC respondsToSelector:manualSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(playVC, manualSelector, best);
    }

    BOOL restarted = NO;
    SEL restartPrepareSelector = NSSelectorFromString(@"restartPlayVideoWithPrepare:");
    SEL restartSelector = NSSelectorFromString(@"restartPlayVideo");
    if ([playVC respondsToSelector:restartPrepareSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(playVC, restartPrepareSelector, YES);
        restarted = YES;
    } else if ([playVC respondsToSelector:restartSelector]) {
        ((void (*)(id, SEL))objc_msgSend)(playVC, restartSelector);
        restarted = YES;
    }
    if (!restarted) {
        DYOrigPresentFallback(urlString, resume);
        return;
    }

    DY778Toast(@"正在切换到原画…");
    __weak id weakPlayVC = playVC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id strongPlayVC = weakPlayVC;
        if (!strongPlayVC) return;
        if (![strongPlayVC isKindOfClass:UIViewController.class]) return;
        UIViewController *controller = (UIViewController *)strongPlayVC;
        if (controller.isViewLoaded && controller.view.window == nil) return;
        id currentBSModel = DYOrigReadValue(strongPlayVC, @"bsModel");
        if (DYOrigSameBSModel(currentBSModel, best)) {
            if (resume > 0.4) {
                SEL seekSelector = NSSelectorFromString(@"setPlayerSeekTime:completion:");
                if ([strongPlayVC respondsToSelector:seekSelector]) {
                    ((void (*)(id, SEL, double, id))objc_msgSend)(strongPlayVC, seekSelector, resume, nil);
                }
            }
            DY778SuccessToast(@"已切换至原画播放");
            return;
        }
        DYOrigPresentFallback(urlString, resume);
    });
}

#pragma mark - 长按面板注入

static void DYOrigMarkGroup(id group) {
    if (group) objc_setAssociatedObject(group, &kDYOrigGroupMarkerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL DYOrigIsMarkedGroup(id group) {
    return group ? [objc_getAssociatedObject(group, &kDYOrigGroupMarkerKey) boolValue] : NO;
}

static NSArray *DYOrigInjectItemIntoGroups(NSArray *groups, id aweme) {
    if (!groups) groups = @[];
    if (!DYEnhanceOriginalPlaybackOn() || !aweme) return groups;
    Class itemClass = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    Class groupClass = NSClassFromString(@"AWELongPressPanelViewGroupModel");
    if (!itemClass || !groupClass) return groups;

    id awemeType = DYOrigReadValue(aweme, @"awemeType");
    if ([awemeType respondsToSelector:@selector(integerValue)] && [awemeType integerValue] == 68) return groups;
    id animatedInfo = DYOrigReadValue(aweme, @"animatedImageVideoInfo");
    if (animatedInfo && animatedInfo != NSNull.null) return groups;
    id video = DYOrigReadValue(aweme, @"video");
    if (!video || video == NSNull.null) return groups;

    for (id existing in groups) {
        if (DYOrigIsMarkedGroup(existing)) return groups;
    }

    id item = [[itemClass alloc] init];
    if (!item) return groups;
    [item setValue:aweme forKey:@"awemeModel"];
    [item setValue:@(691) forKey:@"actionType"];
    [item setValue:@"ic_play_outlined_20" forKey:@"duxIconName"];
    [item setValue:@"原画播放" forKey:@"describeString"];
    void (^action)(void) = ^{
        DYOrigDismissLongPressPanel();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DYOrigPlayAweme(aweme);
        });
    };
    SEL setActionSelector = NSSelectorFromString(@"setAction:");
    if ([item respondsToSelector:setActionSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(item, setActionSelector, action);
    } else {
        [item setValue:action forKey:@"action"];
    }

    id group = [[groupClass alloc] init];
    if (!group) return groups;
    DYOrigMarkGroup(group);
    [group setValue:@(11) forKey:@"groupType"];
    [group setValue:@YES forKey:@"isModern"];
    [group setValue:@[item] forKey:@"groupArr"];
    NSMutableArray *result = [NSMutableArray arrayWithObject:group];
    [result addObjectsFromArray:groups];
    return result;
}

#pragma mark - 兜底全屏原画播放器

@interface DYOrigPlayerController : UIViewController
- (instancetype)initWithURL:(NSURL *)url startTime:(double)startTime;
@end

@implementation DYOrigPlayerController {
    NSURL *_url;
    double _startTime;
    AVPlayer *_player;
    AVPlayerLayer *_playerLayer;
    UIActivityIndicatorView *_spinner;
    UILabel *_titleLabel;
    UILabel *_hintLabel;
    UIButton *_closeButton;
    id _endObserver;
    BOOL _started;
}

- (instancetype)initWithURL:(NSURL *)url startTime:(double)startTime {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _url = url;
        _startTime = startTime;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    _player = [AVPlayer playerWithURL:_url];
    _player.automaticallyWaitsToMinimizeStalling = YES;
    _playerLayer = [AVPlayerLayer playerLayerWithPlayer:_player];
    _playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    [self.view.layer addSublayer:_playerLayer];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.text = @"原画播放";
    _titleLabel.textColor = UIColor.whiteColor;
    _titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    _titleLabel.userInteractionEnabled = NO;
    [self.view addSubview:_titleLabel];

    _hintLabel = [[UILabel alloc] init];
    _hintLabel.text = @"轻点暂停";
    _hintLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    _hintLabel.font = [UIFont systemFontOfSize:12.0];
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.userInteractionEnabled = NO;
    [self.view addSubview:_hintLabel];

    _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [_closeButton setTitle:@"完成" forState:UIControlStateNormal];
    [_closeButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _closeButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    _closeButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58];
    _closeButton.layer.cornerRadius = 17.0;
    _closeButton.clipsToBounds = YES;
    [_closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_closeButton];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spinner.color = UIColor.whiteColor;
    _spinner.hidesWhenStopped = YES;
    [self.view addSubview:_spinner];
    [_spinner startAnimating];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(togglePlay)];
    [self.view addGestureRecognizer:tap];

    __weak typeof(self) weakSelf = self;
    _endObserver = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                                                                   object:_player.currentItem
                                                                    queue:NSOperationQueue.mainQueue
                                                               usingBlock:^(NSNotification *note) {
        (void)note;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf->_player seekToTime:kCMTimeZero];
        [strongSelf->_player play];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) [strongSelf->_spinner stopAnimating];
    });
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_started) return;
    _started = YES;
    if (_startTime > 0.1) {
        __weak typeof(self) weakSelf = self;
        [_player seekToTime:CMTimeMakeWithSeconds(_startTime, 600)
            toleranceBefore:kCMTimeZero
             toleranceAfter:kCMTimeZero
          completionHandler:^(BOOL finished) {
            (void)finished;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf) [strongSelf->_player play];
        }];
    } else {
        [_player play];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    _playerLayer.frame = bounds;
    CGFloat top = self.view.safeAreaInsets.top;
    if (top < 20.0) top = 20.0;
    CGFloat right = self.view.safeAreaInsets.right;
    _titleLabel.frame = CGRectMake(20.0, top + 6.0, 140.0, 28.0);
    _closeButton.frame = CGRectMake(CGRectGetWidth(bounds) - right - 16.0 - 68.0, top + 2.0, 68.0, 34.0);
    _spinner.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    CGFloat bottom = self.view.safeAreaInsets.bottom;
    _hintLabel.frame = CGRectMake(20.0, CGRectGetHeight(bounds) - bottom - 40.0, CGRectGetWidth(bounds) - 40.0, 22.0);
}

- (void)togglePlay {
    if (_player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
        [_player pause];
        _hintLabel.text = @"轻点继续播放";
    } else {
        [_player play];
        _hintLabel.text = @"轻点暂停";
    }
}

- (void)closeTapped {
    [_player pause];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_player pause];
}

- (void)dealloc {
    if (_endObserver) [NSNotificationCenter.defaultCenter removeObserver:_endObserver];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

@end

#pragma mark - Hooks

%group DYEnhOrigVideoHooks
%hook AWEVideoModel
- (id)awe_playBSModel {
    if (DYEnhanceOriginalPlaybackOn() && DYOrigForcedBSModel && DYOrigForcedVideoModel == self) return DYOrigForcedBSModel;
    return %orig;
}
- (id)awe_playBSModelBandwidthFactor:(double)factor {
    if (DYEnhanceOriginalPlaybackOn() && DYOrigForcedBSModel && DYOrigForcedVideoModel == self) return DYOrigForcedBSModel;
    return %orig;
}
- (id)playBSModel {
    if (DYEnhanceOriginalPlaybackOn() && DYOrigForcedBSModel && DYOrigForcedVideoModel == self) return DYOrigForcedBSModel;
    return %orig;
}
- (id)__playBSModel {
    if (DYEnhanceOriginalPlaybackOn() && DYOrigForcedBSModel && DYOrigForcedVideoModel == self) return DYOrigForcedBSModel;
    return %orig;
}
- (id)__playBSModelBandwidthFactor:(double)factor {
    if (DYEnhanceOriginalPlaybackOn() && DYOrigForcedBSModel && DYOrigForcedVideoModel == self) return DYOrigForcedBSModel;
    return %orig;
}
%end

%hook AWEPlayVideoViewController
- (id)selectPlayVideoBSModelWithCurrentBSModel:(id)currentBSModel currentGearType:(unsigned long long)gearType enableSR:(BOOL)enableSR {
    if (DYEnhanceOriginalPlaybackOn() && DYOrigForcedBSModel && DYOrigForcedVideoModel) {
        id videoModel = DYOrigReadValue(self, @"videoModel");
        if (!videoModel) videoModel = DYOrigReadValue(self, @"video");
        if (videoModel == DYOrigForcedVideoModel) return DYOrigForcedBSModel;
    }
    return %orig;
}
%end
%end

%group DYEnhOrigModernPanelHooks
%hook AWEModernLongPressPanelTableViewController
- (NSArray *)dataArray {
    NSArray *original = %orig;
    return DYOrigInjectItemIntoGroups(original, DYOrigReadValue(self, @"awemeModel"));
}
%end

%hook AWEModernLongPressHorizontalSettingCell
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    id group = DYOrigReadValue(self, @"longPressViewGroupModel");
    if (DYOrigIsMarkedGroup(group)) {
        id data = DYOrigReadValue(self, @"dataArray");
        if ([data isKindOfClass:NSArray.class]) {
            NSInteger count = (NSInteger)((NSArray *)data).count;
            if (count > 0) return CGSizeMake(collectionView.bounds.size.width / count, 73.0);
        }
        return CGSizeMake(73.0, 73.0);
    }
    return %orig;
}
%end

%hook AWEModernLongPressInteractiveCell
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    id group = DYOrigReadValue(self, @"longPressViewGroupModel");
    if (DYOrigIsMarkedGroup(group)) {
        id data = DYOrigReadValue(self, @"dataArray");
        if ([data isKindOfClass:NSArray.class]) {
            NSInteger count = (NSInteger)((NSArray *)data).count;
            if (count > 0) {
                CGFloat width = (collectionView.bounds.size.width - 12.0 * (count - 1)) / count;
                return CGSizeMake(MAX(0.0, width), 73.0);
            }
        }
        return CGSizeMake(73.0, 73.0);
    }
    return %orig;
}
%end
%end

%ctor {
    if (NSClassFromString(@"AWEVideoModel") && NSClassFromString(@"AWEPlayVideoViewController")) {
        %init(DYEnhOrigVideoHooks);
    }
    if (NSClassFromString(@"AWEModernLongPressPanelTableViewController")) {
        %init(DYEnhOrigModernPanelHooks);
    }
}
