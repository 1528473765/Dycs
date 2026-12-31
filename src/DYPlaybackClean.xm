// DYPlaybackClean.xm — 播放页精简（简化移植自 DYKiller）：全屏观看、弹幕、话题贴纸、文案上下与昵称右侧元素。
#import "DYPlaybackClean.h"
#import "DYEnhancementsInternal.h"
#import "DYEnhancementsDouyin.h"
#import "DYNativeSettings.h"
#import "DY778Core.h"
#import <objc/runtime.h>

static const NSInteger DYCleanModeShow = 0;
static const NSInteger DYCleanModeHide = 1;
static const NSInteger DYCleanModeRemove = 2;

static char kDYCleanHostHiddenKey;
static char kDYCleanOrigHiddenKey;
static NSHashTable<UIView *> *gDYCleanStacks;
static NSHashTable<UIView *> *gDYCleanEntries;
static NSHashTable<id> *gDYCleanStickerManagers;

@class AWESettingItemModel;
@interface AFDRecommendToFriendEntranceLabel : UILabel @end
@interface AWEPlayInteractionGeneralTagView : UIView @end
@interface AWEFeedRelationView : UIView @end
@interface AWEBaseElementView : UIView @end
@interface AWEVideoTagsPriorityManager : NSObject
- (void)updateWithData:(id)data context:(id)context;
@end
@interface AWELandscapeFeedEntryView : UIView @end
@interface AWEPlayInteractionLandscapeFeedController : NSObject
- (BOOL)enableShowEntryView;
@end
@interface AWENewHashtagStickerDisplayHandler : NSObject
+ (BOOL)canDisplaySticker:(id)sticker;
@end
@interface AWEFeedStickerDisplayManager : NSObject
- (void)configHandlers;
- (void)removeAllStickers;
- (void)configAllHandlersData;
- (void)displayStickers;
@end

static NSString *const kDYFullscreenModeKey = @"playback.fullscreenMode";
static NSString *const kDYDanmakuModeKey = @"playback.danmakuMode";
static NSString *const kDYTopicStickerKey = @"playback.removeTopicSticker";
static NSString *const kDYOtherUserRecommendModeKey = @"playback.otherUserRecommendMode";
static NSString *const kDYFriendRecommendModeKey = @"playback.friendRecommendMode";
static NSString *const kDYFriendShareModeKey = @"playback.friendShareMode";
static NSString *const kDYSelectedModeKey = @"playback.selectedMode";
static NSString *const kDYStoreModeKey = @"playback.storeMode";
static NSString *const kDYChapterHighlightsModeKey = @"playback.chapterHighlightsMode";
static NSString *const kDYCoCreatorModeKey = @"playback.coCreatorMode";
static NSString *const kDYSlidesTagModeKey = @"playback.slidesTagMode";
static NSString *const kDYArticleTagModeKey = @"playback.articleTagMode";
static NSString *const kDYRiskNoticeModeKey = @"playback.riskNoticeMode";
static NSString *const kDYMusicInfoModeKey = @"playback.musicInfoMode";
static NSString *const kDYQuickReplyModeKey = @"playback.quickReplyMode";
static NSString *const kDYRelatedSearchModeKey = @"playback.relatedSearchMode";
static NSString *const kDYRelatedVideoModeKey = @"playback.relatedVideoMode";
static NSString *const kDYVideoCollectionModeKey = @"playback.videoCollectionMode";
static NSString *const kDYHotspotModeKey = @"playback.hotspotMode";
static NSString *const kDYAppDownloadModeKey = @"playback.appDownloadMode";
static NSString *const kDYBottomMasterKey = @"playback.allBottomBarsMode";
static NSString *const kDYBottomTransparentKey = @"playback.bottomBarTransparent";
static NSString *const kDYBottomCatalogKey = @"playback.bottomCatalog.entries";
static NSString *const kDYBottomModePrefix = @"playback.bottomMode.";
static NSString *const kDYBottomNamePrefix = @"playback.bottomName.";

static NSInteger DYCleanModeFor(NSString *key) {
    if (!key.length) return DYCleanModeShow;
    NSInteger mode = (NSInteger)DY778Number(key);
    return mode >= DYCleanModeShow && mode <= DYCleanModeRemove ? mode : DYCleanModeShow;
}

static id DYCleanValue(id object, NSString *key) {
    if (!object || !key.length) return nil;
    @try { return [object valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DYCleanString(id object, NSString *key) {
    id value = DYCleanValue(object, key);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL DYCleanIsKind(id object, NSString *name) {
    Class cls = NSClassFromString(name);
    return cls && [object isKindOfClass:cls];
}

static UIView *DYCleanRowForView(UIView *view) {
    Class rowClass = NSClassFromString(@"AWEBaseElementView");
    UIView *candidate = view.superview;
    for (NSUInteger i = 0; candidate && rowClass && i < 8; i++, candidate = candidate.superview) {
        if ([candidate isKindOfClass:rowClass]) return candidate;
    }
    return nil;
}

static id DYCleanRowElement(UIView *row) {
    return DYCleanIsKind(row, @"AWEBaseElementView") ? DYCleanValue(row, @"element") : nil;
}

static AWEPlayInteractionViewController *DYCleanPlayInteractionControllerForView(UIView *view);

static void DYCleanApplyManagedHidden(UIView *view, NSInteger mode) {
    if (!view) return;
    if (mode == DYCleanModeHide) {
        DYEnhanceFade(view, 0.0, CGSizeZero);
        NSNumber *orig = objc_getAssociatedObject(view, &kDYCleanOrigHiddenKey);
        if (orig) {
            if (view.hidden != orig.boolValue) view.hidden = orig.boolValue;
            objc_setAssociatedObject(view, &kDYCleanOrigHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    DYEnhanceFade(view, 1.0, CGSizeZero);
    if (mode == DYCleanModeRemove) {
        if (!objc_getAssociatedObject(view, &kDYCleanOrigHiddenKey)) {
            objc_setAssociatedObject(view, &kDYCleanOrigHiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!view.hidden) view.hidden = YES;
        return;
    }
    NSNumber *orig = objc_getAssociatedObject(view, &kDYCleanOrigHiddenKey);
    if (orig) {
        if (view.hidden != orig.boolValue) view.hidden = orig.boolValue;
        objc_setAssociatedObject(view, &kDYCleanOrigHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DYCleanApplyRowMode(UIView *row, NSInteger mode) {
    if (mode == DYCleanModeHide) {
        DYEnhanceFade(row, 0.0, CGSizeZero);
        NSNumber *orig = objc_getAssociatedObject(row, &kDYCleanOrigHiddenKey);
        if (orig) {
            if (row.hidden != orig.boolValue) row.hidden = orig.boolValue;
            objc_setAssociatedObject(row, &kDYCleanOrigHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (mode == DYCleanModeRemove) {
        DYEnhanceFade(row, 1.0, CGSizeZero);
        if (!objc_getAssociatedObject(row, &kDYCleanOrigHiddenKey)) {
            objc_setAssociatedObject(row, &kDYCleanOrigHiddenKey, @(row.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!row.hidden) row.hidden = YES;
    } else {
        DYEnhanceFade(row, 1.0, CGSizeZero);
        NSNumber *orig = objc_getAssociatedObject(row, &kDYCleanOrigHiddenKey);
        if (orig) {
            if (row.hidden != orig.boolValue) row.hidden = orig.boolValue;
            objc_setAssociatedObject(row, &kDYCleanOrigHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void DYCleanApplyRow(UIView *row, NSString *key) {
    DYCleanApplyRowMode(row, DYCleanModeFor(key));
}

#pragma mark - 元素识别

static NSString *DYCleanAnchorKey(UIView *row) {
    for (UIView *v = row; v; v = v.superview) {
        if (DYCleanIsKind(v, @"AWEFeedTemplateAnchorViewV2")) {
            NSString *name = DYCleanString(DYCleanValue(v, @"templateAnchorInfo"), @"name");
            if ([name isEqualToString:@"music_star"]) return @"playback.musicAnchorMode";
            if ([name isEqualToString:@"poi_poi"]) return @"playback.locationMode";
            if ([name isEqualToString:@"prop_effect"] || [name isEqualToString:@"prop_template"]) return @"playback.propEffectMode";
            if ([name isEqualToString:@"game_pad"]) return @"playback.gameTagMode";
            break;
        }
    }
    return nil;
}

static NSString *DYCleanKeyForRow(UIView *row) {
    id element = DYCleanRowElement(row);
    if (!element) return nil;
    if (DYCleanIsKind(element, @"AWEPlayInteractionDanmakuElement")) return kDYDanmakuModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionRiskNoticeElement")) return kDYRiskNoticeModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionECommerceEntryElement")) return kDYStoreModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionMusicInfoAiRefactorElement")
        || DYCleanIsKind(element, @"AWEPlayInteractionMusicInfoElement")) return kDYMusicInfoModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionNewDiversionBarBottomElement")) return kDYAppDownloadModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionRelatedVideoNewBottomElement")) return kDYRelatedVideoModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionAnchorElement")) return DYCleanAnchorKey(row);
    if (DYCleanIsKind(element, @"AWETemplateNewBottomElement")) {
        NSString *identifier = DYCleanString(element, @"identifier");
        if ([identifier isEqualToString:@"related_search_anchor"]) return kDYRelatedSearchModeKey;
        if ([identifier isEqualToString:@"playlet_bar"]) return kDYVideoCollectionModeKey;
        if ([identifier isEqualToString:@"trending_page"]) return kDYHotspotModeKey;
        return nil;
    }
    if (DYCleanIsKind(element, @"AWEPlayInteractionNewMixVideoInfoElement")) return kDYVideoCollectionModeKey;
    if (DYCleanIsKind(element, @"AWEPlayInteractionTagsElementV2")) {
        if ([DYCleanString(element, @"businessID") isEqualToString:@"daily_recommend"]) return kDYSelectedModeKey;
        return nil;
    }
    if (DYCleanIsKind(element, @"AWEPlayInteractionBottomButtonElement")) {
        if ([DYCleanString(element, @"identifier") isEqualToString:@"unread_video_im"]) return kDYQuickReplyModeKey;
        return nil;
    }
    return nil;
}

static void DYCleanEnumerateTagSubviews(id element, void (^block)(UIView *view, NSString *key)) {
    if (!block || !DYCleanIsKind(element, @"AWEPlayInteractionTagsElement")) return;
    id entrance = DYCleanValue(element, @"recommendEntranceLabel");
    if ([entrance isKindOfClass:UIView.class]) block(entrance, kDYOtherUserRecommendModeKey);
    id relation = DYCleanValue(element, @"dynamicLabel");
    if ([relation isKindOfClass:UIView.class]) {
        Class friendClass = NSClassFromString(@"AFDFriendRecommendTagView");
        BOOL friendShown = NO;
        if (friendClass) {
            for (UIView *sub in ((UIView *)relation).subviews) {
                if ([sub isKindOfClass:friendClass]) { if (!sub.hidden) friendShown = YES; }
                else if (!sub.hidden) { friendShown = NO; break; }
            }
        }
        if (friendShown) block(relation, kDYFriendRecommendModeKey);
    }
    id shared = DYCleanValue(element, @"imUnreadSharedVideoTagView");
    if ([shared isKindOfClass:UIView.class]) block(shared, kDYFriendShareModeKey);
}

static void DYCleanEnumerateAuthorTags(id element, void (^block)(UIView *tagView, NSString *key)) {
    if (!block || !element || ![element respondsToSelector:NSSelectorFromString(@"tagsManager")]) return;
    id manager = DYCleanValue(element, @"tagsManager");
    id components = DYCleanValue(manager, @"activedComponents");
    if (![components isKindOfClass:NSArray.class]) return;
    for (id component in (NSArray *)components) {
        NSString *key = nil;
        if (DYCleanIsKind(component, @"AWEChapterTagComponent")) key = kDYChapterHighlightsModeKey;
        else if (DYCleanIsKind(component, @"AWECoCreatorTagComponent")) key = kDYCoCreatorModeKey;
        else if (DYCleanIsKind(component, @"AWESlidesTagComponent") || DYCleanIsKind(component, @"AWERichAwemeTagComponent")) key = kDYSlidesTagModeKey;
        else if (DYCleanIsKind(component, @"AWEArticleMarkComponent")) key = kDYArticleTagModeKey;
        if (!key) continue;
        id tagView = DYCleanValue(component, @"tagView");
        if ([tagView isKindOfClass:UIView.class]) block(tagView, key);
    }
}

static NSString *DYCleanKeyForSubview(UIView *view) {
    id element = DYCleanRowElement(DYCleanRowForView(view));
    __block NSString *found = nil;
    DYCleanEnumerateTagSubviews(element, ^(UIView *candidate, NSString *key) {
        if (candidate == view) found = key;
    });
    return found;
}

#pragma mark - 底部相关栏目目录

static char kDYBottomBackgroundColorKey;

static NSString *DYBottomEncodeIdentifier(NSString *identifier) {
    static NSCharacterSet *allowed;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"];
    });
    NSString *encoded = [identifier stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    return encoded.length ? encoded : identifier;
}

static NSString *DYBottomLegacyTitle(NSString *legacy) {
    static NSDictionary<NSString *, NSString *> *titles;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        titles = @{
            kDYRelatedSearchModeKey: @"相关搜索",
            kDYRelatedVideoModeKey: @"相关视频",
            kDYVideoCollectionModeKey: @"视频合集",
            kDYHotspotModeKey: @"热点",
            kDYAppDownloadModeKey: @"应用下载引导",
        };
    });
    return legacy.length ? titles[legacy] : nil;
}

static NSArray<NSDictionary *> *DYBottomCatalogEntries(void) {
    NSArray *stored = [DY778Preferences() arrayForKey:kDYBottomCatalogKey];
    if ([stored isKindOfClass:NSArray.class]) {
        NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
        for (id item in stored) {
            if ([item isKindOfClass:NSDictionary.class] && DYCleanString(item, @"id")) [entries addObject:item];
        }
        return entries;
    }
    NSArray *seeded = @[
        @{@"id": @"seed:relatedSearch", @"legacy": kDYRelatedSearchModeKey, @"raw": @"相关搜索", @"group": @0},
        @{@"id": @"seed:relatedVideo", @"legacy": kDYRelatedVideoModeKey, @"raw": @"相关视频", @"group": @0},
        @{@"id": @"seed:videoCollection", @"legacy": kDYVideoCollectionModeKey, @"raw": @"视频合集", @"group": @0},
        @{@"id": @"seed:hotspot", @"legacy": kDYHotspotModeKey, @"raw": @"热点", @"group": @0},
        @{@"id": @"seed:appDownload", @"legacy": kDYAppDownloadModeKey, @"raw": @"应用下载引导", @"group": @0},
    ];
    DY778Set(kDYBottomCatalogKey, seeded);
    return seeded;
}

static void DYBottomSaveCatalog(NSArray<NSDictionary *> *entries) {
    DY778Set(kDYBottomCatalogKey, entries ?: @[]);
}

static NSString *DYBottomIdentifierForRow(UIView *row) {
    id element = DYCleanRowElement(row);
    if (!element) return nil;
    NSString *identifier = DYCleanString(element, @"identifier");
    if (!identifier.length) identifier = NSStringFromClass([element class]);
    return identifier;
}

static NSString *DYBottomRawTitleForRow(UIView *row, NSString *identifier, NSString *legacy) {
    NSString *legacyTitle = DYBottomLegacyTitle(legacy);
    if (legacyTitle.length) return legacyTitle;

    id element = DYCleanRowElement(row);
    if (DYCleanIsKind(element, @"AWETemplateNewBottomElement")) {
        id manager = DYCleanValue(element, @"providerManager");
        id provider = DYCleanValue(manager, @"currentProvider");
        id bar = DYCleanValue(provider, @"barModel");
        NSString *title = DYCleanString(bar, @"name");
        if (!title.length) title = DYCleanString(DYCleanValue(bar, @"title"), @"text");
        if (!title.length) title = DYCleanString(DYCleanValue(bar, @"mainContent"), @"text");
        if (title.length) return title;
    }
    return identifier.length ? identifier : @"底部栏目";
}

static NSString *DYBottomModeKeyForIdentifier(NSString *identifier, NSString *legacy) {
    if (legacy.length) return legacy;
    if (!identifier.length) return nil;
    return [kDYBottomModePrefix stringByAppendingString:DYBottomEncodeIdentifier(identifier)];
}

static NSString *DYBottomEntryModeKey(NSDictionary *entry) {
    return DYBottomModeKeyForIdentifier(DYCleanString(entry, @"id"), DYCleanString(entry, @"legacy"));
}

static NSString *DYBottomEntryCustomName(NSDictionary *entry) {
    NSString *identifier = DYCleanString(entry, @"id");
    if (!identifier.length) return nil;
    NSString *nameKey = [kDYBottomNamePrefix stringByAppendingString:DYBottomEncodeIdentifier(identifier)];
    NSString *custom = DYCleanString(DY778Preferences(), nameKey);
    return custom.length ? custom : nil;
}

static NSString *DYBottomEntryDefaultTitle(NSDictionary *entry) {
    NSString *identifier = DYCleanString(entry, @"id");
    NSString *legacy = DYCleanString(entry, @"legacy");
    return DYBottomLegacyTitle(legacy) ?: DYCleanString(entry, @"raw") ?: identifier;
}

static NSString *DYBottomEntryTitle(NSDictionary *entry) {
    return DYBottomEntryCustomName(entry) ?: DYBottomEntryDefaultTitle(entry);
}

static BOOL DYBottomStackIsBottom(UIView *stack) {
    AWEPlayInteractionViewController *controller = DYCleanPlayInteractionControllerForView(stack);
    return controller && controller.bottomContainerView == stack;
}

static void DYBottomRecordRow(UIView *row) {
    if (!row.window || row.hidden || row.alpha < 0.01) return;
    if (DYCleanModeFor(kDYBottomMasterKey) != DYCleanModeShow) return;

    NSString *legacy = DYCleanKeyForRow(row);
    NSString *identifier = DYBottomIdentifierForRow(row);
    if (!identifier.length) return;

    CGRect rowRect = [row convertRect:row.bounds toView:nil];
    if (!CGRectIntersectsRect(row.window.bounds, rowRect)) return;

    NSArray<NSDictionary *> *entries = DYBottomCatalogEntries();
    for (NSDictionary *entry in entries) {
        if ([DYCleanString(entry, @"id") isEqualToString:identifier]) return;
        if (legacy.length && [DYCleanString(entry, @"legacy") isEqualToString:legacy]) return;
    }

    NSString *raw = DYBottomRawTitleForRow(row, identifier, legacy);
    NSMutableArray<NSDictionary *> *updated = [entries mutableCopy];
    NSMutableDictionary *record = [@{@"id": identifier, @"raw": raw ?: identifier, @"group": @0} mutableCopy];
    if (legacy.length) record[@"legacy"] = legacy;
    [updated addObject:record];
    DYBottomSaveCatalog(updated);
}

static NSInteger DYBottomRowMode(UIView *row, NSString **modeKey) {
    NSString *legacy = DYCleanKeyForRow(row);
    NSString *identifier = DYBottomIdentifierForRow(row);
    NSString *key = DYBottomModeKeyForIdentifier(identifier, legacy);
    if (modeKey) *modeKey = key;

    NSInteger master = DYCleanModeFor(kDYBottomMasterKey);
    if (master != DYCleanModeShow) return master;
    return key ? DYCleanModeFor(key) : DYCleanModeShow;
}

static BOOL DYBottomColorVisible(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) > 0.0;
}

static BOOL DYBottomViewIsBackdrop(UIView *view) {
    if (!DYBottomColorVisible(view.backgroundColor)) return NO;
    if (view.subviews.count || [view respondsToSelector:@selector(attributedText)]) return YES;
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || sibling.hidden || CGRectIsEmpty(sibling.bounds)) continue;
        if (CGRectContainsPoint(view.frame, sibling.center)) return YES;
    }
    return NO;
}

static void DYBottomSyncBackgrounds(UIView *view, BOOL transparent) {
    if (!view) return;
    if (transparent) {
        if (DYBottomViewIsBackdrop(view)) {
            if (!objc_getAssociatedObject(view, &kDYBottomBackgroundColorKey)) {
                objc_setAssociatedObject(view, &kDYBottomBackgroundColorKey,
                    view.backgroundColor ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (![view.backgroundColor isEqual:UIColor.clearColor]) view.backgroundColor = UIColor.clearColor;
        }
    } else {
        id original = objc_getAssociatedObject(view, &kDYBottomBackgroundColorKey);
        if (original) {
            if ([view.backgroundColor isEqual:UIColor.clearColor]) {
                view.backgroundColor = original == NSNull.null ? nil : (UIColor *)original;
            }
            objc_setAssociatedObject(view, &kDYBottomBackgroundColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (UIView *subview in view.subviews) DYBottomSyncBackgrounds(subview, transparent);
}

#pragma mark - 应用

static AWEPlayInteractionViewController *DYCleanPlayInteractionControllerForView(UIView *view) {
    Class cls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (!cls) return nil;
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:cls]) return (AWEPlayInteractionViewController *)responder;
    }
    return nil;
}

void DYPlaybackCleanApplyStack(UIView *stack) {
    if (!stack || ![stack isKindOfClass:NSClassFromString(@"AWEElementStackView")]) return;
    if (!DYCleanPlayInteractionControllerForView(stack)) return;
    if (!gDYCleanStacks) gDYCleanStacks = [NSHashTable weakObjectsHashTable];
    [gDYCleanStacks addObject:stack];
    UIStackView *stackView = (UIStackView *)stack;
    BOOL isBottomStack = DYBottomStackIsBottom(stack);
    for (UIView *row in stackView.arrangedSubviews) {
        id element = DYCleanRowElement(row);
        if (!element) continue;
        if (isBottomStack) {
            DYBottomRecordRow(row);
            NSString *modeKey = nil;
            NSInteger mode = DYBottomRowMode(row, &modeKey);
            DYCleanApplyRowMode(row, mode);
            DYBottomSyncBackgrounds(row, DY778Bool(kDYBottomTransparentKey));
        } else {
            NSString *key = DYCleanKeyForRow(row);
            if (key) DYCleanApplyRow(row, key);
        }
        DYCleanEnumerateTagSubviews(element, ^(UIView *view, NSString *subKey) {
            DYCleanApplyManagedHidden(view, DYCleanModeFor(subKey));
        });
        DYCleanEnumerateAuthorTags(element, ^(UIView *tagView, NSString *tagKey) {
            DYCleanApplyManagedHidden(tagView, DYCleanModeFor(tagKey));
        });
    }
}

static void DYCleanApplyEntry(UIView *entry) {
    NSInteger mode = DYCleanModeFor(kDYFullscreenModeKey);
    NSNumber *host = objc_getAssociatedObject(entry, &kDYCleanHostHiddenKey);
    BOOL hostHidden = host ? host.boolValue : entry.hidden;
    DYEnhanceFade(entry, mode == DYCleanModeHide ? 0.0 : 1.0, CGSizeZero);
    BOOL shouldHide = hostHidden || mode == DYCleanModeRemove;
    if (entry.hidden != shouldHide) entry.hidden = shouldHide;
}

void DYPlaybackCleanRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYPlaybackCleanRefresh(); });
        return;
    }
    for (UIView *entry in gDYCleanEntries.allObjects) DYCleanApplyEntry(entry);
    for (UIView *stack in gDYCleanStacks.allObjects) {
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

#pragma mark - 话题贴纸

static BOOL DYCleanManagerHasHashtag(id manager) {
    if (!manager) return NO;
    Class handlerClass = NSClassFromString(@"AWENewHashtagStickerDisplayHandler");
    id handlers = DYCleanValue(manager, @"handlers");
    if ([handlers isKindOfClass:NSArray.class]) {
        for (id handler in (NSArray *)handlers) {
            if (handlerClass && [handler isKindOfClass:handlerClass]) return YES;
        }
    }
    Class modelClass = NSClassFromString(@"AWEInteractionHashtagStickerModel");
    id model = DYCleanValue(manager, @"model");
    id stickers = DYCleanValue(model, @"interactionStickers");
    if ([stickers isKindOfClass:NSArray.class]) {
        for (id sticker in (NSArray *)stickers) {
            if (modelClass && [sticker isKindOfClass:modelClass]) return YES;
        }
    }
    id itemModel = DYCleanValue(manager, @"itemModel");
    stickers = DYCleanValue(itemModel, @"interactionStickers");
    if ([stickers isKindOfClass:NSArray.class]) {
        for (id sticker in (NSArray *)stickers) {
            if (modelClass && [sticker isKindOfClass:modelClass]) return YES;
        }
    }
    return NO;
}

static void DYPlaybackTopicStickerRefresh(void) {
    for (id manager in gDYCleanStickerManagers.allObjects) {
        if (!DYCleanManagerHasHashtag(manager)) continue;
        BOOL showing = [DYCleanValue(manager, @"isShowingStickers") boolValue];
        UIView *container = DYCleanValue(manager, @"stickerContainer");
        BOOL inWindow = [container isKindOfClass:UIView.class] && ((UIView *)container).window != nil;
        BOOL pureMode = [DYCleanValue(manager, @"isPureMode") boolValue];
        BOOL shouldShow = showing || (inWindow && !pureMode);
        if ([manager respondsToSelector:@selector(removeAllStickers)]) [manager removeAllStickers];
        if ([manager respondsToSelector:@selector(configHandlers)]) [manager configHandlers];
        if ([manager respondsToSelector:@selector(configAllHandlersData)]) [manager configAllHandlersData];
        if (shouldShow && [manager respondsToSelector:@selector(displayStickers)]) [manager displayStickers];
    }
}

#pragma mark - 设置页

static AWESettingItemModel *DYCleanChoiceItem(NSString *key, NSString *title) {
    NSInteger mode = DYCleanModeFor(key);
    return DYNativeSettingsMakeChoice(key, title, @[@"显示", @"隐藏", @"移除"], mode, ^(NSInteger index) {
        DY778Set(key, @(index));
        DYPlaybackCleanRefresh();
        DYPlaybackTopicStickerRefresh();
    });
}

static NSString *DYBottomCatalogSummary(void) {
    NSInteger master = DYCleanModeFor(kDYBottomMasterKey);
    NSArray<NSString *> *names = @[@"显示", @"隐藏", @"移除"];
    NSString *summary = names[MIN(2, MAX(0, master))];
    NSInteger adjusted = 0;
    for (NSDictionary *entry in DYBottomCatalogEntries()) {
        NSString *key = DYBottomEntryModeKey(entry);
        if (key.length && DYCleanModeFor(key) != DYCleanModeShow) adjusted++;
    }
    return adjusted ? [NSString stringWithFormat:@"%@ · 独立调整 %ld 项", summary, (long)adjusted] : summary;
}

static NSString *DYBottomRenameRowIdentifier(NSString *modeKey) {
    return [@"playback.bottomRename." stringByAppendingString:modeKey ?: @""];
}

static void DYBottomRefreshVisiblePages(UIViewController *page) {
    if (!page) return;
    NSMutableDictionary<NSString *, NSString *> *titles = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *details = [NSMutableDictionary dictionary];
    for (NSDictionary *entry in DYBottomCatalogEntries()) {
        NSString *key = DYBottomEntryModeKey(entry);
        if (!key.length) continue;
        titles[key] = DYBottomEntryTitle(entry);
        details[DYBottomRenameRowIdentifier(key)] = DYBottomEntryCustomName(entry) ?: @"默认";
    }

    NSArray<UIViewController *> *pages = page.navigationController.viewControllers;
    if (!pages.count) pages = @[page];
    for (UIViewController *visiblePage in pages) {
        @try {
            id viewModel = [visiblePage valueForKey:@"viewModel"];
            for (id section in [viewModel valueForKey:@"sectionDataArray"]) {
                for (id item in [section valueForKey:@"itemArray"]) {
                    NSString *identifier = [item valueForKey:@"identifier"];
                    if (![identifier isKindOfClass:NSString.class]) continue;
                    NSString *title = titles[identifier];
                    if (title) [item setValue:title forKey:@"title"];
                    NSString *detail = details[identifier];
                    if (detail) [item setValue:detail forKey:@"detail"];
                }
            }
        } @catch (__unused NSException *exception) {}
        DYNativeSettingsRefreshPage(visiblePage);
    }
}

static void DYBottomPresentRenameEditor(UIViewController *presenter, NSDictionary *entry) {
    if (!presenter || !entry) return;
    NSString *identifier = DYCleanString(entry, @"id");
    NSString *defaultTitle = DYBottomEntryDefaultTitle(entry);
    NSString *customName = DYBottomEntryCustomName(entry);
    UIAlertController *input = [UIAlertController alertControllerWithTitle:@"修改名称"
        message:defaultTitle preferredStyle:UIAlertControllerStyleAlert];
    [input addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.text = customName;
        textField.placeholder = defaultTitle;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [input addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *name = [input.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *nameKey = [kDYBottomNamePrefix stringByAppendingString:DYBottomEncodeIdentifier(identifier)];
        DY778Set(nameKey, name ?: @"");
        DYBottomRefreshVisiblePages(presenter);
    }]];
    [presenter presentViewController:input animated:YES completion:nil];
}

static UIViewController *DYCreateBottomRenameSettingsController(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *entry in DYBottomCatalogEntries()) {
        NSString *key = DYBottomEntryModeKey(entry);
        NSString *title = DYBottomEntryDefaultTitle(entry);
        if (!key.length || !title.length) continue;
        NSString *detail = DYBottomEntryCustomName(entry) ?: @"默认";
        NSDictionary *capturedEntry = entry;
        [items addObject:DYNativeSettingsMakeAction(DYBottomRenameRowIdentifier(key), title, detail, ^(UIViewController *presenter) {
            DYBottomPresentRenameEditor(presenter, capturedEntry);
        })];
    }
    NSArray *sections = @[
        DYNativeSettingsMakeSection(@"已收录类型",
            @"留空并保存可恢复默认名称。重命名只影响设置中的显示，不改变作品内容。", items)
    ];
    return DYNativeSettingsPageFromSections(@"重命名已收录类型", sections);
}

static UIViewController *DYCreateBottomCatalogSettingsController(void) {
    NSMutableArray *entryItems = [NSMutableArray array];
    for (NSDictionary *entry in DYBottomCatalogEntries()) {
        NSString *key = DYBottomEntryModeKey(entry);
        NSString *title = DYBottomEntryTitle(entry);
        if (key.length && title.length) [entryItems addObject:DYCleanChoiceItem(key, title)];
    }

    NSMutableArray *masterItems = [NSMutableArray array];
    [masterItems addObject:DYCleanChoiceItem(kDYBottomMasterKey, @"全部底栏相关")];
    [masterItems addObject:DYNativeSettingsMakeSwitch(kDYBottomTransparentKey, @"底部相关背景透明",
        DY778Bool(kDYBottomTransparentKey), ^(BOOL isOn) {
            DY778Set(kDYBottomTransparentKey, @(isOn));
            DYPlaybackCleanRefresh();
        })];

    NSMutableArray *sections = [NSMutableArray array];
    [sections addObject:DYNativeSettingsMakeSection(@"统一设置",
        @"顶部选择隐藏或移除时，下面所有分区一起生效并暂停收录，恢复显示后按各项原选择处理。", masterItems)];
    if (entryItems.count) {
        [sections addObject:DYNativeSettingsMakeSection(@"已收录类型", nil, entryItems)];
        NSArray *nameItems = @[
            DYNativeSettingsMakeAction(@"playback.bottomRename", @"重命名已收录类型", nil, ^(UIViewController *presenter) {
                UIViewController *page = DYCreateBottomRenameSettingsController();
                if (!page) return;
                if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
                else [presenter presentViewController:page animated:YES completion:nil];
            })
        ];
        [sections addObject:DYNativeSettingsMakeSection(@"名称", nil, nameItems)];
    }

    NSString *note = @"浏览作品时自动收录遇到的类型；未遇到的类型不会出现在列表中。";
    if (!entryItems.count) note = [@"尚未收录类型，先浏览带有相关栏目的作品，再回到这里配置。\n" stringByAppendingString:note];
    return DYNativeSettingsPageFromSections(@"底部相关栏目", sections);
}

UIViewController *DYCreatePlaybackCleanSettingsController(void) {
    NSArray *playbackItems = @[
        DYCleanChoiceItem(kDYFullscreenModeKey, @"全屏观看"),
        DYCleanChoiceItem(kDYDanmakuModeKey, @"弹幕按钮"),
        DYNativeSettingsMakeSwitch(kDYTopicStickerKey, @"移除页面上话题", DY778Bool(kDYTopicStickerKey), ^(BOOL isOn) {
            DY778Set(kDYTopicStickerKey, @(isOn));
            DYPlaybackTopicStickerRefresh();
        })
    ];
    NSArray *aboveItems = @[
        DYCleanChoiceItem(kDYOtherUserRecommendModeKey, @"其他用户推荐"),
        DYCleanChoiceItem(kDYFriendRecommendModeKey, @"好友推荐"),
        DYCleanChoiceItem(kDYFriendShareModeKey, @"好友分享"),
        DYCleanChoiceItem(kDYSelectedModeKey, @"抖音精选"),
        DYCleanChoiceItem(kDYStoreModeKey, @"作者店铺")
    ];
    NSArray *rightItems = @[
        DYCleanChoiceItem(kDYChapterHighlightsModeKey, @"章节要点"),
        DYCleanChoiceItem(kDYCoCreatorModeKey, @"共创信息"),
        DYCleanChoiceItem(kDYSlidesTagModeKey, @"图文标签"),
        DYCleanChoiceItem(kDYArticleTagModeKey, @"文章标签")
    ];
    NSArray *belowItems = @[
        DYCleanChoiceItem(kDYRiskNoticeModeKey, @"作者声明"),
        DYCleanChoiceItem(kDYMusicInfoModeKey, @"文案下方“去汽水听”"),
        DYCleanChoiceItem(kDYQuickReplyModeKey, @"私信回复栏")
    ];
    NSArray *catalogItems = @[
        DYNativeSettingsMakeAction(@"playback.bottomCatalog", @"底部相关栏目", DYBottomCatalogSummary(), ^(UIViewController *presenter) {
            UIViewController *page = DYCreateBottomCatalogSettingsController();
            if (!page) return;
            if (presenter.navigationController) [presenter.navigationController pushViewController:page animated:YES];
            else [presenter presentViewController:page animated:YES completion:nil];
        })
    ];
    NSArray *sections = @[
        DYNativeSettingsMakeSection(@"播放页元素", @"显示 / 隐藏 / 移除：隐藏保留占位和点击，移除不占位且不响应点击。", playbackItems),
        DYNativeSettingsMakeSection(@"栏目管理", nil, catalogItems),
        DYNativeSettingsMakeSection(@"文案上方", nil, aboveItems),
        DYNativeSettingsMakeSection(@"昵称右侧", nil, rightItems),
        DYNativeSettingsMakeSection(@"文案下方", nil, belowItems)
    ];
    return DYNativeSettingsPageFromSections(@"播放页精简", sections);
}

#pragma mark - Hooks

%group DYCleanTagHooks
%hook AWEPlayInteractionGeneralTagView
- (void)setHidden:(BOOL)hidden {
    objc_setAssociatedObject(self, &kDYCleanHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *key = DYCleanKeyForSubview(self);
    BOOL remove = key && DYCleanModeFor(key) == DYCleanModeRemove;
    %orig(hidden || remove);
}
%end
%hook AWEFeedRelationView
- (void)setHidden:(BOOL)hidden {
    objc_setAssociatedObject(self, &kDYCleanHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *key = DYCleanKeyForSubview(self);
    BOOL remove = key && DYCleanModeFor(key) == DYCleanModeRemove;
    %orig(hidden || remove);
}
- (void)layoutSubviews {
    %orig;
    NSString *key = DYCleanKeyForSubview(self);
    BOOL managed = objc_getAssociatedObject(self, &kDYCleanOrigHiddenKey) != nil;
    if (key || managed) {
        DYCleanApplyManagedHidden(self, key ? DYCleanModeFor(key) : DYCleanModeShow);
        UIView *row = DYCleanRowForView(self);
        if (row) [row.superview setNeedsLayout];
    }
}
%end
%hook AFDRecommendToFriendEntranceLabel
- (void)setHidden:(BOOL)hidden {
    objc_setAssociatedObject(self, &kDYCleanHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *key = DYCleanKeyForSubview(self);
    BOOL remove = key && DYCleanModeFor(key) == DYCleanModeRemove;
    %orig(hidden || remove);
}
%end
%hook AWEVideoTagsPriorityManager
- (void)updateWithData:(id)data context:(id)context {
    %orig;
    for (UIView *stack in gDYCleanStacks.allObjects) {
        DYPlaybackCleanApplyStack(stack);
    }
}
%end
%end

%group DYCleanEntryHooks
%hook AWELandscapeFeedEntryView
- (void)setHidden:(BOOL)hidden {
    objc_setAssociatedObject(self, &kDYCleanHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(hidden || DYCleanModeFor(kDYFullscreenModeKey) == DYCleanModeRemove);
}
- (void)didMoveToWindow {
    %orig;
    if (!self.window) return;
    if (!gDYCleanEntries) gDYCleanEntries = [NSHashTable weakObjectsHashTable];
    [gDYCleanEntries addObject:self];
    DYCleanApplyEntry(self);
}
%end
%hook AWEPlayInteractionLandscapeFeedController
- (BOOL)enableShowEntryView {
    if (DYCleanModeFor(kDYFullscreenModeKey) == DYCleanModeRemove) return NO;
    return %orig;
}
%end
%end

%group DYCleanDisplayHooks
%hook AWEPlayInteractionViewController
- (void)setIsDisplaying:(BOOL)displaying {
    %orig;
    if (!displaying) return;
    UIView *bottom = self.bottomContainerView;
    if ([bottom isKindOfClass:NSClassFromString(@"AWEElementStackView")]) DYPlaybackCleanApplyStack(bottom);
}
%end
%end

%group DYCleanTopicHooks
%hook AWENewHashtagStickerDisplayHandler
+ (BOOL)canDisplaySticker:(id)sticker {
    if (DY778Bool(kDYTopicStickerKey)) return NO;
    return %orig;
}
%end
%hook AWEFeedStickerDisplayManager
- (void)configHandlers {
    if (!gDYCleanStickerManagers) gDYCleanStickerManagers = [NSHashTable weakObjectsHashTable];
    [gDYCleanStickerManagers addObject:self];
    %orig;
}
%end
%end

%ctor {
    gDYCleanStacks = [NSHashTable weakObjectsHashTable];
    gDYCleanEntries = [NSHashTable weakObjectsHashTable];
    gDYCleanStickerManagers = [NSHashTable weakObjectsHashTable];
    if (NSClassFromString(@"AWEPlayInteractionGeneralTagView") && NSClassFromString(@"AWEFeedRelationView")
        && NSClassFromString(@"AFDRecommendToFriendEntranceLabel") && NSClassFromString(@"AWEVideoTagsPriorityManager")) {
        %init(DYCleanTagHooks);
    }
    if (NSClassFromString(@"AWELandscapeFeedEntryView")
        && NSClassFromString(@"AWEPlayInteractionLandscapeFeedController")) {
        %init(DYCleanEntryHooks);
    }
    if (NSClassFromString(@"AWENewHashtagStickerDisplayHandler")
        && NSClassFromString(@"AWEFeedStickerDisplayManager")) {
        %init(DYCleanTopicHooks);
    }
    if (NSClassFromString(@"AWEPlayInteractionViewController")) %init(DYCleanDisplayHooks);
}
