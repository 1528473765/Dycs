// 原画播放：在抖音原生长按面板注入「原画播放」，点击后在原播放器内核内直接切换原画播放源。
// 机制对照抖音优化：
// 1. BDSimUniPlayer：创建新的 BDSimPlayerSource（原画 MP4 直链 + 独立 urlKey + ownPlayerPlayWithURLs + 清除 dash 标记），
//    调用 rebuildEngineWithSource:instConfig: 并重新 prepareToPlay/play；
// 2. TTVideoEngine：调用 _needStopBeforePlayerWithPlaySource: 与 setPlaySource:（TTVideoEnginePlayUrlsSource），再 prepareToPlay/play；
// 3. 顶部蓝色 checkmark.circle 胶囊提示「正在准备原画…」→「当前播放：宽 × 高」，超时未生效则自动恢复原播放源。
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

#pragma mark - 基础工具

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

static void DYOrigCallVoidObjObj(id obj, NSString *selectorName, id arg1, id arg2) {
    if (!obj || selectorName.length == 0) return;
    SEL selector = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:selector]) return;
    ((void (*)(id, SEL, id, id))objc_msgSend)(obj, selector, arg1, arg2);
}

static id DYOrigKVC(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try {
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
    if (v) return v;
    return DYOrigKVC(obj, selectorName);
}

static NSNumber *DYOrigNumberValue(id obj, NSString *key) {
    id value = DYOrigProp(obj, key);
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

#pragma mark - 顶部蓝勾胶囊提示（与抖音优化效果一致）

static UIView *gDYOrigCapsuleView = nil;
static UIImageView *gDYOrigCapsuleIcon = nil;
static UILabel *gDYOrigCapsuleLabel = nil;
static NSUInteger gDYOrigCapsuleToken = 0;

static void DYOrigLayoutCapsule(void) {
    if (!gDYOrigCapsuleView || !gDYOrigCapsuleLabel || !gDYOrigCapsuleIcon) return;
    NSString *text = gDYOrigCapsuleLabel.text ?: @"";
    CGSize textSize = [text sizeWithAttributes:@{NSFontAttributeName: gDYOrigCapsuleLabel.font}];
    CGFloat textW = ceil(textSize.width) + 2.0;
    CGFloat leftPad = 13.0;
    CGFloat iconSize = 19.0;
    CGFloat gap = 7.0;
    CGFloat rightPad = 16.0;
    CGFloat height = 38.0;
    CGFloat width = leftPad + iconSize + gap + textW + rightPad;

    gDYOrigCapsuleIcon.frame = CGRectMake(leftPad, (height - iconSize) / 2.0, iconSize, iconSize);
    gDYOrigCapsuleLabel.frame = CGRectMake(leftPad + iconSize + gap, 0, textW, height);

    UIView *superview = gDYOrigCapsuleView.superview;
    UIWindow *window = superview.window;
    if (!window && [superview isKindOfClass:UIWindow.class]) window = (UIWindow *)superview;
    if (!window) window = DY778ActiveWindow();
    if (!window) return;
    CGFloat winW = window.bounds.size.width;
    CGFloat topInset = window.safeAreaInsets.top;
    CGFloat topY = topInset > 20.0 ? (topInset + 42.0) : 80.0;
    gDYOrigCapsuleView.frame = CGRectMake(floor((winW - width) / 2.0), topY, width, height);
    gDYOrigCapsuleView.layer.cornerRadius = height / 2.0;
}

static void DYOrigShowCapsule(NSString *text, NSTimeInterval holdSeconds) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (text.length == 0) return;
        UIWindow *window = DY778ActiveWindow();
        if (!window) return;
        if (!gDYOrigCapsuleView) {
            UIView *pill = [[UIView alloc] init];
            pill.userInteractionEnabled = NO;
            pill.backgroundColor = [UIColor colorWithWhite:0.14 alpha:0.86];
            pill.clipsToBounds = YES;
            pill.layer.zPosition = 99999;

            UIImage *img = [UIImage systemImageNamed:@"checkmark.circle"];
            img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            UIImageView *icon = [[UIImageView alloc] initWithImage:img];
            icon.tintColor = [UIColor colorWithRed:0.36 green:0.69 blue:1.0 alpha:1.0];
            icon.contentMode = UIViewContentModeScaleAspectFit;
            [pill addSubview:icon];

            UILabel *label = [[UILabel alloc] init];
            label.textColor = UIColor.whiteColor;
            label.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
            [pill addSubview:label];

            gDYOrigCapsuleView = pill;
            gDYOrigCapsuleIcon = icon;
            gDYOrigCapsuleLabel = label;
        }
        if (gDYOrigCapsuleView.superview != window) {
            [gDYOrigCapsuleView removeFromSuperview];
            [window addSubview:gDYOrigCapsuleView];
        } else {
            [window bringSubviewToFront:gDYOrigCapsuleView];
        }
        gDYOrigCapsuleLabel.text = text;
        DYOrigLayoutCapsule();

        gDYOrigCapsuleToken += 1;
        NSUInteger token = gDYOrigCapsuleToken;
        if (gDYOrigCapsuleView.alpha < 0.99) {
            [UIView animateWithDuration:0.2 animations:^{ gDYOrigCapsuleView.alpha = 1.0; }];
        } else {
            gDYOrigCapsuleView.alpha = 1.0;
        }
        if (holdSeconds > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(holdSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (token != gDYOrigCapsuleToken || !gDYOrigCapsuleView) return;
                [UIView animateWithDuration:0.25 animations:^{
                    gDYOrigCapsuleView.alpha = 0.0;
                } completion:^(BOOL finished) {
                    (void)finished;
                    if (token == gDYOrigCapsuleToken) [gDYOrigCapsuleView removeFromSuperview];
                }];
            });
        }
    });
}

static void DYOrigHideCapsule(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gDYOrigCapsuleView) return;
        gDYOrigCapsuleToken += 1;
        UIView *pill = gDYOrigCapsuleView;
        [UIView animateWithDuration:0.2 animations:^{
            pill.alpha = 0.0;
        } completion:^(BOOL finished) {
            (void)finished;
            [pill removeFromSuperview];
        }];
    });
}

#pragma mark - 原画 URL 候选收集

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
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)value;
        for (NSString *key in @[@"url_list", @"urlList", @"URLList", @"originURLList", @"play_url"]) {
            id nested = dict[key];
            if (nested) {
                NSUInteger before = urls.count;
                DYOrigAppendURLStrings(nested, urls);
                if (urls.count > before) return;
            }
        }
        return;
    }
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)value) DYOrigAppendURLStrings(item, urls);
        return;
    }
    for (NSString *name in @[@"originURLList", @"URLList", @"urlList", @"playURLList", @"urls", @"url"]) {
        id nested = DYOrigProp(value, name);
        if (nested && nested != value) {
            NSUInteger before = urls.count;
            DYOrigAppendURLStrings(nested, urls);
            if (urls.count > before) return;
        }
    }
}

static BOOL DYOrigIsUsableVideoURL(NSString *url) {
    if (![url isKindOfClass:NSString.class] || url.length < 12) return NO;
    NSString *lower = url.lowercaseString;
    if (![lower hasPrefix:@"http://"] && ![lower hasPrefix:@"https://"]) return NO;
    if ([lower containsString:@".mpd"] || [lower containsString:@"mime_type=video_dash"] || [lower containsString:@"mime_type=application"]) return NO;
    return YES;
}

static NSInteger DYOrigURLPriority(NSString *url) {
    NSString *lower = url.lowercaseString;
    NSInteger score = 0;
    if ([lower containsString:@"mime_type=video_mp4"]) score += 4;
    if ([lower containsString:@"douyinvod.com"]) score += 3;
    if ([lower hasSuffix:@".mp4"]) score += 1;
    return score;
}

static NSArray<NSString *> *DYOrigCleanURLs(NSArray<NSString *> *raw, NSString *excludeURL) {
    NSMutableArray<NSString *> *filtered = [NSMutableArray array];
    for (NSString *u in raw) {
        if (!DYOrigIsUsableVideoURL(u)) continue;
        if (excludeURL.length && [u isEqualToString:excludeURL]) continue;
        if (![filtered containsObject:u]) [filtered addObject:u];
    }
    [filtered sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        NSString *a = obj1, *b = obj2;
        NSInteger pa = DYOrigURLPriority(a), pb = DYOrigURLPriority(b);
        if (pa == pb) return NSOrderedSame;
        return pa > pb ? NSOrderedAscending : NSOrderedDescending;
    }];
    return [filtered copy];
}

static double DYOrigBSScore(id bs) {
    if (!bs) return 0;
    double score = 0;
    for (NSString *key in @[@"realBitrate", @"bitrate", @"videoBitrate"]) {
        NSNumber *n = DYOrigNumberValue(bs, key);
        if (n.doubleValue > score) score = n.doubleValue;
    }
    return score;
}

static void DYOrigAppendCandidate(NSMutableArray<NSDictionary *> *list,
                                  NSMutableSet<NSString *> *seenPrimary,
                                  NSArray<NSString *> *rawURLs,
                                  NSString *fileCs,
                                  NSInteger width,
                                  NSInteger height,
                                  double bitrate,
                                  BOOL isOriginGear) {
    // 保留组内完整 URL 列表作为备用地址，由外层按“整组是否等于当前流”过滤
    NSArray<NSString *> *clean = DYOrigCleanURLs(rawURLs ?: @[], nil);
    if (clean.count == 0) return;
    NSString *primary = clean.firstObject;
    if (primary.length == 0 || [seenPrimary containsObject:primary]) return;
    [seenPrimary addObject:primary];
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    entry[@"urls"] = clean;
    if ([fileCs isKindOfClass:NSString.class] && fileCs.length) entry[@"fileCs"] = fileCs;
    if (width > 0) entry[@"w"] = @(width);
    if (height > 0) entry[@"h"] = @(height);
    entry[@"bitrate"] = @(bitrate);
    entry[@"originGear"] = @(isOriginGear);
    [list addObject:entry];
}

// 严格判断两个 URL 是否指向同一码率流：aweme/v1/play 接口链接必须同时比较 video_id 和 ratio，不能只看 path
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

// 判断某个候选组是否就是当前正在播放的码率流（检查组内前两个地址，防止换 CDN 镜像假装换清晰度）
static BOOL DYOrigGroupIsCurrentStream(NSArray<NSString *> *urls, NSString *currentURL) {
    if (!currentURL.length || !urls.count) return NO;
    NSUInteger checkCount = MIN(urls.count, (NSUInteger)2);
    NSUInteger hit = 0;
    for (NSUInteger i = 0; i < checkCount; i++) {
        if (DYOrigURLsSameStream(urls[i], currentURL)) hit += 1;
    }
    return hit > 0;
}

static NSArray<NSDictionary *> *DYOrigBuildOriginalCandidates(id videoModel, NSString *currentPlayURL, BOOL allowCurrentURL) {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    if (!videoModel) return result;

    NSInteger vmW = (NSInteger)DYOrigNumberValue(videoModel, @"width").integerValue;
    NSInteger vmH = (NSInteger)DYOrigNumberValue(videoModel, @"height").integerValue;

    // 1. bitrateModels_origin：官方原画码率档位（优先，按码率从高到低）
    id originList = DYOrigProp(videoModel, @"bitrateModels_origin");
    if ([originList isKindOfClass:NSArray.class] && ((NSArray *)originList).count) {
        NSArray *sorted = [(NSArray *)originList sortedArrayUsingComparator:^NSComparisonResult(id obj1, id obj2) {
            double sa = DYOrigBSScore(obj1), sb = DYOrigBSScore(obj2);
            if (sa == sb) return NSOrderedSame;
            return sa > sb ? NSOrderedAscending : NSOrderedDescending;
        }];
        for (id bs in sorted) {
            if (!bs || bs == NSNull.null) continue;
            NSMutableArray<NSString *> *raw = [NSMutableArray array];
            DYOrigAppendURLStrings(DYOrigProp(bs, @"playURLList"), raw);
            DYOrigAppendURLStrings(DYOrigProp(bs, @"playAddr"), raw);
            id playAddr = DYOrigProp(bs, @"playAddr");
            NSString *fileCs = DY778Identifier(DYOrigProp(playAddr, @"fileCs"));
            NSInteger w = (NSInteger)DYOrigNumberValue(playAddr, @"imageWidth").integerValue;
            NSInteger h = (NSInteger)DYOrigNumberValue(playAddr, @"imageHeight").integerValue;
            if (w <= 0) w = (NSInteger)DYOrigNumberValue(bs, @"videoWidth").integerValue;
            if (h <= 0) h = (NSInteger)DYOrigNumberValue(bs, @"videoHeight").integerValue;
            DYOrigAppendCandidate(result, seen, raw, fileCs, w > 0 ? w : vmW, h > 0 ? h : vmH, DYOrigBSScore(bs), YES);
        }
    }

    // 2. 其它码率档位：按码率从高到低排序，仅保留码率最高的几档，绝不再混入普通下载流（h264DownloadURL 等）
    NSMutableArray *bsCandidates = [NSMutableArray array];
    for (NSString *key in @[@"manualBitrateModels", @"bitrateModels", @"switchableGears"]) {
        id arr = DYOrigProp(videoModel, key);
        if ([arr isKindOfClass:NSArray.class]) {
            for (id bs in (NSArray *)arr) {
                if (!bs || bs == NSNull.null) continue;
                if (![bsCandidates containsObject:bs]) [bsCandidates addObject:bs];
            }
        }
    }
    [bsCandidates sortUsingComparator:^NSComparisonResult(id obj1, id obj2) {
        double sa = DYOrigBSScore(obj1), sb = DYOrigBSScore(obj2);
        if (sa == sb) return NSOrderedSame;
        return sa > sb ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<NSDictionary *> *tierGroups = [NSMutableArray array];
    for (id bs in bsCandidates) {
        double br = DYOrigBSScore(bs);
        // 相同码率档位去重，避免一组码率占多个位置
        BOOL dupBitrate = NO;
        if (br > 0) {
            for (NSDictionary *exist in tierGroups) {
                double eb = [exist[@"bitrate"] doubleValue];
                if (eb > 0 && fabs(eb - br) / MAX(eb, br) < 0.03) { dupBitrate = YES; break; }
            }
        }
        if (dupBitrate) continue;
        NSMutableArray<NSString *> *raw = [NSMutableArray array];
        DYOrigAppendURLStrings(DYOrigProp(bs, @"playURLList"), raw);
        DYOrigAppendURLStrings(DYOrigProp(bs, @"playAddr"), raw);
        if (raw.count == 0) continue;
        id playAddr = DYOrigProp(bs, @"playAddr");
        NSString *fileCs = DY778Identifier(DYOrigProp(playAddr, @"fileCs"));
        NSInteger w = (NSInteger)DYOrigNumberValue(playAddr, @"imageWidth").integerValue;
        NSInteger h = (NSInteger)DYOrigNumberValue(playAddr, @"imageHeight").integerValue;
        if (w <= 0) w = (NSInteger)DYOrigNumberValue(bs, @"videoWidth").integerValue;
        if (h <= 0) h = (NSInteger)DYOrigNumberValue(bs, @"videoHeight").integerValue;
        NSUInteger before = tierGroups.count;
        DYOrigAppendCandidate(tierGroups, seen, raw, fileCs, w > 0 ? w : vmW, h > 0 ? h : vmH, br, NO);
        if (tierGroups.count > before && tierGroups.count >= 3) break;
    }

    NSMutableArray<NSDictionary *> *filtered = [NSMutableArray array];
    for (NSDictionary *g in result) {
        if (!allowCurrentURL && currentPlayURL.length > 0 && DYOrigGroupIsCurrentStream(g[@"urls"], currentPlayURL)) continue;
        [filtered addObject:g];
    }
    for (NSDictionary *g in tierGroups) {
        if (!allowCurrentURL && currentPlayURL.length > 0 && DYOrigGroupIsCurrentStream(g[@"urls"], currentPlayURL)) continue;
        if (filtered.count >= 5) break;
        [filtered addObject:g];
    }

    return [filtered copy];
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
    NSUInteger limit = MIN(scored.count, (NSUInteger)10);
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

    Class ttEngineClass = NSClassFromString(@"TTVideoEngine");
    Class uniClass = NSClassFromString(@"BDSimUniPlayer");
    NSArray<NSString *> *propNames = @[@"playerController", @"videoController", @"generalPlayer", @"playVideoViewController",
                                       @"playerViewController", @"currentPlayer", @"player", @"innerPlayer", @"uniPlayer",
                                       @"ttPlayer", @"engine", @"consumingPlayer"];

    for (NSUInteger qi = 0; qi < queue.count && visited.count < 320; qi++) {
        id obj = queue[qi];
        if (!obj) continue;
        NSValue *key = [NSValue valueWithNonretainedObject:obj];
        if ([visited containsObject:key]) continue;
        [visited addObject:key];

        BOOL isTT = (ttEngineClass && [obj isKindOfClass:ttEngineClass]) ||
                    ([obj respondsToSelector:NSSelectorFromString(@"setPlaySource:")] &&
                     [obj respondsToSelector:NSSelectorFromString(@"_needStopBeforePlayerWithPlaySource:")]);
        BOOL isUni = (uniClass && [obj isKindOfClass:uniClass]) ||
                     [obj respondsToSelector:NSSelectorFromString(@"rebuildEngineWithSource:instConfig:")];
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

        // 私有 ivar 补充：仅深入抖音自有包装类对象，避免遍历 UI 层级
        Class cls = object_getClass(obj);
        for (int level = 0; level < 2 && cls; level++, cls = class_getSuperclass(cls)) {
            NSString *cname = NSStringFromClass(cls);
            if ([cname isEqualToString:@"NSObject"] || [cname isEqualToString:@"UIViewController"] || [cname isEqualToString:@"UIView"]) break;
            unsigned int count = 0;
            Ivar *ivars = class_copyIvarList(cls, &count);
            if (!ivars) continue;
            for (unsigned int i = 0; i < count && visited.count < 320; i++) {
                const char *type = ivar_getTypeEncoding(ivars[i]);
                if (!type || type[0] != '@') continue;
                @try {
                    id val = object_getIvar(obj, ivars[i]);
                    if (!val || val == obj || DYOrigIsIgnoredClass(val)) continue;
                    NSString *vn = NSStringFromClass([val class]);
                    BOOL isPlayerLike = [vn hasPrefix:@"BDSim"] || [vn hasPrefix:@"ALM"] || [vn hasPrefix:@"TTVideo"] ||
                                        [vn hasPrefix:@"UniA"] || [vn hasPrefix:@"AWEDPlayer"] || [vn hasPrefix:@"AWEPlayVideo"] ||
                                        [vn hasPrefix:@"AWEFeedDPlayer"] || [vn isEqualToString:@"UniAVEngine"];
                    if (!isPlayerLike || [vn containsString:@"Model"]) continue;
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

static NSString *DYOrigEngineCurrentURL(id engine, id uniPlayer) {
    NSString *u = DY778Identifier(DYOrigCallObject(engine, @"currentPlayURL"));
    if (!u.length) u = DY778Identifier(DYOrigCallObject(engine, @"playUrl"));
    if (u.length) return u;
    u = DY778Identifier(DYOrigCallObject(uniPlayer, @"currPlayURL"));
    if (u.length) return u;
    id src = DYOrigProp(uniPlayer, @"source");
    u = DY778Identifier(DYOrigCallObject(src, @"primaryURLString"));
    return u;
}

static id DYOrigBestTTEngine(NSArray *engines) {
    id best = engines.firstObject;
    NSInteger bestScore = -1;
    for (id e in engines) {
        NSInteger s = 0;
        if (DYOrigCallObject(e, @"playSource")) s += 3;
        if (DYOrigEngineCurrentURL(e, nil).length > 0) s += 4;
        if (DYOrigCallObject(e, @"osplayerItem")) s += 2;
        if (s > bestScore) { bestScore = s; best = e; }
    }
    return best;
}

static id DYOrigBestUniPlayer(NSArray *players) {
    id best = players.firstObject;
    NSInteger bestScore = -1;
    for (id p in players) {
        NSInteger s = 0;
        if (DYOrigCallObject(p, @"engine")) s += 3;
        if (DYOrigBoolCall(p, @"playing")) s += 2;
        id src = DYOrigCallObject(p, @"source");
        NSArray *pu = DYOrigCallObject(src, @"playURLs");
        if ([pu isKindOfClass:NSArray.class] && pu.count > 0) s += 3;
        if (s > bestScore) { bestScore = s; best = p; }
    }
    return best;
}

#pragma mark - 原画换源会话（失败自动恢复原源）

@interface DYOrigSwitchContext : NSObject
@property (nonatomic, strong) id videoModel;
@property (nonatomic, strong) id ttEngine;
@property (nonatomic, strong) id uniPlayer;
@property (nonatomic, strong) id prevPlaySource;
@property (nonatomic, strong) id prevBSimSource;
@property (nonatomic, strong) id instConfig;
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;
@property (nonatomic, copy) NSString *awemeID;
@property (nonatomic, copy) NSString *activeURLKey;
@property (nonatomic, copy) NSString *failureReason;
@property (nonatomic) NSUInteger groupIndex;
@property (nonatomic) double resumeTime;
@property (nonatomic) NSInteger expectedW;
@property (nonatomic) NSInteger expectedH;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL isParseSwitch;
@property (nonatomic) double groupSubmitWall;
@property (nonatomic) NSUInteger pollTick;
@property (nonatomic) double prevPollTime;
@property (nonatomic) double prevPollWall;
@property (nonatomic) double pollBaselineTime;
@end

@implementation DYOrigSwitchContext
@end

static DYOrigSwitchContext *gDYOrigActiveCtx = nil;

static double DYOrigContextTime(DYOrigSwitchContext *ctx) {
    if (ctx.uniPlayer) {
        double t = DYOrigDoubleCall(ctx.uniPlayer, @"currPlaybackTime");
        if (t > 0) return t;
        return DYOrigDoubleCall(ctx.uniPlayer, @"currentPlaybackTime");
    }
    return DYOrigDoubleCall(ctx.ttEngine, @"currentPlaybackTime");
}

static BOOL DYOrigContextReadSize(DYOrigSwitchContext *ctx, NSInteger *w, NSInteger *h, BOOL allowModelFallback) {
    NSInteger rw = 0, rh = 0;
    AVAsset *asset = nil;

    if (ctx.ttEngine) {
        id item = DYOrigCallObject(ctx.ttEngine, @"osplayerItem");
        if ([item isKindOfClass:AVPlayerItem.class]) {
            AVPlayerItem *pi = (AVPlayerItem *)item;
            CGSize ps = pi.presentationSize;
            if (ps.width > 1 && ps.height > 1) {
                rw = (NSInteger)llround(ps.width);
                rh = (NSInteger)llround(ps.height);
            }
            asset = pi.asset;
        }
    }
    if (rw == 0 && ctx.uniPlayer) {
        id assetObj = DYOrigCallObject(ctx.uniPlayer, @"currPlayAsset");
        if ([assetObj isKindOfClass:AVAsset.class]) asset = (AVAsset *)assetObj;
    }
    if (asset) {
        NSArray<AVAssetTrack *> *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
        AVAssetTrack *track = tracks.firstObject;
        if (track) {
            CGSize ns = track.naturalSize;
            CGAffineTransform tf = track.preferredTransform;
            CGSize applied = CGSizeApplyAffineTransform(ns, tf);
            CGFloat fw = fabs(applied.width), fh = fabs(applied.height);
            if (fw > 1 && fh > 1) { rw = (NSInteger)llround(fw); rh = (NSInteger)llround(fh); }
        }
    }

    if ((rw == 0 || rh == 0) && allowModelFallback) {
        if (ctx.expectedW > 0 && ctx.expectedH > 0) {
            rw = ctx.expectedW;
            rh = ctx.expectedH;
        } else {
            NSInteger vw = (NSInteger)DYOrigNumberValue(ctx.videoModel, @"width").integerValue;
            NSInteger vh = (NSInteger)DYOrigNumberValue(ctx.videoModel, @"height").integerValue;
            if (vw > 0 && vh > 0) { rw = vw; rh = vh; }
        }
    }

    if (w) *w = rw;
    if (h) *h = rh;
    return rw > 1 && rh > 1;
}

static BOOL DYOrigGroupMatchesCurrentURL(NSArray<NSString *> *urls, NSString *currentURL) {
    if (!currentURL.length || !urls.count) return NO;
    if ([urls containsObject:currentURL]) return YES;
    NSURL *cu = [NSURL URLWithString:currentURL];
    NSString *cuPath = cu.path;
    if (cuPath.length < 12) return NO;
    for (NSString *u in urls) {
        NSURL *gu = [NSURL URLWithString:u];
        if (gu.path.length >= 12 && [gu.path isEqualToString:cuPath]) return YES;
    }
    return NO;
}

#pragma mark - 先定位再播放（修复先回第1秒再跳回的 Bug）

static void DYOrigPausePlayerKernel(id uniPlayer, id ttEngine) {
    if (uniPlayer) {
        DYOrigCallVoid0(uniPlayer, @"pause");
        return;
    }
    if (ttEngine) {
        if ([ttEngine respondsToSelector:NSSelectorFromString(@"pause")]) {
            DYOrigCallVoid0(ttEngine, @"pause");
        } else {
            SEL sel = NSSelectorFromString(@"pause:");
            if ([ttEngine respondsToSelector:sel]) ((void (*)(id, SEL, BOOL))objc_msgSend)(ttEngine, sel, NO);
        }
    }
}

static void DYOrigSetInitialStartTime(id uniPlayer, id ttEngine, double targetTime) {
    if (targetTime < 0.05) return;
    if (uniPlayer) {
        SEL sel = NSSelectorFromString(@"setStartPlayTime:");
        if ([uniPlayer respondsToSelector:sel]) {
            ((void (*)(id, SEL, double))objc_msgSend)(uniPlayer, sel, targetTime);
        }
    } else if (ttEngine) {
        SEL sel = NSSelectorFromString(@"setStartTime:");
        if ([ttEngine respondsToSelector:sel]) {
            ((void (*)(id, SEL, double))objc_msgSend)(ttEngine, sel, targetTime);
        }
    }
}

// 在暂停状态下先 seek 到原进度，seek 完成后再 play；0.5s 看门狗兜底防永不回调
static void DYOrigSeekThenPlay(id uniPlayer, id ttEngine, double targetTime) {
    __block BOOL playStarted = NO;
    void (^startPlay)(void) = [^{
        if (playStarted) return;
        playStarted = YES;
        if (uniPlayer) DYOrigCallVoid0(uniPlayer, @"play");
        else if (ttEngine) DYOrigCallVoid0(ttEngine, @"play");
    } copy];

    if (targetTime < 0.2) {
        startPlay();
        return;
    }

    void (^onSeekDone)(void) = [^{
        dispatch_async(dispatch_get_main_queue(), ^{
            startPlay();
        });
    } copy];

    BOOL called = NO;
    if (uniPlayer) {
        SEL sel = NSSelectorFromString(@"seekToTime:completion:");
        if ([uniPlayer respondsToSelector:sel]) {
            ((void (*)(id, SEL, double, id))objc_msgSend)(uniPlayer, sel, targetTime, onSeekDone);
            called = YES;
        }
    } else if (ttEngine) {
        SEL sel = NSSelectorFromString(@"setCurrentPlaybackTime:complete:");
        if ([ttEngine respondsToSelector:sel]) {
            ((void (*)(id, SEL, double, id))objc_msgSend)(ttEngine, sel, targetTime, onSeekDone);
            called = YES;
        }
    }

    if (called) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            startPlay();
        });
    } else {
        startPlay();
    }
}

static void DYOrigRestorePreviousSource(DYOrigSwitchContext *ctx) {
    if (!ctx || ctx.finished) return;
    ctx.finished = YES;
    if (ctx == gDYOrigActiveCtx) gDYOrigActiveCtx = nil;

    double currentT = DYOrigContextTime(ctx);
    if (currentT <= 0.2) currentT = ctx.resumeTime;
    if (currentT < 0) currentT = 0;

    DYOrigPausePlayerKernel(ctx.uniPlayer, ctx.ttEngine);
    if (ctx.uniPlayer && ctx.prevBSimSource) {
        DYOrigCallVoidObjObj(ctx.uniPlayer, @"rebuildEngineWithSource:instConfig:", ctx.prevBSimSource, ctx.instConfig);
        DYOrigSetInitialStartTime(ctx.uniPlayer, nil, currentT);
        DYOrigCallVoid0(ctx.uniPlayer, @"prepareToPlay");
        DYOrigPausePlayerKernel(ctx.uniPlayer, nil);
    } else if (ctx.ttEngine && ctx.prevPlaySource) {
        DYOrigCallVoidObj(ctx.ttEngine, @"_needStopBeforePlayerWithPlaySource:", ctx.prevPlaySource);
        DYOrigCallVoidObj(ctx.ttEngine, @"setPlaySource:", ctx.prevPlaySource);
        DYOrigSetInitialStartTime(nil, ctx.ttEngine, currentT);
        DYOrigCallVoid0(ctx.ttEngine, @"prepareToPlay");
        DYOrigPausePlayerKernel(nil, ctx.ttEngine);
    }
    DYOrigSeekThenPlay(ctx.uniPlayer, ctx.ttEngine, currentT);

    NSString *reason = ctx.failureReason.length ? ctx.failureReason : @"原画加载失败";
    DY778Toast([reason stringByAppendingString:@"，已恢复原清晰度"]);
}

static void DYOrigScheduleGroupCheck(DYOrigSwitchContext *ctx, NSUInteger groupIdx);

#pragma mark - 解析直链请求头与纯净换源

// 与 DY778ShareMediaRequest.h 一致的 Safari UA；解析接口直链（如 aweme/v1/play）必须带浏览器 UA + Referer。
static NSString *DYOrigSafariUA(void) {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *os = [NSString stringWithFormat:@"%ld_%ld", (long)version.majorVersion, (long)version.minorVersion];
    return [NSString stringWithFormat:@"Mozilla/5.0 (iPhone; CPU iPhone OS %@ like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/%ld.0 Mobile/15E148 Safari/604.1", os, (long)version.majorVersion];
}

static void DYOrigApplyPlaybackHeaders(id uniPlayer, id ttEngine) {
    NSString *ua = DYOrigSafariUA();
    NSDictionary *headers = @{
        @"User-Agent": ua,
        @"Referer": @"https://www.douyin.com/",
        @"Accept": @"*/*"
    };
    if (uniPlayer) {
        SEL setInfo = NSSelectorFromString(@"setCustomHeaderInfo:");
        if ([uniPlayer respondsToSelector:setInfo]) {
            ((void (*)(id, SEL, id))objc_msgSend)(uniPlayer, setInfo, headers);
        }
    }
    NSMutableArray *engines = [NSMutableArray array];
    if (ttEngine) [engines addObject:ttEngine];
    if (uniPlayer) {
        NSArray *inner = nil;
        DYOrigExploreGraph(@[uniPlayer], &inner, nil, nil);
        for (id e in inner) if (![engines containsObject:e]) [engines addObject:e];
    }
    SEL setHeaderKV = NSSelectorFromString(@"setCustomHeaderValue:forKey:");
    for (id e in engines) {
        if ([e respondsToSelector:setHeaderKV]) {
            // 类型编码 v32@0:8@16@24：第一个参数为 value，第二个参数为 key
            ((void (*)(id, SEL, id, id))objc_msgSend)(e, setHeaderKV, ua, @"User-Agent");
            ((void (*)(id, SEL, id, id))objc_msgSend)(e, setHeaderKV, @"https://www.douyin.com/", @"Referer");
            ((void (*)(id, SEL, id, id))objc_msgSend)(e, setHeaderKV, @"*/*", @"Accept");
        }
    }
}

static void DYOrigSubmitGroup(DYOrigSwitchContext *ctx, NSUInteger index) {
    if (!ctx || ctx.finished || index >= ctx.groups.count) return;
    ctx.groupIndex = index;
    NSDictionary *g = ctx.groups[index];
    NSArray<NSString *> *urls = g[@"urls"];
    if (![urls isKindOfClass:NSArray.class] || urls.count == 0) {
        DYOrigScheduleGroupCheck(ctx, index);
        return;
    }
    if (g[@"w"]) ctx.expectedW = [g[@"w"] integerValue];
    if (g[@"h"]) ctx.expectedH = [g[@"h"] integerValue];

    double targetTime = ctx.resumeTime > 0.05 ? ctx.resumeTime : 0;

    if (ctx.uniPlayer) {
        Class srcCls = NSClassFromString(@"BDSimPlayerSource");
        if (!srcCls) srcCls = [ctx.prevBSimSource class];
        id src = srcCls ? [[srcCls alloc] init] : nil;
        if (src) {
            NSString *ukey = [NSString stringWithFormat:@"%@.origin.%llu", ctx.isParseSwitch ? @"parse" : @"local",
                              (unsigned long long)llround([[NSDate date] timeIntervalSince1970] * 1000.0)];
            ctx.activeURLKey = ukey;

            // 本地原画与解析直链都不继承旧源的 videoID / fileCs：
            // 保留 videoID 会让 BDSim/TTVideoEngine 按内部视频模型重新解析回原来的默认清晰度，忽略传入的 playURLs。
            DYOrigSetKVC(src, @"playURLs", urls);
            DYOrigSetKVC(src, @"urlKey", ukey);
            DYOrigSetKVC(src, @"ownPlayerPlayWithURLs", @YES);
            DYOrigSetKVC(src, @"hasOwnPlayerPlayWithURLs", @YES);
            DYOrigSetKVC(src, @"dashVideoInfo", nil);
            DYOrigSetKVC(src, @"hasDashVideoInfo", @NO);
            DYOrigSetKVC(src, @"dashVideoInfoV2", nil);
            DYOrigSetKVC(src, @"hasDashVideoInfoV2", @NO);
            DYOrigSetKVC(src, @"dashVideoHosts", nil);
            DYOrigSetKVC(src, @"hasDashVideoHosts", @NO);
            DYOrigSetKVC(src, @"decryptionKey", nil);
            DYOrigSetKVC(src, @"encryptedDecryptionKey", nil);
            DYOrigSetKVC(src, @"localPath", nil);

            DYOrigPausePlayerKernel(ctx.uniPlayer, nil);
            DYOrigApplyPlaybackHeaders(ctx.uniPlayer, nil);
            DYOrigCallVoidObjObj(ctx.uniPlayer, @"rebuildEngineWithSource:instConfig:", src, ctx.instConfig);
            DYOrigApplyPlaybackHeaders(ctx.uniPlayer, nil);
            DYOrigSetInitialStartTime(ctx.uniPlayer, nil, targetTime);
            DYOrigCallVoid0(ctx.uniPlayer, @"prepareToPlay");
            DYOrigPausePlayerKernel(ctx.uniPlayer, nil);
            DYOrigSeekThenPlay(ctx.uniPlayer, nil, targetTime);
        }
    } else if (ctx.ttEngine) {
        id newSource = nil;
        Class urlsCls = NSClassFromString(@"TTVideoEnginePlayUrlsSource");
        if (urlsCls) {
            newSource = [[urlsCls alloc] init];
            DYOrigCallVoidObj(newSource, @"setUrls:", urls);
            SEL setIdxSel = NSSelectorFromString(@"setUrlIndex:");
            if ([newSource respondsToSelector:setIdxSel]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(newSource, setIdxSel, (NSInteger)0);
            }
        }
        if (!newSource) {
            Class urlCls = NSClassFromString(@"TTVideoEnginePlayUrlSource");
            if (urlCls) {
                newSource = [[urlCls alloc] init];
                DYOrigCallVoidObj(newSource, @"setUrl:", urls.firstObject);
            }
        }
        if (newSource) {
            DYOrigPausePlayerKernel(nil, ctx.ttEngine);
            DYOrigApplyPlaybackHeaders(nil, ctx.ttEngine);
            DYOrigCallVoidObj(ctx.ttEngine, @"_needStopBeforePlayerWithPlaySource:", newSource);
            DYOrigCallVoidObj(ctx.ttEngine, @"setPlaySource:", newSource);
            DYOrigApplyPlaybackHeaders(nil, ctx.ttEngine);
            DYOrigSetInitialStartTime(nil, ctx.ttEngine, targetTime);
            DYOrigCallVoid0(ctx.ttEngine, @"prepareToPlay");
            DYOrigPausePlayerKernel(nil, ctx.ttEngine);
            DYOrigSeekThenPlay(nil, ctx.ttEngine, targetTime);
        }
    }

    DYOrigScheduleGroupCheck(ctx, index);
}

static void DYOrigRunGroupPollTick(DYOrigSwitchContext *ctx, NSUInteger groupIdx) {
    if (!ctx || ctx.finished || ctx != gDYOrigActiveCtx || ctx.groupIndex != groupIdx) return;
    NSDictionary *g = ctx.groups[groupIdx];
    NSArray<NSString *> *urls = g[@"urls"];

    double wall = [[NSDate date] timeIntervalSince1970];
    double elapsed = wall - ctx.groupSubmitWall;
    double maxWait = ctx.isParseSwitch ? 12.0 : 6.5;

    NSInteger w = 0, h = 0;
    BOOL sizeOK = DYOrigContextReadSize(ctx, &w, &h, NO);
    NSString *nowURL = DYOrigEngineCurrentURL(ctx.ttEngine, ctx.uniPlayer);
    NSString *uniURLKey = DY778Identifier(DYOrigCallObject(DYOrigProp(ctx.uniPlayer, @"source"), @"urlKey"));
    BOOL keyMatched = (ctx.activeURLKey.length && uniURLKey.length && [ctx.activeURLKey isEqualToString:uniURLKey]);
    BOOL urlMatched = keyMatched || DYOrigGroupMatchesCurrentURL(urls, nowURL);
    double nowT = DYOrigContextTime(ctx);

    ctx.pollTick += 1;
    BOOL tickAdvancing = NO;
    if (ctx.prevPollTime >= 0 && wall - ctx.prevPollWall > 0.15) {
        double delta = nowT - ctx.prevPollTime;
        // 排除 seek 造成的一次性大跳变，只认两次采样之间持续播放走出的时间
        if (delta > 0.04 && delta < 5.0) tickAdvancing = YES;
    }
    if (ctx.pollBaselineTime < 0 || (ctx.prevPollTime >= 0 && fabs(nowT - ctx.prevPollTime) > 2.0)) {
        ctx.pollBaselineTime = nowT;
    }
    double baseDelta = nowT - ctx.pollBaselineTime;
    BOOL overallAdvanced = (baseDelta > 0.30 && baseDelta < 5.0);
    ctx.prevPollTime = nowT;
    ctx.prevPollWall = wall;

    // 视频真正开始走动后 1~2 个采样周期（约 0.7~1.05s）即确认，不再固定干等 2.5s/5s
    BOOL progressing = tickAdvancing || overallAdvanced;
    BOOL confirmed = (ctx.pollTick >= 2) && progressing && (urlMatched || sizeOK);
    if (confirmed) {
        ctx.finished = YES;
        if (ctx == gDYOrigActiveCtx) gDYOrigActiveCtx = nil;
        if (w <= 0 || h <= 0) DYOrigContextReadSize(ctx, &w, &h, YES);
        if (w > 0 && h > 0) {
            DYOrigShowCapsule([NSString stringWithFormat:@"当前播放：%ld × %ld", (long)w, (long)h], 3.2);
        } else {
            DYOrigShowCapsule(@"当前正在播放原画", 2.8);
        }
        return;
    }

    if (elapsed >= maxWait) {
        if (groupIdx + 1 < ctx.groups.count) {
            DYOrigSubmitGroup(ctx, groupIdx + 1);
        } else {
            DYOrigRestorePreviousSource(ctx);
        }
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DYOrigRunGroupPollTick(ctx, groupIdx);
    });
}

static void DYOrigScheduleGroupCheck(DYOrigSwitchContext *ctx, NSUInteger groupIdx) {
    ctx.groupSubmitWall = [[NSDate date] timeIntervalSince1970];
    ctx.pollTick = 0;
    ctx.prevPollTime = -1;
    ctx.prevPollWall = 0;
    ctx.pollBaselineTime = -1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DYOrigRunGroupPollTick(ctx, groupIdx);
    });
}

static void DYOrigPerformKernelSwitch(id aweme, NSArray<NSDictionary *> *groups, NSString *failureReason, BOOL isParseSwitch) {
    id videoModel = DYOrigCallObject(aweme, @"video");
    NSArray<id> *roots = DYOrigFindCandidateRoots(aweme);
    NSArray *ttEngines = nil, *uniPlayers = nil;
    DYOrigExploreGraph(roots, &ttEngines, &uniPlayers, NULL);

    id ttEngine = DYOrigBestTTEngine(ttEngines);
    id uniPlayer = DYOrigBestUniPlayer(uniPlayers);
    if (uniPlayer) {
        SEL rebuildSel = NSSelectorFromString(@"rebuildEngineWithSource:instConfig:");
        if (![uniPlayer respondsToSelector:rebuildSel]) uniPlayer = nil;
    }

    DYOrigSwitchContext *ctx = [DYOrigSwitchContext new];
    ctx.videoModel = videoModel;
    ctx.groups = groups ?: @[];
    ctx.awemeID = DYOrigAwemeID(aweme);
    ctx.ttEngine = uniPlayer ? nil : ttEngine;
    ctx.uniPlayer = uniPlayer;
    ctx.prevPlaySource = ctx.ttEngine ? DYOrigCallObject(ctx.ttEngine, @"playSource") : nil;
    ctx.prevBSimSource = ctx.uniPlayer ? DYOrigCallObject(ctx.uniPlayer, @"source") : nil;
    ctx.instConfig = ctx.uniPlayer ? DYOrigProp(ctx.uniPlayer, @"instConfig") : nil;

    double t = ctx.uniPlayer ? DYOrigContextTime(ctx) : DYOrigDoubleCall(ctx.ttEngine, @"currentPlaybackTime");
    ctx.resumeTime = (isfinite(t) && t > 0.05) ? t : 0;
    ctx.expectedW = [ctx.groups.firstObject[@"w"] integerValue];
    ctx.expectedH = [ctx.groups.firstObject[@"h"] integerValue];
    ctx.failureReason = failureReason ?: @"原画加载失败";
    ctx.isParseSwitch = isParseSwitch;

    if (ctx.uniPlayer && !ctx.prevBSimSource) {
        ctx.uniPlayer = nil;
        ctx.ttEngine = ttEngine;
        ctx.prevPlaySource = ctx.ttEngine ? DYOrigCallObject(ctx.ttEngine, @"playSource") : nil;
        t = ctx.ttEngine ? DYOrigDoubleCall(ctx.ttEngine, @"currentPlaybackTime") : 0;
        ctx.resumeTime = (isfinite(t) && t > 0.05) ? t : 0;
    }
    if (!ctx.uniPlayer && !ctx.ttEngine) {
        DYOrigHideCapsule();
        DY778Toast(@"当前播放内核不支持换源或还在准备中");
        return;
    }
    if (!ctx.prevPlaySource && !ctx.prevBSimSource) {
        DYOrigHideCapsule();
        DY778Toast(@"未取到当前播放源，请稍后重试");
        return;
    }

    if (gDYOrigActiveCtx) gDYOrigActiveCtx.finished = YES;
    gDYOrigActiveCtx = ctx;
    DYOrigShowCapsule(@"正在准备原画…", 0);
    DYOrigSubmitGroup(ctx, 0);
}

static void DYOrigPlayAweme(id aweme) {
    if (!DYEnhanceOriginalPlaybackOn() || !aweme) return;
    id videoModel = DYOrigCallObject(aweme, @"video");
    if (!videoModel || videoModel == NSNull.null) {
        DY778Toast(@"当前作品没有可播放的视频");
        return;
    }

    NSArray<id> *roots = DYOrigFindCandidateRoots(aweme);
    NSArray *ttEngines = nil, *uniPlayers = nil;
    DYOrigExploreGraph(roots, &ttEngines, &uniPlayers, NULL);
    id ttEngine = DYOrigBestTTEngine(ttEngines);
    id uniPlayer = DYOrigBestUniPlayer(uniPlayers);

    NSString *currentURL = DYOrigEngineCurrentURL(ttEngine, uniPlayer);
    NSArray<NSDictionary *> *groups = DYOrigBuildOriginalCandidates(videoModel, currentURL, NO);
    if (groups.count == 0) {
        DY778Toast(@"当前已在播放本地最高码率，可试试「原画解析接口播放」");
        return;
    }

    DYOrigPerformKernelSwitch(aweme, groups, @"原画源加载失败", NO);
}

#pragma mark - 解析接口原画播放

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
        if (!DYOrigIsUsableVideoURL(t) || DYOrigLooksLikeImageURL(t) || DYOrigIsWebpageURL(t)) continue;
        NSString *low = t.lowercaseString;
        if ([low containsString:@".m3u8"] || [low containsString:@"mime_type=video_hls"]) continue;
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
            if ([v isKindOfClass:NSString.class] && DYOrigIsUsableVideoURL(v) && !DYOrigLooksLikeImageURL(v)) {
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
        DY778Toast(@"当前作品不是视频，无法原画播放");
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

    DYOrigShowCapsule(@"正在准备原画…", 0);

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
                DYOrigHideCapsule();
                DY778Toast([NSString stringWithFormat:@"解析接口请求失败：%@", error.localizedDescription ?: @"网络错误"]);
                return;
            }
            if (!httpOK) {
                DYOrigHideCapsule();
                DY778Toast([NSString stringWithFormat:@"解析服务返回 HTTP %ld", (long)(http ? http.statusCode : 0)]);
                return;
            }
            if (cleanURLs.count == 0) {
                DYOrigHideCapsule();
                DY778Toast(@"解析接口未返回可用的原画/无水印 MP4 直链");
                return;
            }

            NSInteger vmW = (NSInteger)DYOrigNumberValue(videoModel, @"width").integerValue;
            NSInteger vmH = (NSInteger)DYOrigNumberValue(videoModel, @"height").integerValue;
            NSDictionary *group = @{
                @"urls": cleanURLs,
                @"w": @(vmW > 0 ? vmW : 0),
                @"h": @(vmH > 0 ? vmH : 0)
            };
            DYOrigPerformKernelSwitch(aweme, @[group], @"解析原画直链加载失败", YES);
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
