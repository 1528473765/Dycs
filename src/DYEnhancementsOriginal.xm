// 原画播放：长按面板注入「原画播放」(691)，换源链路与胶囊效果完全对齐抖音优化（SJJ）。
// 1. 候选提取：bitrateModels_origin / bitrateRawData / manualBitrateModels / bitrateModels 等码率字段 + alternative_urls，
//    videoExtraDic 额外容器，按原版 0x118e0d8 以 pixels -> fps -> bitrate 排序；original_play 用原版 ratio=default（0x4f3120）。
// 2. 播放器绑定：按原版 usesProxy / engine 规则——player 为 BDSimProxyPlayer 时走 BDS setSource: 分支（0x2ff804）；
//    非代理时解包 ALMVideoPlayerWrapper 取 .player 得到 TTVideoEngine（0x2f5bac），只对画面绑定的 engine 调 ls_setDirectURLs。
// 3. 非代理换源（0x2ffce4 + 0x2f9224 + 0x300340）：
//    开 isEnablePlayCallbackHitCacheSize、cacheMaxSeconds 1..23 调 24、ls_isStarted 时开启 medialoaderEnable:YES（原版开启而非关闭）、
//    setOsplayerItem:nil -> ls_setDirectURLs:key:videoId:（≤4 条去重 URL）-> engine 上执行
//    setHasShownFirstFrame:NO -> setStartTime: -> setPlaybackSpeed: -> prepareToPlay -> play。
// 4. 确认与回滚：严格校验播放源/URL/宽高变化且播放推进后才弹「当前播放：%ld × %ld」，失败按原版恢复
//    setPlaySource: / setOsplayerItem: / setInitialUrlBeforeMdlProxy: / setCurrentResolution: 并恢复原参数。
// 5. 胶囊：48pt 毛玻璃深灰胶囊 + 40pt 蓝环 + 32pt 当前登录账号头像 + 环中央蓝勾；头像与原版一致取当前抖音登录账号本人头像
//    （AWEUserService/AWEAccountService 等当前用户模型 avatarThumb URL + Tab 栏「我」头像 UIImage 即时底图），不取视频作者头像。

#import "DYEnhancementsInternal.h"
#import "DYEnhancements.h"
#import "DY778Core.h"
#import "DY778ShareParserModel.h"
#import "DY778ShareMediaRequest.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static char kDYOrigGroupMarkerKey;
static NSObject *gDYOrigLockObj = nil;

static NSObject *DYOrigSharedLock(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ gDYOrigLockObj = [NSObject new]; });
    return gDYOrigLockObj;
}

#pragma mark - 基础工具（标量统一走 KVC 装箱，避免把整数/double 当对象指针调用）

static id DYOrigCallObject(id obj, NSString *selectorName) {
    if (!obj || selectorName.length == 0) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    @try {
        if (![obj respondsToSelector:selector]) return nil;
        return ((id (*)(id, SEL))objc_msgSend)(obj, selector);
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

static void DYOrigCallVoid0(id obj, NSString *selectorName) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL))objc_msgSend)(obj, selector);
}

static void DYOrigCallVoidObj(id obj, NSString *selectorName, id arg) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(obj, selector, arg);
}

static void DYOrigCallVoidObj3(id obj, NSString *selectorName, id a1, id a2, id a3) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(obj, selector, a1, a2, a3);
}

static void DYOrigCallVoidBool(id obj, NSString *selectorName, BOOL value) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, selector, value);
}

static void DYOrigCallVoidDouble(id obj, NSString *selectorName, double value) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL, double))objc_msgSend)(obj, selector, value);
}

static void DYOrigCallVoidInteger(id obj, NSString *selectorName, NSInteger value) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(obj, selector, value);
}

static id DYOrigKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try {
        if ([obj isKindOfClass:NSDictionary.class]) {
            id v = [(NSDictionary *)obj objectForKey:key];
            if (v) return v;
        }
        return [obj valueForKey:key];
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

static void DYOrigSetKVC(id obj, NSString *key, id value) {
    if (!obj || key.length == 0) return;
    @try {
        [obj setValue:value forKey:key];
    } @catch (NSException *exception) {
        (void)exception;
    }
}

static id DYOrigProp(id obj, NSString *selectorName) {
    id v = DYOrigCallObject(obj, selectorName);
    if (v && v != (id)kCFNull) return v;
    return DYOrigKVC(obj, selectorName);
}

static NSNumber *DYOrigNumberValue(id obj, NSString *key) {
    id value = DYOrigKVC(obj, key);
    if ([value isKindOfClass:NSNumber.class]) return (NSNumber *)value;
    if ([value isKindOfClass:NSString.class]) return @([(NSString *)value doubleValue]);
    return nil;
}

static double DYOrigDoubleCall(id obj, NSString *selectorName) {
    if (!obj) return 0;
    SEL sel = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:sel]) return 0;
    double v = ((double (*)(id, SEL))objc_msgSend)(obj, sel);
    if (!isfinite(v)) return 0;
    return v;
}

static BOOL DYOrigBoolCall(id obj, NSString *selectorName) {
    if (!obj) return NO;
    SEL sel = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:sel]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
}

static NSInteger DYOrigIntegerFromKeys(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        NSNumber *n = DYOrigNumberValue(obj, k);
        if (n) return (NSInteger)llround(n.doubleValue);
    }
    return 0;
}

static double DYOrigDoubleFromKeys(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        NSNumber *n = DYOrigNumberValue(obj, k);
        if (n) return n.doubleValue;
    }
    return 0;
}

static NSString *DYOrigAwemeID(id aweme) {
    NSString *s = DY778Identifier(DYOrigCallObject(aweme, @"itemID"));
    if (!s.length) s = DY778Identifier(DYOrigCallObject(aweme, @"awemeId"));
    return s;
}

static NSString *DYOrigContainerAwemeID(id container) {
    if (!container) return nil;
    id m = DYOrigProp(container, @"model");
    if (!m || m == NSNull.null) m = DYOrigProp(container, @"awemeModel");
    if (!m || m == NSNull.null) return nil;
    return DYOrigAwemeID(m);
}

#pragma mark - 顶部蓝环头像胶囊（复刻抖音优化样式、文案清洗与动画）

static UIView *gDYOrigCapsuleHost = nil;
static UILabel *gDYOrigCapsuleLabel = nil;
static UIImageView *gDYOrigCapsuleAvatar = nil;
static NSString *gDYOrigCapsuleAvatarURL = nil;
static NSUInteger gDYOrigCapsuleToken = 0;

static NSCache *DYOrigAvatarCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSCache new]; });
    return cache;
}

// 抖音优化 0x1b3a24 文案清洗：去首尾空白换行、换行变空格、折叠连续双空格、去掉结尾的 … 或 ...（正则 (?:\.{2,}|…+)$）
static NSString *DYOrigCleanCapsuleText(NSString *raw) {
    if (![raw isKindOfClass:NSString.class]) return @"";
    NSString *s = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (s.length == 0) return s;
    s = [s stringByReplacingOccurrencesOfString:@"\r\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    while ([s containsString:@"  "]) {
        s = [s stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    }
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(?:\\.{2,}|…+)$" options:0 error:nil];
    s = [re stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@""];
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

static UIFont *DYOrigCapsuleFont(NSString *text) {
    (void)text;
    // 实测原版整屏 3x 截图字符间距 43px/3 ≈ 14.3pt，Semibold 白字
    return [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
}

static void DYOrigLayoutCapsule(void) {
    if (!gDYOrigCapsuleHost || !gDYOrigCapsuleLabel) return;
    UIView *superView = gDYOrigCapsuleHost.superview;
    UIWindow *window = [superView isKindOfClass:UIWindow.class] ? (UIWindow *)superView : DY778ActiveWindow();
    if (!window) return;

    NSString *text = gDYOrigCapsuleLabel.text ?: @"";
    UIFont *font = gDYOrigCapsuleLabel.font ?: DYOrigCapsuleFont(text);
    CGFloat textW = ceil([text sizeWithAttributes:@{NSFontAttributeName: font}].width) + 2.0;

    // 原版整屏实测：胶囊高 144px/3 = 48pt，蓝环外径 120px/3 = 40pt，左留白 12、图标到文字 8.7、右留白 15
    CGFloat leftPad = 12.0;
    CGFloat iconBox = 40.0;
    CGFloat gap = 8.7;
    CGFloat rightPad = 15.0;
    CGFloat height = 48.0;
    CGFloat maxW = MAX(160.0, window.bounds.size.width - 36.0);
    CGFloat width = MIN(maxW, leftPad + iconBox + gap + textW + rightPad);

    CGFloat topInset = window.safeAreaInsets.top;
    CGFloat topY = topInset > 20.0 ? (topInset + 37.0) : 84.0;
    gDYOrigCapsuleHost.frame = CGRectMake(floor((window.bounds.size.width - width) / 2.0), topY, width, height);

    UIView *pill = [gDYOrigCapsuleHost viewWithTag:9001];
    pill.frame = gDYOrigCapsuleHost.bounds;
    pill.layer.cornerRadius = height / 2.0;
    if ([pill.layer respondsToSelector:@selector(setCornerCurve:)]) {
        pill.layer.cornerCurve = kCACornerCurveContinuous;
    }

    UIView *iconWrap = [pill viewWithTag:9002];
    iconWrap.frame = CGRectMake(leftPad, (height - iconBox) / 2.0, iconBox, iconBox);

    CGFloat labelX = leftPad + iconBox + gap;
    CGFloat labelW = MAX(10.0, width - labelX - rightPad);
    gDYOrigCapsuleLabel.frame = CGRectMake(labelX, 0, labelW, height);
}

static void DYOrigStartAvatarDownload(NSString *urlString, NSString *cacheKey, NSUInteger attempt) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:12.0];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSHTTPURLResponse *http = [resp isKindOfClass:NSHTTPURLResponse.class] ? (id)resp : nil;
        BOOL ok = (!err && data.length > 0 && data.length <= 4 * 1024 * 1024 && (!http || (http.statusCode >= 200 && http.statusCode < 300)));
        if (ok) {
            UIImage *img = [UIImage imageWithData:data];
            if (img) {
                [DYOrigAvatarCache() setObject:img forKey:cacheKey];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (gDYOrigCapsuleAvatar && [gDYOrigCapsuleAvatarURL isEqualToString:cacheKey]) {
                        gDYOrigCapsuleAvatar.image = img;
                        gDYOrigCapsuleAvatar.tag = 777;
                    }
                });
                return;
            }
        }
        // 抖音头像 CDN 多域名兜底：p3 / p26 / p3-pc 依次重试，避免单一域名 403/超时导致只显示灰色占位
        if (attempt < 2) {
            NSArray<NSString *> *hosts = @[@"p3.douyinpic.com", @"p26.douyinpic.com", @"p3-pc.douyinpic.com"];
            NSString *curHost = url.host.lowercaseString ?: @"";
            if ([hosts containsObject:curHost] || [curHost containsString:@"douyinpic"]) {
                NSString *nextHost = hosts[attempt];
                if (![nextHost isEqualToString:curHost]) {
                    NSURLComponents *comp = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
                    comp.scheme = @"https";
                    comp.host = nextHost;
                    if (comp.URL) {
                        DYOrigStartAvatarDownload(comp.URL.absoluteString, cacheKey, attempt + 1);
                    }
                }
            }
        }
    }];
    [task resume];
}

static void DYOrigLoadCapsuleAvatar(NSString *avatarURL) {
    if (![avatarURL isKindOfClass:NSString.class] || avatarURL.length == 0) return;
    NSString *cleanURL = avatarURL;
    if ([cleanURL.lowercaseString hasPrefix:@"http://"]) {
        cleanURL = [@"https://" stringByAppendingString:[cleanURL substringFromIndex:7]];
    }
    if ([gDYOrigCapsuleAvatarURL isEqualToString:cleanURL] && gDYOrigCapsuleAvatar.tag == 777 &&
        gDYOrigCapsuleAvatar.image != nil) {
        return;
    }
    gDYOrigCapsuleAvatarURL = [cleanURL copy];
    UIImage *cached = [DYOrigAvatarCache() objectForKey:cleanURL];
    if (cached) {
        gDYOrigCapsuleAvatar.image = cached;
        gDYOrigCapsuleAvatar.tag = 777;
        return;
    }
    DYOrigStartAvatarDownload(cleanURL, cleanURL, 0);
}

static void DYOrigEnsureCapsuleViews(void) {
    if (gDYOrigCapsuleHost) return;

    UIView *host = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 240, 48)];
    host.userInteractionEnabled = NO;
    host.backgroundColor = UIColor.clearColor;
    host.layer.shadowOpacity = 0.0;
    host.layer.zPosition = 99999.0;

    UIView *pill = [[UIView alloc] initWithFrame:host.bounds];
    pill.tag = 9001;
    pill.userInteractionEnabled = NO;
    pill.backgroundColor = UIColor.clearColor;
    pill.layer.masksToBounds = YES;
    pill.layer.borderWidth = 0.0;

    // 抖音优化使用 UIBlurEffect style 16（SystemUltraThinMaterialDark）
    UIVisualEffect *blur = [UIBlurEffect effectWithStyle:(UIBlurEffectStyle)16];
    UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
    blurView.frame = pill.bounds;
    blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blurView.userInteractionEnabled = NO;
    [pill addSubview:blurView];

    UIView *tint = [[UIView alloc] initWithFrame:pill.bounds];
    tint.backgroundColor = [UIColor colorWithWhite:0.28 alpha:0.42];
    tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tint.userInteractionEnabled = NO;
    [pill addSubview:tint];

    // 左侧 40x40：蓝环外径 40（线宽 2.67）+ 内部 32x32 压暗头像 + 环中央 4pt 粗蓝勾（无右下小徽章）
    UIView *iconWrap = [[UIView alloc] initWithFrame:CGRectMake(12, 4, 40, 40)];
    iconWrap.tag = 9002;
    iconWrap.userInteractionEnabled = NO;

    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(4.0, 4.0, 32.0, 32.0)];
    UIImage *placeholder = [UIImage systemImageNamed:@"person.crop.circle.fill"];
    placeholder = [placeholder imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    avatar.image = placeholder;
    avatar.tintColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    avatar.backgroundColor = [UIColor colorWithWhite:0.30 alpha:1.0];
    avatar.contentMode = UIViewContentModeScaleAspectFill;
    avatar.layer.cornerRadius = 16.0;
    avatar.layer.masksToBounds = YES;
    [iconWrap addSubview:avatar];

    UIView *dim = [[UIView alloc] initWithFrame:avatar.frame];
    dim.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.26];
    dim.layer.cornerRadius = 16.0;
    dim.userInteractionEnabled = NO;
    [iconWrap addSubview:dim];

    UIColor *sjjBlue = [UIColor colorWithRed:61.0 / 255.0 green:147.0 / 255.0 blue:246.0 / 255.0 alpha:1.0];

    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.frame = iconWrap.bounds;
    ring.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(20.0, 20.0) radius:18.66 startAngle:0 endAngle:M_PI * 2 clockwise:YES].CGPath;
    ring.fillColor = UIColor.clearColor.CGColor;
    ring.strokeColor = sjjBlue.CGColor;
    ring.lineWidth = 2.67;
    ring.strokeEnd = 1.0;
    [iconWrap.layer addSublayer:ring];

    CAShapeLayer *check = [CAShapeLayer layer];
    check.frame = iconWrap.bounds;
    UIBezierPath *checkPath = [UIBezierPath bezierPath];
    [checkPath moveToPoint:CGPointMake(10.0, 20.3)];
    [checkPath addLineToPoint:CGPointMake(17.3, 27.0)];
    [checkPath addLineToPoint:CGPointMake(29.2, 14.7)];
    check.path = checkPath.CGPath;
    check.fillColor = UIColor.clearColor.CGColor;
    check.strokeColor = sjjBlue.CGColor;
    check.lineWidth = 4.0;
    check.lineCap = kCALineCapRound;
    check.lineJoin = kCALineJoinRound;
    check.strokeEnd = 1.0;
    [iconWrap.layer addSublayer:check];

    [pill addSubview:iconWrap];

    UILabel *label = [[UILabel alloc] init];
    label.textColor = UIColor.whiteColor;
    label.font = DYOrigCapsuleFont(@"");
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.78;
    label.userInteractionEnabled = NO;
    [pill addSubview:label];

    [host addSubview:pill];
    gDYOrigCapsuleHost = host;
    gDYOrigCapsuleLabel = label;
    gDYOrigCapsuleAvatar = avatar;
}

// holdSeconds <= 0 表示准备中状态（不自动消失，等切源结果更新）；> 0 为展示指定秒数后淡出
static void DYOrigShowCapsuleWithAvatarImage(NSString *rawText, NSTimeInterval holdSeconds, NSString *avatarURL, UIImage *avatarImage) {
    NSString *cleaned = DYOrigCleanCapsuleText(rawText);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (cleaned.length == 0) return;
        DYOrigEnsureCapsuleViews();
        UIWindow *window = DY778ActiveWindow();
        if (!window) return;

        gDYOrigCapsuleToken += 1;
        NSUInteger token = gDYOrigCapsuleToken;
        UIView *host = gDYOrigCapsuleHost;
        BOOL alreadyVisible = (host.superview == window && host.alpha > 0.5);

        if (host.superview != window) {
            [host removeFromSuperview];
            [window addSubview:host];
        }
        [window bringSubviewToFront:host];

        gDYOrigCapsuleLabel.font = DYOrigCapsuleFont(cleaned);
        gDYOrigCapsuleLabel.text = cleaned;
        DYOrigLayoutCapsule();

        [host.layer removeAllAnimations];
        if (alreadyVisible) {
            [UIView transitionWithView:gDYOrigCapsuleLabel duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:nil completion:nil];
            host.transform = CGAffineTransformMakeScale(1.03, 1.03);
            [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                host.transform = CGAffineTransformIdentity;
            } completion:nil];
        } else {
            host.alpha = 0.0;
            host.transform = CGAffineTransformMakeTranslation(0, -6.0);
            [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.84 initialSpringVelocity:0.45 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                host.alpha = 1.0;
                host.transform = CGAffineTransformIdentity;
            } completion:nil];
        }

        if (avatarURL.length) {
            // 先用当前账号的本地头像（底部 Tab「我」头像）铺底，URL 下载成功后自动覆盖；下载失败时也不会退回灰人占位
            if (avatarImage) {
                gDYOrigCapsuleAvatar.image = avatarImage;
                gDYOrigCapsuleAvatar.tag = 0;
                gDYOrigCapsuleAvatarURL = nil;
            }
            DYOrigLoadCapsuleAvatar(avatarURL);
        } else if (avatarImage) {
            gDYOrigCapsuleAvatarURL = nil;
            gDYOrigCapsuleAvatar.image = avatarImage;
            gDYOrigCapsuleAvatar.tag = 777;
        }

        // holdSeconds <= 0（准备中）也加 26 秒硬超时兜底，杜绝任何异常下永久卡在「正在准备原画」
        NSTimeInterval effectiveHold = holdSeconds > 0 ? holdSeconds : 60.0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(effectiveHold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (token != gDYOrigCapsuleToken || !gDYOrigCapsuleHost) return;
            [UIView animateWithDuration:0.26 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState animations:^{
                gDYOrigCapsuleHost.alpha = 0.0;
                gDYOrigCapsuleHost.transform = CGAffineTransformMakeScale(0.97, 0.97);
            } completion:^(BOOL finished) {
                (void)finished;
                if (token == gDYOrigCapsuleToken && gDYOrigCapsuleHost) {
                    [gDYOrigCapsuleHost removeFromSuperview];
                }
            }];
        });
    });
}

static void DYOrigShowCapsuleWithAvatar(NSString *rawText, NSTimeInterval holdSeconds, NSString *avatarURL) {
    DYOrigShowCapsuleWithAvatarImage(rawText, holdSeconds, avatarURL, nil);
}

static void DYOrigShowCapsule(NSString *rawText, NSTimeInterval holdSeconds) {
    DYOrigShowCapsuleWithAvatar(rawText, holdSeconds, nil);
}

// 抖音优化 0x28a578 停留时长：长度 < 13 取 base；否则加 min((len-12)*0.065, 2.35)
static NSTimeInterval DYOrigCapsuleHoldForText(NSString *cleanedText, double baseSeconds) {
    NSUInteger len = cleanedText.length;
    if (len < 13) return baseSeconds;
    double extra = MIN((double)(len - 12) * 0.065, 2.35);
    return baseSeconds + MAX(0.0, extra);
}

static NSString *DYOrigNormalizedAvatarURL(id raw) {
    NSString *s = nil;
    if ([raw isKindOfClass:NSString.class]) s = raw;
    else if ([raw isKindOfClass:NSURL.class]) s = [(NSURL *)raw absoluteString];
    if (![s isKindOfClass:NSString.class]) return nil;
    s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s.lowercaseString hasPrefix:@"http://"]) s = [@"https://" stringByAppendingString:[s substringFromIndex:7]];
    if (![s.lowercaseString hasPrefix:@"https://"]) return nil;
    return s;
}

// 从用户模型（AWEUserModel 或字典）提取头像 URL：avatarThumb / avatarMedium / avatarLarge 的 urlList 或 uri
static NSString *DYOrigAvatarURLForUserModel(id userModel) {
    if (!userModel || userModel == NSNull.null) return nil;
    for (NSString *field in @[@"avatarThumb", @"avatarMedium", @"avatarLarge", @"avatarLarger"]) {
        id thumb = DYOrigProp(userModel, field);
        if (!thumb || thumb == NSNull.null) continue;
        for (NSString *urlKey in @[@"urlList", @"URLList", @"url_list", @"urls"]) {
            id urls = DYOrigProp(thumb, urlKey);
            if ([urls isKindOfClass:NSArray.class]) {
                for (id u in (NSArray *)urls) {
                    NSString *s = DYOrigNormalizedAvatarURL(u);
                    if (s.length) return s;
                }
            } else {
                NSString *s = DYOrigNormalizedAvatarURL(urls);
                if (s.length) return s;
            }
        }
        id direct = DYOrigProp(thumb, @"url");
        NSString *ds = DYOrigNormalizedAvatarURL(direct);
        if (ds.length) return ds;
        NSString *uri = DY778Identifier(DYOrigProp(thumb, @"uri"));
        if (!uri.length) uri = DY778Identifier(DYOrigProp(thumb, @"URI"));
        if (uri.length > 6) {
            NSString *esc = [uri stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
            return [NSString stringWithFormat:@"https://p3.douyinpic.com/aweme/100x100/%@.jpeg", esc ?: uri];
        }
    }
    return nil;
}

static BOOL DYOrigLooksLikeUserModel(id obj) {
    if (!obj || obj == NSNull.null || [obj isKindOfClass:NSString.class] || [obj isKindOfClass:NSNumber.class]) return NO;
    for (NSString *k in @[@"avatarThumb", @"avatarMedium", @"avatarLarge"]) {
        id v = DYOrigProp(obj, k);
        if (v && v != NSNull.null) return YES;
    }
    NSString *uid = DY778Identifier(DYOrigProp(obj, @"uid"));
    if (!uid.length) uid = DY778Identifier(DYOrigProp(obj, @"userID"));
    return uid.length > 0 && uid.length < 64;
}

// 抖音优化常量表（0x118e048 / 0x118e060 / 0x118e030）：从当前登录服务单例取当前登录用户模型，并校验 currentUserID
static NSArray *DYOrigCollectUserServiceTargets(void) {
    // 抖音优化 0x672574 hook 铁证：DYUserServiceImp / AWEUserService 的 currentLoginUser（无参返回用户模型）
    // AwemeCore 元数据确认：DYUserServiceImp 有 +sharedService 类方法、-currentLoginUser / -currentLoginPassportAvatarURL 实例方法
    NSArray<NSString *> *clsNames = @[@"DYUserServiceImp", @"AWEUserService", @"AWEAccountService", @"AWEIMUserManager"];
    NSArray<NSString *> *instGetters = @[@"sharedService", @"sharedInstance", @"shareInstance", @"instance", @"currentInstance", @"defaultInstance", @"defaultService", @"service"];
    NSMutableArray *targets = [NSMutableArray array];
    for (NSString *cn in clsNames) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        if (![targets containsObject:c]) [targets addObject:c];
        for (NSString *ig in instGetters) {
            id inst = DYOrigCallObject(c, ig);
            if (inst && inst != NSNull.null && ![targets containsObject:inst]) [targets addObject:inst];
        }
    }
    return [targets copy];
}

static id DYOrigCurrentLoggedInUserModel(void) {
    NSArray *targets = DYOrigCollectUserServiceTargets();
    for (id svc in targets) {
        for (NSString *ug in @[@"currentLoginUser", @"currentUser", @"loginUser", @"selfUser", @"userModel"]) {
            id user = DYOrigCallObject(svc, ug);
            if (DYOrigLooksLikeUserModel(user)) return user;
        }
    }
    return nil;
}

static NSString *DYOrigCurrentAccountAvatarURL(void) {
    static NSString *cachedURL = nil;
    static NSTimeInterval cachedAt = 0;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (cachedURL.length && now - cachedAt < 120.0) return cachedURL;

    NSString *url = DYOrigAvatarURLForUserModel(DYOrigCurrentLoggedInUserModel());
    if (!url.length) {
        for (id target in DYOrigCollectUserServiceTargets()) {
            for (NSString *k in @[@"currentLoginPassportAvatarURL", @"passportAvatarURL", @"avatarURLString"]) {
                id raw = DYOrigCallObject(target, k);
                NSString *s = DYOrigNormalizedAvatarURL(raw);
                if (s.length) { url = s; break; }
            }
            if (url.length) break;
        }
    }
    if (url.length) {
        cachedURL = [url copy];
        cachedAt = now;
    }
    return url;
}
// 底部 Tab 栏最右「我」Tab 的已加载圆形头像 UIImage（当前登录账号本人头像的本地即时图）
static void DYOrigCollectTabBarAvatarCandidates(UIView *view, UIView *tabBar, NSMutableArray *out, NSUInteger depth) {
    if (!view || !tabBar || depth > 10) return;
    @try {
        if ([view isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)view;
            UIImage *img = iv.image;
            if (img && !img.isSymbolImage && !iv.hidden && iv.alpha > 0.1 && !(gDYOrigCapsuleHost && [iv isDescendantOfView:gDYOrigCapsuleHost])) {
                CGSize sz = img.size;
                CGFloat ratio = sz.height > 0 ? (sz.width / sz.height) : 0;
                if (sz.width >= 20 && sz.height >= 20 && ratio >= 0.82 && ratio <= 1.22) {
                    CGRect r = [iv convertRect:iv.bounds toView:tabBar];
                    CGFloat barW = tabBar.bounds.size.width;
                    CGFloat xCenter = CGRectGetMidX(r);
                    BOOL inRightmostTab = (barW > 0 && xCenter >= barW * 0.78);
                    BOOL circle = iv.layer.cornerRadius > 2.0;
                    if (inRightmostTab || circle) {
                        NSInteger score = (circle ? 30 : 0) + (inRightmostTab ? 20 : 0);
                        [out addObject:@[@(score), img]];
                    }
                }
            }
        }
        for (UIView *sub in view.subviews) {
            DYOrigCollectTabBarAvatarCandidates(sub, tabBar, out, depth + 1);
        }
    } @catch (NSException *exception) {
        (void)exception;
    }
}

static void DYOrigFindFirstTabBarInView(UIView *view, NSUInteger depth, NSMutableSet *visited, NSMutableArray *out) {
    if (!view || depth > 16 || visited.count > 1200 || out.count > 0) return;
    NSValue *key = [NSValue valueWithNonretainedObject:view];
    if ([visited containsObject:key]) return;
    [visited addObject:key];
    BOOL isTabBar = [view isKindOfClass:UITabBar.class];
    if (!isTabBar) {
        NSString *cname = NSStringFromClass([view class]).lowercaseString;
        if ([cname containsString:@"tabbar"] && [view isKindOfClass:UIView.class] && ![view isKindOfClass:UIWindow.class]) {
            UIWindow *w = view.window;
            CGRect wr = w ? [view convertRect:view.bounds toView:w] : view.frame;
            CGFloat scrW = w ? w.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
            CGFloat scrH = w ? w.bounds.size.height : UIScreen.mainScreen.bounds.size.height;
            if (scrW > 0 && view.bounds.size.width >= scrW * 0.72 && view.bounds.size.height >= 36 && view.bounds.size.height <= 150 && CGRectGetMaxY(wr) >= scrH * 0.8) {
                isTabBar = YES;
            }
        }
    }
    if (isTabBar) {
        [out addObject:view];
        return;
    }
    for (UIView *sub in view.subviews) {
        if (out.count > 0) break;
        DYOrigFindFirstTabBarInView(sub, depth + 1, visited, out);
    }
}

static UIImage *DYOrigCurrentUserTabAvatarImage(void) {
    @try {
        NSMutableArray *tabs = [NSMutableArray array];
        NSMutableSet *visited = [NSMutableSet set];
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (!w.hidden && w.alpha > 0.01) DYOrigFindFirstTabBarInView(w, 0, visited, tabs);
            }
        }
        for (UIWindow *w in UIApplication.sharedApplication.windows) {
            if (tabs.count > 0) break;
            if (!w.hidden && w.alpha > 0.01) DYOrigFindFirstTabBarInView(w, 0, visited, tabs);
        }
        UIView *tabBar = tabs.firstObject;
        if (!tabBar) return nil;
        NSMutableArray *cands = [NSMutableArray array];
        DYOrigCollectTabBarAvatarCandidates(tabBar, tabBar, cands, 0);
        if (cands.count == 0) return nil;
        [cands sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
            NSInteger a = [obj1[0] integerValue], b = [obj2[0] integerValue];
            if (a == b) return NSOrderedSame;
            return a > b ? NSOrderedAscending : NSOrderedDescending;
        }];
        UIImage *img = cands.firstObject[1];
        return [img isKindOfClass:UIImage.class] ? img : nil;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

#pragma mark - 原画候选提取（字段与抖音优化 0x2fc86c / 0x501b5c 一致）

static BOOL DYOrigLooksLikeImageURL(NSString *u);
static BOOL DYOrigIsWebpageURL(NSString *u);
static id DYOrigResolveJSONContainer(id raw);

static BOOL DYOrigIsUsableNativeVideoURL(NSString *url) {
    if (![url isKindOfClass:NSString.class] || url.length < 12) return NO;
    NSString *lower = [url lowercaseString];
    if (![lower hasPrefix:@"http://"] && ![lower hasPrefix:@"https://"]) return NO;
    // 抖音优化 0x118cc68 黑名单 + DASH
    NSArray<NSString *> *black = @[@"m3u8", @"mpd", @"mp3", @"m4a", @"aac", @"jpg", @"jpeg", @"png", @"webp", @"image"];
    for (NSString *b in black) {
        if ([lower containsString:b]) return NO;
    }
    if ([lower containsString:@"mime_type=video_dash"] || [lower containsString:@"mime_type=application"]) return NO;
    if (DYOrigLooksLikeImageURL(lower)) return NO;
    if (DYOrigIsWebpageURL(lower)) return NO;
    return YES;
}

static void DYOrigAppendStringURL(NSString *raw, NSMutableArray<NSString *> *out) {
    if (![raw isKindOfClass:NSString.class]) return;
    NSString *t = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([t.lowercaseString hasPrefix:@"http://"]) t = [@"https://" stringByAppendingString:[t substringFromIndex:7]];
    if (!DYOrigIsUsableNativeVideoURL(t)) return;
    if (![out containsObject:t]) [out addObject:t];
}

// 抖音优化 URL 列表字段（0x118cc38）
static NSArray<NSString *> *DYOrigURLListKeys(void) {
    return @[@"originURLList", @"URLList", @"urlList", @"url_list", @"playURLList", @"url", @"URL", @"src"];
}

// 抖音优化 playAddr 容器字段（0x118cc98）
static NSArray<NSString *> *DYOrigURLContainerKeys(void) {
    return @[@"playAddr", @"play_addr", @"playURL", @"play_url", @"h264URL"];
}

static void DYOrigCollectURLsFromValue(id value, NSMutableArray<NSString *> *out, NSUInteger depth) {
    if (!value || value == NSNull.null || depth > 5) return;
    if ([value isKindOfClass:NSString.class]) {
        DYOrigAppendStringURL((NSString *)value, out);
        return;
    }
    if ([value isKindOfClass:NSURL.class]) {
        DYOrigAppendStringURL([(NSURL *)value absoluteString], out);
        return;
    }
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value) {
            DYOrigCollectURLsFromValue(item, out, depth + 1);
        }
        return;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *d = (NSDictionary *)value;
        for (NSString *k in DYOrigURLListKeys()) {
            id v = d[k];
            if (v) DYOrigCollectURLsFromValue(v, out, depth + 1);
        }
        for (NSString *k in DYOrigURLContainerKeys()) {
            id v = d[k];
            if (v) DYOrigCollectURLsFromValue(v, out, depth + 1);
        }
        id alt = d[@"alternative_urls"];
        if (alt) DYOrigCollectURLsFromValue(alt, out, depth + 1);
        return;
    }
    // 模型对象（AWEURLModel / AWEVideoBitrateModel 等）
    for (NSString *k in DYOrigURLListKeys()) {
        id v = DYOrigProp(value, k);
        if (v && v != value) DYOrigCollectURLsFromValue(v, out, depth + 1);
    }
    for (NSString *k in DYOrigURLContainerKeys()) {
        id v = DYOrigProp(value, k);
        if (v && v != value) DYOrigCollectURLsFromValue(v, out, depth + 1);
    }
    id alt = DYOrigProp(value, @"alternative_urls");
    if (alt && alt != value) DYOrigCollectURLsFromValue(alt, out, depth + 1);
}

static double DYOrigBitrateScore(id bs) {
    return DYOrigDoubleFromKeys(bs, @[@"bitrate", @"bit_rate", @"videoBitrate", @"realBitrate"]);
}

// 判断两个 URL 是否同一码率流（aweme/v1/play 必须同时比较 video_id 与 ratio）
static BOOL DYOrigURLsSameStream(NSString *u1, NSString *u2) {
    if (u1.length == 0 || u2.length == 0) return NO;
    if ([u1 isEqualToString:u2]) return YES;
    NSURL *url1 = [NSURL URLWithString:u1];
    NSURL *url2 = [NSURL URLWithString:u2];
    if (!url1 || !url2) return NO;
    if ([url1.path hasPrefix:@"/aweme/v1/play"] || [url2.path hasPrefix:@"/aweme/v1/play"]) {
        NSURLComponents *c1 = [NSURLComponents componentsWithURL:url1 resolvingAgainstBaseURL:NO];
        NSURLComponents *c2 = [NSURLComponents componentsWithURL:url2 resolvingAgainstBaseURL:NO];
        NSString *vid1 = nil, *vid2 = nil, *r1 = nil, *r2 = nil;
        for (NSURLQueryItem *it in c1.queryItems) {
            if ([it.name isEqualToString:@"video_id"]) vid1 = it.value;
            if ([it.name isEqualToString:@"ratio"]) r1 = it.value;
        }
        for (NSURLQueryItem *it in c2.queryItems) {
            if ([it.name isEqualToString:@"video_id"]) vid2 = it.value;
            if ([it.name isEqualToString:@"ratio"]) r2 = it.value;
        }
        if (vid1.length && vid2.length) {
            return [vid1 isEqualToString:vid2] && (r1.length == 0 || r2.length == 0 || [r1 isEqualToString:r2]);
        }
        return NO;
    }
    if (url1.path.length >= 20 && url2.path.length >= 20 && [url1.path isEqualToString:url2.path]) return YES;
    return NO;
}

static BOOL DYOrigGroupIsCurrentStream(NSArray<NSString *> *urls, NSString *currentURL) {
    if (!currentURL.length || !urls.count) return NO;
    // 若当前 URL 是本地代理地址而 urls 是远程地址，按 group 前缀与路径比对；命中任一即视为当前流
    NSUInteger checkCount = MIN(urls.count, (NSUInteger)3);
    for (NSUInteger i = 0; i < checkCount; i++) {
        if (DYOrigURLsSameStream(urls[i], currentURL)) return YES;
    }
    return NO;
}

// 从 gearName（如 4k / 2k / 1080p）估计分辨率，用于 AWEVideoBSModel（自身无 width/height 属性）排档位
static void DYOrigEstimateDimsFromGearName(id item, NSInteger vmW, NSInteger vmH, NSInteger *outW, NSInteger *outH) {
    NSString *gear = nil;
    for (NSString *k in @[@"gearName", @"gear_name", @"gear", @"ratio", @"qualityName", @"definition"]) {
        id v = DYOrigProp(item, k);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) { gear = [(NSString *)v lowercaseString]; break; }
    }
    if (!gear.length) return;
    NSInteger longSide = 0, shortSide = 0;
    if ([gear containsString:@"4k"] || [gear containsString:@"2160"]) { longSide = 3840; shortSide = 2160; }
    else if ([gear containsString:@"2k"] || [gear containsString:@"1440"]) { longSide = 2560; shortSide = 1440; }
    else if ([gear containsString:@"1080"]) { longSide = 1920; shortSide = 1080; }
    else if ([gear containsString:@"720"]) { longSide = 1280; shortSide = 720; }
    else if ([gear containsString:@"540"]) { longSide = 960; shortSide = 540; }
    else if ([gear containsString:@"480"]) { longSide = 854; shortSide = 480; }
    if (longSide > 0 && shortSide > 0) {
        BOOL landscape = (vmW > vmH);
        if (outW) *outW = landscape ? longSide : shortSide;
        if (outH) *outH = landscape ? shortSide : longSide;
    }
}

static NSDictionary *DYOrigGroupFromBitrateItem(id item, id videoModel, NSInteger vmW, NSInteger vmH, NSString *currentURL, BOOL fromOrigin) {
    (void)videoModel;
    if ([item isKindOfClass:NSString.class] || [item isKindOfClass:NSData.class]) {
        item = DYOrigResolveJSONContainer(item);
    }
    if (!item || item == NSNull.null) return nil;
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    DYOrigCollectURLsFromValue(item, urls, 0);
    if (urls.count == 0) return nil;
    if (urls.count > 4) urls = [[urls subarrayWithRange:NSMakeRange(0, 4)] mutableCopy];

    NSArray<NSString *> *wk = @[@"imageWidth", @"width", @"videoWidth", @"video_width", @"bitWidth", @"playWidth"];
    NSArray<NSString *> *hk = @[@"imageHeight", @"height", @"videoHeight", @"video_height", @"bitHeight", @"playHeight"];
    NSInteger realW = DYOrigIntegerFromKeys(item, wk);
    NSInteger realH = DYOrigIntegerFromKeys(item, hk);
    for (NSString *ck in @[@"playAddr", @"play_addr", @"playURL", @"play_url", @"h264URL"]) {
        id container = DYOrigProp(item, ck);
        if (!container || container == NSNull.null) continue;
        if (realW <= 0) realW = DYOrigIntegerFromKeys(container, wk);
        if (realH <= 0) realH = DYOrigIntegerFromKeys(container, hk);
    }
    if (realW <= 0 || realH <= 0) {
        for (NSString *ek in @[@"videoExtraDic", @"videoExtra", @"extra"]) {
            id ex = DYOrigResolveJSONContainer(DYOrigProp(item, ek));
            if (!ex || ex == NSNull.null) continue;
            if (realW <= 0) realW = DYOrigIntegerFromKeys(ex, wk);
            if (realH <= 0) realH = DYOrigIntegerFromKeys(ex, hk);
        }
    }
    NSInteger gearW = 0, gearH = 0;
    if (realW <= 0 || realH <= 0) {
        DYOrigEstimateDimsFromGearName(item, vmW, vmH, &gearW, &gearH);
        if (realW <= 0 && gearW > 0) realW = gearW;
        if (realH <= 0 && gearH > 0) realH = gearH;
    }
    NSInteger pixels = (realW > 0 && realH > 0) ? (NSInteger)((double)realW * (double)realH) : 0;
    if (pixels > 8847360) return nil;
    if (DYOrigGroupIsCurrentStream(urls, currentURL)) return nil;

    double br = DYOrigBitrateScore(item);
    NSString *pbKey = nil;
    id playAddr = DYOrigProp(item, @"playAddr");
    if (playAddr) {
        id keyObj = DYOrigProp(playAddr, @"key");
        if ([keyObj isKindOfClass:NSString.class]) pbKey = keyObj;
        if (!pbKey.length) {
            id keyObj2 = DYOrigProp(playAddr, @"urlKey");
            if ([keyObj2 isKindOfClass:NSString.class]) pbKey = keyObj2;
        }
    }

    // sortPixels：已知像素优先；未知像素的 origin 原画档给一个 vmW*vmH 的候选排序分（不写入 pixels 以免虚报）
    NSInteger vmPix = (vmW > 0 && vmH > 0) ? MIN((NSInteger)((double)vmW * (double)vmH), (NSInteger)8294400) : 0;
    NSInteger sortPixels = pixels > 0 ? pixels : (fromOrigin ? vmPix : 0);

    NSMutableDictionary *g = [NSMutableDictionary dictionary];
    g[@"urls"] = [urls copy];
    if (realW > 0) g[@"w"] = @(realW);
    if (realH > 0) g[@"h"] = @(realH);
    g[@"pixels"] = @(MAX(0, pixels));
    g[@"sortPixels"] = @(MAX(0, sortPixels));
    g[@"fromOrigin"] = @(fromOrigin);
    g[@"fps"] = @(DYOrigDoubleFromKeys(item, @[@"videoFPS", @"fps", @"FPS", @"video_fps"]));
    g[@"bitrate"] = @(br);
    if (pbKey.length) g[@"playbackKey"] = pbKey;
    return g;
}

static NSArray *DYOrigNormalizedBitrateItems(id raw) {
    id resolved = raw;
    if ([resolved isKindOfClass:NSData.class]) {
        resolved = [NSJSONSerialization JSONObjectWithData:(NSData *)resolved options:0 error:nil];
    } else if ([resolved isKindOfClass:NSString.class]) {
        NSData *d = [(NSString *)resolved dataUsingEncoding:NSUTF8StringEncoding];
        if (d) resolved = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    }
    if ([resolved isKindOfClass:NSArray.class]) return (NSArray *)resolved;
    if ([resolved isKindOfClass:NSDictionary.class]) {
        NSArray *vals = [(NSDictionary *)resolved allValues];
        return [vals sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
            double sa = DYOrigBitrateScore(obj1), sb = DYOrigBitrateScore(obj2);
            if (sa == sb) return NSOrderedSame;
            return sa > sb ? NSOrderedAscending : NSOrderedDescending;
        }];
    }
    return @[];
}

// 抖音优化 0x4f2ffc + 0x7b8d34：/aweme/v1/play 通过 ratio 参数下发对应清晰度片源（default 为默认源，4k 请求 4K 片源）
static NSString *DYOrigBuildPlayURLWithRatio(NSString *uri, NSString *ratio) {
    if (![uri isKindOfClass:NSString.class] || uri.length == 0) return nil;
    if (![ratio isKindOfClass:NSString.class] || ratio.length == 0) ratio = @"default";
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
    if ([uri rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return nil;

    NSURLComponents *comp = [NSURLComponents componentsWithString:@"https://www.douyin.com/aweme/v1/play/"];
    comp.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"video_id" value:uri],
        [NSURLQueryItem queryItemWithName:@"ratio" value:ratio],
        [NSURLQueryItem queryItemWithName:@"line" value:@"0"]
    ];
    return comp.URL.absoluteString;
}

static id DYOrigResolveJSONContainer(id raw) {
    id resolved = raw;
    for (int round = 0; round < 2; round++) {
        if ([resolved isKindOfClass:NSData.class]) {
            resolved = [NSJSONSerialization JSONObjectWithData:(NSData *)resolved options:0 error:nil];
        } else if ([resolved isKindOfClass:NSString.class]) {
            NSString *s = [(NSString *)resolved stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (![s hasPrefix:@"{"] && ![s hasPrefix:@"["]) return nil;
            NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
            resolved = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        } else {
            break;
        }
    }
    return resolved;
}

static NSArray<NSString *> *DYOrigExtraBitrateKeys(void) {
    return @[@"bitrateModels_origin", @"bitrateRawData", @"manualBitrateModels", @"bitrateModels", @"bitRateList", @"bit_rate", @"bitrate_models"];
}

static BOOL DYOrigValueLooksLikeBitrateItem(id v) {
    if (!v || v == NSNull.null) return NO;
    for (NSString *k in @[@"playAddr", @"play_addr", @"originURLList", @"urlList", @"playURLList", @"playURL", @"url", @"alternative_urls"]) {
        id val = DYOrigProp(v, k);
        if (val && val != NSNull.null) return YES;
    }
    return NO;
}

static void DYOrigAppendItemGroup(id item, id videoModel, NSInteger vmW, NSInteger vmH, NSString *excludeURL,
                                  NSMutableArray<NSDictionary *> *outGroups, NSMutableSet<NSString *> *seenPrimary, BOOL fromOrigin) {
    if ([item isKindOfClass:NSString.class] || [item isKindOfClass:NSData.class]) {
        item = DYOrigResolveJSONContainer(item);
    }
    if (!DYOrigValueLooksLikeBitrateItem(item)) return;
    NSDictionary *g = DYOrigGroupFromBitrateItem(item, videoModel, vmW, vmH, excludeURL, fromOrigin);
    if (!g) return;
    NSString *p = g[@"urls"][0];
    if (p.length == 0 || [seenPrimary containsObject:p]) return;
    [seenPrimary addObject:p];
    [outGroups addObject:g];
}

// 解析 videoExtraDic / videoExtraDicInfo / videoExtra / video_extra 及 dashInfo / dashDicVideoModel 中嵌套的码率数组（4K 档常藏在这里）
static void DYOrigCollectExtraGroups(id rawExtra, id videoModel, NSInteger vmW, NSInteger vmH, NSString *excludeURL,
                                     NSMutableArray<NSDictionary *> *outGroups, NSMutableSet<NSString *> *seenPrimary, NSUInteger depth, BOOL fromOrigin) {
    if (!rawExtra || rawExtra == NSNull.null || depth > 3 || outGroups.count > 160) return;
    id resolved = DYOrigResolveJSONContainer(rawExtra);
    if (!resolved || resolved == NSNull.null) return;
    if ([resolved isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)resolved) {
            DYOrigAppendItemGroup(item, videoModel, vmW, vmH, excludeURL, outGroups, seenPrimary, fromOrigin);
        }
        return;
    }
    if ([resolved isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)resolved;
        if (DYOrigValueLooksLikeBitrateItem(dict)) {
            DYOrigAppendItemGroup(dict, videoModel, vmW, vmH, excludeURL, outGroups, seenPrimary, fromOrigin);
        }
        NSMutableSet *visitedVals = [NSMutableSet set];
        NSArray<NSString *> *extraKeys = [DYOrigExtraBitrateKeys() arrayByAddingObjectsFromArray:@[@"video_list", @"videoList", @"play_addr", @"playAddr"]];
        for (NSString *bk in extraKeys) {
            id sub = dict[bk];
            if (!sub || sub == NSNull.null) continue;
            [visitedVals addObject:sub];
            id subResolved = DYOrigResolveJSONContainer(sub);
            if ([subResolved isKindOfClass:NSArray.class]) {
                for (id item in (NSArray *)subResolved) {
                    DYOrigAppendItemGroup(item, videoModel, vmW, vmH, excludeURL, outGroups, seenPrimary, fromOrigin);
                }
            } else if ([subResolved isKindOfClass:NSDictionary.class]) {
                for (id val in [(NSDictionary *)subResolved allValues]) {
                    if (DYOrigValueLooksLikeBitrateItem(val)) {
                        DYOrigAppendItemGroup(val, videoModel, vmW, vmH, excludeURL, outGroups, seenPrimary, fromOrigin);
                    } else if (depth + 1 < 3) {
                        DYOrigCollectExtraGroups(val, videoModel, vmW, vmH, excludeURL, outGroups, seenPrimary, depth + 1, fromOrigin);
                    }
                }
            }
        }
        if (depth < 2) {
            NSUInteger checked = 0;
            for (id key in dict) {
                if (checked >= 24) break;
                id val = dict[key];
                if (![val isKindOfClass:NSDictionary.class] && ![val isKindOfClass:NSArray.class] && ![val isKindOfClass:NSString.class]) continue;
                if ([visitedVals containsObject:val]) continue;
                checked += 1;
                DYOrigCollectExtraGroups(val, videoModel, vmW, vmH, excludeURL, outGroups, seenPrimary, depth + 1, fromOrigin);
            }
        }
    }
}

// 抖音优化 0x118e0d8：按 sortPixels（已知 pixels 或 origin 档排序分）-> fps -> bitrate 依次降序
static NSComparisonResult DYOrigCompareGroupsByPixelsFirst(id obj1, id obj2) {
    NSInteger p1 = [obj1[@"sortPixels"] integerValue], p2 = [obj2[@"sortPixels"] integerValue];
    if (p1 != p2) return p1 > p2 ? NSOrderedAscending : NSOrderedDescending;
    double f1 = [obj1[@"fps"] doubleValue], f2 = [obj2[@"fps"] doubleValue];
    if (fabs(f1 - f2) > 0.01) return f1 > f2 ? NSOrderedAscending : NSOrderedDescending;
    double b1 = [obj1[@"bitrate"] doubleValue], b2 = [obj2[@"bitrate"] doubleValue];
    if (b1 == b2) return NSOrderedSame;
    return b1 > b2 ? NSOrderedAscending : NSOrderedDescending;
}

// 抖音优化 0x7b8d34：将 /aweme/v1/play 链接的 query 中 ratio/resolution 等键替换为指定 ratio（不带 SJJ 内部标记参数）
static NSString *DYOrigRewritePlayURLRatio(NSString *baseURL, NSString *ratio) {
    if (![baseURL isKindOfClass:NSString.class] || baseURL.length == 0) return nil;
    NSURL *url = [NSURL URLWithString:baseURL];
    if (!url) return nil;
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *path = url.path.lowercaseString ?: @"";
    if (![path containsString:@"/aweme/v1/play"]) return nil;
    if (![host containsString:@"douyin.com"] && ![host containsString:@"amemv.com"]) return nil;

    NSURLComponents *comp = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSSet *dropKeys = [NSSet setWithArray:@[@"ratio", @"resolution", @"video_quality", @"play_addr_quality", @"sjj_pro_direct", @"sjj_pro_signed"]];
    NSMutableArray<NSURLQueryItem *> *kept = [NSMutableArray array];
    NSMutableSet<NSString *> *seenNames = [NSMutableSet set];
    for (NSURLQueryItem *it in comp.queryItems) {
        NSString *lower = it.name.lowercaseString ?: @"";
        if (lower.length == 0 || [dropKeys containsObject:lower] || [seenNames containsObject:lower]) continue;
        [seenNames addObject:lower];
        [kept addObject:it];
    }
    [kept addObject:[NSURLQueryItem queryItemWithName:@"ratio" value:ratio]];
    comp.queryItems = kept;
    return comp.URL.absoluteString;
}

// 抖音优化 playURL/setBitrateModels 注入 ratio=4k&sjj_pro_signed=1 的机制等价实现：
// 收集 playURL 与各码率模型里的 /aweme/v1/play 基础 URL，改写为 ratio=4k，同时生成干净的 video_id + ratio=4k 官方链接
static NSArray<NSString *> *DYOrigCollectRatio4KPlayURLs(id videoModel, NSString **outURI) {
    NSMutableArray *urlContainers = [NSMutableArray array];
    for (NSString *ck in @[@"playURL", @"play_url", @"playAddr", @"h264URL"]) {
        id c = DYOrigProp(videoModel, ck);
        if (c && c != NSNull.null) [urlContainers addObject:c];
    }
    for (NSString *field in @[@"bitrateModels_origin", @"manualBitrateModels", @"bitrateModels"]) {
        id raw = DYOrigProp(videoModel, field);
        for (id item in DYOrigNormalizedBitrateItems(raw)) {
            if (urlContainers.count >= 64) break;
            id pa = DYOrigProp(item, @"playAddr");
            [urlContainers addObject:(pa ?: item)];
        }
    }

    NSMutableArray<NSString *> *ratioURLs = [NSMutableArray array];
    NSString *foundURI = nil;
    for (id container in urlContainers) {
        NSMutableArray<NSString *> *found = [NSMutableArray array];
        DYOrigCollectURLsFromValue(container, found, 0);
        for (NSString *u in found) {
            if (![u isKindOfClass:NSString.class]) continue;
            NSString *ru = DYOrigRewritePlayURLRatio(u, @"4k");
            if (ru.length && ![ratioURLs containsObject:ru] && ratioURLs.count < 6) {
                [ratioURLs addObject:ru];
            }
            if (!foundURI.length) {
                NSURLComponents *c = [NSURLComponents componentsWithString:u];
                for (NSURLQueryItem *it in c.queryItems) {
                    if ([it.name isEqualToString:@"video_id"] && it.value.length) {
                        if (DYOrigBuildPlayURLWithRatio(it.value, @"4k").length) {
                            foundURI = it.value;
                            break;
                        }
                    }
                }
            }
        }
    }

    if (!foundURI.length) {
        for (NSString *uk in @[@"uri", @"URI", @"videoURI", @"videoUri"]) {
            id cand = DYOrigProp(videoModel, uk);
            if (![cand isKindOfClass:NSString.class]) continue;
            if (DYOrigBuildPlayURLWithRatio(cand, @"4k").length) { foundURI = cand; break; }
        }
    }
    if (!foundURI.length) {
        for (id container in urlContainers) {
            id cand = DYOrigProp(container, @"uri");
            if (![cand isKindOfClass:NSString.class]) continue;
            if (DYOrigBuildPlayURLWithRatio(cand, @"4k").length) { foundURI = cand; break; }
        }
    }

    NSString *clean4K = DYOrigBuildPlayURLWithRatio(foundURI, @"4k");
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    if (clean4K.length) [ordered addObject:clean4K];
    for (NSString *ru in ratioURLs) {
        if (![ordered containsObject:ru] && ordered.count < 4) [ordered addObject:ru];
    }
    if (outURI) *outURI = foundURI;
    return [ordered copy];
}

static NSArray<NSDictionary *> *DYOrigBuildNativeOriginalGroups(id videoModel, NSString *currentURL, BOOL allowCurrentURL) {
    NSMutableArray<NSDictionary *> *allGroups = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPrimary = [NSMutableSet set];
    NSString *excludeURL = allowCurrentURL ? nil : currentURL;

    NSInteger vmW = DYOrigIntegerFromKeys(videoModel, @[@"width", @"imageWidth", @"videoWidth"]);
    NSInteger vmH = DYOrigIntegerFromKeys(videoModel, @[@"height", @"imageHeight", @"videoHeight"]);

    // 1. 抖音优化码率模型字段（0x118cbc0）统一进入候选池按 sortPixels/fps/bitrate 排序
    // bitrateModels_origin 是原画列表，排最优先探测的档位来源
    NSArray<NSString *> *bitrateFields = @[@"bitrateModels_origin", @"bitrateRawData", @"manualBitrateModels", @"bitrateModels", @"bitRateList", @"bit_rate"];
    for (NSString *field in bitrateFields) {
        id raw = DYOrigProp(videoModel, field);
        if (!raw || raw == NSNull.null) continue;
        NSArray *items = DYOrigNormalizedBitrateItems(raw);
        BOOL fromOrigin = [field isEqualToString:@"bitrateModels_origin"];
        for (id item in items) {
            DYOrigAppendItemGroup(item, videoModel, vmW, vmH, excludeURL, allGroups, seenPrimary, fromOrigin);
        }
    }

    // 2. 补挖 videoExtraDic / videoExtra 与 dashInfo / dashDicVideoModel 中的高清档位
    for (NSString *ek in @[@"videoExtraDic", @"videoExtraDicInfo", @"videoExtra", @"video_extra", @"dashInfo", @"dashDicVideoModel"]) {
        id extraRaw = DYOrigProp(videoModel, ek);
        if (extraRaw && extraRaw != NSNull.null) {
            DYOrigCollectExtraGroups(extraRaw, videoModel, vmW, vmH, excludeURL, allGroups, seenPrimary, 0, NO);
        }
    }

    // 全局按 sortPixels -> fps -> bitrate 降序排，再按同流去重（严禁不同清晰度混在同一组 urls 里）
    [allGroups sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        return DYOrigCompareGroupsByPixelsFirst(obj1, obj2);
    }];
    NSMutableArray<NSDictionary *> *ranked = [NSMutableArray array];
    for (NSDictionary *g in allGroups) {
        NSString *u0 = g[@"urls"][0];
        BOOL dup = NO;
        for (NSDictionary *kept in ranked) {
            if (DYOrigURLsSameStream(u0, kept[@"urls"][0])) { dup = YES; break; }
        }
        if (!dup) [ranked addObject:g];
    }

    // 3. 兜底：original_play（ratio=default，独立单 URL 组）与 video 直接 playURL（不混进高清组，也不虚报像素）
    NSString *origPlayURL = nil;
    NSString *foundURI = nil;
    id directPlayAddr = DYOrigProp(videoModel, @"playAddr");
    if (!directPlayAddr || directPlayAddr == NSNull.null) directPlayAddr = DYOrigProp(videoModel, @"play_addr");
    NSMutableArray *uriSources = [NSMutableArray arrayWithObject:videoModel];
    if (directPlayAddr) [uriSources addObject:directPlayAddr];
    for (id srcObj in uriSources) {
        for (NSString *uk in @[@"URI", @"uri", @"videoURI", @"videoUri", @"videoId", @"video_id", @"vid"]) {
            id cand = DYOrigProp(srcObj, uk);
            if (![cand isKindOfClass:NSString.class]) continue;
            NSString *built = DYOrigBuildPlayURLWithRatio(cand, @"default");
            if (built.length) { origPlayURL = built; foundURI = cand; break; }
        }
        if (origPlayURL.length) break;
    }

    NSString *ratio4KURI = nil;
    NSArray<NSString *> *ratio4KURLs = DYOrigCollectRatio4KPlayURLs(videoModel, &ratio4KURI);

    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSInteger kw = (vmW > vmH) ? 3840 : 2160;
    NSInteger kh = (vmW > vmH) ? 2160 : 3840;
    if (ratio4KURLs.count) {
        // 第 1 组：ratio=4k 官方 4K 片源（与抖音优化 playURL 改写一致），同组 URLs 均为 ratio=4k
        [result addObject:@{
            @"urls": [ratio4KURLs subarrayWithRange:NSMakeRange(0, MIN(ratio4KURLs.count, (NSUInteger)4))],
            @"w": @(kw), @"h": @(kh),
            @"pixels": @(8294400), @"sortPixels": @(8294400),
            @"fps": @0.0, @"bitrate": @0.0,
            @"playbackKey": ratio4KURI ?: ratio4KURLs[0]
        }];
        // 第 2 组：纯 video_id + ratio=4k 单独作为独立候选
        NSString *first4K = ratio4KURLs.firstObject;
        if (first4K.length) {
            [result addObject:@{
                @"urls": @[first4K],
                @"w": @(kw), @"h": @(kh),
                @"pixels": @(8294400), @"sortPixels": @(8294400),
                @"fps": @0.0, @"bitrate": @0.0,
                @"playbackKey": ratio4KURI ?: first4K
            }];
        }
    }

    // 第 3..4 组：只补真实宽高像素已达 4K 的现成组（不按 gearName 虚估像素），总候选严格不超过 4 组
    for (NSDictionary *g in ranked) {
        if (result.count >= 4) break;
        if ([g[@"pixels"] integerValue] < (NSInteger)(8294400 * 0.85)) continue;
        NSString *u0 = g[@"urls"][0];
        BOOL dup = NO;
        for (NSDictionary *kept in result) {
            if (DYOrigURLsSameStream(u0, kept[@"urls"][0])) { dup = YES; break; }
        }
        if (!dup) [result addObject:g];
    }
    if (result.count == 0 && origPlayURL.length && (allowCurrentURL || !DYOrigGroupIsCurrentStream(@[origPlayURL], currentURL))) {
        [result addObject:@{
            @"urls": @[origPlayURL],
            @"w": @(MAX(vmW, 0)), @"h": @(MAX(vmH, 0)),
            @"pixels": @0, @"sortPixels": @0, @"isFallback": @YES,
            @"fps": @0.0, @"bitrate": @0.0,
            @"playbackKey": foundURI ?: origPlayURL
        }];
    }
    return [result copy];
}

#pragma mark - 当前播放器与内核查找

static NSHashTable *gDYOrigLivePlayers = nil;
static __weak id gDYOrigLastActivePlayer = nil;

static void DYOrigTrackPlayer(id player) {
    if (!player) return;
    @synchronized (DYOrigSharedLock()) {
        if (!gDYOrigLivePlayers) gDYOrigLivePlayers = [NSHashTable weakObjectsHashTable];
        [gDYOrigLivePlayers addObject:player];
        gDYOrigLastActivePlayer = player;
    }
}

static void DYOrigCollectViewControllers(UIViewController *vc, NSMutableArray<UIViewController *> *out, NSMutableSet *visited, NSUInteger depth) {
    if (!vc || depth > 24 || visited.count > 500) return;
    NSValue *key = [NSValue valueWithNonretainedObject:vc];
    if ([visited containsObject:key]) return;
    [visited addObject:key];
    [out addObject:vc];
    for (UIViewController *child in vc.childViewControllers) {
        DYOrigCollectViewControllers(child, out, visited, depth + 1);
    }
    if (vc.presentedViewController) {
        DYOrigCollectViewControllers(vc.presentedViewController, out, visited, depth + 1);
    }
}

static BOOL DYOrigIsIgnoredClass(id obj) {
    NSString *name = NSStringFromClass([obj class]);
    for (NSString *prefix in @[@"UIView", @"UITableView", @"UICollectionView", @"UILabel", @"UIButton", @"UIImage", @"CALayer", @"NS", @"__", @"OS_", @"UI"]) {
        if ([name hasPrefix:prefix]) return YES;
    }
    if ([name containsString:@"LongPressPanel"] || [name containsString:@"Comment"]) return YES;
    return NO;
}

static BOOL DYOrigIsEngineLike(id obj) {
    Class ttClass = NSClassFromString(@"TTVideoEngine");
    if (ttClass && [obj isKindOfClass:ttClass]) return YES;
    return [obj respondsToSelector:NSSelectorFromString(@"setPlaySource:")] &&
           [obj respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")];
}

static BOOL DYOrigIsBDSPlayerLike(id obj) {
    if (DYOrigIsEngineLike(obj)) return NO;
    return [obj respondsToSelector:NSSelectorFromString(@"setSource:")] &&
           [obj respondsToSelector:NSSelectorFromString(@"prepareToPlay")] &&
           [obj respondsToSelector:NSSelectorFromString(@"play")] &&
           [obj respondsToSelector:NSSelectorFromString(@"stop")];
}

static NSInteger DYOrigScoreRootCandidate(id obj, NSString *awemeId, UIViewController *topVisibleVC) {
    if (!obj || DYOrigIsIgnoredClass(obj)) return -1000;
    NSInteger score = 0;
    NSString *cid = DYOrigContainerAwemeID(obj);
    if (cid.length && awemeId.length && [cid isEqualToString:awemeId]) score += 200;

    if ([obj isKindOfClass:UIViewController.class]) {
        UIViewController *vc = (UIViewController *)obj;
        if (vc.isViewLoaded && vc.view.window) score += 50;
        if (vc == topVisibleVC) score += 30;
    }
    NSString *clsName = NSStringFromClass([obj class]);
    if ([clsName containsString:@"Live"] && [clsName containsString:@"Player"] && !awemeId.length) score -= 60;
    if (DYOrigProp(obj, @"playerController") != nil) score += 25;
    if (DYOrigDoubleCall(obj, @"currentPlaybackTime") > 0.2 || DYOrigDoubleCall(obj, @"currPlaybackTime") > 0.2) score += 20;
    if (gDYOrigLastActivePlayer && obj == gDYOrigLastActivePlayer) score += 40;
    return score;
}

static NSArray<id> *DYOrigFindCandidateRoots(id aweme) {
    NSString *awemeId = DYOrigAwemeID(aweme);
    NSMutableArray<id> *pool = [NSMutableArray array];
    UIViewController *topVC = DY778TopController();

    @synchronized (DYOrigSharedLock()) {
        if (gDYOrigLivePlayers) [pool addObjectsFromArray:gDYOrigLivePlayers.allObjects];
        if (gDYOrigLastActivePlayer) [pool addObject:gDYOrigLastActivePlayer];
    }

    // 抖音优化从 AWELongPressPanelManager 获取当前 playerController
    Class panelCls = NSClassFromString(@"AWELongPressPanelManager");
    if (panelCls) {
        id mgr = DYOrigCallObject(panelCls, @"shareInstance");
        if (mgr) {
            id pc1 = DYOrigProp(mgr, @"currentPlayerController");
            if (pc1) [pool addObject:pc1];
            id cfg = DYOrigProp(mgr, @"config");
            id ic = DYOrigProp(cfg, @"interactionController");
            id pc2 = DYOrigProp(ic, @"currentPlayerController");
            if (pc2) [pool addObject:pc2];
        }
    }

    NSMutableArray<UIViewController *> *vcs = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.hidden || w.alpha < 0.01) continue;
            DYOrigCollectViewControllers(w.rootViewController, vcs, [NSMutableSet set], 0);
        }
    }
    if (vcs.count == 0 && UIApplication.sharedApplication.keyWindow.rootViewController) {
        DYOrigCollectViewControllers(UIApplication.sharedApplication.keyWindow.rootViewController, vcs, [NSMutableSet set], 0);
    }

    for (UIViewController *vc in vcs) {
        NSString *cls = NSStringFromClass([vc class]);
        BOOL interesting = [cls isEqualToString:@"AWEDPlayerViewController_Merge"] ||
                           [cls isEqualToString:@"AWEDPlayerFeedPlayerViewController"] ||
                           [cls isEqualToString:@"AWEPlayVideoViewController"] ||
                           [cls isEqualToString:@"AWEDPlayerVideoController"] ||
                           [cls isEqualToString:@"AWEDPlayerVideoController_Merge"] ||
                           [cls isEqualToString:@"AWEPlayInteractionViewController"] ||
                           [cls isEqualToString:@"AWEFeedDPlayerController"];
        if (interesting) {
            [pool addObject:vc];
            for (NSString *prop in @[@"playerController", @"videoController", @"generalPlayer", @"playVideoViewController", @"playerViewController", @"currentPlayer"]) {
                id child = DYOrigProp(vc, prop);
                if (child && child != vc) [pool addObject:child];
            }
        }
    }

    NSMutableArray *scored = [NSMutableArray array];
    NSMutableSet *dedup = [NSMutableSet set];
    for (id obj in pool) {
        if (!obj) continue;
        NSValue *ptr = [NSValue valueWithNonretainedObject:obj];
        if ([dedup containsObject:ptr]) continue;
        [dedup addObject:ptr];
        NSInteger score = DYOrigScoreRootCandidate(obj, awemeId, topVC);
        if (score > 0) [scored addObject:@[@(score), obj]];
    }
    [scored sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        NSArray *a = obj1, *b = obj2;
        NSInteger va = [a[0] integerValue], vb = [b[0] integerValue];
        if (va == vb) return NSOrderedSame;
        return va > vb ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<id> *out = [NSMutableArray array];
    NSUInteger limit = MIN(scored.count, (NSUInteger)12);
    for (NSUInteger i = 0; i < limit; i++) {
        [out addObject:((NSArray *)scored[i])[1]];
    }
    return [out copy];
}

static void DYOrigExploreGraph(NSArray<id> *roots, NSArray<id> **ttEnginesOut, NSArray<id> **uniPlayersOut, NSArray<id> **allPlayerObjsOut) {
    NSMutableArray<id> *queue = [roots mutableCopy];
    NSMutableSet *visited = [NSMutableSet set];
    NSMutableArray *tt = [NSMutableArray array];
    NSMutableArray *uni = [NSMutableArray array];
    NSMutableArray *allP = [NSMutableArray array];

    NSArray<NSString *> *propNames = @[@"playerController", @"videoController", @"generalPlayer", @"playVideoViewController",
                                       @"playerViewController", @"currentPlayer", @"player", @"innerPlayer", @"uniPlayer",
                                       @"ttPlayer", @"engine", @"consumingPlayer"];

    for (NSUInteger qi = 0; qi < queue.count && visited.count < 360; qi++) {
        id obj = queue[qi];
        if (!obj) continue;
        NSValue *key = [NSValue valueWithNonretainedObject:obj];
        if ([visited containsObject:key]) continue;
        [visited addObject:key];

        BOOL isTT = DYOrigIsEngineLike(obj);
        BOOL isUni = DYOrigIsBDSPlayerLike(obj);
        if (isTT && ![tt containsObject:obj]) [tt addObject:obj];
        if (isUni && ![uni containsObject:obj]) [uni addObject:obj];
        if (isTT || isUni) [allP addObject:obj];

        if (DYOrigIsIgnoredClass(obj)) continue;
        if ([obj isKindOfClass:NSString.class] || [obj isKindOfClass:NSNumber.class] || [obj isKindOfClass:NSDictionary.class]) continue;

        for (NSString *p in propNames) {
            id child = DYOrigCallObject(obj, p);
            if (child && child != obj && ![child isKindOfClass:NSValue.class]) {
                NSValue *ck = [NSValue valueWithNonretainedObject:child];
                if (![visited containsObject:ck]) [queue addObject:child];
            }
        }

        Class cls = object_getClass(obj);
        for (int level = 0; level < 2 && cls; level++, cls = class_getSuperclass(cls)) {
            NSString *cname = NSStringFromClass(cls);
            if ([cname isEqualToString:@"NSObject"] || [cname isEqualToString:@"UIViewController"] || [cname isEqualToString:@"UIView"]) break;
            unsigned int count = 0;
            Ivar *ivars = class_copyIvarList(cls, &count);
            if (!ivars) continue;
            for (unsigned int i = 0; i < count && visited.count < 360; i++) {
                const char *type = ivar_getTypeEncoding(ivars[i]);
                if (!type || type[0] != '@') continue;
                @try {
                    id val = object_getIvar(obj, ivars[i]);
                    if (!val || val == obj || DYOrigIsIgnoredClass(val)) continue;
                    NSString *vn = NSStringFromClass([val class]);
                    BOOL isPlayerLike = [vn hasPrefix:@"BDSim"] || [vn hasPrefix:@"ALM"] || [vn hasPrefix:@"TTVideo"] ||
                                        [vn hasPrefix:@"UniA"] || [vn hasPrefix:@"AWEDPlayer"] || [vn hasPrefix:@"AWEPlayVideo"] ||
                                        [vn hasPrefix:@"AWEFeedDPlayer"] || [vn isEqualToString:@"UniAVEngine"];
                    if (!isPlayerLike || [vn containsString:@"Model"] || [vn containsString:@"Source"]) continue;
                    NSValue *vk = [NSValue valueWithNonretainedObject:val];
                    if (![visited containsObject:vk]) [queue addObject:val];
                } @catch (NSException *exception) {
                    (void)exception;
                }
            }
            free(ivars);
        }
    }

    if (ttEnginesOut) *ttEnginesOut = tt;
    if (uniPlayersOut) *uniPlayersOut = uni;
    if (allPlayerObjsOut) *allPlayerObjsOut = allP;
}

static NSString *DYOrigFirstRemoteURL(NSArray<NSString *> *cands) {
    for (NSString *u in cands) {
        if ([u isKindOfClass:NSString.class] && ([u hasPrefix:@"https://"] || [u hasPrefix:@"http://"])) {
            if (![u hasPrefix:@"http://127.0.0.1"] && ![u hasPrefix:@"http://localhost"]) return u;
        }
    }
    for (NSString *u in cands) {
        if ([u isKindOfClass:NSString.class] && u.length > 0) return u;
    }
    return nil;
}

static NSString *DYOrigEngineCurrentURL(id engine, id uniPlayer) {
    // 优先 initialUrlBeforeMdlProxy（MDL 代理开启时 playUrl 可能是 127.0.0.1 本地代理地址）
    NSString *u = DY778Identifier(DYOrigCallObject(engine, @"initialUrlBeforeMdlProxy"));
    if (u.length) return u;
    NSString *cu = DY778Identifier(DYOrigCallObject(engine, @"currentPlayURL"));
    if (!cu.length) cu = DY778Identifier(DYOrigCallObject(engine, @"playUrl"));
    u = DY778Identifier(DYOrigCallObject(uniPlayer, @"currPlayURL"));
    return DYOrigFirstRemoteURL(@[cu ?: @"", u ?: @""]);
}

static id DYOrigBestTTEngine(NSArray *engines) {
    id best = engines.firstObject;
    NSInteger bestScore = -1;
    for (id e in engines) {
        NSInteger s = 0;
        if (DYOrigCallObject(e, @"playSource")) s += 3;
        if (DYOrigEngineCurrentURL(e, nil).length > 0) s += 4;
        if ([e respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")]) s += 5;
        if (s > bestScore) { bestScore = s; best = e; }
    }
    return best;
}

static id DYOrigBestBDSPlayer(NSArray *players) {
    id best = players.firstObject;
    NSInteger bestScore = -1;
    for (id p in players) {
        if (!DYOrigIsBDSPlayerLike(p)) continue;
        NSInteger s = 0;
        if (DYOrigCallObject(p, @"engine")) s += 3;
        if (DYOrigBoolCall(p, @"playing")) s += 3;
        id src = DYOrigCallObject(p, @"source");
        if (src) s += 3;
        NSArray *pu = DYOrigCallObject(src, @"playURLs");
        if ([pu isKindOfClass:NSArray.class] && pu.count > 0) s += 2;
        if (s > bestScore) { bestScore = s; best = p; }
    }
    return best;
}

static void DYOrigFindActivePlayerAndEngine(id aweme, id *playerOut, id *engineOut) {
    NSArray<id> *roots = DYOrigFindCandidateRoots(aweme);
    NSArray *ttEngines = nil, *bdsPlayers = nil;
    DYOrigExploreGraph(roots, &ttEngines, &bdsPlayers, nil);
    id player = DYOrigBestBDSPlayer(bdsPlayers);
    id engine = player ? DYOrigCallObject(player, @"engine") : nil;
    if (!DYOrigIsEngineLike(engine)) engine = DYOrigBestTTEngine(ttEngines);
    if (playerOut) *playerOut = player;
    if (engineOut) *engineOut = engine;
}

static BOOL DYOrigReadCurrentPlaybackTime(id player, id engine, double *outT) {
    double t = player ? DYOrigDoubleCall(player, @"currPlaybackTime") : 0;
    if (t <= 0.01 && player) t = DYOrigDoubleCall(player, @"currentPlaybackTime");
    if (t <= 0.01 && engine) t = DYOrigDoubleCall(engine, @"currentPlaybackTime");
    if (t <= 0.01 && engine) t = DYOrigDoubleCall(engine, @"currPlaybackTime");
    if (t > 0 && isfinite(t) && t < 86400) {
        if (outT) *outT = t;
        return YES;
    }
    return NO;
}

static BOOL DYOrigContextReadSize(id player, id engine, id videoModel, NSInteger expectW, NSInteger expectH, NSInteger *w, NSInteger *h) {
    NSInteger rw = 0, rh = 0;
    NSMutableArray *objs = [NSMutableArray array];
    if (player) [objs addObject:player];
    if (engine) [objs addObject:engine];
    for (id obj in objs) {
        NSInteger vw = [DYOrigNumberValue(obj, @"videoWidth") integerValue];
        NSInteger vh = [DYOrigNumberValue(obj, @"videoHeight") integerValue];
        if (vw > 1 && vh > 1) { rw = vw; rh = vh; break; }
    }

    if ((rw == 0 || rh == 0) && engine) {
        id item = DYOrigCallObject(engine, @"osplayerItem");
        if ([item isKindOfClass:AVPlayerItem.class]) {
            CGSize ps = [(AVPlayerItem *)item presentationSize];
            if (ps.width > 1 && ps.height > 1) {
                rw = (NSInteger)llround(ps.width);
                rh = (NSInteger)llround(ps.height);
            }
        }
    }
    if ((rw == 0 || rh == 0) && player) {
        id assetObj = DYOrigCallObject(player, @"currPlayAsset");
        if ([assetObj isKindOfClass:AVAsset.class]) {
            NSArray<AVAssetTrack *> *tracks = [(AVAsset *)assetObj tracksWithMediaType:AVMediaTypeVideo];
            AVAssetTrack *track = tracks.firstObject;
            if (track) {
                CGSize applied = CGSizeApplyAffineTransform(track.naturalSize, track.preferredTransform);
                if (fabs(applied.width) > 1 && fabs(applied.height) > 1) {
                    rw = (NSInteger)llround(fabs(applied.width));
                    rh = (NSInteger)llround(fabs(applied.height));
                }
            }
        }
    }
    if (rw <= 1 || rh <= 1) {
        if (expectW > 1 && expectH > 1) { rw = expectW; rh = expectH; }
        else {
            NSInteger mw = DYOrigIntegerFromKeys(videoModel, @[@"width", @"videoWidth"]);
            NSInteger mh = DYOrigIntegerFromKeys(videoModel, @[@"height", @"videoHeight"]);
            if (mw > 1 && mh > 1) { rw = mw; rh = mh; }
        }
    }
    if (w) *w = rw;
    if (h) *h = rh;
    return rw > 1 && rh > 1;
}

// 抖音优化 0x2fabe4 / 0x2f5bac：解包 ALMVideoPlayerWrapper（最多 3 层 .player）
static id DYOrigUnwrapALMPlayer(id obj) {
    Class wrapperCls = NSClassFromString(@"ALMVideoPlayerWrapper");
    id cur = obj;
    for (int i = 0; i < 3; i++) {
        if (!cur) break;
        BOOL isWrap = (wrapperCls && [cur isKindOfClass:wrapperCls]) ||
                      [NSStringFromClass([cur class]) isEqualToString:@"ALMVideoPlayerWrapper"];
        if (!isWrap) break;
        id next = DYOrigCallObject(cur, @"player");
        if (!next || next == cur || next == (id)kCFNull) break;
        cur = next;
    }
    return cur;
}

static BOOL DYOrigCanDirectURLs(id engine) {
    if (!engine) return NO;
    return [engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")] ||
           [engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:")];
}

static BOOL DYOrigIsBDSProxyClass(id obj) {
    if (!obj) return NO;
    Class bdsCls = NSClassFromString(@"BDSimProxyPlayer");
    if (bdsCls && [obj isKindOfClass:bdsCls]) return YES;
    return [NSStringFromClass([obj class]) isEqualToString:@"BDSimProxyPlayer"];
}

// 解析与当前画面绑定的内部 player、TTVideoEngine 与 BDSimProxyPlayer（对齐抖音优化 0x2f5574 / 0x2f5bac）
static void DYOrigResolveBoundPlaybackObjects(id aweme, id playerHint, id *innerPlayerOut, id *engineOut, id *bdsPlayerOut) {
    NSArray<id> *roots = DYOrigFindCandidateRoots(aweme);
    NSArray *ttEngines = nil, *bdsPlayers = nil;
    DYOrigExploreGraph(roots, &ttEngines, &bdsPlayers, nil);
    NSString *awemeID = DYOrigAwemeID(aweme);

    NSMutableArray<id> *seeds = [NSMutableArray array];
    for (id r in roots) {
        if (!r) continue;
        for (id obj in @[r, DYOrigCallObject(r, @"player") ?: NSNull.null, DYOrigCallObject(r, @"playerController") ?: NSNull.null]) {
            if (obj != NSNull.null && ![seeds containsObject:obj]) [seeds addObject:obj];
        }
        id pc = DYOrigCallObject(r, @"playerController");
        id pcPlayer = DYOrigCallObject(pc, @"player");
        if (pcPlayer && ![seeds containsObject:pcPlayer]) [seeds addObject:pcPlayer];
    }
    if (playerHint && ![seeds containsObject:playerHint]) [seeds addObject:playerHint];
    for (id p in bdsPlayers) {
        if (p && ![seeds containsObject:p]) [seeds addObject:p];
    }

    id bestEngine = nil, bestInner = nil;
    NSInteger bestScore = -1;
    for (id seed in seeds) {
        if (!seed || seed == NSNull.null) continue;
        id u = DYOrigUnwrapALMPlayer(seed);
        // 原版 0x2f5bac：解包后取 .player，且必须是 TTVideoEngine
        id eDirect = DYOrigCallObject(u, @"player");
        NSArray *pairs = @[
            @[@"1", DYOrigIsEngineLike(eDirect) ? eDirect : NSNull.null, u ?: seed],
            @[@"2", DYOrigIsEngineLike(DYOrigCallObject(seed, @"engine")) ? DYOrigCallObject(seed, @"engine") : NSNull.null, u ?: seed],
            @[@"3", DYOrigIsEngineLike(u) ? u : NSNull.null, u ?: seed]
        ];
        for (NSArray *p in pairs) {
            NSInteger chainBonus = [p[0] integerValue] == 1 ? 40 : ([p[0] integerValue] == 2 ? 20 : 25);
            id eng = p[1] == NSNull.null ? nil : p[1];
            if (!eng || !DYOrigCanDirectURLs(eng)) continue;
            id inner = p[2];
            NSInteger s = chainBonus;
            Class ttCls = NSClassFromString(@"TTVideoEngine");
            if (ttCls && [eng isKindOfClass:ttCls]) s += 12;
            if (DYOrigBoolCall(eng, @"ls_isStarted")) s += 10;
            if (DYOrigCallObject(eng, @"playSource")) s += 6;
            if (DYOrigBoolCall(inner, @"isPlaying") || DYOrigBoolCall(inner, @"playing")) s += 8;
            if (!DYOrigBoolCall(inner, @"isPaused")) s += 3;
            NSString *cid = DYOrigContainerAwemeID(inner);
            if (!cid.length) cid = DYOrigContainerAwemeID(seed);
            if (cid.length && awemeID.length && [cid isEqualToString:awemeID]) s += 30;
            if ([seeds indexOfObject:seed] < 3) s += 10;
            if (s > bestScore) { bestScore = s; bestEngine = eng; bestInner = inner; }
        }
    }

    if (!bestEngine && ttEngines.count > 0) {
        id fallback = DYOrigBestTTEngine(ttEngines);
        if (DYOrigCanDirectURLs(fallback)) {
            bestEngine = fallback;
            bestInner = playerHint ?: roots.firstObject;
        }
    }

    // BDS 代理 player：优先与当前作品匹配且在播的 BDSimProxyPlayer
    id bestBDS = nil;
    NSInteger bestBDSScore = -1;
    NSMutableArray *bdsCands = [NSMutableArray array];
    for (id seed in seeds) {
        id cur = seed;
        for (int i = 0; i < 4 && cur; i++) {
            if (DYOrigIsBDSProxyClass(cur) && ![bdsCands containsObject:cur]) [bdsCands addObject:cur];
            id next = DYOrigCallObject(cur, @"player");
            if (!next || next == cur) break;
            cur = next;
        }
    }
    for (id b in bdsPlayers) {
        if (DYOrigIsBDSProxyClass(b) && ![bdsCands containsObject:b]) [bdsCands addObject:b];
    }
    for (id b in bdsCands) {
        NSInteger s = 0;
        NSString *cid = DYOrigContainerAwemeID(b);
        if (cid.length && awemeID.length && [cid isEqualToString:awemeID]) s += 30;
        if (DYOrigBoolCall(b, @"isPlaying") || DYOrigBoolCall(b, @"playing")) s += 12;
        if (!DYOrigBoolCall(b, @"isPaused")) s += 5;
        if (DYOrigCallObject(b, @"source") || DYOrigCallObject(b, @"playSource")) s += 5;
        if ([b isEqual:bestInner]) s += 25;
        if (s > bestBDSScore) { bestBDSScore = s; bestBDS = b; }
    }

    if (innerPlayerOut) *innerPlayerOut = bestInner ?: bestBDS ?: playerHint;
    if (engineOut) *engineOut = bestEngine;
    if (bdsPlayerOut) *bdsPlayerOut = bestBDS;
}

#pragma mark - 换源会话（抖音优化 SJJFeedOriginalPlaybackSession 对应实现）

@interface DYOrigSwitchContext : NSObject
@property (nonatomic, strong) id videoModel;
@property (nonatomic, strong) id playerObj;     // 内部视频播放器（读进度/倍速/isPlaying），非外层 VC
@property (nonatomic, strong) id ttEngine;      // 与画面播放器绑定的 TTVideoEngine（ls_setDirectURLs 作用对象）
@property (nonatomic, strong) id bdsPlayer;     // BDSimProxyPlayer（usesProxy 时的换源对象）
@property (nonatomic, strong) id prevBdsSource;
@property (nonatomic, strong) id submitBdsSourceBefore;
@property (nonatomic, strong) id prevEnginePlaySource;
@property (nonatomic, strong) id beforeSubmitPlaySource;
@property (nonatomic, strong) id prevOsplayerItem;
@property (nonatomic, strong) id prevPlayerSource;
@property (nonatomic, strong) id submitEnginePlaySource;
@property (nonatomic, strong) NSString *prevInitialURL;
@property (nonatomic) NSUInteger prevResolution;
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *avatarURL;
@property (nonatomic, strong) UIImage *avatarImage;
@property (nonatomic, copy) NSString *activeURLKey;
@property (nonatomic, copy) NSArray<NSString *> *activeURLs;
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic) NSUInteger groupIndex;
@property (nonatomic) double resumeTime;
@property (nonatomic) double playbackRate;
@property (nonatomic) BOOL wantsPlayback;
@property (nonatomic) BOOL usesProxy;
@property (nonatomic) BOOL changedMediaLoader;
@property (nonatomic) BOOL enabledHitCallback;
@property (nonatomic) BOOL changedCacheSeconds;
@property (nonatomic) NSInteger prevCacheSeconds;
@property (nonatomic) BOOL finished;
@property (nonatomic) double groupSubmitWall;
@property (nonatomic) NSUInteger pollTick;
@property (nonatomic) double prevPollTime;
@property (nonatomic) double prevPollWall;
@property (nonatomic) double baselineTime;
@property (nonatomic) NSInteger submitW;
@property (nonatomic) NSInteger submitH;
@property (nonatomic) NSInteger targetPixels;
@property (nonatomic) double preparationStartWall;
@property (nonatomic) NSUInteger lastCapsuleRefreshTick;
@end

@implementation DYOrigSwitchContext
@end

static DYOrigSwitchContext *gDYOrigActiveCtx = nil;

static void DYOrigSetHasShownFirstFrame(id obj, BOOL value) {
    DYOrigCallVoidBool(obj, @"setHasShownFirstFrame:", value);
}

// 抖音优化 0x2ffce4：TTVideoEngine 换源前参数调优
// 原版：开启 isEnablePlayCallbackHitCacheSize、cacheMaxSeconds 1..23 调为 24，并在 ls_isStarted 且 medialoaderEnable 为 NO 时【开启 YES】
static void DYOrigTuneEngineBeforeDirectURLs(DYOrigSwitchContext *ctx, id engine) {
    if (!engine) return;
    SEL getHit = NSSelectorFromString(@"isEnablePlayCallbackHitCacheSize");
    SEL setHit = NSSelectorFromString(@"setIsEnablePlayCallbackHitCacheSize:");
    if ([engine respondsToSelector:getHit] && [engine respondsToSelector:setHit]) {
        if (!DYOrigBoolCall(engine, @"isEnablePlayCallbackHitCacheSize")) {
            DYOrigCallVoidBool(engine, @"setIsEnablePlayCallbackHitCacheSize:", YES);
            ctx.enabledHitCallback = YES;
        }
    }
    NSNumber *csec = DYOrigNumberValue(engine, @"cacheMaxSeconds");
    if (csec && csec.integerValue >= 1 && csec.integerValue <= 23) {
        if ([engine respondsToSelector:NSSelectorFromString(@"setCacheMaxSeconds:")]) {
            ctx.prevCacheSeconds = csec.integerValue;
            ctx.changedCacheSeconds = YES;
            DYOrigCallVoidInteger(engine, @"setCacheMaxSeconds:", 24);
        }
    }
    if (DYOrigBoolCall(engine, @"ls_isStarted") && !DYOrigBoolCall(engine, @"medialoaderEnable") &&
        [engine respondsToSelector:NSSelectorFromString(@"setMedialoaderEnable:")]) {
        DYOrigCallVoidBool(engine, @"setMedialoaderEnable:", YES);
        ctx.changedMediaLoader = YES;
    }
}

// 抖音优化 0x300340：ls_setDirectURLs 之后在 engine 上的恢复播放序列（setHasShownFirstFrame:NO -> setStartTime: -> setPlaybackSpeed: -> prepareToPlay -> play）
static void DYOrigResumeEngineAfterDirectURLs(DYOrigSwitchContext *ctx, id engine, double startTime, double rate) {
    if (!engine) return;
    DYOrigSetHasShownFirstFrame(engine, NO);
    DYOrigCallVoidDouble(engine, @"setStartTime:", startTime);
    // 抖音优化 0x3003b8：fcmp d8, #0.0; b.le 跳过 —— 只要 rate > 0 就调用 setPlaybackSpeed:
    if (rate > 0.0 && isfinite(rate)) {
        if ([engine respondsToSelector:NSSelectorFromString(@"setPlaybackSpeed:")]) {
            DYOrigCallVoidDouble(engine, @"setPlaybackSpeed:", rate);
        } else {
            DYOrigCallVoidDouble(engine, @"setPlaybackRate:", rate);
        }
    }
    DYOrigCallVoid0(engine, @"prepareToPlay");
    if (ctx.wantsPlayback) {
        DYOrigCallVoid0(engine, @"play");
    }
}

static void DYOrigScheduleGroupCheck(DYOrigSwitchContext *ctx, NSUInteger tokenGroup);
static void DYOrigRestorePreviousSource(DYOrigSwitchContext *ctx);

static void DYOrigExecuteEngineDirectURLs(DYOrigSwitchContext *ctx, NSArray<NSString *> *urls, NSString *playbackKey, double startTime, double rate) {
    id engine = ctx.ttEngine;
    if (!engine) return;
    ctx.activeURLKey = playbackKey;
    ctx.activeURLs = urls;

    // 抖音优化 0x2ffce4 调优 -> setOsplayerItem:nil (0x2f9244) -> ls_setDirectURLs:key:videoId: (0x2f92ac)
    DYOrigTuneEngineBeforeDirectURLs(ctx, engine);
    ctx.beforeSubmitPlaySource = DYOrigCallObject(engine, @"playSource");
    DYOrigCallVoidObj(engine, @"setOsplayerItem:", nil);
    if ([engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")]) {
        DYOrigCallVoidObj3(engine, @"ls_setDirectURLs:key:videoId:", urls, playbackKey, (ctx.videoId.length ? ctx.videoId : playbackKey));
    } else if ([engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:")]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(engine, NSSelectorFromString(@"ls_setDirectURLs:key:"), urls, playbackKey);
    }
    // 原版 0x300340：换源后全部恢复消息发在 engine 上
    DYOrigResumeEngineAfterDirectURLs(ctx, engine, startTime, rate);
}

// 抖音优化代理分支 0x2ff804 + 0x2ff530：BDSimProxyPlayer 复制原 playSource 替换 URL、递增 generation 后 setSource: 并恢复播放
static BOOL DYOrigSubmitViaBDSPlayer(DYOrigSwitchContext *ctx, NSArray<NSString *> *urls, double startTime, double rate) {
    id bds = ctx.bdsPlayer;
    if (!bds) return NO;
    id prevSrc = ctx.prevBdsSource ?: DYOrigCallObject(bds, @"playSource");
    if (!prevSrc) prevSrc = DYOrigCallObject(bds, @"source");
    if (!prevSrc) return NO;
    if (!ctx.prevBdsSource) ctx.prevBdsSource = prevSrc;
    ctx.submitBdsSourceBefore = prevSrc;

    id newSrc = nil;
    @try {
        if ([prevSrc respondsToSelector:@selector(copy)]) newSrc = [prevSrc copy];
    } @catch (NSException *exception) {
        (void)exception;
        newSrc = nil;
    }
    if (!newSrc || newSrc == prevSrc) return NO;

    NSArray *existingURLs = DYOrigCallObject(prevSrc, @"playURLs");
    BOOL wantsNSURL = [existingURLs.firstObject isKindOfClass:NSURL.class];
    NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:urls.count];
    for (NSString *u in urls) {
        if (wantsNSURL) {
            NSURL *nu = [NSURL URLWithString:u];
            if (nu) [mapped addObject:nu];
        } else {
            [mapped addObject:u];
        }
    }
    NSArray *urlArg = [mapped copy];
    for (NSString *selName in @[@"setPlayURLs:", @"setUrls:", @"setUrlList:"]) {
        SEL sel = NSSelectorFromString(selName);
        if ([newSrc respondsToSelector:sel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(newSrc, sel, urlArg);
            break;
        }
    }
    NSNumber *gen = DYOrigNumberValue(prevSrc, @"generation");
    if (gen && [newSrc respondsToSelector:NSSelectorFromString(@"setGeneration:")]) {
        DYOrigCallVoidInteger(newSrc, @"setGeneration:", gen.integerValue + 1);
    }

    if (rate <= 0.01 || !isfinite(rate)) rate = 1.0;
    DYOrigCallVoid0(bds, @"stop");
    DYOrigCallVoidBool(bds, @"setHasShownFirstFrame:", NO);
    DYOrigCallVoidObj(bds, @"setSource:", newSrc);

    if (startTime > 0.05 && isfinite(startTime)) {
        id pc = DYOrigCallObject(bds, @"prepareConfig");
        if (pc) {
            DYOrigCallVoidDouble(pc, @"setStartPlayTime:", startTime);
            DYOrigCallVoidBool(pc, @"setHasStartPlayTime:", YES);
        }
        if ([bds respondsToSelector:NSSelectorFromString(@"setStartPlayTime:")]) {
            DYOrigCallVoidDouble(bds, @"setStartPlayTime:", startTime);
        }
    }
    if (rate > 0.01) {
        DYOrigCallVoidDouble(bds, @"setPlaybackRate:", rate);
    }
    DYOrigCallVoid0(bds, @"prepareToPlay");
    if (ctx.wantsPlayback) DYOrigCallVoid0(bds, @"play");
    return YES;
}

static void DYOrigSubmitGroup(DYOrigSwitchContext *ctx, NSUInteger index) {
    if (!ctx || ctx.finished || index >= ctx.groups.count) return;
    ctx.groupIndex = index;
    ctx.changedMediaLoader = NO;
    ctx.enabledHitCallback = NO;
    ctx.changedCacheSeconds = NO;
    ctx.prevCacheSeconds = 0;

    NSDictionary *g = ctx.groups[index];
    NSArray<NSString *> *rawURLs = g[@"urls"];
    if (![rawURLs isKindOfClass:NSArray.class] || rawURLs.count == 0) {
        if (index + 1 < ctx.groups.count) {
            DYOrigSubmitGroup(ctx, index + 1);
        } else {
            DYOrigRestorePreviousSource(ctx);
        }
        return;
    }
    // 原版 session.urls 最多 4 条去重字符串
    NSMutableArray<NSString *> *dedupURLs = [NSMutableArray array];
    for (id u in rawURLs) {
        if ([u isKindOfClass:NSString.class] && [(NSString *)u length] > 0 && ![dedupURLs containsObject:u]) {
            [dedupURLs addObject:u];
            if (dedupURLs.count >= 4) break;
        }
    }
    NSArray<NSString *> *urls = [dedupURLs copy];
    if (urls.count == 0) {
        if (index + 1 < ctx.groups.count) DYOrigSubmitGroup(ctx, index + 1);
        else DYOrigRestorePreviousSource(ctx);
        return;
    }

    @try {
        // 抖音优化 0x149b10：playbackKey = 前缀 + 新 NSUUID.UUIDString，避免引擎/插件去重拦截重复提交
        NSString *prefix = ctx.videoId.length ? ctx.videoId : (ctx.awemeID.length ? ctx.awemeID : @"sjj_original");
        NSString *ukey = [NSString stringWithFormat:@"%@-%@", prefix, [NSUUID UUID].UUIDString];
        ctx.activeURLKey = ukey;
        ctx.activeURLs = urls;

        // 抖音优化 0x2fff60：提交前刷新当前播放进度与倍速
        double curT = 0;
        if (DYOrigReadCurrentPlaybackTime(ctx.playerObj, ctx.ttEngine, &curT) && curT > 0.05) {
            ctx.resumeTime = curT;
        }
        double targetTime = ctx.resumeTime > 0.05 ? ctx.resumeTime : 0;
        double rate = ctx.playbackRate > 0.01 ? ctx.playbackRate : 1.0;

        if (ctx.ttEngine) {
            ctx.submitEnginePlaySource = DYOrigCallObject(ctx.ttEngine, @"playSource");
            ctx.prevEnginePlaySource = ctx.prevEnginePlaySource ?: ctx.submitEnginePlaySource;
        }
        NSInteger sw = 0, sh = 0;
        if (DYOrigContextReadSize(ctx.playerObj, ctx.ttEngine, ctx.videoModel, 0, 0, &sw, &sh)) {
            ctx.submitW = sw;
            ctx.submitH = sh;
        }

        BOOL submitted = NO;
        if (ctx.usesProxy && ctx.bdsPlayer) {
            submitted = DYOrigSubmitViaBDSPlayer(ctx, urls, targetTime, rate);
        } else if (ctx.ttEngine) {
            DYOrigExecuteEngineDirectURLs(ctx, urls, ukey, targetTime, rate);
            submitted = YES;
        } else if (ctx.bdsPlayer) {
            submitted = DYOrigSubmitViaBDSPlayer(ctx, urls, targetTime, rate);
        }

        if (submitted) {
            DYOrigScheduleGroupCheck(ctx, index);
        } else if (index + 1 < ctx.groups.count) {
            DYOrigSubmitGroup(ctx, index + 1);
        } else {
            DYOrigRestorePreviousSource(ctx);
        }
    } @catch (NSException *exception) {
        (void)exception;
        if (index + 1 < ctx.groups.count) {
            DYOrigSubmitGroup(ctx, index + 1);
        } else {
            DYOrigRestorePreviousSource(ctx);
        }
    }
}

static BOOL DYOrigContextURLMatched(NSArray<NSString *> *urls, NSString *nowURL) {
    if (!nowURL.length || !urls.count) return NO;
    if ([urls containsObject:nowURL]) return YES;
    return DYOrigURLsSameStream(urls.firstObject, nowURL) ||
           DYOrigGroupIsCurrentStream(urls, nowURL);
}

static BOOL DYOrigReadRealVideoSize(id player, id engine, NSInteger *w, NSInteger *h) {
    NSInteger rw = 0, rh = 0;
    NSArray *objs = @[player ?: NSNull.null, engine ?: NSNull.null];
    for (id obj in objs) {
        if (obj == NSNull.null) continue;
        NSInteger vw = [DYOrigNumberValue(obj, @"videoWidth") integerValue];
        NSInteger vh = [DYOrigNumberValue(obj, @"videoHeight") integerValue];
        if (vw >= 1 && vw <= 16384 && vh >= 1 && vh <= 16384) {
            rw = vw; rh = vh; break;
        }
    }
    if ((rw == 0 || rh == 0) && engine) {
        id item = DYOrigCallObject(engine, @"osplayerItem");
        if ([item isKindOfClass:AVPlayerItem.class]) {
            CGSize ps = [(AVPlayerItem *)item presentationSize];
            if (ps.width >= 1 && ps.height >= 1 && ps.width <= 16384 && ps.height <= 16384) {
                rw = (NSInteger)llround(ps.width);
                rh = (NSInteger)llround(ps.height);
            }
        }
    }
    if (w) *w = rw;
    if (h) *h = rh;
    return rw > 1 && rh > 1;
}

static void DYOrigRestorePreviousSource(DYOrigSwitchContext *ctx) {
    if (!ctx || ctx.finished) return;
    ctx.finished = YES;
    if (ctx == gDYOrigActiveCtx) gDYOrigActiveCtx = nil;

    @try {
        double currentT = 0;
        if (!DYOrigReadCurrentPlaybackTime(ctx.playerObj, ctx.ttEngine, &currentT) || currentT <= 0.1) {
            currentT = ctx.resumeTime;
        }
        if (currentT < 0) currentT = 0;

        if (ctx.bdsPlayer && (ctx.usesProxy || !ctx.ttEngine) && ctx.prevBdsSource) {
            DYOrigCallVoid0(ctx.bdsPlayer, @"stop");
            DYOrigCallVoidObj(ctx.bdsPlayer, @"setSource:", ctx.prevBdsSource);
            if (currentT > 0.05) DYOrigCallVoidDouble(ctx.bdsPlayer, @"setStartPlayTime:", currentT);
            DYOrigCallVoidBool(ctx.bdsPlayer, @"setHasShownFirstFrame:", NO);
            DYOrigCallVoid0(ctx.bdsPlayer, @"prepareToPlay");
            if (ctx.wantsPlayback) DYOrigCallVoid0(ctx.bdsPlayer, @"play");
        }

        if (ctx.ttEngine) {
            // 原版只在换源前是 NO 时才改成 YES，恢复时还原回 NO
            if (ctx.changedMediaLoader) DYOrigCallVoidBool(ctx.ttEngine, @"setMedialoaderEnable:", NO);
            if (ctx.enabledHitCallback) DYOrigCallVoidBool(ctx.ttEngine, @"setIsEnablePlayCallbackHitCacheSize:", NO);
            if (ctx.changedCacheSeconds) DYOrigCallVoidInteger(ctx.ttEngine, @"setCacheMaxSeconds:", ctx.prevCacheSeconds);

            // 抖音优化 0x300498 非代理恢复四步：playSource / osplayerItem / initialUrlBeforeMdlProxy / currentResolution
            if (ctx.prevEnginePlaySource) {
                DYOrigCallVoidObj(ctx.ttEngine, @"setPlaySource:", ctx.prevEnginePlaySource);
            }
            DYOrigCallVoidObj(ctx.ttEngine, @"setOsplayerItem:", ctx.prevOsplayerItem);
            if (ctx.prevInitialURL.length) {
                DYOrigCallVoidObj(ctx.ttEngine, @"setInitialUrlBeforeMdlProxy:", ctx.prevInitialURL);
            }
            if (ctx.prevResolution > 0 && [ctx.ttEngine respondsToSelector:NSSelectorFromString(@"setCurrentResolution:")]) {
                DYOrigCallVoidInteger(ctx.ttEngine, @"setCurrentResolution:", (NSInteger)ctx.prevResolution);
            }
            DYOrigResumeEngineAfterDirectURLs(ctx, ctx.ttEngine, currentT, ctx.playbackRate);
        }
    } @catch (NSException *exception) {
        (void)exception;
    }

    NSString *msg = @"原画源加载失败，已切回原来的清晰度";
    DYOrigShowCapsuleWithAvatarImage(msg, DYOrigCapsuleHoldForText(msg, 2.6), ctx.avatarURL, ctx.avatarImage);
}

static void DYOrigRunGroupPollTick(DYOrigSwitchContext *ctx, NSUInteger groupIdx) {
    if (!ctx || ctx.finished || ctx != gDYOrigActiveCtx || ctx.groupIndex != groupIdx) return;

    @try {
        double nowWall = [[NSDate date] timeIntervalSince1970];
        double elapsed = nowWall - ctx.groupSubmitWall;

        double nowT = 0;
        DYOrigReadCurrentPlaybackTime(ctx.playerObj, ctx.ttEngine, &nowT);
        ctx.pollTick += 1;

        BOOL tickAdvancing = NO;
        if (ctx.prevPollTime >= 0 && nowWall - ctx.prevPollWall > 0.12) {
            double delta = nowT - ctx.prevPollTime;
            if (delta > 0.03 && delta < 5.0) tickAdvancing = YES;
        }
        if (ctx.baselineTime < 0 || (ctx.prevPollTime >= 0 && fabs(nowT - ctx.prevPollTime) > 3.0)) {
            ctx.baselineTime = nowT;
        }
        double baseDelta = nowT - ctx.baselineTime;
        ctx.prevPollTime = nowT;
        ctx.prevPollWall = nowWall;
        BOOL progressing = tickAdvancing || (baseDelta > 0.2 && baseDelta < 5.0);

        id engineNow = ctx.ttEngine;
        // 收集所有实时 URL 来源（不单独依赖 initialUrlBeforeMdlProxy，因为它在换源后保持旧值）
        NSMutableArray<NSString *> *nowURLs = [NSMutableArray array];
        for (NSString *selName in @[@"currentPlayURL", @"playUrl", @"currPlayURL", @"initialUrlBeforeMdlProxy"]) {
            NSString *u = DY778Identifier(DYOrigCallObject(engineNow, selName));
            if (u.length) [nowURLs addObject:u];
        }
        for (NSString *selName in @[@"currPlayURL", @"currentPlayURL", @"playUrl"]) {
            NSString *u = DY778Identifier(DYOrigCallObject(ctx.playerObj, selName));
            if (u.length) [nowURLs addObject:u];
        }
        NSString *uFromBds = DY778Identifier(DYOrigCallObject(ctx.bdsPlayer, @"currPlayURL"));
        if (uFromBds.length) [nowURLs addObject:uFromBds];

        BOOL urlMatched = NO;
        for (NSString *u in nowURLs) {
            if (DYOrigContextURLMatched(ctx.activeURLs ?: @[], u)) { urlMatched = YES; break; }
        }

        id curEngineSrc = DYOrigCallObject(engineNow, @"playSource");
        BOOL playSourceChanged = (curEngineSrc && ctx.beforeSubmitPlaySource && curEngineSrc != ctx.beforeSubmitPlaySource);

        id curBdsSrc = DYOrigCallObject(ctx.bdsPlayer, @"playSource");
        if (!curBdsSrc) curBdsSrc = DYOrigCallObject(ctx.bdsPlayer, @"source");
        if (curBdsSrc && ctx.submitBdsSourceBefore && curBdsSrc != ctx.submitBdsSourceBefore) {
            playSourceChanged = YES;
        }

        BOOL playSourceURLMatched = NO;
        NSArray *srcObjs = @[
            curEngineSrc ?: NSNull.null,
            curBdsSrc ?: NSNull.null
        ];
        for (id so in srcObjs) {
            if (so == NSNull.null) continue;
            NSArray *psURLs = [so isKindOfClass:NSArray.class] ? (NSArray *)so : DYOrigCallObject(so, @"playURLs");
            if (![psURLs isKindOfClass:NSArray.class]) psURLs = DYOrigCallObject(so, @"urlList");
            if (![psURLs isKindOfClass:NSArray.class]) psURLs = DYOrigCallObject(so, @"urls");
            if (![psURLs isKindOfClass:NSArray.class]) continue;
            for (id u in (NSArray *)psURLs) {
                NSString *us = [u isKindOfClass:NSString.class] ? (NSString *)u : ([u isKindOfClass:NSURL.class] ? [(NSURL *)u absoluteString] : nil);
                if (us.length) {
                    if (DYOrigContextURLMatched(ctx.activeURLs ?: @[], us)) { playSourceURLMatched = YES; break; }
                }
            }
            if (playSourceURLMatched) break;
        }

        BOOL firstFrameOK = DYOrigBoolCall(engineNow, @"hasShownFirstFrame");
        if (!firstFrameOK && ctx.playerObj) firstFrameOK = DYOrigBoolCall(ctx.playerObj, @"hasShownFirstFrame");
        NSInteger rw = 0, rh = 0;
        BOOL realDimsOK = DYOrigReadRealVideoSize(ctx.playerObj, engineNow, &rw, &rh);

        NSInteger curPixels = realDimsOK ? (NSInteger)((double)rw * (double)rh) : 0;
        BOOL switchEvidence = (urlMatched || playSourceURLMatched || playSourceChanged);
        BOOL playingEvidence = (progressing || firstFrameOK || elapsed >= 1.5);

        NSInteger targetP = ctx.targetPixels > 0 ? ctx.targetPixels : (NSInteger)8294400;
        double totalElapsed = nowWall - ctx.preparationStartWall;

        // 1. 真实解码像素达到目标 4K 即判成功（ratio=4k 接口 302 跳转后 URL 域名改变，不能依赖 URL 字符串匹配）
        if (ctx.pollTick >= 2 && realDimsOK && curPixels >= (NSInteger)((double)targetP * 0.85) && playingEvidence) {
            ctx.finished = YES;
            if (ctx == gDYOrigActiveCtx) gDYOrigActiveCtx = nil;
            if (ctx.changedMediaLoader && ctx.ttEngine) {
                DYOrigCallVoidBool(ctx.ttEngine, @"setMedialoaderEnable:", NO);
                ctx.changedMediaLoader = NO;
            }
            NSString *msg = [NSString stringWithFormat:@"当前播放：%ld × %ld", (long)rw, (long)rh];
            NSTimeInterval hold = DYOrigCapsuleHoldForText(msg, 3.2);
            DYOrigShowCapsuleWithAvatarImage(msg, hold, ctx.avatarURL, ctx.avatarImage);
            return;
        }

        // 2. 每组最多 3.2s（完全未换源 4.0s），总准备硬超时 10.0s —— 绝不一直卡在「正在准备原画」
        double groupBudget = (switchEvidence || playSourceChanged) ? 3.2 : 4.0;
        BOOL lateStage = (totalElapsed >= 7.6 && elapsed >= 2.0);
        if (totalElapsed >= 10.0 || elapsed >= groupBudget || lateStage) {
            if (totalElapsed < 7.6 && groupIdx + 1 < ctx.groups.count) {
                DYOrigSubmitGroup(ctx, groupIdx + 1);
            } else {
                DYOrigRestorePreviousSource(ctx);
            }
            return;
        }

        // 每约 2 秒刷新一次准备中胶囊计时，防止旧超时提前把胶囊收掉
        if (ctx.pollTick >= ctx.lastCapsuleRefreshTick + 8) {
            ctx.lastCapsuleRefreshTick = ctx.pollTick;
            DYOrigShowCapsuleWithAvatarImage(@"正在准备原画", 6.0, ctx.avatarURL, ctx.avatarImage);
        }
    } @catch (NSException *exception) {
        (void)exception;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DYOrigRunGroupPollTick(ctx, groupIdx);
    });
}

static void DYOrigScheduleGroupCheck(DYOrigSwitchContext *ctx, NSUInteger groupIdx) {
    ctx.groupSubmitWall = [[NSDate date] timeIntervalSince1970];
    ctx.pollTick = 0;
    ctx.prevPollTime = -1;
    ctx.prevPollWall = 0;
    ctx.baselineTime = -1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DYOrigRunGroupPollTick(ctx, groupIdx);
    });
}

static void DYOrigPerformKernelSwitch(id aweme, NSArray<NSDictionary *> *groups) {
    id videoModel = DYOrigCallObject(aweme, @"video");
    id playerHint = nil, engineHint = nil;
    DYOrigFindActivePlayerAndEngine(aweme, &playerHint, &engineHint);

    // 抖音优化绑定规则：非代理 player 解包 ALMVideoPlayerWrapper 后取 .player（TTVideoEngine）；BDSimProxyPlayer 走代理分支
    id innerPlayer = nil, engine = nil, bdsPlayer = nil;
    DYOrigResolveBoundPlaybackObjects(aweme, playerHint, &innerPlayer, &engine, &bdsPlayer);
    if (!engine && engineHint && DYOrigCanDirectURLs(engineHint)) engine = engineHint;

    id sessionPlayer = innerPlayer ?: playerHint;
    BOOL usesProxy = DYOrigIsBDSProxyClass(sessionPlayer) || (bdsPlayer && !DYOrigCanDirectURLs(engine));
    if (usesProxy && !bdsPlayer) bdsPlayer = DYOrigIsBDSProxyClass(sessionPlayer) ? sessionPlayer : nil;
    if (usesProxy) {
        // 原版 usesProxy=YES 时 session.engine 置 nil，仅走 BDS setSource: 分支
        engine = nil;
    }

    BOOL engineOK = (engine && DYOrigCanDirectURLs(engine));
    BOOL bdsOK = (bdsPlayer && [bdsPlayer respondsToSelector:NSSelectorFromString(@"setSource:")]);
    if (!engineOK && !bdsOK) {
        DYOrigShowCapsuleWithAvatarImage(@"播放器换源接口不兼容", 2.4, DYOrigCurrentAccountAvatarURL(), DYOrigCurrentUserTabAvatarImage());
        return;
    }

    DYOrigSwitchContext *ctx = [DYOrigSwitchContext new];
    ctx.videoModel = videoModel;
    if (groups.count > 4) {
        ctx.groups = [groups subarrayWithRange:NSMakeRange(0, 4)];
    } else {
        ctx.groups = groups ?: @[];
    }
    // 目标像素：优先取 video 原片像素（如 2160×3840=8294400）与各候选组预期像素的最高值
    NSInteger targetP = 0;
    NSInteger vmW = DYOrigIntegerFromKeys(videoModel, @[@"width", @"imageWidth", @"videoWidth"]);
    NSInteger vmH = DYOrigIntegerFromKeys(videoModel, @[@"height", @"imageHeight", @"videoHeight"]);
    if (vmW > 0 && vmH > 0) targetP = MIN((NSInteger)((double)vmW * (double)vmH), (NSInteger)8294400);
    for (NSDictionary *g in ctx.groups) {
        if ([g[@"isFallback"] boolValue]) continue;
        NSInteger gp = [g[@"pixels"] integerValue];
        NSInteger sp = [g[@"sortPixels"] integerValue];
        NSInteger gpMax = MAX(gp, sp);
        if (gpMax > targetP && gpMax <= 8847360) targetP = gpMax;
    }
    ctx.targetPixels = targetP;
    ctx.awemeID = DYOrigAwemeID(aweme);
    ctx.avatarImage = DYOrigCurrentUserTabAvatarImage();
    ctx.avatarURL = DYOrigCurrentAccountAvatarURL();
    ctx.playerObj = sessionPlayer;
    ctx.ttEngine = engineOK ? engine : nil;
    ctx.bdsPlayer = bdsPlayer;
    ctx.usesProxy = usesProxy;
    ctx.prevEnginePlaySource = ctx.ttEngine ? DYOrigCallObject(ctx.ttEngine, @"playSource") : nil;
    ctx.beforeSubmitPlaySource = ctx.prevEnginePlaySource;
    ctx.prevOsplayerItem = ctx.ttEngine ? DYOrigCallObject(ctx.ttEngine, @"osplayerItem") : nil;
    ctx.prevInitialURL = ctx.ttEngine ? DY778Identifier(DYOrigCallObject(ctx.ttEngine, @"initialUrlBeforeMdlProxy")) : nil;
    if (!ctx.prevInitialURL.length && sessionPlayer) ctx.prevInitialURL = DY778Identifier(DYOrigCallObject(sessionPlayer, @"currPlayURL"));
    NSNumber *resNum = ctx.ttEngine ? DYOrigNumberValue(ctx.ttEngine, @"currentResolution") : nil;
    ctx.prevResolution = resNum ? resNum.unsignedIntegerValue : 0;
    ctx.prevBdsSource = bdsPlayer ? (DYOrigCallObject(bdsPlayer, @"playSource") ?: DYOrigCallObject(bdsPlayer, @"source")) : nil;

    NSString *vid = DY778Identifier(DYOrigCallObject(sessionPlayer, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(ctx.prevEnginePlaySource, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(engine, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(bdsPlayer, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(videoModel, @"vid"));
    ctx.videoId = vid;

    double t = 0;
    ctx.resumeTime = DYOrigReadCurrentPlaybackTime(sessionPlayer, engine, &t) ? t : 0;
    double pr = sessionPlayer ? DYOrigDoubleCall(sessionPlayer, @"playbackRate") : 0;
    if (pr <= 0.01) pr = DYOrigDoubleCall(engine, @"playbackRate");
    ctx.playbackRate = pr > 0.01 ? pr : 1.0;
    ctx.wantsPlayback = YES;

    if (gDYOrigActiveCtx) gDYOrigActiveCtx.finished = YES;
    gDYOrigActiveCtx = ctx;

    // 抖音优化：点击立即弹「正在准备原画」；最多尝试 4 组、总 deadline 10s 内必定有结果
    ctx.preparationStartWall = [[NSDate date] timeIntervalSince1970];
    ctx.lastCapsuleRefreshTick = 0;
    DYOrigShowCapsuleWithAvatarImage(@"正在准备原画", 8.0, ctx.avatarURL, ctx.avatarImage);
    DYOrigSubmitGroup(ctx, 0);
}

static void DYOrigPlayAweme(id aweme) {
    if (!DYEnhanceOriginalPlaybackOn() || !aweme) return;
    id videoModel = DYOrigCallObject(aweme, @"video");
    if (!videoModel || videoModel == NSNull.null) {
        DYOrigShowCapsule(@"当前视频还在准备，请稍后重试", 2.2);
        return;
    }

    id player = nil, engine = nil;
    DYOrigFindActivePlayerAndEngine(aweme, &player, &engine);
    NSString *currentURL = DYOrigEngineCurrentURL(engine, player);
    NSArray<NSDictionary *> *groups = DYOrigBuildNativeOriginalGroups(videoModel, currentURL, NO);
    if (groups.count == 0) {
        DYOrigShowCapsuleWithAvatarImage(@"当前作品没有可直接调用的原画源", 2.4, DYOrigCurrentAccountAvatarURL(), DYOrigCurrentUserTabAvatarImage());
        return;
    }
    DYOrigPerformKernelSwitch(aweme, groups);
}

#pragma mark - URL 过滤工具

static BOOL DYOrigLooksLikeImageURL(NSString *u) {
    NSString *lower = u.lowercaseString;
    for (NSString *ext in @[@"image_view", @"tplv", @"aweme-images", @"aweme_images", @".jpg", @".jpeg", @".png", @".webp", @".gif"]) {
        if ([lower containsString:ext]) return YES;
    }
    return NO;
}

static BOOL DYOrigIsWebpageURL(NSString *u) {
    NSURL *url = [NSURL URLWithString:u];
    NSString *host = url.host.lowercaseString ?: @"";
    NSString *path = url.path.lowercaseString ?: @"";
    if ([host containsString:@"douyin.com"] || [host containsString:@"iesdouyin.com"]) {
        if ([path containsString:@"/video/"] || [path containsString:@"/note/"] || [path containsString:@"/share/"]
            || [path containsString:@"/user/"] || [path containsString:@"/discover"]) {
            if (![path containsString:@"/aweme/v1/play"]) return YES;
        }
    }
    return NO;
}

#pragma mark - 长按面板注入（同时支持新版与经典长按面板）

static void DYOrigDismissLongPressPanel(void) {
    Class managerClass = NSClassFromString(@"AWELongPressPanelManager");
    if (!managerClass) return;
    id manager = DYOrigCallObject(managerClass, @"shareInstance");
    SEL selector = NSSelectorFromString(@"dismissWithAnimation:completion:");
    if (manager && [manager respondsToSelector:selector]) {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(manager, selector, YES, nil);
    }
}

static void DYOrigMarkGroup(id group) {
    if (group) objc_setAssociatedObject(group, &kDYOrigGroupMarkerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL DYOrigIsMarkedGroup(id group) {
    return group ? [objc_getAssociatedObject(group, &kDYOrigGroupMarkerKey) boolValue] : NO;
}

// 抖音优化等插件注入的长按「原画播放」也固定叫这个名字；若同时开启会出现两个同名单项。
// 注入前过滤掉其他组里的同名插件项（保留原生分组与其他功能），保证面板里只显示我们这一套。
static BOOL DYOrigIsOriginalPanelTitle(id title) {
    if (![title isKindOfClass:NSString.class]) return NO;
    return [(NSString *)title isEqualToString:@"原画播放"];
}

static NSArray *DYOrigGroupsRemovingDuplicateOriginals(NSArray *groups, BOOL isModern) {
    if (![groups isKindOfClass:NSArray.class] || groups.count == 0) return groups ?: @[];
    @try {
        NSMutableArray *result = [NSMutableArray arrayWithCapacity:groups.count];
        for (id group in groups) {
            if (!DYOrigIsMarkedGroup(group)) {
                id arr = DYOrigProp(group, @"groupArr");
                if ([arr isKindOfClass:NSArray.class]) {
                    NSMutableArray *filtered = [NSMutableArray array];
                    BOOL removed = NO;
                    for (id item in (NSArray *)arr) {
                        if (DYOrigIsOriginalPanelTitle(DYOrigProp(item, @"describeString"))) {
                            removed = YES;
                            continue;
                        }
                        if (item) [filtered addObject:item];
                    }
                    if (removed) {
                        if (filtered.count == 0) continue;
                        id copyGroup = nil;
                        @try { copyGroup = [[[group class] alloc] init]; } @catch (NSException *e) { copyGroup = nil; }
                        if (copyGroup) {
                            DYOrigSetKVC(copyGroup, @"groupType", DYOrigKVC(group, @"groupType") ?: @(0));
                            DYOrigSetKVC(copyGroup, @"isModern", DYOrigKVC(group, @"isModern") ?: @(isModern));
                            DYOrigSetKVC(copyGroup, @"groupArr", [filtered copy]);
                            [result addObject:copyGroup];
                            continue;
                        }
                    }
                }
            }
            if (group) [result addObject:group];
        }
        return [result copy];
    } @catch (NSException *exception) {
        (void)exception;
        return groups;
    }
}

static id DYOrigBuildPanelItem(Class itemClass, id aweme, NSString *title, NSString *iconName, NSInteger actionType) {
    id item = [[itemClass alloc] init];
    if (!item) return nil;
    DYOrigSetKVC(item, @"awemeModel", aweme);
    DYOrigSetKVC(item, @"actionType", @(actionType));
    DYOrigSetKVC(item, @"duxIconName", iconName);
    DYOrigSetKVC(item, @"describeString", title);

    __weak id weakItem = item;
    void (^action)(void) = ^{
        id itemRef = weakItem;
        id targetAweme = DYOrigProp(itemRef, @"awemeModel") ?: aweme;
        DYOrigDismissLongPressPanel();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DYOrigPlayAweme(targetAweme);
        });
    };
    DYOrigSetKVC(item, @"action", [action copy]);
    return item;
}

static NSArray *DYOrigInjectItemIntoGroups(NSArray *groups, id aweme, BOOL isModern) {
    if (!groups) groups = @[];
    BOOL localOn = DYEnhanceOriginalPlaybackOn();
    if (!localOn || !aweme) return groups;
    Class itemClass = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    Class groupClass = NSClassFromString(@"AWELongPressPanelViewGroupModel");
    if (!itemClass || !groupClass) return groups;

    NSNumber *awemeType = DYOrigNumberValue(aweme, @"awemeType");
    if (awemeType.integerValue == 68) return groups;
    id animatedInfo = DYOrigCallObject(aweme, @"animatedImageVideoInfo");
    if (animatedInfo && animatedInfo != NSNull.null) return groups;
    id video = DYOrigCallObject(aweme, @"video");
    if (!video || video == NSNull.null) return groups;

    for (id existing in groups) {
        if (DYOrigIsMarkedGroup(existing)) return groups;
    }

    NSMutableArray *items = [NSMutableArray array];
    id item = DYOrigBuildPanelItem(itemClass, aweme, @"原画播放", @"ic_playcircle_outlined", 691);
    if (item) [items addObject:item];
    if (items.count == 0) return groups;

    id group = [[groupClass alloc] init];
    if (!group) return groups;
    DYOrigMarkGroup(group);
    DYOrigSetKVC(group, @"groupType", @(isModern ? 11 : 0));
    if ([group respondsToSelector:NSSelectorFromString(@"setIsModern:")]) {
        DYOrigSetKVC(group, @"isModern", @(isModern));
    }
    DYOrigSetKVC(group, @"groupArr", [items copy]);

    NSMutableArray *result = [NSMutableArray arrayWithArray:DYOrigGroupsRemovingDuplicateOriginals(groups, isModern)];
    [result insertObject:group atIndex:0];
    return [result copy];
}

#pragma mark - Hooks

%group DYOrigPlayerTrackHooks
%hook AWEPlayVideoViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    DYOrigTrackPlayer(self);
}
- (void)playerPrepareWithModel:(id)model {
    %orig(model);
    DYOrigTrackPlayer(self);
}
%end

%hook AWEDPlayerViewController_Merge
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    DYOrigTrackPlayer(self);
}
- (void)playerPrepareWithModel:(id)model {
    %orig(model);
    DYOrigTrackPlayer(self);
}
%end

%hook AWEDPlayerFeedPlayerViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    DYOrigTrackPlayer(self);
}
- (void)playerPrepareWithModel:(id)model {
    %orig(model);
    DYOrigTrackPlayer(self);
}
%end
%end

%group DYOrigModernPanelHooks
%hook AWEModernLongPressPanelTableViewController
- (NSArray *)dataArray {
    NSArray *original = %orig;
    return DYOrigInjectItemIntoGroups(original, DYOrigProp(self, @"awemeModel"), YES);
}
%end

%hook AWEModernLongPressHorizontalSettingCell
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    id group = DYOrigProp(self, @"longPressViewGroupModel");
    if (DYOrigIsMarkedGroup(group)) {
        id data = DYOrigProp(self, @"dataArray");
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
    id group = DYOrigProp(self, @"longPressViewGroupModel");
    if (DYOrigIsMarkedGroup(group)) {
        id data = DYOrigProp(self, @"dataArray");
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

%group DYOrigClassicPanelHooks
%hook AWELongPressPanelTableViewController
- (NSArray *)dataArray {
    NSArray *original = %orig;
    id aweme = DYOrigCallObject(self, @"awemeModel");
    return DYOrigInjectItemIntoGroups(original, aweme, NO);
}
%end
%end

%ctor {
    if (NSClassFromString(@"AWEPlayVideoViewController") || NSClassFromString(@"AWEDPlayerViewController_Merge")) {
        %init(DYOrigPlayerTrackHooks);
    }
    if (NSClassFromString(@"AWEModernLongPressPanelTableViewController")) {
        %init(DYOrigModernPanelHooks);
    }
    if (NSClassFromString(@"AWELongPressPanelTableViewController")) {
        %init(DYOrigClassicPanelHooks);
    }
}
