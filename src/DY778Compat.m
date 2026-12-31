// DY778Core 的最小兼容实现，供移植过来的作品解析模块使用。
#import "DY778Core.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>

NSString *const DY778Version = @"1.1-7";
NSString *const DY778BuildTime = @"";
NSNotificationName const DY778PreferencesChangedNotification = @"DY778PreferencesChanged";
NSNotificationName const DY778RecallChangedNotification = @"DY778RecallChanged";
NSNotificationName const DY778RecallDetectedNotification = @"DY778RecallDetected";

static NSString *const DY778CompatSuiteName = @"com.dy778.douyin";

NSUserDefaults *DY778Preferences(void) {
    static NSUserDefaults *preferences;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        preferences = [[NSUserDefaults alloc] initWithSuiteName:DY778CompatSuiteName];
        if (!preferences) preferences = [NSUserDefaults standardUserDefaults];
    });
    return preferences;
}

NSDictionary *DY778DefaultValues(void) {
    return @{
        @"appearance": @"system", @"accent": @"#55CDB9",
        @"share.hideCreateGroup": @NO, @"tabLabels.hideBadges": @NO,
        @"shareParser.hideEnabled": @NO, @"shareParser.hiddenTitles": @"", @"shareParser.customTitles": @"",
        @"shareParser.showParserButton": @NO, @"shareParser.endpoint": @"",
        @"shareParser.style": @0, @"shareParser.width": @.90, @"shareParser.height": @.84, @"shareParser.opacity": @.96,
        @"shareParser.showAuthor": @YES, @"shareParser.showAvatar": @YES, @"shareParser.showBio": @YES,
        @"shareParser.showVideo": @YES, @"shareParser.showCaption": @YES, @"shareParser.showViews": @YES,
        @"shareParser.showDate": @YES, @"shareParser.showIP": @YES, @"shareParser.showMusic": @YES,
        @"shareParser.showLikes": @YES, @"shareParser.showComments": @YES, @"shareParser.showFavorites": @YES,
        @"shareParser.showShares": @YES, @"shareParser.showDownloads": @YES, @"shareParser.showRecommendations": @YES,
        @"liveInfo.viewers": @NO, @"liveInfo.countFormat": @"compact", @"liveInfo.refresh": @3,
        @"liveInfo.duration": @NO, @"liveInfo.cardDuration": @NO, @"liveInfo.textColor": @"#FFFFFF",
        @"liveInfo.backgroundColor": @"#000000", @"liveInfo.opacity": @.64, @"liveInfo.fontSize": @13,
        @"liveInfo.cardAppearance": @{@"alignment": @"center", @"order": @"viewersFirst", @"scale": @1.0, @"style": @"capsule"},
        @"liveInfo.clockAppearance": @{},
        @"liveEntries.collect": @NO, @"liveEntries.collectDuration": @NO, @"liveEntries.snapToEdge": @YES, @"liveEntries.opacity": @.55,
        @"enhance.videoFullscreen": @NO, @"enhance.progressAlwaysVisible": @NO,
        @"enhance.progressPlayedOnly": @NO, @"enhance.progressTimeStyle": @0,
        @"enhance.modernLongPressPanel": @NO, @"enhance.longPressPanelBlur": @NO,
        @"enhance.longPressPanelDark": @NO, @"enhance.originalPlayback": @YES,
        @"enhance.originalParsePlayback": @YES
    };
}

void DY778RegisterDefaults(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSUserDefaults *preferences = DY778Preferences();
        NSDictionary *defaults = DY778DefaultValues();
        // 兼容早期版本写入的独立偏好域，仅在 DY778 偏好域缺省时迁移。
        NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:@"com.dy.publishinfo.parser"];
        if (legacy) {
            for (NSString *key in defaults) {
                id value = [legacy objectForKey:key];
                if (value && ![preferences objectForKey:key]) [preferences setObject:value forKey:key];
            }
        }
        [preferences registerDefaults:defaults];
    });
}

void DY778ResetSettings(void) {
    for (NSString *key in DY778DefaultValues()) [DY778Preferences() removeObjectForKey:key];
    DY778RegisterDefaults();
}

BOOL DY778Bool(NSString *key) { return key.length ? [DY778Preferences() boolForKey:key] : NO; }
double DY778Number(NSString *key) { return key.length ? [DY778Preferences() doubleForKey:key] : 0; }
NSString *DY778String(NSString *key) {
    id value = key.length ? [DY778Preferences() objectForKey:key] : nil;
    return [value isKindOfClass:NSString.class] ? value : @"";
}

void DY778Set(NSString *key, id value) {
    if (!key.length) return;
    NSDictionary *ranges = @{
        @"shareParser.width": @[@.72, @.94],
        @"shareParser.height": @[@.65, @.95],
        @"shareParser.opacity": @[@.65, @1]
    };
    NSArray *range = ranges[key];
    if (range && [value respondsToSelector:@selector(doubleValue)]) {
        double number = [value doubleValue];
        if (!isfinite(number)) return;
        value = @(MIN([range[1] doubleValue], MAX([range[0] doubleValue], number)));
    }
    if (value) [DY778Preferences() setObject:value forKey:key];
    else [DY778Preferences() removeObjectForKey:key];
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:DY778PreferencesChangedNotification
                                                        object:nil userInfo:@{@"key": key}];
    });
}

id DY778Read(id object, NSString *key) {
    if (!object || object == NSNull.null || !key.length) return nil;
    if ([object isKindOfClass:NSDictionary.class]) return object[key] == NSNull.null ? nil : object[key];
    SEL selector = NSSelectorFromString(key);
    NSString *getter = [@"is" stringByAppendingString:[key stringByReplacingCharactersInRange:NSMakeRange(0, 1)
                                                                                   withString:[[key substringToIndex:1] uppercaseString]]];
    if (![object respondsToSelector:selector] && ![object respondsToSelector:NSSelectorFromString(getter)]) return nil;
    @try { id result = [object valueForKey:key]; return result == NSNull.null ? nil : result; }
    @catch (__unused NSException *exception) { return nil; }
}

BOOL DY778Write(id object, NSString *key, id value) {
    if (!object || !key.length) return NO;
    @try { [object setValue:value forKey:key]; return YES; }
    @catch (__unused NSException *exception) { return NO; }
}

BOOL DY778Hook(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (!cls || !selector || !replacement || !original) return NO;
    static NSObject *installationLock; static dispatch_once_t once;
    dispatch_once(&once, ^{ installationLock = [NSObject new]; });
    @synchronized (installationLock) {
        Method method = class_getInstanceMethod(cls, selector);
        if (!method) return NO;
        IMP previous = method_getImplementation(method);
        if (previous == replacement) return YES;
        *original = previous;
        if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method)))
            method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
        return YES;
    }
}

void DY778RecordHook(NSString *name, BOOL installed) {
    (void)name; (void)installed;
}

UIWindow *DY778ActiveWindow(void) {
    UIWindow *candidate = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.alpha < .01 || window.windowLevel != UIWindowLevelNormal || !window.rootViewController) continue;
            if (window.isKeyWindow) return window;
            candidate = window;
        }
    }
    if (candidate) return candidate;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.windowScene || window.hidden || window.alpha < .01 || window.windowLevel != UIWindowLevelNormal || !window.rootViewController) continue;
        if (window.isKeyWindow) return window;
        candidate = window;
    }
    return candidate;
}

static UIViewController *DY778FrontController(UIViewController *controller) {
    for (NSUInteger depth = 0; controller && depth < 20; depth++) {
        UIViewController *next;
        if (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed)
            next = controller.presentedViewController;
        else if ([controller isKindOfClass:UINavigationController.class]) next = ((UINavigationController *)controller).visibleViewController;
        else if ([controller isKindOfClass:UITabBarController.class]) next = ((UITabBarController *)controller).selectedViewController;
        else break;
        if (!next || next == controller) break;
        controller = next;
    }
    return controller;
}

UIViewController *DY778TopController(void) { return DY778FrontController(DY778ActiveWindow().rootViewController); }

UIUserInterfaceStyle DY778InterfaceStyle(void) {
    NSString *choice = DY778String(@"appearance");
    if ([choice isEqualToString:@"light"]) return UIUserInterfaceStyleLight;
    if ([choice isEqualToString:@"dark"]) return UIUserInterfaceStyleDark;
    Class cls = NSClassFromString(@"AWEUIThemeManager");
    id themeManager = cls;
    if ([cls respondsToSelector:@selector(sharedManager)]) {
        themeManager = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedManager)) ?: cls;
    }
    if ([themeManager respondsToSelector:@selector(isDarkTheme)]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(themeManager, @selector(isDarkTheme)) ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    }
    SEL selector = NSSelectorFromString(@"isLightTheme");
    if ([themeManager respondsToSelector:selector]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(themeManager, selector) ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    }
    UIWindow *window = DY778ActiveWindow();
    return window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

UIColor *DY778ColorFromHex(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:NSString.class]) return fallback;
    NSString *clean = [hex hasPrefix:@"#"] ? [hex substringFromIndex:1] : hex;
    if (clean.length != 6) return fallback;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    if ([clean rangeOfCharacterFromSet:invalid].location != NSNotFound) return fallback;
    unsigned int value = 0; if (![[NSScanner scannerWithString:clean] scanHexInt:&value]) return fallback;
    return [UIColor colorWithRed:((value >> 16) & 255) / 255. green:((value >> 8) & 255) / 255. blue:(value & 255) / 255. alpha:1];
}

UIColor *DY778Accent(void) {
    UIColor *base = DY778ColorFromHex(DY778String(@"accent"), UIColor.systemTealColor);
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        CGFloat r, g, b, a; [base getRed:&r green:&g blue:&b alpha:&a];
        if (trait.userInterfaceStyle != UIUserInterfaceStyleDark && (.2126 * r + .7152 * g + .0722 * b) > .5) {
            r *= .58; g *= .58; b *= .58;
        }
        return [UIColor colorWithRed:r green:g blue:b alpha:1];
    }];
}

UIColor *DY778AccentForeground(void) {
    UIColor *accent = DY778Accent();
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        CGFloat r = 0, g = 0, b = 0, a = 1; [[accent resolvedColorWithTraitCollection:trait] getRed:&r green:&g blue:&b alpha:&a];
        double (^linear)(double) = ^double(double value) { return value <= .04045 ? value / 12.92 : pow((value + .055) / 1.055, 2.4); };
        double luminance = .2126 * linear(r) + .7152 * linear(g) + .0722 * linear(b);
        return luminance > .179 ? UIColor.blackColor : UIColor.whiteColor;
    }];
}

UIColor *DY778Background(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark ?
            UIColor.blackColor :
            [UIColor colorWithRed:.951 green:.965 blue:.966 alpha:1];
    }];
}

UIColor *DY778CardBackground(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark ?
            [UIColor colorWithRed:.10980392 green:.10980392 blue:.11764706 alpha:1] : UIColor.whiteColor;
    }];
}

// MARK: - Toast

@class DY778CompatToastCard;
static void DY778CompatRemoveToast(NSString *channel, DY778CompatToastCard *card, BOOL animated);

@interface DY778CompatToastCard : UIView
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic, strong) UILabel *symbolLabel;
@property(nonatomic, strong) UILabel *messageLabel;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UIButton *stopButton;
@property(nonatomic, copy) NSString *channel;
@property(nonatomic, copy) NSString *progressToken;
@property(nonatomic, copy) dispatch_block_t stopAction;
@property(nonatomic) NSUInteger generation;
@end

@implementation DY778CompatToastCard

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.backgroundColor = [UIColor colorWithWhite:.08 alpha:.94];
    self.layer.cornerRadius = 18;
    self.layer.cornerCurve = kCACornerCurveCircular;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = .12;
    self.layer.shadowRadius = 7;
    self.layer.shadowOffset = CGSizeMake(0, 3);
    self.userInteractionEnabled = NO;

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = UIColor.whiteColor;
    _spinner.transform = CGAffineTransformMakeScale(.8, .8);
    _spinner.hidesWhenStopped = YES;
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [_spinner.widthAnchor constraintEqualToConstant:20].active = YES;
    [_spinner.heightAnchor constraintEqualToConstant:20].active = YES;

    _symbolLabel = [UILabel new];
    _symbolLabel.text = @"✓";
    _symbolLabel.textColor = [UIColor colorWithRed:.4 green:.91 blue:.72 alpha:1];
    _symbolLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    _symbolLabel.hidden = YES;

    _messageLabel = [UILabel new];
    _messageLabel.textColor = UIColor.whiteColor;
    _messageLabel.numberOfLines = 2;
    _messageLabel.textAlignment = NSTextAlignmentCenter;
    _messageLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    [_messageLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    _stopButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_stopButton setTitle:@"停止" forState:UIControlStateNormal];
    _stopButton.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    _stopButton.tintColor = [UIColor colorWithRed:.4 green:.78 blue:1 alpha:1];
    [_stopButton addTarget:self action:@selector(stopTapped) forControlEvents:UIControlEventTouchUpInside];
    _stopButton.hidden = YES;

    UIStackView *topRow = [[UIStackView alloc] initWithArrangedSubviews:@[_spinner, _symbolLabel, _messageLabel, _stopButton]];
    topRow.axis = UILayoutConstraintAxisHorizontal;
    topRow.alignment = UIStackViewAlignmentCenter;
    topRow.spacing = 8;

    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    _progressView.progressTintColor = UIColor.whiteColor;
    _progressView.trackTintColor = [UIColor colorWithWhite:1 alpha:.24];
    _progressView.hidden = YES;

    UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[topRow, _progressView]];
    column.axis = UILayoutConstraintAxisVertical;
    column.spacing = 8;
    column.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:column];
    [NSLayoutConstraint activateConstraints:@[
        [column.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [column.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
        [column.topAnchor constraintEqualToAnchor:self.topAnchor constant:11],
        [column.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-11]
    ]];
    return self;
}

- (void)bumpGeneration {
    self.generation++;
}

- (void)applyMessage:(NSString *)message loading:(BOOL)loading success:(BOOL)success {
    self.generation++;
    self.messageLabel.text = message;
    self.symbolLabel.hidden = !(success && !loading);
    self.messageLabel.textAlignment = (loading || success) ? NSTextAlignmentNatural : NSTextAlignmentCenter;
    if (loading) { [self.spinner startAnimating]; [self.spinner setHidden:NO]; }
    else { [self.spinner stopAnimating]; }
}

- (void)scheduleDismissAfter:(NSTimeInterval)delay {
    NSUInteger expected = self.generation;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DY778CompatToastCard *card = weakSelf;
        if (card && card.generation == expected) [card requestDismiss];
    });
}

- (void)requestDismiss {
    NSString *channel = self.channel;
    DY778CompatRemoveToast(channel, self, YES);
}

- (void)stopTapped {
    dispatch_block_t action = self.stopAction;
    self.stopAction = nil;
    self.stopButton.enabled = NO;
    [self.stopButton setTitle:@"已停止" forState:UIControlStateNormal];
    if (action) action();
}

@end

static NSMutableDictionary<NSString *, DY778CompatToastCard *> *DY778ToastCards(void) {
    static NSMutableDictionary *cards; static dispatch_once_t once;
    dispatch_once(&once, ^{ cards = [NSMutableDictionary new]; });
    return cards;
}
static UIView *DY778ToastHost;
static UIStackView *DY778ToastStack;

@interface DY778CompatToastHostView : UIView
@end
@implementation DY778CompatToastHostView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

static BOOL DY778ToastPrepare(UIWindow *window) {
    if (!window) return NO;
    if (DY778ToastHost.superview == window) { [window bringSubviewToFront:DY778ToastHost]; return YES; }
    for (DY778CompatToastCard *card in DY778ToastCards().allValues) [card removeFromSuperview];
    [DY778ToastCards() removeAllObjects];
    [DY778ToastHost removeFromSuperview];
    DY778ToastStack = nil;

    DY778ToastHost = [[DY778CompatToastHostView alloc] initWithFrame:window.bounds];
    DY778ToastHost.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    DY778ToastHost.backgroundColor = UIColor.clearColor;
    DY778ToastStack = [UIStackView new];
    DY778ToastStack.axis = UILayoutConstraintAxisVertical;
    DY778ToastStack.alignment = UIStackViewAlignmentCenter;
    DY778ToastStack.spacing = 8;
    DY778ToastStack.translatesAutoresizingMaskIntoConstraints = NO;
    [DY778ToastHost addSubview:DY778ToastStack];
    [window addSubview:DY778ToastHost];
    NSLayoutConstraint *width = [DY778ToastStack.widthAnchor constraintEqualToConstant:300];
    width.priority = 900;
    [NSLayoutConstraint activateConstraints:@[
        [DY778ToastStack.centerXAnchor constraintEqualToAnchor:DY778ToastHost.centerXAnchor],
        [DY778ToastStack.topAnchor constraintEqualToAnchor:DY778ToastHost.safeAreaLayoutGuide.topAnchor constant:8],
        width,
        [DY778ToastStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:DY778ToastHost.leadingAnchor constant:12],
        [DY778ToastStack.trailingAnchor constraintLessThanOrEqualToAnchor:DY778ToastHost.trailingAnchor constant:-12]
    ]];
    return YES;
}

static DY778CompatToastCard *DY778ToastCardForChannel(NSString *channel) {
    DY778CompatToastCard *card = DY778ToastCards()[channel];
    if (card) return card;
    card = [DY778CompatToastCard new];
    card.channel = channel;
    DY778ToastCards()[channel] = card;
    [DY778ToastStack addArrangedSubview:card];
    [card.widthAnchor constraintEqualToAnchor:DY778ToastStack.widthAnchor].active = YES;
    return card;
}

static void DY778CompatRemoveToast(NSString *channel, DY778CompatToastCard *card, BOOL animated) {
    if (!card) return;
    if (channel.length && DY778ToastCards()[channel] == card) [DY778ToastCards() removeObjectForKey:channel];
    card.stopAction = nil;
    void (^finish)(void) = ^{
        [card removeFromSuperview];
        if (!DY778ToastStack.arrangedSubviews.count) {
            [DY778ToastHost removeFromSuperview];
            DY778ToastHost = nil; DY778ToastStack = nil;
        }
    };
    if (animated && card.window) {
        [UIView animateWithDuration:.18 animations:^{ card.alpha = 0; } completion:^(__unused BOOL finished) { finish(); }];
    } else finish();
}

void DY778DismissToast(NSString *channel) {
    if (!channel.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        DY778CompatRemoveToast(channel, DY778ToastCards()[channel], YES);
    });
}

void DY778ShowToast(NSString *channel, NSString *message, BOOL loading, BOOL success) {
    if (!channel.length || !message.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = DY778ActiveWindow();
        if (!DY778ToastPrepare(window)) return;
        DY778CompatToastCard *card = DY778ToastCardForChannel(channel);
        card.progressToken = nil; card.stopAction = nil;
        card.progressView.hidden = YES;
        card.stopButton.hidden = YES;
        card.userInteractionEnabled = NO;
        card.alpha = 1;
        [card applyMessage:message loading:loading success:success];
        if (!loading) [card scheduleDismissAfter:success ? 2.0 : 2.4];
    });
}

void DY778BeginProgressToast(NSString *channel, NSString *token, NSString *message, dispatch_block_t stopAction) {
    if (!channel.length || !token.length || !message.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = DY778ActiveWindow();
        if (!DY778ToastPrepare(window)) return;
        DY778CompatToastCard *card = DY778ToastCardForChannel(channel);
        card.progressToken = token;
        card.stopAction = [stopAction copy];
        card.progressView.hidden = NO;
        [card.progressView setProgress:0 animated:NO];
        card.stopButton.hidden = stopAction == nil;
        card.stopButton.enabled = stopAction != nil;
        [card.stopButton setTitle:@"停止" forState:UIControlStateNormal];
        card.userInteractionEnabled = stopAction != nil;
        card.alpha = 1;
        [card applyMessage:message loading:YES success:NO];
    });
}

void DY778ShowProgressToast(NSString *channel, NSString *token, NSString *message, dispatch_block_t stopAction) {
    if (!channel.length || !token.length || !message.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = DY778ActiveWindow();
        if (!DY778ToastPrepare(window)) return;
        DY778CompatToastCard *card = DY778ToastCardForChannel(channel);
        if (card.progressToken.length && ![card.progressToken isEqual:token]) return;
        card.progressToken = token;
        card.stopAction = [stopAction copy];
        card.progressView.hidden = NO;
        card.stopButton.hidden = stopAction == nil;
        card.stopButton.enabled = stopAction != nil;
        [card.stopButton setTitle:@"停止" forState:UIControlStateNormal];
        card.userInteractionEnabled = stopAction != nil;
        card.alpha = 1;
        [card applyMessage:message loading:YES success:NO];
    });
}

void DY778UpdateProgressToast(NSString *channel, NSString *token, NSString *message, double fraction) {
    if (!channel.length || !token.length || !message.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        DY778CompatToastCard *card = DY778ToastCards()[channel];
        if (!card || ![card.progressToken isEqual:token]) return;
        card.messageLabel.text = message;
        card.progressView.hidden = NO;
        [card.progressView setProgress:(float)fmax(0, MIN(1, fraction)) animated:YES];
    });
}

void DY778FinishProgressToast(NSString *channel, NSString *token, NSString *message, BOOL success) {
    if (!channel.length || !token.length || !message.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        DY778CompatToastCard *card = DY778ToastCards()[channel];
        if (!card) {
            UIWindow *window = DY778ActiveWindow();
            if (DY778ToastPrepare(window)) {
                card = DY778ToastCardForChannel(channel);
                [card applyMessage:message loading:NO success:success];
                [card scheduleDismissAfter:success ? 2.0 : 2.4];
            }
            return;
        }
        if (card.progressToken.length && ![card.progressToken isEqual:token]) return;
        card.progressToken = nil;
        card.stopAction = nil;
        card.progressView.hidden = YES;
        card.stopButton.hidden = YES;
        card.userInteractionEnabled = NO;
        card.alpha = 1;
        [card applyMessage:message loading:NO success:success];
        [card scheduleDismissAfter:success ? 2.0 : 2.4];
    });
}

void DY778SuccessToast(NSString *message) { DY778ShowToast(@"general", message, NO, YES); }
void DY778Toast(NSString *message) { DY778ShowToast(@"general", message, NO, NO); }

NSString *DY778Identifier(id value) {
    if ([value isKindOfClass:NSString.class]) return [value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class]) return [value stringValue];
    return nil;
}

void DY778StyleController(UIViewController *controller) {
    if (!controller) return;
    BOOL dark = DY778InterfaceStyle() == UIUserInterfaceStyleDark;
    UIColor *text = dark ? UIColor.whiteColor : UIColor.blackColor;
    controller.overrideUserInterfaceStyle = DY778InterfaceStyle();
    controller.edgesForExtendedLayout = UIRectEdgeNone;
    controller.view.backgroundColor = DY778Background();
    controller.view.opaque = YES;
    controller.view.clipsToBounds = YES;
    controller.view.tintColor = DY778Accent();
    controller.navigationItem.backButtonTitle = @"返回";
    controller.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
        [appearance configureWithOpaqueBackground];
        appearance.backgroundColor = DY778Background();
        appearance.shadowColor = UIColor.clearColor;
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: text};
        appearance.largeTitleTextAttributes = @{NSForegroundColorAttributeName: text};
        controller.navigationItem.standardAppearance = appearance;
        controller.navigationItem.scrollEdgeAppearance = appearance;
        controller.navigationItem.compactAppearance = appearance;
    }
    if ([controller.view isKindOfClass:UITableView.class]) {
        UITableView *table = (UITableView *)controller.view;
        table.backgroundColor = DY778Background();
    }
    [controller setNeedsStatusBarAppearanceUpdate];
}

@interface DY778CompatModalCloseTarget : NSObject
@property(nonatomic, weak) UIViewController *controller;
- (void)close;
@end
@implementation DY778CompatModalCloseTarget
- (void)close {
    UIViewController *controller = self.controller;
    if (controller.navigationController.viewControllers.count > 1) [controller.navigationController popViewControllerAnimated:YES];
    else [controller dismissViewControllerAnimated:YES completion:nil];
}
@end

void DY778PresentController(UIViewController *source, UIViewController *controller) {
    if (!controller) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = DY778TopController();
        if (!top || top.isBeingDismissed || top.isBeingPresented) return;
        DY778StyleController(controller);
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:controller];
        nav.overrideUserInterfaceStyle = DY778InterfaceStyle();
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        BOOL dark = DY778InterfaceStyle() == UIUserInterfaceStyleDark;
        UIColor *text = dark ? UIColor.whiteColor : UIColor.blackColor;
        nav.navigationBar.tintColor = text;
        nav.navigationBar.barStyle = dark ? UIBarStyleBlack : UIBarStyleDefault;
        if (@available(iOS 13.0, *)) {
            UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
            [appearance configureWithOpaqueBackground];
            appearance.backgroundColor = DY778Background();
            appearance.shadowColor = UIColor.clearColor;
            appearance.titleTextAttributes = @{NSForegroundColorAttributeName: text};
            nav.navigationBar.standardAppearance = appearance;
            nav.navigationBar.scrollEdgeAppearance = appearance;
            nav.navigationBar.compactAppearance = appearance;
        }
        if (!controller.navigationItem.leftBarButtonItem) {
            DY778CompatModalCloseTarget *target = [DY778CompatModalCloseTarget new];
            target.controller = controller;
            UIBarButtonItem *close = [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStylePlain target:target action:@selector(close)];
            close.tintColor = text;
            controller.navigationItem.leftBarButtonItem = close;
            objc_setAssociatedObject(controller, "DY778CompatModalCloseTarget", target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [top presentViewController:nav animated:YES completion:nil];
    });
}
