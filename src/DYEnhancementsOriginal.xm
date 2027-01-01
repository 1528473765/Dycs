// 原画播放：长按面板注入「原画播放」(691)。预下载 4K 原画到本地文件，片头与进度覆盖后边存边播起播。
// 1. 原生切档：直接对当前画面绑定的 TTVideoEngine 调 switchToDefinition:params:（definition 4 = ratio @"4k"），
//    由抖音官方链路负责 4K 流选择、MDL 本地缓存与换链、H.265 硬解、HDR/编码匹配、无缝切换或保进度重启。
// 2. 确认与回滚：校验真实解码宽高达到 4K 像素阈值并播放推进后才弹「当前播放：%ld × %ld」，
//    超时/失败则同样通过 switchToDefinition:params: 原生切回之前的清晰度档位（不中断播放器对象）。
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

// 抖音优化原生原画候选：0x2fc86c 提取 + 0x501b5c 最佳 4K 组筛选与同文件镜像合并 + 0x5027c4/0x5032a4 校验
static NSArray<NSString *> *DYSJJURLFieldKeys(void);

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

static NSString *DYSJJCleanVideoURL(id raw) {
    NSString *s = nil;
    if ([raw isKindOfClass:NSString.class]) s = [(NSString *)raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    else if ([raw isKindOfClass:NSURL.class]) s = [[(NSURL *)raw absoluteString] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (s.length < 16) return nil;
    if ([s.lowercaseString hasPrefix:@"http://"]) s = [@"https://" stringByAppendingString:[s substringFromIndex:7]];
    if (![s.lowercaseString hasPrefix:@"https://"]) return nil;
    if (DYOrigLooksLikeImageURL(s) || DYOrigIsWebpageURL(s)) return nil;
    NSURL *url = [NSURL URLWithString:s];
    if (!url || url.host.length == 0 || url.user.length > 0 || url.password.length > 0) return nil;
    if (url.port && url.port.integerValue != 443) return nil;
    NSString *ext = url.pathExtension.lowercaseString ?: @"";
    for (NSString *eb in @[@"m3u8", @"m3u", @"mpd", @"mp3", @"m4a", @"aac"]) {
        if ([ext isEqualToString:eb]) return nil;
    }
    NSURLComponents *comp = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *it in comp.queryItems) {
        NSString *nl = it.name.lowercaseString ?: @"";
        if ([nl isEqualToString:@"sjj_pro_signed"] || [nl isEqualToString:@"sjj_pro_direct"]) return nil;
        if ([nl isEqualToString:@"mime_type"] && it.value.length > 0 && ![it.value.lowercaseString isEqualToString:@"video_mp4"]) return nil;
    }
    return s;
}

static BOOL DYSJJIsDirectPlayableURL(NSString *s, BOOL strictCDN, NSArray<NSString *> *workIDs) {
    (void)workIDs;
    NSString *clean = DYSJJCleanVideoURL(s);
    if (!clean.length) return NO;
    NSURL *url = [NSURL URLWithString:clean];
    NSString *ext = url.pathExtension.lowercaseString ?: @"";
    NSString *host = url.host.lowercaseString ?: @"";
    if (strictCDN) {
        BOOL extOK = ([ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"m4v"]);
        BOOL vodHost = ([host hasSuffix:@".douyinvod.com"] && ext.length == 0);
        if (!extOK && !vodHost) return NO;
    }
    return YES;
}

static NSString *DYSJJStreamKey(NSString *s) {
    NSURL *url = [NSURL URLWithString:s ?: @""];
    if (!url) return s ?: @"";
    NSString *path = url.path ?: @"";
    NSString *filePart = path;
    NSRange r = [path rangeOfString:@"/video/"];
    if (r.location != NSNotFound) {
        filePart = [path substringFromIndex:NSMaxRange(r)];
    } else if (path.lastPathComponent.length > 0) {
        filePart = path.lastPathComponent;
    }
    NSURLComponents *comp = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    NSSet *skip = [NSSet setWithArray:@[@"x-signature", @"x-expires", @"x-signature-v2", @"expire", @"sign", @"signature", @"__vid"]];
    for (NSURLQueryItem *it in comp.queryItems) {
        NSString *nl = it.name.lowercaseString ?: @"";
        if ([skip containsObject:nl]) continue;
        if ([nl isEqualToString:@"mime_type"] && [it.value.lowercaseString isEqualToString:@"video_mp4"]) continue;
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", it.name ?: @"", it.value ?: @""]];
    }
    [pairs sortUsingSelector:@selector(compare:)];
    return [NSString stringWithFormat:@"%@|%@", filePart ?: @"", [pairs componentsJoinedByString:@"&"]];
}

// 标量统一走 KVC（valueForKey: 自动装箱 NSNumber），杜绝把 double 返回值当 id 指针读取
static double DYSJJDoubleForKeys(id obj, NSArray<NSString *> *keys, BOOL *outFound) {
    for (NSString *k in keys) {
        id v = nil;
        if ([obj isKindOfClass:NSDictionary.class]) v = [(NSDictionary *)obj objectForKey:k];
        else v = DYOrigKVC(obj, k);
        double d = 0;
        BOOL ok = NO;
        if ([v isKindOfClass:NSNumber.class]) { d = [(NSNumber *)v doubleValue]; ok = (d > 0 && isfinite(d)); }
        else if ([v isKindOfClass:NSString.class]) { d = [(NSString *)v doubleValue]; ok = (d > 0 && isfinite(d)); }
        if (ok) { if (outFound) *outFound = YES; return d; }
    }
    if (outFound) *outFound = NO;
    return 0;
}

static double DYSJJRealPixelsForObject(id obj) {
    if (!obj || obj == NSNull.null) return 0;
    BOOL wOK = NO, hOK = NO;
    double w = DYSJJDoubleForKeys(obj, @[@"imageWidth", @"width", @"videoWidth", @"video_width"], &wOK);
    double h = DYSJJDoubleForKeys(obj, @[@"imageHeight", @"height", @"videoHeight", @"video_height"], &hOK);
    return (wOK && hOK && w > 1 && h > 1) ? (w * h) : 0;
}

static NSDictionary *DYSJJExtraDictForItem(id item) {
    for (NSString *ek in @[@"videoExtraDic", @"videoExtraDicInfo", @"videoExtra", @"video_extra"]) {
        id v = DYOrigKVC(item, ek);
        if (!v || v == NSNull.null) continue;
        id res = DYOrigResolveJSONContainer(v);
        if ([res isKindOfClass:NSDictionary.class]) return (NSDictionary *)res;
    }
    return nil;
}

static NSArray<NSString *> *DYSJJURLFieldKeys(void) {
    static NSArray<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keys = @[@"playAddr", @"play_addr", @"playURL", @"play_url", @"h264URL",
                 @"originURLList", @"URLList", @"urlList", @"url_list", @"playURLList",
                 @"url", @"URL", @"src", @"alternative_urls"];
    });
    return keys;
}

static void DYSJJCollectCleanURLs(id value, NSMutableArray<NSString *> *out, NSUInteger depth) {
    if (!value || value == NSNull.null || depth > 6 || out.count >= 48) return;
    if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSData.class]) return;
    NSString *s = DYSJJCleanVideoURL(value);
    if (s.length) {
        if (![out containsObject:s]) [out addObject:s];
        return;
    }
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value) {
            DYSJJCollectCleanURLs(item, out, depth + 1);
            if (out.count >= 48) break;
        }
        return;
    }
    for (NSString *k in DYSJJURLFieldKeys()) {
        id v = nil;
        if ([value isKindOfClass:NSDictionary.class]) v = [(NSDictionary *)value objectForKey:k];
        else v = DYOrigKVC(value, k);
        if (v && v != value) DYSJJCollectCleanURLs(v, out, depth + 1);
    }
}

static BOOL DYSJJItemHasVideoFields(id obj) {
    if (!obj || obj == NSNull.null || [obj isKindOfClass:NSString.class] || [obj isKindOfClass:NSNumber.class] || [obj isKindOfClass:NSData.class]) return NO;
    for (NSString *k in @[@"playAddr", @"play_addr", @"playURL", @"originURLList", @"urlList", @"playURLList", @"url", @"bit_rate", @"video_list"]) {
        id v = [obj isKindOfClass:NSDictionary.class] ? [(NSDictionary *)obj objectForKey:k] : DYOrigKVC(obj, k);
        if (v && v != NSNull.null) return YES;
    }
    return NO;
}

static void DYSJJCollectPoolExtra(id rawExtra, NSMutableArray *pool, NSUInteger depth) {
    if (!rawExtra || rawExtra == NSNull.null || depth > 3 || pool.count >= 256) return;
    id resolved = DYOrigResolveJSONContainer(rawExtra);
    if (!resolved || resolved == NSNull.null) resolved = rawExtra;
    if ([resolved isKindOfClass:NSArray.class]) {
        for (id sub in (NSArray *)resolved) DYSJJCollectPoolExtra(sub, pool, depth + 1);
        return;
    }
    if ([resolved isKindOfClass:NSDictionary.class]) {
        NSDictionary *d = (NSDictionary *)resolved;
        if (DYSJJItemHasVideoFields(d)) [pool addObject:d];
        for (NSString *k in @[@"bit_rate", @"bitrateModels", @"bitrateModels_origin", @"manualBitrateModels", @"video_list", @"videoList", @"play_addr", @"playAddr", @"h265", @"h264"]) {
            id v = d[k];
            if (v && v != NSNull.null) DYSJJCollectPoolExtra(v, pool, depth + 1);
        }
    }
}

static NSArray<id> *DYSJJBuildBitratePool(id videoModel) {
    NSMutableArray *pool = [NSMutableArray array];
    for (NSString *field in @[@"bitrateModels_origin", @"bitrateRawData", @"manualBitrateModels", @"bitrateModels", @"bitRateList", @"bit_rate"]) {
        id resolved = DYOrigResolveJSONContainer(DYOrigKVC(videoModel, field));
        if (!resolved) continue;
        NSArray *items = [resolved isKindOfClass:NSArray.class] ? (NSArray *)resolved : ([resolved isKindOfClass:NSDictionary.class] ? [(NSDictionary *)resolved allValues] : nil);
        for (id item in items) {
            if (!item || item == NSNull.null || [item isKindOfClass:NSNumber.class]) continue;
            id obj = item;
            if ([obj isKindOfClass:NSString.class] || [obj isKindOfClass:NSData.class]) {
                id r2 = DYOrigResolveJSONContainer(obj);
                if (r2) obj = r2;
            }
            if (DYSJJItemHasVideoFields(obj)) [pool addObject:obj];
            if ([obj isKindOfClass:NSArray.class]) {
                for (id sub in (NSArray *)obj) {
                    if (DYSJJItemHasVideoFields(sub)) [pool addObject:sub];
                }
            }
        }
    }
    for (NSString *uk in @[@"playURL", @"play_url", @"play_addr", @"h264URL", @"h264DownloadURL", @"playLowBitURL"]) {
        id v = DYOrigKVC(videoModel, uk);
        if (v && v != NSNull.null) [pool addObject:@{@"playAddr": v}];
    }
    for (NSString *ek in @[@"videoExtraDic", @"videoExtraDicInfo", @"videoExtra", @"video_extra"]) {
        id ex = DYOrigKVC(videoModel, ek);
        if (ex && ex != NSNull.null) DYSJJCollectPoolExtra(ex, pool, 0);
    }
    return [pool copy];
}

static NSDictionary *DYSJJCandidateFromItem(id rawItem) {
    id item = ([rawItem isKindOfClass:NSString.class] || [rawItem isKindOfClass:NSData.class]) ? DYOrigResolveJSONContainer(rawItem) : rawItem;
    if (!item || item == NSNull.null) return nil;
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    double contPixels = 0;
    BOOL gotMainContainer = NO;
    for (NSString *ck in @[@"playAddr", @"play_addr", @"playURL", @"play_url", @"h264URL"]) {
        id cont = [item isKindOfClass:NSDictionary.class] ? [(NSDictionary *)item objectForKey:ck] : DYOrigKVC(item, ck);
        if (cont && cont != NSNull.null) {
            NSUInteger before = urls.count;
            DYSJJCollectCleanURLs(cont, urls, 1);
            if (!gotMainContainer && urls.count > before) {
                gotMainContainer = YES;
                contPixels = DYSJJRealPixelsForObject(cont);
            }
        }
    }
    DYSJJCollectCleanURLs(item, urls, 1);
    if (urls.count == 0) return nil;

    NSDictionary *extra = DYSJJExtraDictForItem(item);
    double pixels = MAX(DYSJJRealPixelsForObject(item), contPixels);
    if (pixels <= 0 && extra) pixels = DYSJJRealPixelsForObject(extra);
    double fps = DYSJJDoubleForKeys(item, @[@"videoFPS", @"fps", @"FPS", @"video_fps"], NULL);
    if (fps <= 0 && extra) fps = DYSJJDoubleForKeys(extra, @[@"videoFPS", @"fps", @"FPS", @"video_fps"], NULL);
    double bitrate = DYSJJDoubleForKeys(item, @[@"bitrate", @"bit_rate", @"videoBitrate", @"realBitrate"], NULL);
    if (bitrate <= 0 && extra) bitrate = DYSJJDoubleForKeys(extra, @[@"bitrate", @"bit_rate", @"videoBitrate", @"realBitrate"], NULL);

    NSString *gear = nil;
    for (NSString *gk in @[@"gearName", @"gear_name", @"gear", @"vquality"]) {
        id gv = [item isKindOfClass:NSDictionary.class] ? [(NSDictionary *)item objectForKey:gk] : DYOrigKVC(item, gk);
        if ([gv isKindOfClass:NSString.class] && [(NSString *)gv length]) { gear = [(NSString *)gv lowercaseString]; break; }
        id egv = extra[gk];
        if ([egv isKindOfClass:NSString.class] && [(NSString *)egv length]) { gear = [(NSString *)egv lowercaseString]; break; }
    }
    BOOL gear4K = (gear.length > 0 && ([gear isEqualToString:@"4k"] || [gear containsString:@"2160"]));
    return @{
        @"urls": [urls copy], @"primary": urls.firstObject, @"pixels": @(pixels),
        @"fps": @(fps), @"bitrate": @(bitrate), @"gear4K": @(gear4K)
    };
}

static NSArray<NSString *> *DYSJJBuildMirrorBundle(NSDictionary *anchor, NSArray<NSDictionary *> *allCands, NSArray<NSString *> *workIDs) {
    NSString *anchorURL = anchor[@"primary"];
    if (anchorURL.length == 0) return @[];
    NSString *targetKey = DYSJJStreamKey(anchorURL);
    NSMutableArray<NSString *> *pool = [NSMutableArray arrayWithObject:anchorURL];
    for (NSString *u in anchor[@"urls"]) {
        if (![pool containsObject:u]) [pool addObject:u];
    }
    for (NSDictionary *c in allCands) {
        for (NSString *u in c[@"urls"]) {
            if (![pool containsObject:u] && [DYSJJStreamKey(u) isEqualToString:targetKey]) [pool addObject:u];
        }
    }
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *hosts = [NSMutableSet set];
    for (NSNumber *strictFlag in @[@YES, @NO]) {
        for (NSString *u in pool) {
            if (result.count >= 4) break;
            if (!DYSJJIsDirectPlayableURL(u, strictFlag.boolValue, workIDs)) continue;
            if (![DYSJJStreamKey(u) isEqualToString:targetKey]) continue;
            NSString *host = [NSURL URLWithString:u].host.lowercaseString ?: @"";
            if (host.length == 0 || [hosts containsObject:host]) continue;
            [hosts addObject:host];
            [result addObject:u];
        }
    }
    if (result.count == 0) [result addObject:anchorURL];
    return [result copy];
}

static NSDictionary *DYSJJMakeGroup(NSArray<NSString *> *urls, NSInteger pixels, double fps, double bitrate, BOOL isFallback) {
    if (![urls isKindOfClass:NSArray.class] || urls.count == 0) return nil;
    NSInteger p = pixels > 0 ? pixels : (NSInteger)8294400;
    return @{
        @"urls": urls, @"pixels": @(p), @"sortPixels": @(p),
        @"fps": @(fps), @"bitrate": @(bitrate),
        @"isFallback": @(isFallback), @"playbackKey": urls.firstObject
    };
}

static NSString *DYSJJBuildRatioDefaultURL(NSString *uri) {
    if (![uri isKindOfClass:NSString.class] || uri.length == 0) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
    if ([uri rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return nil;
    NSURLComponents *comp = [NSURLComponents componentsWithString:@"https://www.douyin.com/aweme/v1/play/"];
    comp.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"video_id" value:uri],
        [NSURLQueryItem queryItemWithName:@"ratio" value:@"4k"],
        [NSURLQueryItem queryItemWithName:@"line" value:@"0"]
    ];
    return comp.URL.absoluteString;
}

static NSArray<NSDictionary *> *DYOrigBuildNativeOriginalGroups(id videoModel, NSString *currentURL, BOOL allowCurrentURL) {
    (void)currentURL;
    (void)allowCurrentURL;
    NSMutableArray<NSString *> *workIDs = [NSMutableArray array];
    for (NSString *k in @[@"uri", @"URI"]) {
        id v = DYOrigKVC(videoModel, k);
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length] && ![workIDs containsObject:v]) [workIDs addObject:v];
    }
    id pu = DYOrigKVC(videoModel, @"playURL");
    if (pu && pu != NSNull.null) {
        id uuri = DYOrigKVC(pu, @"URI");
        if ([uuri isKindOfClass:NSString.class] && [(NSString *)uuri length] && ![workIDs containsObject:uuri]) [workIDs addObject:uuri];
    }

    NSMutableArray<NSDictionary *> *cands = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPrimary = [NSMutableSet set];
    for (id item in DYSJJBuildBitratePool(videoModel)) {
        NSDictionary *g = DYSJJCandidateFromItem(item);
        if (!g) continue;
        NSString *p = g[@"primary"];
        if (!p.length || [seenPrimary containsObject:p]) continue;
        [seenPrimary addObject:p];
        [cands addObject:g];
    }

    NSMutableArray<NSDictionary *> *fourK = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *gear4K = [NSMutableArray array];
    for (NSDictionary *g in cands) {
        if ([g[@"pixels"] doubleValue] >= 8294400.0) [fourK addObject:g];
        else if ([g[@"gear4K"] boolValue]) [gear4K addObject:g];
    }
    NSComparisonResult (^cmpBlock)(id, id) = ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double pa = [a[@"pixels"] doubleValue], pb = [b[@"pixels"] doubleValue];
        if (fabs(pa - pb) > 0.5) return pa > pb ? NSOrderedAscending : NSOrderedDescending;
        double fa = [a[@"fps"] doubleValue], fb = [b[@"fps"] doubleValue];
        if (fabs(fa - fb) > 0.01) return fa > fb ? NSOrderedAscending : NSOrderedDescending;
        double ba = [a[@"bitrate"] doubleValue], bb = [b[@"bitrate"] doubleValue];
        if (fabs(ba - bb) < 0.5) return NSOrderedSame;
        return ba > bb ? NSOrderedAscending : NSOrderedDescending;
    };
    NSArray *sorted4K = [fourK sortedArrayUsingComparator:cmpBlock];
    NSMutableArray<NSDictionary *> *strict4K = [NSMutableArray array];
    for (NSDictionary *g in sorted4K) {
        if (DYSJJIsDirectPlayableURL(g[@"primary"], YES, workIDs)) [strict4K addObject:g];
    }
    NSArray *ordered4K = (strict4K.count > 0) ? strict4K : sorted4K;

    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *usedKeys = [NSMutableSet set];
    for (NSDictionary *g in ordered4K) {
        if (result.count >= 2) break;
        NSString *sk = DYSJJStreamKey(g[@"primary"]);
        if ([usedKeys containsObject:sk]) continue;
        NSArray<NSString *> *bundle = DYSJJBuildMirrorBundle(g, cands, workIDs);
        NSDictionary *kg = DYSJJMakeGroup(bundle, (NSInteger)MAX([g[@"pixels"] doubleValue], 8294400.0), [g[@"fps"] doubleValue], [g[@"bitrate"] doubleValue], NO);
        if (kg) { [usedKeys addObject:sk]; [result addObject:kg]; }
    }

    if (result.count == 0 && gear4K.count > 0) {
        for (NSDictionary *g in [gear4K sortedArrayUsingComparator:cmpBlock]) {
            if (result.count >= 2) break;
            NSArray<NSString *> *bundle = DYSJJBuildMirrorBundle(g, cands, workIDs);
            NSDictionary *kg = DYSJJMakeGroup(bundle, 8294400, [g[@"fps"] doubleValue], [g[@"bitrate"] doubleValue], NO);
            if (kg) [result addObject:kg];
        }
    }

    if (result.count == 0) {
        NSString *uri = workIDs.firstObject;
        NSString *origURL = DYSJJBuildRatioDefaultURL(uri);
        if (origURL.length) {
            NSDictionary *kg = DYSJJMakeGroup(@[origURL], 8294400, 30.0, 0.0, YES);
            if (kg) [result addObject:kg];
        }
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

#pragma mark - 换源会话（4K 原画预下载到本地 + 边存边播 + TTVideoEngine setLocalURL: 本地源起播）

@class DYOrig4KDownloadSession;

@interface DYOrigSwitchContext : NSObject
@property (nonatomic, strong) id videoModel;
@property (nonatomic, strong) id playerObj;
@property (nonatomic, strong) id ttEngine;
@property (nonatomic, strong) id bdsPlayer;
@property (nonatomic, strong) id prevBdsSource;
@property (nonatomic, strong) id submitBdsSourceBefore;
@property (nonatomic, strong) id prevEnginePlaySource;
@property (nonatomic, strong) id beforeSubmitPlaySource;
@property (nonatomic, strong) id prevOsplayerItem;
@property (nonatomic, strong) id prevPlayerSource;
@property (nonatomic, strong) id submitEnginePlaySource;
@property (nonatomic, strong) NSString *prevInitialURL;
@property (nonatomic) NSUInteger prevResolution;
@property (nonatomic) NSUInteger nativeTargetDef;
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
// 本地预下载与边存边播状态
@property (nonatomic, strong) DYOrig4KDownloadSession *downloadSession;
@property (nonatomic, copy) NSArray<NSString *> *attemptURLs;
@property (nonatomic) NSUInteger attemptIndex;
@property (nonatomic) double attemptStartWall;
@property (nonatomic) BOOL localSwitched;
@property (nonatomic) BOOL localSourceResumed;
@property (nonatomic) double switchWall;
@property (nonatomic) double switchedStartTime;
@property (nonatomic) NSInteger mp4W;
@property (nonatomic) NSInteger mp4H;
@property (nonatomic) double durationSec;
@property (nonatomic) NSUInteger watchToken;
@end

@implementation DYOrigSwitchContext
@end

static DYOrigSwitchContext *gDYOrigActiveCtx = nil;

@interface DYOrig4KDownloadSession : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) NSFileHandle *handle;
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic) unsigned long long received;
@property (nonatomic) unsigned long long lastNotifiedBytes;
@property (nonatomic) long long totalBytes;
@property (nonatomic) NSInteger statusCode;
@property (nonatomic) BOOL moovFound;
@property (nonatomic) BOOL finishedDownloading;
@property (nonatomic) BOOL failed;
@property (nonatomic) BOOL invalid;
@property (nonatomic) unsigned long long lastCheckedBytes;
@property (nonatomic) double lastCheckedWall;
@property (nonatomic, copy) void (^onEvent)(DYOrig4KDownloadSession *session);
- (BOOL)startWithURLString:(NSString *)urlString filePath:(NSString *)filePath;
- (void)syncToDisk;
- (void)cancelDownload;
- (void)notifyEventOnMain;
@end

@implementation DYOrig4KDownloadSession

- (void)notifyEventOnMain {
    __weak DYOrig4KDownloadSession *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        DYOrig4KDownloadSession *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.invalid) return;
        if (strongSelf.onEvent) strongSelf.onEvent(strongSelf);
    });
}

- (BOOL)startWithURLString:(NSString *)urlString filePath:(NSString *)filePath {
    NSURL *url = [NSURL URLWithString:urlString ?: @""];
    if (!url || !urlString.length) return NO;
    self.filePath = filePath;
    [[NSFileManager defaultManager] removeItemAtPath:filePath error:nil];
    if (![[NSFileManager defaultManager] createFileAtPath:filePath contents:nil attributes:nil]) return NO;
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:filePath];
    if (!fh) return NO;
    self.handle = fh;
    self.received = 0;
    self.totalBytes = 0;
    self.moovFound = NO;
    self.finishedDownloading = NO;
    self.failed = NO;
    self.invalid = NO;
    self.lastCheckedWall = [[NSDate date] timeIntervalSince1970];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:25.0];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    cfg.timeoutIntervalForRequest = 25.0;
    cfg.timeoutIntervalForResource = 120.0;
    NSOperationQueue *q = [NSOperationQueue new];
    q.maxConcurrentOperationCount = 1;
    q.qualityOfService = NSQualityOfServiceUserInitiated;
    self.session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:q];
    self.task = [self.session dataTaskWithRequest:req];
    [self.task resume];
    return YES;
}

- (void)syncToDisk {
    @try {
        [self.handle synchronizeFile];
    } @catch (NSException *exception) {
        (void)exception;
    }
}

- (void)cancelDownload {
    self.invalid = YES;
    self.onEvent = nil;
    @try { [self.task cancel]; } @catch (NSException *e1) { (void)e1; }
    @try { [self.handle closeFile]; } @catch (NSException *e2) { (void)e2; }
    self.handle = nil;
    @try { [self.session invalidateAndCancel]; } @catch (NSException *e3) { (void)e3; }
    self.session = nil;
    self.task = nil;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition disposition))completionHandler {
    (void)session;
    (void)task;
    @try {
        NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 200;
        self.statusCode = code;
        if (code < 200 || code >= 300) {
            self.failed = YES;
            completionHandler(NSURLSessionResponseCancel);
            [self notifyEventOnMain];
            return;
        }
        long long total = 0;
        if ([response isKindOfClass:NSHTTPURLResponse.class]) {
            NSDictionary *fields = ((NSHTTPURLResponse *)response).allHeaderFields;
            for (id k in fields.allKeys) {
                if ([k isKindOfClass:NSString.class] && [(NSString *)k caseInsensitiveCompare:@"Content-Range"] == NSOrderedSame) {
                    NSString *cr = [NSString stringWithFormat:@"%@", fields[k]];
                    NSRange slash = [cr rangeOfString:@"/" options:NSBackwardsSearch];
                    if (slash.location != NSNotFound) total = [[cr substringFromIndex:slash.location + 1] longLongValue];
                }
            }
        }
        if (total <= 0 && response.expectedContentLength > 0) total = response.expectedContentLength;
        if (total > 0) self.totalBytes = total;
        completionHandler(NSURLSessionResponseAllow);
    } @catch (NSException *exception) {
        (void)exception;
        completionHandler(NSURLSessionResponseAllow);
    }
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    (void)session;
    (void)dataTask;
    if (self.invalid || self.failed || !self.handle || !data.length) return;
    @try {
        [self.handle writeData:data];
        self.received += (unsigned long long)data.length;
        if (self.received - self.lastNotifiedBytes >= 262144ULL) {
            self.lastNotifiedBytes = self.received;
            [self notifyEventOnMain];
        }
    } @catch (NSException *exception) {
        (void)exception;
        self.failed = YES;
        @try { [self.task cancel]; } @catch (NSException *e) { (void)e; }
        [self notifyEventOnMain];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    (void)task;
    @try { [self.handle closeFile]; } @catch (NSException *e) { (void)e; }
    self.handle = nil;
    if (error || self.statusCode < 200 || self.statusCode >= 300) self.failed = YES;
    self.finishedDownloading = (error == nil && !self.failed);
    if (!self.invalid) [self notifyEventOnMain];
    @try { [self.session finishTasksAndInvalidate]; } @catch (NSException *e2) { (void)e2; }
}
@end

static uint32_t DYOrig4KBE32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint64_t DYOrig4KBE64(const uint8_t *p) {
    return ((uint64_t)DYOrig4KBE32(p) << 32) | (uint64_t)DYOrig4KBE32(p + 4);
}

// 检查本地 MP4 文件的 moov 头是否已在磁盘上，并读取视频轨 tkhd 的宽高（宽高在 tkhd box 末尾 8 字节）
static BOOL DYOrig4KInspectMP4File(NSString *path, unsigned long long *sizeOut, BOOL *moovOut, NSInteger *wOut, NSInteger *hOut) {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    unsigned long long fsz = [attrs[NSFileSize] unsignedLongLongValue];
    if (sizeOut) *sizeOut = fsz;
    if (fsz < 32) return NO;
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!fh) return NO;
    BOOL moovFound = NO;
    NSInteger bestW = 0, bestH = 0;
    unsigned long long off = 0;
    NSInteger steps = 0;
    @try {
        while (off + 8 <= fsz && steps < 20000) {
            steps++;
            [fh seekToFileOffset:off];
            NSData *hdr = [fh readDataOfLength:8];
            if (hdr.length < 8) break;
            const uint8_t *b = (const uint8_t *)hdr.bytes;
            uint64_t boxLen = (uint64_t)DYOrig4KBE32(b);
            uint64_t hdrLen = 8;
            if (boxLen == 1 && off + 16 <= fsz) {
                NSData *extB = [fh readDataOfLength:8];
                if (extB.length == 8) {
                    boxLen = DYOrig4KBE64((const uint8_t *)extB.bytes);
                    hdrLen = 16;
                }
            }
            if (boxLen < (uint64_t)hdrLen) break;
            if (memcmp(b + 4, "moov", 4) == 0) {
                moovFound = YES;
                if (boxLen > hdrLen) {
                    unsigned long long bodyStart = off + (unsigned long long)hdrLen;
                    unsigned long long chunkLen = boxLen - hdrLen;
                    if (chunkLen > 32ULL * 1024ULL * 1024ULL) chunkLen = 32ULL * 1024ULL * 1024ULL;
                    if (bodyStart + chunkLen > fsz) chunkLen = fsz > bodyStart ? (fsz - bodyStart) : 0;
                    if (chunkLen > 64) {
                        [fh seekToFileOffset:bodyStart];
                        NSData *chunk = [fh readDataOfLength:(NSUInteger)chunkLen];
                        const uint8_t *cb = (const uint8_t *)chunk.bytes;
                        NSUInteger clen = chunk.length;
                        for (NSUInteger j = 4; j + 8 <= clen; j++) {
                            if (memcmp(cb + j, "tkhd", 4) != 0) continue;
                            NSUInteger bOff = j - 4;
                            uint32_t bsz = DYOrig4KBE32(cb + bOff);
                            if (bsz < 40 || (uint64_t)bsz > (uint64_t)(clen - bOff)) continue;
                            NSUInteger endPos = bOff + (NSUInteger)bsz;
                            uint32_t tw = DYOrig4KBE32(cb + endPos - 8);
                            uint32_t th = DYOrig4KBE32(cb + endPos - 4);
                            if (tw >= 64 && th >= 64 && (uint64_t)tw * (uint64_t)th > (uint64_t)bestW * (uint64_t)bestH) {
                                bestW = (NSInteger)tw;
                                bestH = (NSInteger)th;
                            }
                        }
                    }
                }
            }
            if (boxLen == 0) break;
            off += boxLen;
        }
    } @catch (NSException *e) {
        (void)e;
    }
    @try { [fh closeFile]; } @catch (NSException *e2) { (void)e2; }
    if (moovOut) *moovOut = moovFound;
    if (wOut) *wOut = bestW;
    if (hOut) *hOut = bestH;
    return moovFound;
}

static void DYOrig4KSetObj(id obj, NSString *selName, id value) {
    if (!obj || !selName.length) return;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(obj, sel, value);
}

static double DYOrig4KDurationSeconds(id player, id engine, id videoModel) {
    double d = player ? DYOrigDoubleCall(player, @"duration") : 0;
    if (d <= 0.5 && player) d = DYOrigDoubleCall(player, @"videoDuration");
    if (d <= 0.5 && engine) d = DYOrigDoubleCall(engine, @"duration");
    if (d <= 0.5 && videoModel) {
        NSNumber *durNum = DYOrigNumberValue(videoModel, @"duration");
        if (durNum) d = durNum.doubleValue;
    }
    if (d > 3600.0) d /= 1000.0;
    if (d <= 0.5 || !isfinite(d) || d > 86400.0) return 0;
    return d;
}

// 抖音优化 0x300340 恢复播放序列（作用于 TTVideoEngine）
static void DYOrig4KResumeEngine(id engine, double startT, double rate, BOOL wantsPlay) {
    if (!engine) return;
    DYOrigCallVoidBool(engine, @"setHasShownFirstFrame:", NO);
    DYOrigCallVoidDouble(engine, @"setStartTime:", startT);
    if (rate > 0.0 && isfinite(rate)) {
        if ([engine respondsToSelector:NSSelectorFromString(@"setPlaybackSpeed:")]) {
            DYOrigCallVoidDouble(engine, @"setPlaybackSpeed:", rate);
        } else {
            DYOrigCallVoidDouble(engine, @"setPlaybackRate:", rate);
        }
    }
    DYOrigCallVoid0(engine, @"prepareToPlay");
    if (wantsPlay) DYOrigCallVoid0(engine, @"play");
}

static BOOL DYOrigReadRealVideoSize(id player, id engine, NSInteger *w, NSInteger *h) {
    NSInteger rw = 0, rh = 0;
    NSArray *objs = @[player ?: NSNull.null, engine ?: NSNull.null];
    for (id obj in objs) {
        if (obj == NSNull.null) continue;
        NSInteger vw = [DYOrigNumberValue(obj, @"videoWidth") integerValue];
        NSInteger vh = [DYOrigNumberValue(obj, @"videoHeight") integerValue];
        if (vw >= 16 && vw <= 16384 && vh >= 16 && vh <= 16384) {
            rw = vw; rh = vh; break;
        }
    }
    if ((rw == 0 || rh == 0) && engine) {
        id item = DYOrigCallObject(engine, @"osplayerItem");
        if ([item isKindOfClass:AVPlayerItem.class]) {
            CGSize ps = [(AVPlayerItem *)item presentationSize];
            if (ps.width >= 16 && ps.height >= 16 && ps.width <= 16384 && ps.height <= 16384) {
                rw = (NSInteger)llround(ps.width);
                rh = (NSInteger)llround(ps.height);
            }
        }
    }
    if (w) *w = rw;
    if (h) *h = rh;
    return rw > 0 && rh > 0;
}

static void DYOrig4KWatchdogTick(DYOrigSwitchContext *ctx, NSUInteger token);
static void DYOrig4KStartNextAttempt(DYOrigSwitchContext *ctx);

static void DYOrig4KCloseSessionDownload(DYOrigSwitchContext *ctx) {
    DYOrig4KDownloadSession *s = ctx.downloadSession;
    if (!s) return;
    [s cancelDownload];
    ctx.downloadSession = nil;
}

static void DYOrig4KRestorePrevious(DYOrigSwitchContext *ctx) {
    if (!ctx || ctx.finished) return;
    ctx.finished = YES;
    if (ctx == gDYOrigActiveCtx) gDYOrigActiveCtx = nil;
    DYOrig4KCloseSessionDownload(ctx);

    @try {
        id engine = ctx.ttEngine;
        double currentT = 0;
        if (!DYOrigReadCurrentPlaybackTime(ctx.playerObj, ctx.ttEngine, &currentT) || currentT <= 0.1) {
            currentT = ctx.resumeTime > 0.1 ? ctx.resumeTime : 0;
        }
        if (currentT < 0) currentT = 0;
        if (engine) {
            if (ctx.prevEnginePlaySource) DYOrig4KSetObj(engine, @"setPlaySource:", ctx.prevEnginePlaySource);
            if (ctx.prevOsplayerItem) DYOrig4KSetObj(engine, @"setOsplayerItem:", ctx.prevOsplayerItem);
            if (ctx.prevInitialURL.length) DYOrig4KSetObj(engine, @"setInitialUrlBeforeMdlProxy:", ctx.prevInitialURL);
            if (ctx.prevResolution > 0 && [engine respondsToSelector:NSSelectorFromString(@"setCurrentResolution:")]) {
                ((void (*)(id, SEL, NSUInteger))objc_msgSend)(engine, NSSelectorFromString(@"setCurrentResolution:"), (NSUInteger)ctx.prevResolution);
            }
            DYOrig4KResumeEngine(engine, currentT, ctx.playbackRate, ctx.wantsPlayback);
        }
    } @catch (NSException *exception) {
        (void)exception;
    }

    NSString *msg = @"原画源加载失败，已切回原来的清晰度";
    DYOrigShowCapsuleWithAvatarImage(msg, DYOrigCapsuleHoldForText(msg, 2.6), ctx.avatarURL, ctx.avatarImage);
}

// 抖音优化 0x2f9224 + 0x300098 mode4：换源前调优与 setOsplayerItem:nil，再 setLocalURL: 本地 MP4 起播
static void DYOrig4KSwitchToLocalFile(DYOrigSwitchContext *ctx) {
    DYOrig4KDownloadSession *s = ctx.downloadSession;
    id engine = ctx.ttEngine;
    if (!s || !s.filePath.length || !engine || ctx.localSwitched) return;

    double safeT = 0;
    if (s.finishedDownloading && (!s.totalBytes || s.received >= (unsigned long long)s.totalBytes)) {
        safeT = ctx.resumeTime > 0 ? ctx.resumeTime : 0;
    } else if (ctx.durationSec > 1.0 && s.totalBytes > 0) {
        double maxT = ((double)s.received / (double)s.totalBytes) * ctx.durationSec - 5.0;
        double want = ctx.resumeTime > 0 ? ctx.resumeTime : 0;
        safeT = MIN(want, maxT);
        if (safeT < 0) safeT = 0;
    }

    [s syncToDisk];
    ctx.localSwitched = YES;
    ctx.localSourceResumed = NO;
    ctx.switchWall = [[NSDate date] timeIntervalSince1970];
    ctx.switchedStartTime = safeT;
    ctx.prevPollTime = -1;
    ctx.prevPollWall = 0;
    ctx.pollTick = 0;

    if ([engine respondsToSelector:NSSelectorFromString(@"setIsEnablePlayCallbackHitCacheSize:")]) {
        DYOrigCallVoidBool(engine, @"setIsEnablePlayCallbackHitCacheSize:", YES);
    }
    DYOrig4KSetObj(engine, @"setOsplayerItem:", nil);
    SEL localSel = NSSelectorFromString(@"setLocalURL:");
    if ([engine respondsToSelector:localSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(engine, localSel, s.filePath);
    }
}

static void DYOrig4KMarkSuccess(DYOrigSwitchContext *ctx) {
    ctx.downloadSession.onEvent = nil;
    ctx.finished = YES;
    if (gDYOrigActiveCtx == ctx) gDYOrigActiveCtx = nil;
    NSInteger rw = 0;
    NSInteger rh = 0;
    BOOL gotSize = DYOrigReadRealVideoSize(ctx.playerObj, ctx.ttEngine, &rw, &rh);
    NSInteger outW = 0;
    NSInteger outH = 0;
    if (gotSize && (NSInteger)llround((double)rw * (double)rh) >= 6000000) {
        outW = rw;
        outH = rh;
    } else if (ctx.mp4W > 0 && ctx.mp4H > 0) {
        outW = ctx.mp4W;
        outH = ctx.mp4H;
    } else if (gotSize && rw > 0 && rh > 0) {
        outW = rw;
        outH = rh;
    }
    NSString *msg = @"当前播放：4K 原画";
    if (outW > 0 && outH > 0) {
        msg = [NSString stringWithFormat:@"当前播放：%ld × %ld", (long)outW, (long)outH];
    }
    DYOrigShowCapsuleWithAvatarImage(msg, DYOrigCapsuleHoldForText(msg, 3.2), ctx.avatarURL, ctx.avatarImage);
}

static void DYOrig4KWatchdogTick(DYOrigSwitchContext *ctx, NSUInteger token) {
    if (!ctx || ctx.finished || ctx != gDYOrigActiveCtx || ctx.watchToken != token) return;
    double now = [[NSDate date] timeIntervalSince1970];
    double totalElapsed = now - ctx.preparationStartWall;
    if (totalElapsed > 50.0) {
        if (!ctx.localSwitched && ctx.attemptIndex + 1 < ctx.attemptURLs.count) {
            DYOrig4KStartNextAttempt(ctx);
            return;
        }
        DYOrig4KRestorePrevious(ctx);
        return;
    }

    if (!ctx.localSwitched) {
        DYOrig4KDownloadSession *s = ctx.downloadSession;
        double attemptElapsed = now - ctx.attemptStartWall;
        BOOL stale = (now - s.lastCheckedWall > 9.0 && attemptElapsed > 9.0);
        BOOL tooLong = attemptElapsed > 20.0;
        if (!s || s.failed || stale || tooLong) {
            DYOrig4KStartNextAttempt(ctx);
            return;
        }
        if (s.received > s.lastCheckedBytes) {
            s.lastCheckedBytes = s.received;
            s.lastCheckedWall = now;
        }
        BOOL moovReady = s.moovFound;
        if (!moovReady || ctx.mp4W <= 0) {
            NSInteger mw = 0;
            NSInteger mh = 0;
            BOOL foundHeader = DYOrig4KInspectMP4File(s.filePath ?: @"", NULL, &moovReady, &mw, &mh);
            (void)foundHeader;
            if (moovReady) s.moovFound = YES;
            if (mw > 0 && mh > 0) {
                ctx.mp4W = mw;
                ctx.mp4H = mh;
            }
        }
        if (s.finishedDownloading && !s.moovFound) {
            DYOrig4KStartNextAttempt(ctx);
            return;
        }
        unsigned long long needBytes = 6ULL * 1024ULL * 1024ULL;
        if (ctx.durationSec > 1.0 && ctx.resumeTime > 0.5 && s.totalBytes > 0) {
            double wantB = (ctx.resumeTime / ctx.durationSec) * (double)s.totalBytes + 4.0 * 1024.0 * 1024.0;
            double capB = (double)s.totalBytes * 0.65;
            if (wantB > capB) wantB = capB;
            if (wantB > (double)needBytes) needBytes = (unsigned long long)wantB;
        }
        if (s.totalBytes > 0 && (long long)needBytes > s.totalBytes) {
            needBytes = (unsigned long long)s.totalBytes;
        }
        if (attemptElapsed >= 11.0 && needBytes > 3500000ULL) {
            needBytes = 3500000ULL;
        }
        BOOL readyBytes = (s.moovFound && s.received >= needBytes);
        if ((readyBytes || s.finishedDownloading) && s.moovFound) {
            DYOrig4KSwitchToLocalFile(ctx);
        } else {
            if ((double)ctx.lastCapsuleRefreshTick + 2.0 <= now) {
                ctx.lastCapsuleRefreshTick = (NSUInteger)now;
                DYOrigShowCapsuleWithAvatarImage(@"正在准备原画", 6.0, ctx.avatarURL, ctx.avatarImage);
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                DYOrig4KWatchdogTick(ctx, token);
            });
        }
        return;
    }

    double localElapsed = now - ctx.switchWall;
    if (!ctx.localSourceResumed) {
        id curPlaySource = DYOrigCallObject(ctx.ttEngine, @"playSource");
        BOOL sourceSwapped = (curPlaySource && (!ctx.beforeSubmitPlaySource || curPlaySource != ctx.beforeSubmitPlaySource));
        if (sourceSwapped || localElapsed >= 1.5) {
            ctx.localSourceResumed = YES;
            DYOrig4KResumeEngine(ctx.ttEngine, ctx.switchedStartTime, ctx.playbackRate, ctx.wantsPlayback);
        }
    }
    double nowT = 0;
    DYOrigReadCurrentPlaybackTime(ctx.playerObj, ctx.ttEngine, &nowT);
    BOOL progressing = NO;
    if (ctx.prevPollTime >= 0 && nowT - ctx.prevPollTime > 0.03 && nowT - ctx.prevPollTime < 5.0) {
        progressing = YES;
    }
    ctx.prevPollTime = nowT;
    ctx.prevPollWall = now;
    BOOL firstFrame = DYOrigBoolCall(ctx.ttEngine, @"hasShownFirstFrame");
    if (!firstFrame && ctx.playerObj) firstFrame = DYOrigBoolCall(ctx.playerObj, @"hasShownFirstFrame");
    if (ctx.localSourceResumed && localElapsed >= 2.5 && (progressing || firstFrame)) {
        DYOrig4KMarkSuccess(ctx);
        return;
    }
    if (localElapsed >= 14.0) {
        DYOrig4KRestorePrevious(ctx);
        return;
    }
    if ((double)ctx.lastCapsuleRefreshTick + 2.0 <= now) {
        ctx.lastCapsuleRefreshTick = (NSUInteger)now;
        DYOrigShowCapsuleWithAvatarImage(@"正在准备原画", 6.0, ctx.avatarURL, ctx.avatarImage);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DYOrig4KWatchdogTick(ctx, token);
    });
}

static void DYOrig4KBeginDownloadAttempt(DYOrigSwitchContext *ctx) {
    DYOrig4KCloseSessionDownload(ctx);
    double now = [[NSDate date] timeIntervalSince1970];
    ctx.attemptStartWall = now;
    ctx.localSwitched = NO;
    ctx.watchToken += 1;
    NSUInteger token = ctx.watchToken;

    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Dycs4KCache"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *uid = [[NSUUID UUID] UUIDString];
    NSString *fileName = [NSString stringWithFormat:@"orig_%@.mp4", [uid substringToIndex:MIN(8, uid.length)]];
    NSString *filePath = [dir stringByAppendingPathComponent:fileName];
    NSString *urlStr = ctx.attemptIndex < ctx.attemptURLs.count ? ctx.attemptURLs[ctx.attemptIndex] : nil;

    DYOrig4KDownloadSession *s = [DYOrig4KDownloadSession new];
    ctx.downloadSession = s;
    BOOL started = NO;
    if (urlStr.length) started = [s startWithURLString:urlStr filePath:filePath];
    ctx.lastCapsuleRefreshTick = (NSUInteger)now;
    DYOrigShowCapsuleWithAvatarImage(@"正在准备原画", 6.0, ctx.avatarURL, ctx.avatarImage);
    if (!started) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DYOrig4KStartNextAttempt(ctx);
        });
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DYOrig4KWatchdogTick(ctx, token);
    });
}

static void DYOrig4KStartNextAttempt(DYOrigSwitchContext *ctx) {
    if (!ctx || ctx.finished) return;
    ctx.attemptIndex += 1;
    double now = [[NSDate date] timeIntervalSince1970];
    if (ctx.attemptIndex >= ctx.attemptURLs.count || (now - ctx.preparationStartWall) > 38.0) {
        DYOrig4KRestorePrevious(ctx);
        return;
    }
    DYOrig4KBeginDownloadAttempt(ctx);
}

static void DYOrigPerformKernelSwitch(id aweme, NSArray<NSDictionary *> *groups) {
    if (!groups) groups = @[];
    id videoModel = DYOrigCallObject(aweme, @"video");
    id playerHint = nil, engineHint = nil;
    DYOrigFindActivePlayerAndEngine(aweme, &playerHint, &engineHint);
    id innerPlayer = nil, engine = nil, bdsPlayer = nil;
    DYOrigResolveBoundPlaybackObjects(aweme, playerHint, &innerPlayer, &engine, &bdsPlayer);
    if (!engine) engine = engineHint ?: DYOrigCallObject(playerHint, @"engine");

    NSMutableArray<NSString *> *urlsOut = [NSMutableArray array];
    for (NSDictionary *g in groups) {
        if (![g isKindOfClass:NSDictionary.class]) continue;
        NSArray *arr = g[@"urls"];
        if (![arr isKindOfClass:NSArray.class]) continue;
        for (id u in arr) {
            if (urlsOut.count >= 6) break;
            if (![u isKindOfClass:NSString.class]) continue;
            NSString *us = (NSString *)u;
            if (![us hasPrefix:@"http://"] && ![us hasPrefix:@"https://"]) continue;
            if (![urlsOut containsObject:us]) [urlsOut addObject:us];
        }
        if (urlsOut.count >= 6) break;
    }

    DYOrigSwitchContext *ctx = [DYOrigSwitchContext new];
    ctx.videoModel = videoModel;
    ctx.groups = groups;
    ctx.attemptURLs = [urlsOut copy];
    ctx.targetPixels = 8294400;
    ctx.awemeID = DYOrigAwemeID(aweme);
    ctx.avatarImage = DYOrigCurrentUserTabAvatarImage();
    ctx.avatarURL = DYOrigCurrentAccountAvatarURL();
    ctx.playerObj = innerPlayer ?: playerHint;
    ctx.ttEngine = engine;
    ctx.bdsPlayer = bdsPlayer;
    ctx.wantsPlayback = YES;
    ctx.prevEnginePlaySource = DYOrigCallObject(ctx.ttEngine, @"playSource");
    ctx.beforeSubmitPlaySource = ctx.prevEnginePlaySource;
    ctx.prevOsplayerItem = DYOrigCallObject(ctx.ttEngine, @"osplayerItem");
    ctx.prevInitialURL = DY778Identifier(DYOrigCallObject(ctx.ttEngine, @"initialUrlBeforeMdlProxy"));
    NSNumber *resNum = DYOrigNumberValue(ctx.ttEngine, @"currentResolution");
    ctx.prevResolution = resNum ? resNum.unsignedIntegerValue : 0;
    double rt = 0;
    if (DYOrigReadCurrentPlaybackTime(ctx.playerObj, ctx.ttEngine, &rt) && rt > 0.05) ctx.resumeTime = rt;
    double pr = ctx.playerObj ? DYOrigDoubleCall(ctx.playerObj, @"playbackRate") : 0;
    if (pr <= 0.01) pr = DYOrigDoubleCall(ctx.ttEngine, @"playbackRate");
    ctx.playbackRate = pr > 0.01 ? pr : 1.0;
    ctx.durationSec = DYOrig4KDurationSeconds(ctx.playerObj, ctx.ttEngine, ctx.videoModel);
    NSInteger sw = 0, sh = 0;
    if (DYOrigContextReadSize(ctx.playerObj, ctx.ttEngine, ctx.videoModel, 0, 0, &sw, &sh)) {
        ctx.submitW = sw;
        ctx.submitH = sh;
    }

    if (!ctx.ttEngine || ctx.attemptURLs.count == 0 || ![ctx.ttEngine respondsToSelector:NSSelectorFromString(@"setLocalURL:")]) {
        NSString *msg = @"当前视频暂无可用 4K 原画流";
        DYOrigShowCapsuleWithAvatarImage(msg, DYOrigCapsuleHoldForText(msg, 2.6), ctx.avatarURL, ctx.avatarImage);
        return;
    }

    DYOrigSwitchContext *oldCtx = gDYOrigActiveCtx;
    if (oldCtx) {
        oldCtx.finished = YES;
        [oldCtx.downloadSession cancelDownload];
    }
    gDYOrigActiveCtx = ctx;
    ctx.preparationStartWall = [[NSDate date] timeIntervalSince1970];
    ctx.lastCapsuleRefreshTick = (NSUInteger)ctx.preparationStartWall;
    DYOrigShowCapsuleWithAvatarImage(@"正在准备原画", 8.0, ctx.avatarURL, ctx.avatarImage);
    DYOrig4KBeginDownloadAttempt(ctx);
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
    DYOrigPerformKernelSwitch(aweme, groups ?: @[]);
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
