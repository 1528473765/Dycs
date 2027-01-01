// 原画播放：长按面板注入「原画播放」(691) 与「原画解析接口播放」(692)。
// 691 完全替换为抖音优化（SJJ）的原生换源方案与同款顶部胶囊：
// 1. 候选提取：bitrateModels_origin / bitrateRawData / manualBitrateModels / bitrateModels 等码率字段 + alternative_urls，
//    黑名单过滤 m3u8/mpd/图片等地址，4K 像素上限；无可用原画档位时用官方 original_play 兜底
//    （https://www.douyin.com/aweme/v1/play/?video_id=<uri>&ratio=default&line=0）。
// 2. 换源（与抖音优化非代理分支 0x2f9224 完全一致，作用在画面绑定 engine 上，不动 player.source / 不 stop）：
//    开启 isEnablePlayCallbackHitCacheSize、cacheMaxSeconds 1..23 调为 24、关闭 medialoaderEnable（防 MDL 切回默认码率）、
//    setOsplayerItem:nil -> ls_setDirectURLs:key:videoId:（UUID 新 key）-> 0x300340 恢复序列：
//    setHasShownFirstFrame:NO -> setStartTime: -> setPlaybackSpeed:（rate>0）-> prepareToPlay -> play。
// 3. 确认（对齐抖音优化 0x300b0c 播放观察回调）：换源后校验播放推进/源已切换，读取真实 videoWidth/videoHeight
//    （1..16384）并立即弹「当前播放：%ld × %ld」，不比较 URL 字符串相等、不死卡进度增量。
// 4. 胶囊按抖音优化原图精确还原：48pt 高半透明深灰毛玻璃无描边胶囊；40pt 外径蓝环（线宽 2.67、蓝 61,147,246）、
//    32pt 压暗圆形头像、环中央 4pt 粗蓝勾（顶点 10,20.3 / 17.3,27 / 29.2,14.7）；14.5 Semibold 白字，准备态显示「正在准备原画」。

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
    if (![obj respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, selector);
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

static void DYOrigLoadCapsuleAvatar(NSString *avatarURL) {
    if (![avatarURL isKindOfClass:NSString.class] || avatarURL.length == 0) return;
    if ([gDYOrigCapsuleAvatarURL isEqualToString:avatarURL] && gDYOrigCapsuleAvatar.image != nil &&
        gDYOrigCapsuleAvatar.tag == 777) {
        return;
    }
    gDYOrigCapsuleAvatarURL = [avatarURL copy];
    UIImage *cached = [DYOrigAvatarCache() objectForKey:avatarURL];
    if (cached) {
        gDYOrigCapsuleAvatar.image = cached;
        gDYOrigCapsuleAvatar.tag = 777;
        return;
    }
    NSURL *url = [NSURL URLWithString:avatarURL];
    if (!url) return;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReturnCacheDataElseLoad timeoutInterval:12.0];
    [req setValue:@"https://www.douyin.com/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSHTTPURLResponse *http = [resp isKindOfClass:NSHTTPURLResponse.class] ? (id)resp : nil;
        if (err || (http && (http.statusCode < 200 || http.statusCode >= 300))) return;
        if (data.length == 0 || data.length > 4 * 1024 * 1024) return;
        UIImage *img = [UIImage imageWithData:data];
        if (!img) return;
        [DYOrigAvatarCache() setObject:img forKey:avatarURL];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gDYOrigCapsuleAvatar && [gDYOrigCapsuleAvatarURL isEqualToString:avatarURL]) {
                gDYOrigCapsuleAvatar.image = img;
                gDYOrigCapsuleAvatar.tag = 777;
            }
        });
    }];
    [task resume];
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
static void DYOrigShowCapsuleWithAvatar(NSString *rawText, NSTimeInterval holdSeconds, NSString *avatarURL) {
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

        if (avatarURL.length) DYOrigLoadCapsuleAvatar(avatarURL);

        // holdSeconds <= 0（准备中）也加 26 秒硬超时兜底，杜绝任何异常下永久卡在「正在准备原画」
        NSTimeInterval effectiveHold = holdSeconds > 0 ? holdSeconds : 26.0;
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

static NSString *DYOrigAvatarURLForAweme(id aweme) {
    id author = DYOrigProp(aweme, @"author");
    if (!author || author == NSNull.null) author = DYOrigKVC(aweme, @"author");
    for (NSString *field in @[@"avatarThumb", @"avatarMedium", @"avatarLarge"]) {
        id thumb = DYOrigProp(author, field);
        if (!thumb || thumb == NSNull.null) continue;
        NSArray *urls = DYOrigProp(thumb, @"urlList");
        if (![urls isKindOfClass:NSArray.class]) urls = DYOrigKVC(thumb, @"urlList");
        if ([urls isKindOfClass:NSArray.class]) {
            for (id u in urls) {
                if ([u isKindOfClass:NSString.class] && [(NSString *)u hasPrefix:@"http"]) {
                    return (NSString *)u;
                }
            }
        }
        NSString *uri = DY778Identifier(DYOrigProp(thumb, @"uri"));
        if (uri.length > 6) {
            NSString *esc = [uri stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
            return [NSString stringWithFormat:@"https://p3-pc.douyinpic.com/aweme/100x100/%@.jpeg", esc ?: uri];
        }
    }
    return nil;
}

#pragma mark - 原画候选提取（字段与抖音优化 0x2fc86c / 0x501b5c 一致）

static BOOL DYOrigLooksLikeImageURL(NSString *u);
static BOOL DYOrigIsWebpageURL(NSString *u);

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

static NSDictionary *DYOrigGroupFromBitrateItem(id item, id videoModel, NSInteger vmW, NSInteger vmH, NSString *currentURL) {
    if (!item || item == NSNull.null) return nil;
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    DYOrigCollectURLsFromValue(item, urls, 0);
    if (urls.count == 0) return nil;

    NSInteger w = DYOrigIntegerFromKeys(item, @[@"imageWidth", @"width", @"videoWidth", @"video_width"]);
    NSInteger h = DYOrigIntegerFromKeys(item, @[@"imageHeight", @"height", @"videoHeight", @"video_height"]);
    id playAddr = DYOrigProp(item, @"playAddr");
    if (w <= 0 && playAddr) w = DYOrigIntegerFromKeys(playAddr, @[@"imageWidth", @"width", @"videoWidth", @"video_width"]);
    if (h <= 0 && playAddr) h = DYOrigIntegerFromKeys(playAddr, @[@"imageHeight", @"height", @"videoHeight", @"video_height"]);
    if (w <= 0) w = vmW;
    if (h <= 0) h = vmH;
    NSInteger pixels = w * h;
    // 抖音优化像素上限 3840×2160 = 8294400
    if (pixels > 8294400) return nil;
    if (DYOrigGroupIsCurrentStream(urls, currentURL)) return nil;

    double br = DYOrigBitrateScore(item);
    NSString *pbKey = nil;
    id keyObj = DYOrigProp(playAddr, @"key");
    if ([keyObj isKindOfClass:NSString.class]) pbKey = keyObj;
    if (!pbKey.length) {
        id keyObj2 = DYOrigProp(playAddr, @"urlKey");
        if ([keyObj2 isKindOfClass:NSString.class]) pbKey = keyObj2;
    }

    NSMutableDictionary *g = [NSMutableDictionary dictionary];
    g[@"urls"] = [urls copy];
    if (w > 0) g[@"w"] = @(w);
    if (h > 0) g[@"h"] = @(h);
    g[@"pixels"] = @(MAX(0, pixels));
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

// 抖音优化 original_play 兜底（0x4f2ffc）：用合法 uri 拼 ratio=default 官方播放地址
static NSString *DYOrigBuildOriginalPlayURL(NSString *uri) {
    if (![uri isKindOfClass:NSString.class] || uri.length == 0) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
    if ([uri rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound) return nil;

    NSURLComponents *comp = [NSURLComponents componentsWithString:@"https://www.douyin.com/aweme/v1/play/"];
    comp.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"video_id" value:uri],
        [NSURLQueryItem queryItemWithName:@"ratio" value:@"default"],
        [NSURLQueryItem queryItemWithName:@"line" value:@"0"]
    ];
    return comp.URL.absoluteString;
}

static NSArray<NSDictionary *> *DYOrigBuildNativeOriginalGroups(id videoModel, NSString *currentURL, BOOL allowCurrentURL) {
    NSMutableArray<NSDictionary *> *originGroups = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *otherGroups = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *playURLGroups = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPrimary = [NSMutableSet set];

    NSInteger vmW = DYOrigIntegerFromKeys(videoModel, @[@"width", @"videoWidth"]);
    NSInteger vmH = DYOrigIntegerFromKeys(videoModel, @[@"height", @"videoHeight"]);

    // 1. 抖音优化码率模型字段顺序（0x118cbc0）
    NSArray<NSString *> *bitrateFields = @[@"bitrateModels_origin", @"bitrateRawData", @"manualBitrateModels", @"bitrateModels", @"bitRateList", @"bit_rate"];
    for (NSUInteger fi = 0; fi < bitrateFields.count; fi++) {
        NSString *field = bitrateFields[fi];
        BOOL isOriginField = [field isEqualToString:@"bitrateModels_origin"];
        id raw = DYOrigProp(videoModel, field);
        if (!raw || raw == NSNull.null) continue;
        NSArray *items = DYOrigNormalizedBitrateItems(raw);
        NSMutableArray<NSDictionary *> *fieldGroups = [NSMutableArray array];
        for (id item in items) {
            NSDictionary *g = DYOrigGroupFromBitrateItem(item, videoModel, vmW, vmH, allowCurrentURL ? nil : currentURL);
            if (!g) continue;
            NSString *p = g[@"urls"][0];
            if ([seenPrimary containsObject:p]) continue;
            [seenPrimary addObject:p];
            [fieldGroups addObject:g];
        }
        // 组内按码率从高到低（原画档优先最高码率）
        [fieldGroups sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
            double a = [obj1[@"bitrate"] doubleValue], b = [obj2[@"bitrate"] doubleValue];
            if (a == b) return NSOrderedSame;
            return a > b ? NSOrderedAscending : NSOrderedDescending;
        }];
        if (isOriginField) [originGroups addObjectsFromArray:fieldGroups];
        else [otherGroups addObjectsFromArray:fieldGroups];
    }

    // 2. video 上的直接播放地址容器（playAddr / playURL / play_addr 的 originURLList/urlList 等）
    NSMutableArray<NSString *> *directPlayURLs = [NSMutableArray array];
    id directPlayAddr = DYOrigProp(videoModel, @"playAddr");
    for (NSString *k in @[@"playAddr", @"play_addr", @"playURL", @"play_url"]) {
        id v = DYOrigProp(videoModel, k);
        if (v) DYOrigCollectURLsFromValue(v, directPlayURLs, 0);
    }
    if (directPlayURLs.count > 0) {
        NSDictionary *dg = @{ @"urls": directPlayURLs, @"w": @(MAX(vmW, 0)), @"h": @(MAX(vmH, 0)) };
        [playURLGroups addObject:dg];
    }

    // 3. 提取 uri/vid 构造 original_play 官方原画接口地址
    NSString *uri = nil;
    for (id cand in @[DYOrigCallObject(videoModel, @"vid") ?: @"", DYOrigCallObject(directPlayAddr, @"uri") ?: @"", DYOrigCallObject(directPlayAddr, @"URI") ?: @""]) {
        if ([cand isKindOfClass:NSString.class] && [(NSString *)cand hasPrefix:@"v"] && [(NSString *)cand length] >= 6) {
            uri = cand;
            break;
        }
    }
    NSString *origPlayURL = DYOrigBuildOriginalPlayURL(uri);

    // 合并优先级：bitrateModels_origin → original_play → 其他高码率档 → playAddr 列表
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *addedPrimary = [NSMutableSet set];
    for (NSDictionary *g in originGroups) {
        NSString *p = g[@"urls"][0];
        if ([addedPrimary containsObject:p]) continue;
        [addedPrimary addObject:p];
        [result addObject:g];
    }

    NSDictionary *opGroup = nil;
    if (origPlayURL.length > 0) {
        if (allowCurrentURL || !DYOrigGroupIsCurrentStream(@[origPlayURL], currentURL)) {
            opGroup = @{
                @"urls": @[origPlayURL],
                @"w": @(MAX(vmW, 0)),
                @"h": @(MAX(vmH, 0)),
                @"route": @"original_play",
                @"playbackKey": uri
            };
        }
        // 若 originGroups 为空或还没加过 original_play，把它作为核心兜底放在原画候选中
        if (opGroup) [result addObject:opGroup];
    }

    // 其它码率档：取码率最高的最多 2 档作为补充
    NSInteger otherAdded = 0;
    for (NSDictionary *g in otherGroups) {
        if (otherAdded >= 2 || result.count >= 5) break;
        double br = [g[@"bitrate"] doubleValue];
        NSString *p = g[@"urls"][0];
        if ([addedPrimary containsObject:p]) continue;
        [addedPrimary addObject:p];
        (void)br;
        [result addObject:g];
        otherAdded += 1;
    }
    for (NSDictionary *g in playURLGroups) {
        if (result.count >= 6) break;
        NSString *p = g[@"urls"][0];
        if ([addedPrimary containsObject:p]) continue;
        [addedPrimary addObject:p];
        [result addObject:g];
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

#pragma mark - 换源会话（抖音优化 SJJFeedOriginalPlaybackSession 对应实现）

@interface DYOrigSwitchContext : NSObject
@property (nonatomic, strong) id videoModel;
@property (nonatomic, strong) id playerObj;     // 上层播放器，仅用于读进度/倍速/尺寸，不再 setSource: 或 stop
@property (nonatomic, strong) id ttEngine;      // 与画面播放器绑定的 TTVideoEngine（ls_setDirectURLs 作用对象）
@property (nonatomic, strong) id prevEnginePlaySource;
@property (nonatomic, strong) id submitEnginePlaySource;
@property (nonatomic, strong) NSString *prevInitialURL;
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *avatarURL;
@property (nonatomic, copy) NSString *activeURLKey;
@property (nonatomic, copy) NSArray<NSString *> *activeURLs;
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic) NSUInteger groupIndex;
@property (nonatomic) double resumeTime;
@property (nonatomic) double playbackRate;
@property (nonatomic) BOOL wantsPlayback;
@property (nonatomic) BOOL isParseSwitch;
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
@end

@implementation DYOrigSwitchContext
@end

static DYOrigSwitchContext *gDYOrigActiveCtx = nil;

static NSString *DYOrigSafariUA(void) {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *os = [NSString stringWithFormat:@"%ld_%ld", (long)version.majorVersion, (long)version.minorVersion];
    return [NSString stringWithFormat:@"Mozilla/5.0 (iPhone; CPU iPhone OS %@ like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/%ld.0 Mobile/15E148 Safari/604.1", os, (long)version.majorVersion];
}

// 解析接口 CDN 直链需要浏览器 UA 与 Referer（本地原画官方流保持原生请求头，与抖音优化一致）
static void DYOrigApplyParseHeaders(id player, id ttEngine) {
    NSString *ua = DYOrigSafariUA();
    NSDictionary *headers = @{ @"User-Agent": ua, @"Referer": @"https://www.douyin.com/", @"Accept": @"*/*" };
    SEL setInfo = NSSelectorFromString(@"setCustomHeaderInfo:");
    if (player && [player respondsToSelector:setInfo]) {
        ((void (*)(id, SEL, id))objc_msgSend)(player, setInfo, headers);
    }
    NSMutableArray *engines = [NSMutableArray array];
    if (ttEngine) [engines addObject:ttEngine];
    id pEngine = DYOrigCallObject(player, @"engine");
    if (pEngine && ![engines containsObject:pEngine]) [engines addObject:pEngine];
    SEL setHeaderKV = NSSelectorFromString(@"setCustomHeaderValue:forKey:");
    for (id e in engines) {
        if ([e respondsToSelector:setHeaderKV]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(e, setHeaderKV, ua, @"User-Agent");
            ((void (*)(id, SEL, id, id))objc_msgSend)(e, setHeaderKV, @"https://www.douyin.com/", @"Referer");
            ((void (*)(id, SEL, id, id))objc_msgSend)(e, setHeaderKV, @"*/*", @"Accept");
        }
    }
}

static void DYOrigSetHasShownFirstFrame(id obj, BOOL value) {
    DYOrigCallVoidBool(obj, @"setHasShownFirstFrame:", value);
}

// 抖音优化 0x2ffce4：TTVideoEngine 换源前参数调优（关 medialoader 防切回默认清晰度、开回调命中缓存、cacheMaxSeconds 调为 24）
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
    if (ctx.activeURLKey.length > 0 && DYOrigBoolCall(engine, @"medialoaderEnable")) {
        DYOrigCallVoidBool(engine, @"setMedialoaderEnable:", NO);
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

    // 抖音优化 0x2f922c -> 0x2f9234 -> 0x2f9244 -> 0x2f92ac
    DYOrigTuneEngineBeforeDirectURLs(ctx, engine);
    DYOrigCallVoidObj(engine, @"setOsplayerItem:", nil);
    if ([engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")]) {
        DYOrigCallVoidObj3(engine, @"ls_setDirectURLs:key:videoId:", urls, playbackKey, (ctx.videoId.length ? ctx.videoId : playbackKey));
    } else if ([engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:")]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(engine, NSSelectorFromString(@"ls_setDirectURLs:key:"), urls, playbackKey);
    }
    // 注意：原版此路径不调用 setInitialUrlBeforeMdlProxy:，不干预引擎 URL 内部状态
    DYOrigResumeEngineAfterDirectURLs(ctx, engine, startTime, rate);
}

static void DYOrigSubmitGroup(DYOrigSwitchContext *ctx, NSUInteger index) {
    if (!ctx || ctx.finished || index >= ctx.groups.count) return;
    ctx.groupIndex = index;
    ctx.changedMediaLoader = NO;
    ctx.enabledHitCallback = NO;
    ctx.changedCacheSeconds = NO;
    ctx.prevCacheSeconds = 0;

    NSDictionary *g = ctx.groups[index];
    NSArray<NSString *> *urls = g[@"urls"];
    if (![urls isKindOfClass:NSArray.class] || urls.count == 0) {
        if (index + 1 < ctx.groups.count) {
            DYOrigSubmitGroup(ctx, index + 1);
        } else {
            DYOrigRestorePreviousSource(ctx);
        }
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
        if (ctx.isParseSwitch) DYOrigApplyParseHeaders(ctx.playerObj, ctx.ttEngine);

        ctx.submitEnginePlaySource = DYOrigCallObject(ctx.ttEngine, @"playSource");
        ctx.prevEnginePlaySource = ctx.prevEnginePlaySource ?: ctx.submitEnginePlaySource;
        NSInteger sw = 0, sh = 0;
        if (DYOrigContextReadSize(ctx.playerObj, ctx.ttEngine, ctx.videoModel, 0, 0, &sw, &sh)) {
            ctx.submitW = sw;
            ctx.submitH = sh;
        }

        // 抖音优化非代理分支只走 TTVideoEngine ls_setDirectURLs（不构造 BDSimPlayerSource、不 stop、不 setSource:）
        DYOrigExecuteEngineDirectURLs(ctx, urls, ukey, targetTime, rate);
        DYOrigScheduleGroupCheck(ctx, index);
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

        if (ctx.ttEngine) {
            if (ctx.changedMediaLoader) DYOrigCallVoidBool(ctx.ttEngine, @"setMedialoaderEnable:", YES);
            if (ctx.enabledHitCallback) DYOrigCallVoidBool(ctx.ttEngine, @"setIsEnablePlayCallbackHitCacheSize:", NO);
            if (ctx.changedCacheSeconds) DYOrigCallVoidInteger(ctx.ttEngine, @"setCacheMaxSeconds:", ctx.prevCacheSeconds);

            if (ctx.prevEnginePlaySource) {
                DYOrigCallVoidObj(ctx.ttEngine, @"setPlaySource:", ctx.prevEnginePlaySource);
            } else if (ctx.prevInitialURL.length) {
                NSString *rk = [NSString stringWithFormat:@"restore-%@", [NSUUID UUID].UUIDString];
                DYOrigCallVoidObj3(ctx.ttEngine, @"ls_setDirectURLs:key:videoId:", @[ctx.prevInitialURL], rk, ctx.videoId);
            }
            DYOrigSetHasShownFirstFrame(ctx.ttEngine, NO);
            DYOrigCallVoidDouble(ctx.ttEngine, @"setStartTime:", currentT);
            if (ctx.playbackRate > 0.0) {
                DYOrigCallVoidDouble(ctx.ttEngine, @"setPlaybackSpeed:", ctx.playbackRate);
            }
            DYOrigCallVoid0(ctx.ttEngine, @"prepareToPlay");
            if (ctx.wantsPlayback) DYOrigCallVoid0(ctx.ttEngine, @"play");
        }
    } @catch (NSException *exception) {
        (void)exception;
    }

    NSString *msg = @"原画源加载失败，已切回原来的清晰度";
    DYOrigShowCapsuleWithAvatar(msg, DYOrigCapsuleHoldForText(msg, 2.6), ctx.avatarURL);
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
        NSString *nowURL = DY778Identifier(DYOrigCallObject(engineNow, @"currentPlayURL"));
        if (nowURL.length == 0 || [nowURL containsString:@"127.0.0.1"] || [nowURL containsString:@"localhost"]) {
            NSString *pu = DY778Identifier(DYOrigCallObject(engineNow, @"playUrl"));
            if (pu.length && ![pu containsString:@"127.0.0.1"] && ![pu containsString:@"localhost"]) nowURL = pu;
        }
        if (nowURL.length == 0) nowURL = DYOrigEngineCurrentURL(engineNow, ctx.playerObj);
        BOOL urlMatched = DYOrigContextURLMatched(ctx.activeURLs ?: @[], nowURL);

        id curEngineSrc = DYOrigCallObject(engineNow, @"playSource");
        BOOL playSourceChanged = (curEngineSrc && ctx.submitEnginePlaySource && curEngineSrc != ctx.submitEnginePlaySource);
        BOOL playSourceURLMatched = NO;
        NSArray *psURLs = DYOrigCallObject(curEngineSrc, @"playURLs");
        if (![psURLs isKindOfClass:NSArray.class]) psURLs = DYOrigCallObject(curEngineSrc, @"urlList");
        if ([psURLs isKindOfClass:NSArray.class]) {
            for (id u in psURLs) {
                if ([u isKindOfClass:NSString.class] && DYOrigContextURLMatched(ctx.activeURLs ?: @[], (NSString *)u)) {
                    playSourceURLMatched = YES;
                    break;
                }
            }
        }

        BOOL firstFrameOK = DYOrigBoolCall(engineNow, @"hasShownFirstFrame");
        if (!firstFrameOK && ctx.playerObj) firstFrameOK = DYOrigBoolCall(ctx.playerObj, @"hasShownFirstFrame");
        NSInteger rw = 0, rh = 0;
        BOOL realDimsOK = DYOrigReadRealVideoSize(ctx.playerObj, engineNow, &rw, &rh);

        // 对齐抖音优化 0x300b0c 播放回调上报：换源生效后读到合法宽高（或档位宽高）即弹「当前播放：%ld × %ld」
        BOOL targetEvidence = urlMatched || playSourceURLMatched || (playSourceChanged && (progressing || elapsed >= 2.2));
        BOOL confirmNow = NO;
        if (ctx.pollTick >= 3) {
            if (targetEvidence && (progressing || firstFrameOK || elapsed >= 2.4)) {
                confirmNow = YES;
            } else if (elapsed >= (ctx.isParseSwitch ? 4.8 : 3.4) && (progressing || firstFrameOK)) {
                confirmNow = YES;
            } else if (elapsed >= 4.8 && realDimsOK && (rw != ctx.submitW || rh != ctx.submitH)) {
                confirmNow = YES;
            }
        }

        if (confirmNow) {
            ctx.finished = YES;
            if (ctx == gDYOrigActiveCtx) gDYOrigActiveCtx = nil;
            NSInteger ew = 0, eh = 0;
            if (ctx.groupIndex < ctx.groups.count) {
                NSDictionary *curGroup = ctx.groups[ctx.groupIndex];
                ew = [curGroup[@"w"] integerValue];
                eh = [curGroup[@"h"] integerValue];
            }
            // 避免切源初期读到旧流的宽高：若宽高未变且不等于目标档位宽高，则优先采用目标原画档位声明的宽高
            if (!(realDimsOK && ((rw != ctx.submitW || rh != ctx.submitH) || (ew == rw && eh == rh)))) {
                if (ew > 1 && eh > 1) {
                    rw = ew; rh = eh;
                } else if (!realDimsOK) {
                    DYOrigContextReadSize(ctx.playerObj, engineNow, ctx.videoModel, ew, eh, &rw, &rh);
                }
            }
            NSString *msg = (rw > 1 && rh > 1) ? [NSString stringWithFormat:@"当前播放：%ld × %ld", (long)rw, (long)rh] : @"当前已在播放这份原画";
            NSTimeInterval hold = DYOrigCapsuleHoldForText(msg, 2.05);
            DYOrigShowCapsuleWithAvatar(msg, hold, ctx.avatarURL);
            return;
        }

        double maxWait = ctx.isParseSwitch ? 12.0 : 7.0;
        if (elapsed >= maxWait) {
            // 原生候选最多尝试 3 组，避免在用户身上长时间反复切源卡死
            if (groupIdx + 1 < ctx.groups.count && (ctx.isParseSwitch || groupIdx + 1 < 3)) {
                DYOrigSubmitGroup(ctx, groupIdx + 1);
            } else {
                DYOrigRestorePreviousSource(ctx);
            }
            return;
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

static void DYOrigPerformKernelSwitch(id aweme, NSArray<NSDictionary *> *groups, BOOL isParseSwitch) {
    id videoModel = DYOrigCallObject(aweme, @"video");
    id player = nil, foundEngine = nil;
    DYOrigFindActivePlayerAndEngine(aweme, &player, &foundEngine);

    // 与画面播放器绑定的 engine 优先（抖音优化 [session engine]），避免拿到其他播放器/预加载的 engine
    id engine = player ? DYOrigCallObject(player, @"engine") : nil;
    BOOL directOK = [engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")] ||
                    [engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:")];
    if (!engine || !directOK) {
        engine = foundEngine;
    }
    BOOL engineOK = engine && ([engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:videoId:")] ||
                               [engine respondsToSelector:NSSelectorFromString(@"ls_setDirectURLs:key:")]);
    if (!engineOK) {
        DYOrigShowCapsuleWithAvatar(@"播放器换源接口不兼容", 2.4, DYOrigAvatarURLForAweme(aweme));
        return;
    }

    DYOrigSwitchContext *ctx = [DYOrigSwitchContext new];
    ctx.videoModel = videoModel;
    if (!isParseSwitch && groups.count > 3) {
        ctx.groups = [groups subarrayWithRange:NSMakeRange(0, 3)];
    } else {
        ctx.groups = groups ?: @[];
    }
    ctx.awemeID = DYOrigAwemeID(aweme);
    ctx.avatarURL = DYOrigAvatarURLForAweme(aweme);
    ctx.playerObj = player;
    ctx.ttEngine = engine;
    ctx.prevEnginePlaySource = DYOrigCallObject(engine, @"playSource");
    ctx.prevInitialURL = DY778Identifier(DYOrigCallObject(engine, @"initialUrlBeforeMdlProxy"));
    if (!ctx.prevInitialURL.length && player) ctx.prevInitialURL = DY778Identifier(DYOrigCallObject(player, @"currPlayURL"));
    ctx.isParseSwitch = isParseSwitch;

    id prevPlayerSrc = player ? DYOrigCallObject(player, @"source") : nil;
    NSString *vid = DY778Identifier(DYOrigCallObject(ctx.prevEnginePlaySource, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(engine, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(prevPlayerSrc, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(player, @"videoID"));
    if (!vid.length) vid = DY778Identifier(DYOrigCallObject(videoModel, @"vid"));
    ctx.videoId = vid;

    double t = 0;
    ctx.resumeTime = DYOrigReadCurrentPlaybackTime(player, engine, &t) ? t : 0;
    double pr = player ? DYOrigDoubleCall(player, @"playbackRate") : 0;
    if (pr <= 0.01) pr = DYOrigDoubleCall(engine, @"playbackRate");
    ctx.playbackRate = pr > 0.01 ? pr : 1.0;
    ctx.wantsPlayback = YES;

    if (gDYOrigActiveCtx) gDYOrigActiveCtx.finished = YES;
    gDYOrigActiveCtx = ctx;

    // 抖音优化 0x2f8b8c：非自动模式点击立即弹「正在准备原画」（清洗掉省略号）
    DYOrigShowCapsuleWithAvatar(@"正在准备原画…", 0, ctx.avatarURL);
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
        DYOrigShowCapsule(@"当前作品没有可直接调用的原画源", 2.4);
        return;
    }
    DYOrigPerformKernelSwitch(aweme, groups, NO);
}

#pragma mark - 解析接口原画播放（保留独立项 692，换源底层同样走抖音优化原生路径 + 新胶囊）

static NSURLSessionDataTask *gDYOrigParseTask = nil;
static NSUInteger gDYOrigParseToken = 0;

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

static BOOL DYOrigIsParseVideoURL(NSString *u) {
    if (![u isKindOfClass:NSString.class] || u.length < 12) return NO;
    NSString *lower = u.lowercaseString;
    if (![lower hasPrefix:@"http://"] && ![lower hasPrefix:@"https://"]) return NO;
    if (DYOrigLooksLikeImageURL(lower) || DYOrigIsWebpageURL(lower)) return NO;
    if ([lower containsString:@".m3u8"] || [lower containsString:@"mime_type=video_hls"] || [lower containsString:@".mpd"]) return NO;
    return YES;
}

static NSInteger DYOrigParseURLScore(NSString *u) {
    NSString *lower = u.lowercaseString;
    NSInteger score = 0;
    if ([lower containsString:@"mime_type=video_mp4"]) score += 10;
    if ([lower containsString:@"douyinvod.com"]) score += 8;
    if ([lower containsString:@".mp4"]) score += 4;
    if ([lower containsString:@"/aweme/v1/play"]) score += 5;
    return score;
}

static NSArray<NSString *> *DYOrigCleanParseURLs(NSArray<NSString *> *raw) {
    NSMutableArray<NSString *> *clean = [NSMutableArray array];
    for (NSString *u in raw) {
        if (![u isKindOfClass:NSString.class]) continue;
        NSString *t = [u stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([t.lowercaseString hasPrefix:@"http://"]) t = [@"https://" stringByAppendingString:[t substringFromIndex:7]];
        if (!DYOrigIsParseVideoURL(t)) continue;
        if (![clean containsObject:t]) [clean addObject:t];
    }
    [clean sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        NSInteger a = DYOrigParseURLScore(obj1), b = DYOrigParseURLScore(obj2);
        if (a == b) return NSOrderedSame;
        return a > b ? NSOrderedAscending : NSOrderedDescending;
    }];
    return [clean copy];
}

static void DYOrigCollectParseFallbackURLs(id node, NSMutableArray<NSString *> *out, NSUInteger depth) {
    if (!node || node == NSNull.null || out.count >= 4 || depth > 4) return;
    if ([node isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)node;
        NSArray<NSString *> *priorityKeys = @[@"nwm_video_url", @"no_watermark_url", @"origin_video_url", @"video_url",
                                              @"videoUrl", @"play_url", @"playUrl", @"video_play_url", @"url"];
        for (NSString *key in priorityKeys) {
            id v = dict[key];
            if ([v isKindOfClass:NSString.class] && DYOrigIsParseVideoURL(v)) {
                if (![out containsObject:v]) [out addObject:v];
            } else if ([v isKindOfClass:NSArray.class] || [v isKindOfClass:NSDictionary.class]) {
                DYOrigCollectParseFallbackURLs(v, out, depth + 1);
            }
        }
        id data = dict[@"data"];
        if (data) DYOrigCollectParseFallbackURLs(data, out, depth + 1);
    } else if ([node isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)node) {
            if (item != node) DYOrigCollectParseFallbackURLs(item, out, depth + 1);
        }
    }
}

static void DYOrigPlayAwemeViaParse(id aweme) {
    if (!DYEnhanceOriginalParsePlaybackOn() || !aweme) return;
    id videoModel = DYOrigCallObject(aweme, @"video");
    if (!videoModel || videoModel == NSNull.null) {
        DYOrigShowCapsule(@"当前视频还在准备，请稍后重试", 2.2);
        return;
    }

    NSString *endpoint = DY778String(@"shareParser.endpoint");
    if (endpoint.length == 0) {
        DY778Toast(@"请先在「作品解析」设置里填写解析接口地址");
        return;
    }
    if (![endpoint hasSuffix:@"url="]) {
        DY778Toast(@"解析接口地址需以 url= 结尾，请在作品解析设置里检查");
        return;
    }
    if (!DY778ShareParserAllowsExternalParsing(aweme)) {
        DY778Toast(@"当前作品明确非公开或受限，未发送至外部解析器");
        return;
    }

    NSString *shareURLString = DY778Identifier(DYOrigCallObject(aweme, @"shareURL"));
    if (!shareURLString.length) shareURLString = DY778Identifier(DYOrigProp(DYOrigProp(aweme, @"shareInfo"), @"shareUrl"));
    NSURL *parsedShareURL = [NSURL URLWithString:shareURLString];
    if (shareURLString.length == 0 || ![@[@"http", @"https"] containsObject:parsedShareURL.scheme.lowercaseString] || !parsedShareURL.host.length) {
        NSString *aid = DYOrigAwemeID(aweme);
        if (aid.length) {
            shareURLString = [NSString stringWithFormat:@"https://www.iesdouyin.com/share/video/%@/", aid];
            parsedShareURL = [NSURL URLWithString:shareURLString];
        }
    }
    if (shareURLString.length == 0 || !parsedShareURL || !parsedShareURL.host.length) {
        DY778Toast(@"未获取到当前作品分享链接，无法解析");
        return;
    }

    NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"];
    NSString *encoded = [shareURLString stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
    NSURL *requestURL = [NSURL URLWithString:[endpoint stringByAppendingString:encoded ?: @""]];
    if (!requestURL || ![@[@"http", @"https"] containsObject:requestURL.scheme.lowercaseString] || !requestURL.host.length) {
        DY778Toast(@"解析接口请求地址无效");
        return;
    }

    if (gDYOrigParseTask) {
        [gDYOrigParseTask cancel];
        gDYOrigParseTask = nil;
    }
    if (gDYOrigActiveCtx) {
        gDYOrigActiveCtx.finished = YES;
        gDYOrigActiveCtx = nil;
    }
    gDYOrigParseToken += 1;
    NSUInteger token = gDYOrigParseToken;

    NSString *avatarURL = DYOrigAvatarURLForAweme(aweme);
    DYOrigShowCapsuleWithAvatar(@"正在准备原画…", 0, avatarURL);

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:requestURL
                                                          cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                      timeoutInterval:20.0];
    DY778ShareApplyMediaHeaders(request);
    gDYOrigParseTask = [NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *bytes, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (id)response : nil;
        BOOL httpOK = (http && http.statusCode >= 200 && http.statusCode < 300);
        id json = (bytes.length > 0 && bytes.length <= 4 * 1024 * 1024) ?
            [NSJSONSerialization JSONObjectWithData:bytes options:NSJSONReadingFragmentsAllowed error:nil] : nil;

        NSMutableArray<NSString *> *rawCandidates = [NSMutableArray array];
        if (json) {
            NSDictionary *mapped = DY778ShareParserMappedResult(json, shareURLString);
            if ([mapped isKindOfClass:NSDictionary.class]) {
                NSDictionary *enriched = DY778ShareParserApplyingPostMetadata(mapped, aweme);
                NSDictionary *sourceResult = [enriched isKindOfClass:NSDictionary.class] ? enriched : mapped;
                for (NSDictionary *item in DY778ShareParserMediaItems(sourceResult)) {
                    id v = item[@"videoURL"];
                    if ([v isKindOfClass:NSString.class] && !DYOrigLooksLikeImageURL(v) && ![rawCandidates containsObject:v]) {
                        [rawCandidates addObject:v];
                    }
                }
                id topVideo = sourceResult[@"video"];
                if ([topVideo isKindOfClass:NSString.class] && !DYOrigLooksLikeImageURL(topVideo) && ![rawCandidates containsObject:topVideo]) {
                    [rawCandidates addObject:topVideo];
                }
            }
            if (rawCandidates.count == 0) {
                DYOrigCollectParseFallbackURLs(json, rawCandidates, 0);
            }
        }

        NSArray<NSString *> *cleanURLs = DYOrigCleanParseURLs(rawCandidates);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != gDYOrigParseToken) return;
            gDYOrigParseTask = nil;

            if (error) {
                if (error.code == NSURLErrorCancelled) return;
                DYOrigShowCapsuleWithAvatar([NSString stringWithFormat:@"解析失败：%@", error.localizedDescription ?: @"网络错误"], 2.6, avatarURL);
                return;
            }
            if (!httpOK || cleanURLs.count == 0) {
                DYOrigShowCapsuleWithAvatar(@"原画源加载失败，请稍后重试", 2.6, avatarURL);
                return;
            }

            NSInteger vmW = DYOrigIntegerFromKeys(videoModel, @[@"width", @"videoWidth"]);
            NSInteger vmH = DYOrigIntegerFromKeys(videoModel, @[@"height", @"videoHeight"]);
            NSDictionary *group = @{
                @"urls": cleanURLs,
                @"w": @(MAX(vmW, 0)),
                @"h": @(MAX(vmH, 0))
            };
            DYOrigPerformKernelSwitch(aweme, @[group], YES);
        });
    }];
    [gDYOrigParseTask resume];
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
    return [(NSString *)title isEqualToString:@"原画播放"]
        || [(NSString *)title isEqualToString:@"原画解析接口播放"];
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

static id DYOrigBuildPanelItem(Class itemClass, id aweme, NSString *title, NSString *iconName, NSInteger actionType, BOOL isParse) {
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
            if (isParse) DYOrigPlayAwemeViaParse(targetAweme);
            else DYOrigPlayAweme(targetAweme);
        });
    };
    DYOrigSetKVC(item, @"action", [action copy]);
    return item;
}

static NSArray *DYOrigInjectItemIntoGroups(NSArray *groups, id aweme, BOOL isModern) {
    if (!groups) groups = @[];
    BOOL localOn = DYEnhanceOriginalPlaybackOn();
    BOOL parseOn = DYEnhanceOriginalParsePlaybackOn();
    if ((!localOn && !parseOn) || !aweme) return groups;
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
    if (localOn) {
        id item = DYOrigBuildPanelItem(itemClass, aweme, @"原画播放", @"ic_playcircle_outlined", 691, NO);
        if (item) [items addObject:item];
    }
    if (parseOn) {
        id item = DYOrigBuildPanelItem(itemClass, aweme, @"原画解析接口播放", @"ic_cloudarrowdown_outlined_20", 692, YES);
        if (item) [items addObject:item];
    }
    if (items.count == 0) return groups;

    id group = [[groupClass alloc] init];
    if (!group) return groups;
    DYOrigMarkGroup(group);
    DYOrigSetKVC(group, @"groupType", @(isModern ? (items.count <= 3 ? 11 : 12) : 0));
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
