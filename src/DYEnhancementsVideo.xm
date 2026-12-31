// 视频全屏（移植自 DYKiller）：撑高视频表、重钉视频容器、HUD 限高、底栏背景透明与清屏背景让位。
#import "DYEnhancementsInternal.h"
#import "DYEnhancementsDouyin.h"
#import <objc/runtime.h>
#import <math.h>

@interface AWEPlayInteractionLandscapeFeedController : UIViewController
@property (nonatomic, strong) UIView *landscapeEntryView;
@end

static const CGFloat kDYEnhGeometryTolerance = 0.5;
static const CGFloat kDYEnhMinFullscreenAspect = 1.70;
static const long long kDYEnhAwemeTypeImage = 68;
static char kDYEnhOriginalHeightKey;
static char kDYEnhRowHeightKey;
static char kDYEnhLiveCardTableKey;
static NSHashTable<UITableView *> *gDYEnhStretchedTables;
static char kDYEnhOverlayBottomKey;
static char kDYEnhOverlayInsetKey;
static char kDYEnhBackdropAppliedKey;
static char kDYEnhBackdropColorKey;
static NSHashTable<AFDPureModePageContainerViewController *> *gDYEnhPurePages;
static NSHashTable<AFDFastSpeedView *> *gDYEnhSpeedViews;
static NSHashTable<AFDRoundRectangleBoxView *> *gDYEnhPureControls;
static NSHashTable<UIView *> *gDYEnhPureProgressViews;
static NSHashTable<AWEDProgressStateChangeContainer *> *gDYEnhUnderlineStates;
static NSHashTable<AWEDProgressFeedContainer *> *gDYEnhUnderlineFeeds;
static NSHashTable<UIView *> *gDYEnhUnderlineViews;
static NSMapTable<UIView *, UIView *> *gDYEnhPureUnderlines;
static NSHashTable<UIView *> *gDYEnhLiveContainers;
static __weak AWENormalModeTabBar *gDYEnhTabBar;

#pragma mark - 几何

static BOOL DYEnhRectsClose(CGRect a, CGRect b) {
    return fabs(CGRectGetMinX(a) - CGRectGetMinX(b)) <= kDYEnhGeometryTolerance
        && fabs(CGRectGetMinY(a) - CGRectGetMinY(b)) <= kDYEnhGeometryTolerance
        && fabs(CGRectGetWidth(a) - CGRectGetWidth(b)) <= kDYEnhGeometryTolerance
        && fabs(CGRectGetHeight(a) - CGRectGetHeight(b)) <= kDYEnhGeometryTolerance;
}
static UIView *DYEnhCellContentView(UIView *view) {
    Class cls = NSClassFromString(@"UITableViewCellContentView");
    for (NSUInteger i = 0; view && i < 12; i++, view = view.superview) {
        if (cls && [view isKindOfClass:cls]) return view;
    }
    return nil;
}
static CGFloat DYEnhFullCellHeight(UIView *view) {
    UIView *content = DYEnhCellContentView(view.superview);
    return content ? CGRectGetHeight(content.bounds) : 0;
}
static Class DYEnhMergeClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEDPlayerViewController_Merge"); });
    return cls;
}
static Class DYEnhInteractionClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"AWEPlayInteractionViewController"); });
    return cls;
}
static BOOL DYEnhMergeCanCoverScreen(AWEDPlayerViewController_Merge *merge) {
    if (![merge isKindOfClass:DYEnhMergeClass()]) return NO;
    AWEAwemeModel *model = merge.model;
    if (model.awemeType == kDYEnhAwemeTypeImage || merge.hasInlandscape) return NO;
    if ([merge respondsToSelector:@selector(isInLandscapeFeedStatus)] && [merge isInLandscapeFeedStatus]) return NO;
    AWEVideoModel *video = model.video;
    double width = video.width.doubleValue, height = video.height.doubleValue;
    return width <= 0 || height <= 0 || (height / width) >= kDYEnhMinFullscreenAspect;
}
static NSNumber *DYEnhOriginalHeight(UITableView *table) {
    return objc_getAssociatedObject(table, &kDYEnhOriginalHeightKey);
}
static NSNumber *DYEnhNativeRowHeight(UITableView *table) {
    return objc_getAssociatedObject(table, &kDYEnhRowHeightKey);
}
static UITableView *DYEnhTableForView(UIView *view) {
    Class cls = NSClassFromString(@"AWEFeedDataSafeTableView");
    if (!cls) return nil;
    UIView *ancestor = view.superview;
    for (NSUInteger i = 0; ancestor && i < 12; i++, ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:cls]) return (UITableView *)ancestor;
    }
    return nil;
}
// 非铺满视频（横屏、图文、低比例）的可见高度：不跟随被撑满的表与行一起放大，
// 否则视频会下探、把按原高定位的「全屏观看」等原生控件压进画面。
static CGFloat DYEnhNonCoverHeight(UIView *view, CGFloat parentHeight) {
    CGFloat height = parentHeight;
    UITableView *table = DYEnhTableForView(view);
    NSNumber *original = DYEnhOriginalHeight(table);
    if (original && isfinite(original.doubleValue) && original.doubleValue > 0.0
        && height > original.doubleValue + kDYEnhGeometryTolerance) {
        height = original.doubleValue;
    }
    NSNumber *row = DYEnhNativeRowHeight(table);
    if (row && isfinite(row.doubleValue) && row.doubleValue > 0.0
        && row.doubleValue < height - kDYEnhGeometryTolerance) {
        height = row.doubleValue;
    }
    return height;
}
static CGRect DYEnhVideoTargetFrame(UIView *view) {
    if (!DYEnhanceVideoFullscreenOn()) return CGRectNull;
    UIWindow *window = view.window;
    if (window && window.windowLevel != UIWindowLevelNormal) return CGRectNull;

    AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)view.nextResponder;
    BOOL isMerge = [merge isKindOfClass:DYEnhMergeClass()];
    BOOL canCover = DYEnhMergeCanCoverScreen(merge);

    UIView *parent = view.superview;
    CGFloat width = CGRectGetWidth(parent.bounds), height = CGRectGetHeight(parent.bounds);
    if (width <= 0 || height <= 0) return CGRectNull;
    if (canCover) {
        CGFloat full = DYEnhFullCellHeight(view);
        if (full > height) height = full;
    } else if (isMerge) {
        height = DYEnhNonCoverHeight(view, height);
    }
    return CGRectMake(0, 0, width, height);
}

#pragma mark - 视频表撑高与 HUD 限高

static CGRect DYEnhTableAdjustFrame(UITableView *table, CGRect frame) {
    if (!DYEnhanceVideoFullscreenOn()) {
        objc_setAssociatedObject(table, &kDYEnhOriginalHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return CGRectNull;
    }
    CGFloat target = CGRectGetHeight(table.superview ? table.superview.bounds : table.bounds);
    CGFloat current = CGRectGetHeight(frame);
    // 只在接近满高时接管，避免把布局早期的半成品高度记成表原高。
    if (!isfinite(target) || !isfinite(current) || target <= 0
        || current >= target - kDYEnhGeometryTolerance || current < target * 0.75) return CGRectNull;
    if (!DYEnhOriginalHeight(table)) {
        objc_setAssociatedObject(table, &kDYEnhOriginalHeightKey, @(current), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (gDYEnhStretchedTables) [gDYEnhStretchedTables addObject:table];
    }
    frame.size.height = target;
    return frame;
}
static void DYEnhSyncTableLayout(UITableView *table) {
    if (!table) return;
    CGRect adjusted = DYEnhTableAdjustFrame(table, table.frame);
    if (!CGRectIsNull(adjusted)) table.frame = adjusted;
}
static BOOL DYEnhPrepareTableForController(UIViewController *controller, UITableView *table) {
    if (!DYEnhanceVideoFullscreenOn() || !NSThread.isMainThread || !controller || !table) return NO;
    Class cls = NSClassFromString(@"AWEFeedDataSafeTableView");
    UIView *root = controller.viewIfLoaded;
    if (!cls || ![table isKindOfClass:cls] || !root) return NO;
    UIWindow *window = table.window ?: root.window;
    if (window && window.windowLevel != UIWindowLevelNormal) return NO;
    if (table.superview && ![table isDescendantOfView:root]) return NO;
    if (!CGAffineTransformIsIdentity(table.transform)) return NO;
    CGRect adjusted = DYEnhTableAdjustFrame(table, table.frame);
    if (CGRectIsNull(adjusted)) return NO;
    table.frame = adjusted;
    return YES;
}
// 记录的「表原高」必须是一屏级高度，否则视作无效，避免把 HUD 钉到错误高度后整页元素消失。
static BOOL DYEnhPinnedHeightSane(CGFloat pinned, UIView *view) {
    if (!isfinite(pinned) || pinned <= 0.0) return NO;
    CGFloat windowHeight = CGRectGetHeight(view.window ? view.window.bounds : view.bounds);
    return windowHeight <= 0.0 || pinned >= windowHeight * 0.6;
}
// 详情页原生的整页行高（横屏、图文等行会小于表原高），用作非铺满视频的可见高度上限。
static void DYEnhRecordNativeRowHeight(UITableView *table, double height) {
    if (!table || !isfinite(height) || height <= 0.0) return;
    CGFloat target = CGRectGetHeight(table.bounds);
    if (target > 0.0 && height > target + kDYEnhGeometryTolerance) return;
    NSNumber *previous = DYEnhNativeRowHeight(table);
    if (previous && fabs(previous.doubleValue - height) <= kDYEnhGeometryTolerance) return;
    objc_setAssociatedObject(table, &kDYEnhRowHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static CGRect DYEnhHUDAdjustFrame(UIView *view, CGRect frame) {
    if (!DYEnhanceVideoFullscreenOn()) return CGRectNull;
    UITableView *table = DYEnhTableForView(view);
    NSNumber *original = DYEnhOriginalHeight(table);
    if (!table || !original) return CGRectNull;
    CGFloat pinned = original.doubleValue;
    if (!DYEnhPinnedHeightSane(pinned, view)) return CGRectNull;
    if (CGRectGetHeight(frame) <= pinned + kDYEnhGeometryTolerance) return CGRectNull;
    frame.size.height = pinned;
    return frame;
}

#pragma mark - 直播预览 HUD 抬升

@interface AWELivePreStream4LayerContainerView : UIView
@property (nonatomic, strong) UIView *controlContainer;
@property (nonatomic, strong) UIImageView *bottomDarkWatermark;
@end

static CGRect DYEnhIdentityFrameInSuperview(UIView *view) {
    CGRect bounds = view.bounds;
    CGPoint center = view.center;
    return CGRectMake(center.x - bounds.size.width * 0.5,
                      center.y - bounds.size.height * 0.5,
                      bounds.size.width, bounds.size.height);
}

static CGFloat DYEnhLiveChromeLift(UIView *container) {
    NSNumber *original = DYEnhOriginalHeight(DYEnhTableForView(container));
    UIView *contentView = DYEnhCellContentView(container);
    if (!original || !contentView) return 0.0;
    CGFloat fullHeight = CGRectGetHeight(contentView.bounds);
    if (CGRectGetHeight(container.bounds) < fullHeight - kDYEnhGeometryTolerance) return 0.0;
    return MAX(0.0, fullHeight - original.doubleValue);
}

static BOOL DYEnhLiveWatermarkNeedsLift(UIImageView *watermark, UIView *container, CGFloat lift) {
    if (!watermark || watermark.hidden || lift <= kDYEnhGeometryTolerance) return NO;
    CGRect frame = DYEnhIdentityFrameInSuperview(watermark);
    CGFloat bottom = [watermark.superview convertPoint:CGPointMake(0.0, CGRectGetMaxY(frame)) toView:container].y;
    return bottom > CGRectGetHeight(container.bounds) - lift + kDYEnhGeometryTolerance;
}

static void DYEnhSyncLiveChrome(UIView *container) {
    if (!container) return;
    if (!gDYEnhLiveContainers) gDYEnhLiveContainers = [NSHashTable weakObjectsHashTable];
    [gDYEnhLiveContainers addObject:container];

    CGFloat lift = DYEnhanceVideoFullscreenOn() ? DYEnhLiveChromeLift(container) : 0.0;
    AWELivePreStream4LayerContainerView *liveContainer = (AWELivePreStream4LayerContainerView *)container;
    UIView *controls = [liveContainer respondsToSelector:@selector(controlContainer)]
        ? liveContainer.controlContainer : nil;
    UIImageView *watermark = [liveContainer respondsToSelector:@selector(bottomDarkWatermark)]
        ? liveContainer.bottomDarkWatermark : nil;

    DYEnhanceSetTransform(controls, lift > kDYEnhGeometryTolerance
        ? CGAffineTransformMakeTranslation(0.0, -lift) : CGAffineTransformIdentity);
    BOOL liftWatermark = lift > kDYEnhGeometryTolerance
        && DYEnhLiveWatermarkNeedsLift(watermark, container, lift);
    DYEnhanceSetTransform(watermark, liftWatermark
        ? CGAffineTransformMakeTranslation(0.0, -lift) : CGAffineTransformIdentity);
}

#pragma mark - 播放页背景与底栏透明

static UIView *DYEnhBackdropCanvas(UIView *anchor) {
    UIView *content = DYEnhCellContentView(anchor);
    if (!content) return nil;
    for (UIView *ancestor = anchor.superview; ancestor; ancestor = ancestor.superview) {
        CGRect rect = [anchor convertRect:anchor.bounds toView:ancestor];
        if (CGRectGetHeight(ancestor.bounds) > CGRectGetMaxY(rect) + kDYEnhGeometryTolerance) return ancestor;
        if (ancestor == content) break;
    }
    return nil;
}
static void DYEnhRestoreBackdrop(UIView *anchor, UIView *except) {
    UIView *ancestor = anchor.superview;
    for (NSUInteger i = 0; ancestor && i < 12; i++, ancestor = ancestor.superview) {
        if (ancestor == except) continue;
        id baseline = objc_getAssociatedObject(ancestor, &kDYEnhBackdropColorKey);
        if (!baseline) continue;
        ancestor.backgroundColor = baseline == NSNull.null ? nil : (UIColor *)baseline;
        objc_setAssociatedObject(ancestor, &kDYEnhBackdropColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void DYEnhSyncPlayerBackdrop(AWEPlayVideoViewController *controller) {
    UIView *anchor = controller.viewIfLoaded;
    if (!anchor) return;
    UIView *backdrop = [controller respondsToSelector:@selector(getPlayerBackgroundView)]
        ? [controller getPlayerBackgroundView] : controller.playerBackgroundView;
    UIColor *color = (backdrop.superview && !backdrop.hidden) ? backdrop.backgroundColor : nil;
    BOOL applied = objc_getAssociatedObject(controller, &kDYEnhBackdropAppliedKey) != nil;
    if (!color && !applied) return;
    UIView *canvas = (color && DYEnhanceVideoFullscreenOn()) ? DYEnhBackdropCanvas(anchor) : nil;
    DYEnhRestoreBackdrop(anchor, canvas);
    if (!canvas) {
        objc_setAssociatedObject(controller, &kDYEnhBackdropAppliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!objc_getAssociatedObject(canvas, &kDYEnhBackdropColorKey)) {
        objc_setAssociatedObject(canvas, &kDYEnhBackdropColorKey,
            canvas.backgroundColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (![canvas.backgroundColor isEqual:color]) canvas.backgroundColor = color;
    objc_setAssociatedObject(controller, &kDYEnhBackdropAppliedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static UIView *DYEnhBackdropIvar(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    if (!type || type[0] != '@') return nil;
    id value = object_getIvar(object, ivar);
    return [value isKindOfClass:UIView.class] ? value : nil;
}
static void DYEnhApplyTabBarBackdrop(AWENormalModeTabBar *bar) {
    if (!bar) return;
    gDYEnhTabBar = bar;
    const char *ivars[] = { "_backgroundView", "_awe_blurView", "_skinContainerView", "_separatorLine" };
    for (NSUInteger i = 0; i < 4; i++) {
        UIView *view = DYEnhBackdropIvar(bar, ivars[i]);
        if (view) DYEnhanceFade(view, DYEnhanceVideoFullscreenOn() ? 0.0 : 1.0, view.bounds.size);
    }
}

#pragma mark - 作品详情页底栏透明

static char kDYEnhBarOrigBGKey;
static char kDYEnhBarOrigOpaqueKey;
static NSHashTable<UIView *> *gDYEnhCommentBars;
static NSHashTable<UIView *> *gDYEnhBarBgViews;
static NSHashTable<UIView *> *gDYEnhReplayViews;

static void DYEnhApplyBarBackground(UIView *view, BOOL clear) {
    if (!view) return;
    id orig = objc_getAssociatedObject(view, &kDYEnhBarOrigBGKey);
    if (clear) {
        if (!orig) {
            objc_setAssociatedObject(view, &kDYEnhBarOrigBGKey, view.backgroundColor ?: (id)NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDYEnhBarOrigOpaqueKey, @(view.opaque),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (![view.backgroundColor isEqual:UIColor.clearColor]) view.backgroundColor = UIColor.clearColor;
        if (view.opaque) view.opaque = NO;
        return;
    }
    if (orig) {
        view.backgroundColor = orig == NSNull.null ? nil : (UIColor *)orig;
        NSNumber *opaque = objc_getAssociatedObject(view, &kDYEnhBarOrigOpaqueKey);
        if (opaque) view.opaque = opaque.boolValue;
        objc_setAssociatedObject(view, &kDYEnhBarOrigBGKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDYEnhBarOrigOpaqueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static BOOL DYEnhBarColorIsOpaque(UIColor *color) {
    return color && CGColorGetAlpha(color.CGColor) >= 0.98;
}

static BOOL DYEnhBarViewFillsSuperview(UIView *view) {
    UIView *parent = view.superview;
    if (!parent) return NO;
    CGRect frame = view.frame, bounds = parent.bounds;
    return fabs(CGRectGetMinX(frame) - CGRectGetMinX(bounds)) <= kDYEnhGeometryTolerance
        && fabs(CGRectGetMinY(frame) - CGRectGetMinY(bounds)) <= kDYEnhGeometryTolerance
        && fabs(CGRectGetWidth(frame) - CGRectGetWidth(bounds)) <= kDYEnhGeometryTolerance
        && fabs(CGRectGetHeight(frame) - CGRectGetHeight(bounds)) <= kDYEnhGeometryTolerance;
}

static UIView *DYEnhBarFillView(UIView *root, NSUInteger depth) {
    for (UIView *subview in root.subviews) {
        if (objc_getAssociatedObject(subview, &kDYEnhBarOrigBGKey)) return subview;
        if (!subview.hidden && object_getClass(subview) == UIView.class
            && DYEnhBarViewFillsSuperview(subview) && DYEnhBarColorIsOpaque(subview.backgroundColor)) {
            return subview;
        }
        if (depth > 0) {
            UIView *match = DYEnhBarFillView(subview, depth - 1);
            if (match) return match;
        }
    }
    return nil;
}

static void DYEnhApplyDetailBarTransparency(UIView *bar) {
    if (!bar) return;
    if (!gDYEnhCommentBars) gDYEnhCommentBars = [NSHashTable weakObjectsHashTable];
    [gDYEnhCommentBars addObject:bar];
    UIView *fill = DYEnhBarFillView(bar, 1);
    if (fill) DYEnhApplyBarBackground(fill, DYEnhanceVideoFullscreenOn());
}

static void DYEnhanceDetailBarsRefresh(void) {
    BOOL clear = DYEnhanceVideoFullscreenOn();
    for (UIView *bar in gDYEnhCommentBars.allObjects) {
        UIView *fill = DYEnhBarFillView(bar, 1);
        if (fill) DYEnhApplyBarBackground(fill, clear);
    }
    for (UIView *view in gDYEnhBarBgViews.allObjects) DYEnhApplyBarBackground(view, clear);
    for (UIView *view in gDYEnhReplayViews.allObjects) DYEnhApplyBarBackground(view, clear);
}

#pragma mark - 清屏与进度底衬

static AFDPureModePageContainerViewController *DYEnhPurePageForView(UIView *view) {
    Class cls = NSClassFromString(@"AFDPureModePageContainerViewController");
    for (UIResponder *owner = view.nextResponder; owner; owner = owner.nextResponder) {
        if (cls && [owner isKindOfClass:cls]) return (AFDPureModePageContainerViewController *)owner;
    }
    return nil;
}
static BOOL DYEnhPlaybackOverlayActive(void) { return DYEnhanceVideoFullscreenOn(); }
static void DYEnhSyncPurePage(AFDPureModePageContainerViewController *page) {
    UIView *root = page.viewIfLoaded;
    if (!root) return;
    if (gDYEnhPurePages) [gDYEnhPurePages addObject:page];
    BOOL active = DYEnhPlaybackOverlayActive();
    objc_setAssociatedObject(page, &kDYEnhOverlayInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DYEnhanceClearBackground(root, active);
    Class listClass = NSClassFromString(@"AFDPureModePageListViewController");
    for (UIViewController *child in page.childViewControllers) {
        if (![child isKindOfClass:listClass]) continue;
        UIView *list = child.viewIfLoaded;
        for (NSLayoutConstraint *constraint in root.constraints) {
            if (!constraint.active || constraint.relation != NSLayoutRelationEqual || constraint.multiplier != 1.0
                || constraint.firstAttribute != NSLayoutAttributeBottom || constraint.secondAttribute != NSLayoutAttributeBottom) continue;
            BOOL direct = constraint.firstItem == list && constraint.secondItem == root;
            BOOL reverse = constraint.firstItem == root && constraint.secondItem == list;
            if (!direct && !reverse) continue;
            NSNumber *original = objc_getAssociatedObject(constraint, &kDYEnhOverlayBottomKey);
            if (active) {
                if (!original || constraint.constant != 0.0) {
                    objc_setAssociatedObject(constraint, &kDYEnhOverlayBottomKey, @(constraint.constant),
                        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                if (constraint.constant != 0.0) constraint.constant = 0.0;
                NSNumber *baseline = objc_getAssociatedObject(constraint, &kDYEnhOverlayBottomKey);
                CGFloat inset = reverse ? baseline.doubleValue : -baseline.doubleValue;
                objc_setAssociatedObject(page, &kDYEnhOverlayInsetKey, @(MAX(inset, 0.0)),
                    OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } else if (original) {
                if (constraint.constant == 0.0) constraint.constant = original.doubleValue;
                objc_setAssociatedObject(constraint, &kDYEnhOverlayBottomKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
}
static void DYEnhPureSyncControl(AFDRoundRectangleBoxView *box) {
    BOOL active = DYEnhPlaybackOverlayActive() && DYEnhPurePageForView(box);
    if (active && gDYEnhPureControls) [gDYEnhPureControls addObject:box];
    DYEnhanceClearBackground(box, active);
    UIVisualEffectView *blur = box.blurView;
    DYEnhanceFade(blur, active ? 0.0 : 1.0, blur.bounds.size);
}
void DYEnhancePlaybackOverlayLayoutProgress(UIView *container) {
    AFDPureModePageContainerViewController *page = DYEnhPlaybackOverlayActive()
        ? DYEnhPurePageForView(container) : nil;
    CGFloat inset = [objc_getAssociatedObject(page, &kDYEnhOverlayInsetKey) doubleValue];
    if (inset <= 0 || !container.superview) {
        if (gDYEnhPureProgressViews && [gDYEnhPureProgressViews containsObject:container]) {
            DYEnhanceSetTransform(container, CGAffineTransformIdentity);
            [gDYEnhPureProgressViews removeObject:container];
        }
        return;
    }
    UIView *parent = container.superview;
    CGPoint origin = [parent convertPoint:CGPointZero fromView:page.viewIfLoaded];
    CGPoint bottom = [parent convertPoint:CGPointMake(0, inset) fromView:page.viewIfLoaded];
    DYEnhanceSetTransform(container, CGAffineTransformMakeTranslation(origin.x - bottom.x, origin.y - bottom.y));
    if (gDYEnhPureProgressViews) [gDYEnhPureProgressViews addObject:container];
}
void DYEnhancePlaybackOverlayRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DYEnhancePlaybackOverlayRefresh(); }); return; }
    for (AFDPureModePageContainerViewController *page in gDYEnhPurePages.allObjects) {
        DYEnhSyncPurePage(page);
        [page.viewIfLoaded setNeedsLayout];
    }
    for (AFDFastSpeedView *view in gDYEnhSpeedViews.allObjects) {
        for (UIView *bg in @[view.bottomBlackView ?: NSNull.null, view.bottomBackGroundView ?: NSNull.null,
                             view.foldableBottomTextBackgroundView ?: NSNull.null]) {
            if ([bg isKindOfClass:UIView.class]) DYEnhanceClearBackground(bg, DYEnhPlaybackOverlayActive());
        }
    }
    for (AFDRoundRectangleBoxView *box in gDYEnhPureControls.allObjects) DYEnhPureSyncControl(box);
    for (UIView *progress in gDYEnhPureProgressViews.allObjects) DYEnhancePlaybackOverlayLayoutProgress(progress);
}
static UIView *DYEnhPureUnderline(UIView *container) {
    Class sliderCls = NSClassFromString(@"AWEFeedProgressSlider");
    Class coreCls = NSClassFromString(@"AWEDProgressCoreContainer");
    for (UIView *view in container.subviews) {
        if (![view isKindOfClass:sliderCls]) continue;
        AWEDProgressCoreContainer *core = (id)[(AWEFeedProgressSlider *)view progressSliderDelegate];
        if (![core isKindOfClass:coreCls] || ![core respondsToSelector:@selector(stateChangeContainer)]) continue;
        AWEDProgressStateChangeContainer *state = [core stateChangeContainer];
        if (![state respondsToSelector:@selector(progressSliderUnderView)]) continue;
        UIView *underline = [state progressSliderUnderView];
        if (underline.superview == container) return underline;
    }
    return nil;
}
void DYEnhanceProgressUnderlineLayoutPureContainer(UIView *container) {
    UIView *previous = [gDYEnhPureUnderlines objectForKey:container];
    UIView *underline = DYEnhPurePageForView(container) ? DYEnhPureUnderline(container) : nil;
    if (previous != underline) {
        DYEnhanceClearBackground(previous, NO);
        if (underline) [gDYEnhPureUnderlines setObject:underline forKey:container];
        else [gDYEnhPureUnderlines removeObjectForKey:container];
    }
    DYEnhanceClearBackground(underline, DYEnhanceVideoFullscreenOn());
}
void DYEnhanceProgressUnderlineRefresh(void) {
    for (AWEDProgressFeedContainer *feed in gDYEnhUnderlineFeeds.allObjects) [feed progressSliderUnderView];
    for (UIView *view in gDYEnhUnderlineViews.allObjects) DYEnhanceFade(view, DYEnhanceVideoFullscreenOn() ? 0 : 1, CGSizeZero);
    for (AWEDProgressStateChangeContainer *state in gDYEnhUnderlineStates.allObjects) [state updateProgressSliderUnderView];
    for (UIView *container in gDYEnhPureUnderlines.keyEnumerator.allObjects) DYEnhanceProgressUnderlineLayoutPureContainer(container);
}
void DYEnhanceTabBarBackdropRefresh(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ DYEnhanceTabBarBackdropRefresh(); }); return; }
    DYEnhApplyTabBarBackdrop(gDYEnhTabBar);
}
void DYEnhanceVideoRestore(void) {
    for (UITableView *table in gDYEnhStretchedTables.allObjects) {
        NSNumber *original = DYEnhOriginalHeight(table);
        if (!original) continue;
        objc_setAssociatedObject(table, &kDYEnhOriginalHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect frame = table.frame;
        frame.size.height = original.doubleValue;
        table.frame = frame;
    }
    [gDYEnhStretchedTables removeAllObjects];
    for (UIView *container in gDYEnhLiveContainers.allObjects) DYEnhSyncLiveChrome(container);
}

#pragma mark - 横屏「全屏观看」胶囊防压视频修正

static BOOL gDYEnhAdjustingEntryFrame = NO;

static Class DYEnhLandscapeEntryClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cls = NSClassFromString(@"AWELandscapeFeedEntryView"); });
    return cls;
}

static AWEDPlayerViewController_Merge *DYEnhMergeInHierarchy(UIView *root, NSUInteger depth) {
    if (!root || depth == 0 || root.hidden) return nil;
    for (UIView *sub in root.subviews) {
        UIResponder *owner = sub.nextResponder;
        if (owner && [owner isKindOfClass:DYEnhMergeClass()]) {
            AWEDPlayerViewController_Merge *merge = (AWEDPlayerViewController_Merge *)owner;
            if (merge.viewIfLoaded) return merge;
        }
    }
    for (UIView *sub in root.subviews) {
        AWEDPlayerViewController_Merge *merge = DYEnhMergeInHierarchy(sub, depth - 1);
        if (merge) return merge;
    }
    return nil;
}

static AWEDPlayerViewController_Merge *DYEnhMergeForEntryView(UIView *entry) {
    if (!entry) return nil;
    UIView *scope = DYEnhCellContentView(entry) ?: entry.superview;
    AWEDPlayerViewController_Merge *merge = scope ? DYEnhMergeInHierarchy(scope, 12) : nil;
    if (merge) return merge;
    for (UIResponder *r = entry.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:DYEnhMergeClass()]) return (AWEDPlayerViewController_Merge *)r;
    }
    return nil;
}

static double DYEnhVisibleVideoBottomInWindow(AWEDPlayerViewController_Merge *merge) {
    if (!merge || !DYEnhanceVideoFullscreenOn()) return NAN;
    UIView *mv = merge.viewIfLoaded;
    if (!mv || !mv.window || merge.hasInlandscape) return NAN;
    if ([merge respondsToSelector:@selector(isInLandscapeFeedStatus)] && [merge isInLandscapeFeedStatus]) return NAN;
    AWEAwemeModel *model = merge.model;
    if (!model || model.awemeType == kDYEnhAwemeTypeImage) return NAN;
    double vw = model.video.width.doubleValue, vh = model.video.height.doubleValue;
    // 仅针对横向视频（宽大于高）出现的「全屏观看」入口。
    if (!(vw > vh && vh > 0)) return NAN;
    double aspect = vw / vh;
    CGRect mvWin = [mv convertRect:mv.bounds toView:nil];
    if (mvWin.size.width <= 0 || mvWin.size.height <= 0) return NAN;

    // 优先匹配播放器内真实渲染画面的底边（宽高比贴合且宽度铺满的视图），匹配不到再按居中 letterbox 计算。
    double bestBottom = NAN, bestScore = CGFLOAT_MAX;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:mv.subviews];
    NSUInteger visited = 0;
    while (stack.count && visited++ < 120) {
        UIView *sub = stack.lastObject;
        [stack removeLastObject];
        if (!sub.hidden) {
            if (sub.alpha >= 0.05) {
                CGRect sb = [sub convertRect:sub.bounds toView:nil];
                double sh = sb.size.height, sw = sb.size.width;
                if (sw >= mvWin.size.width * 0.98 && sh > 40.0 && sh <= mvWin.size.height + 1.0
                    && fabs(sw / sh - aspect) < 0.04) {
                    double expectedTop = mvWin.origin.y + (mvWin.size.height - sh) * 0.5;
                    double score = fabs(CGRectGetMinY(sb) - expectedTop);
                    if (score < bestScore) {
                        bestScore = score;
                        bestBottom = CGRectGetMaxY(sb);
                    }
                }
            }
            [stack addObjectsFromArray:sub.subviews];
        }
    }
    if (!isnan(bestBottom) && isfinite(bestBottom) && bestBottom > 0) return bestBottom;
    double dispH = MIN(mvWin.size.height, mvWin.size.width / aspect);
    return mvWin.origin.y + (mvWin.size.height + dispH) * 0.5;
}

static CGRect DYEnhAdjustLandscapeEntryFrame(UIView *entry, CGRect frame) {
    if (!DYEnhanceVideoFullscreenOn() || gDYEnhAdjustingEntryFrame || !NSThread.isMainThread) return CGRectNull;
    if (!entry || !entry.superview || !entry.window || !CGAffineTransformIsIdentity(entry.transform)) return CGRectNull;
    CGFloat height = CGRectGetHeight(frame), width = CGRectGetWidth(frame);
    if (width <= 0 || height <= 0) return CGRectNull;

    double videoBottomWin = DYEnhVisibleVideoBottomInWindow(DYEnhMergeForEntryView(entry));
    if (isnan(videoBottomWin) || !isfinite(videoBottomWin)) return CGRectNull;

    CGRect frameInWin = [entry.superview convertRect:frame toView:nil];
    CGFloat topWin = CGRectGetMinY(frameInWin);
    CGFloat minTopWin = (CGFloat)videoBottomWin + 12.0;
    // 只在胶囊压到视频下边缘（或已进入视频画面）时下推到视频下方 12pt；原生位置正常不动。
    if (topWin >= minTopWin - 1.0) return CGRectNull;
    CGFloat windowH = CGRectGetHeight(entry.window.bounds);
    if (windowH > 0 && minTopWin + height > windowH - 95.0) return CGRectNull;
    if (minTopWin < 60.0) return CGRectNull;

    frame.origin.y += (minTopWin - topWin);
    return frame;
}

static void DYEnhSyncLandscapeEntry(UIView *entry) {
    if (!entry || !DYEnhanceVideoFullscreenOn() || gDYEnhAdjustingEntryFrame) return;
    CGRect adjusted = DYEnhAdjustLandscapeEntryFrame(entry, entry.frame);
    if (CGRectIsNull(adjusted)) return;
    gDYEnhAdjustingEntryFrame = YES;
    entry.frame = adjusted;
    gDYEnhAdjustingEntryFrame = NO;
}

static void DYEnhScheduleLandscapeEntrySync(UIView *entry) {
    if (!entry || !DYEnhanceVideoFullscreenOn()) return;
    DYEnhSyncLandscapeEntry(entry);
    __weak UIView *weakEntry = entry;
    dispatch_async(dispatch_get_main_queue(), ^{
        DYEnhSyncLandscapeEntry(weakEntry);
    });
}

#pragma mark - 全局布局钩子

static CGRect DYEnhAdjustSetFrame(UIView *view, CGRect frame) {
    Class entryClass = DYEnhLandscapeEntryClass();
    if (entryClass && [view isKindOfClass:entryClass]) {
        return DYEnhAdjustLandscapeEntryFrame(view, frame);
    }
    UIResponder *owner = view.nextResponder;
    if (!owner) return CGRectNull;
    if ([owner isKindOfClass:DYEnhMergeClass()]) {
        CGRect target = DYEnhVideoTargetFrame(view);
        if (CGRectIsNull(target) || DYEnhRectsClose(frame, target)) return CGRectNull;
        return target;
    }
    if ([owner isKindOfClass:DYEnhInteractionClass()]) return DYEnhHUDAdjustFrame(view, frame);
    return CGRectNull;
}

%group DYEnhGlobal
%hook UIView
- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DYEnhAdjustSetFrame(self, frame);
    if (CGRectIsNull(adjusted)) { %orig; return; }
    %orig(adjusted);
}
%end
%end

%group DYEnhFeedHooks
%hook AWEFeedDataSafeTableView
- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DYEnhTableAdjustFrame(self, frame);
    if (CGRectIsNull(adjusted)) { %orig; return; }
    %orig(adjusted);
}
%end
%hook AWEFeedTableView
- (void)setFrame:(CGRect)frame {
    CGRect adjusted = DYEnhTableAdjustFrame(self, frame);
    if (CGRectIsNull(adjusted)) { %orig; return; }
    %orig(adjusted);
}
%end
%hook AWEFeedTableViewController
- (void)viewDidLayoutSubviews {
    if (DYEnhanceVideoFullscreenOn()) DYEnhSyncTableLayout(self.tableView);
    %orig;
    if (DYEnhanceVideoFullscreenOn()) DYEnhSyncTableLayout(self.tableView);
}
%end
%hook AWEPlayInteractionViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *view = self.viewIfLoaded;
    if (!view || !DYEnhanceVideoFullscreenOn()) return;
    CGFloat original = DYEnhOriginalHeight((UITableView *)DYEnhTableForView(view)).doubleValue;
    if (!DYEnhPinnedHeightSane(original, view)) return;
    CGRect frame = view.frame;
    if (fabs(CGRectGetMinY(frame)) <= kDYEnhGeometryTolerance
        && CGRectGetHeight(frame) <= original + kDYEnhGeometryTolerance) return;
    view.frame = CGRectMake(CGRectGetMinX(frame), 0, CGRectGetWidth(frame), original);
}
%end
%end

%group DYEnhDetailHooks
%hook AWEAwemeDetailTableViewController
- (void)setupDetailTableView {
    %orig;
    if (DYEnhanceVideoFullscreenOn()) DYEnhPrepareTableForController(self, self.tableView);
}
- (void)viewDidLayoutSubviews {
    if (DYEnhanceVideoFullscreenOn()) DYEnhSyncTableLayout(self.tableView);
    %orig;
    if (DYEnhanceVideoFullscreenOn()) DYEnhSyncTableLayout(self.tableView);
}
- (double)fixedCellHeight {
    if (!DYEnhanceVideoFullscreenOn()) return %orig;
    UITableView *table = self.tableView;
    DYEnhPrepareTableForController(self, table);
    double nativeHeight = %orig, target = CGRectGetHeight(table.bounds);
    DYEnhRecordNativeRowHeight(table, nativeHeight);
    NSNumber *original = DYEnhOriginalHeight(table);
    if (!original || !isfinite(nativeHeight) || !isfinite(target) || nativeHeight <= 0
        || target <= original.doubleValue + kDYEnhGeometryTolerance) return nativeHeight;
    if (fabs(nativeHeight - original.doubleValue) > kDYEnhGeometryTolerance
        && fabs(nativeHeight - target) > kDYEnhGeometryTolerance) return nativeHeight;
    return target;
}
- (double)cellHeightAtIndex:(long long)index {
    if (!DYEnhanceVideoFullscreenOn()) return %orig;
    UITableView *table = self.tableView;
    DYEnhPrepareTableForController(self, table);
    double nativeHeight = %orig;
    DYEnhRecordNativeRowHeight(table, nativeHeight);
    return nativeHeight;
}
- (double)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!DYEnhanceVideoFullscreenOn()) return %orig;
    DYEnhPrepareTableForController(self, table);
    double nativeHeight = %orig, target = CGRectGetHeight(table.bounds);
    DYEnhRecordNativeRowHeight(table, nativeHeight);
    NSNumber *original = DYEnhOriginalHeight(table);
    if (!original || !isfinite(nativeHeight) || !isfinite(target) || nativeHeight <= 0
        || target <= original.doubleValue + kDYEnhGeometryTolerance) return nativeHeight;
    if (fabs(nativeHeight - original.doubleValue) > kDYEnhGeometryTolerance
        && fabs(nativeHeight - target) > kDYEnhGeometryTolerance) return nativeHeight;
    return target;
}
- (double)contentOffsetYForCellAtIndex:(long long)index {
    if (DYEnhanceVideoFullscreenOn()) DYEnhPrepareTableForController(self, self.tableView);
    return %orig;
}
- (void)adjustTableViewHeightForTargetIndex:(long long)index {
    if (DYEnhanceVideoFullscreenOn()) DYEnhPrepareTableForController(self, self.tableView);
    %orig;
    if (DYEnhanceVideoFullscreenOn()) DYEnhPrepareTableForController(self, self.tableView);
}
- (id)liveCardLayoutController {
    id layout = %orig;
    if (DYEnhanceVideoFullscreenOn() && layout && [layout respondsToSelector:@selector(dataLayer)]) {
        id dataLayer = [layout dataLayer];
        Class cls = NSClassFromString(@"AWELivePostWorkLiveCardLayoutDataLayer");
        if (cls && [dataLayer isKindOfClass:cls]) {
            objc_setAssociatedObject(dataLayer, &kDYEnhLiveCardTableKey, self.tableView, OBJC_ASSOCIATION_ASSIGN);
        }
    }
    return layout;
}
%end
%end

%group DYEnhDetailListHooks
%hook AWEDetailFeedListContainer
- (double)heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!DYEnhanceVideoFullscreenOn()) return %orig;
    UITableView *table = self.tableView;
    if (self.pageInfo.tmp_containerVC) DYEnhPrepareTableForController(self.pageInfo.tmp_containerVC, table);
    double nativeHeight = %orig, target = CGRectGetHeight(table.bounds);
    NSNumber *original = DYEnhOriginalHeight(table);
    if (!original || !isfinite(nativeHeight) || !isfinite(target) || nativeHeight <= 0
        || target <= original.doubleValue + kDYEnhGeometryTolerance) return nativeHeight;
    if (fabs(nativeHeight - original.doubleValue) > kDYEnhGeometryTolerance
        && fabs(nativeHeight - target) > kDYEnhGeometryTolerance) return nativeHeight;
    return target;
}
%end
%end

%group DYEnhLiveCardHook
%hook AWELivePostWorkLiveCardLayoutDataLayer
- (double)normalHeight {
    double height = %orig;
    if (!DYEnhanceVideoFullscreenOn() || !NSThread.isMainThread) return height;
    UITableView *table = objc_getAssociatedObject(self, &kDYEnhLiveCardTableKey);
    if (!table) return height;
    NSNumber *original = DYEnhOriginalHeight(table);
    CGFloat target = CGRectGetHeight(table.bounds);
    if (!original || !isfinite(height) || !isfinite(target) || height <= 0
        || target <= original.doubleValue + kDYEnhGeometryTolerance) return height;
    return fabs(height - original.doubleValue) <= kDYEnhGeometryTolerance ? target : height;
}
%end
%end

%group DYEnhLiveChromeHooks
%hook AWELivePreStream4LayerContainerView
- (void)layoutSubviews {
    %orig;
    DYEnhSyncLiveChrome(self);
}
%end
%end

%group DYEnhMergeHooks
%hook AWEDPlayerViewController_Merge
- (void)willDisplay {
    %orig;
    if (!DYEnhanceVideoFullscreenOn() || !self.viewIfLoaded) return;
    CGRect target = DYEnhVideoTargetFrame(self.viewIfLoaded);
    if (!CGRectIsNull(target) && !DYEnhRectsClose(self.viewIfLoaded.frame, target)) self.viewIfLoaded.frame = target;
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (!DYEnhanceVideoFullscreenOn() || !self.viewIfLoaded) return;
    CGRect target = DYEnhVideoTargetFrame(self.viewIfLoaded);
    if (!CGRectIsNull(target) && !DYEnhRectsClose(self.viewIfLoaded.frame, target)) self.viewIfLoaded.frame = target;
}
- (void)videoDidShrink {
    if (!DYEnhanceVideoFullscreenOn()) { %orig; return; }
    UIView *gradient = self.gradientBackgroundView;
    if (gradient && gradient.alpha < 1.0) gradient.alpha = 1.0;
}
%end
%end

%group DYEnhPlayerBackdropHooks
%hook AWEPlayVideoViewController
- (void)setPlayerBackgroundView:(UIView *)backgroundView { %orig; DYEnhSyncPlayerBackdrop(self); }
- (void)updatePlayerBackgroundViewIfNeededWhenLandscape:(BOOL)landscape fromHomepageHot:(BOOL)fromHomepageHot {
    %orig; DYEnhSyncPlayerBackdrop(self);
}
- (void)viewDidLayoutSubviews { %orig; DYEnhSyncPlayerBackdrop(self); }
%end
%end

%group DYEnhPurePageHooks
%hook AFDPureModePageContainerViewController
- (void)viewDidLoad { %orig; DYEnhSyncPurePage(self); }
- (void)viewWillLayoutSubviews { DYEnhSyncPurePage(self); %orig; }
- (CGRect)getPureModeContainerFrame {
    CGRect original = %orig;
    UIView *root = self.viewIfLoaded;
    return DYEnhPlaybackOverlayActive() && root && !CGRectIsEmpty(root.bounds) ? root.bounds : original;
}
%end
%end
%group DYEnhSpeedHooks
%hook AFDFastSpeedView
- (void)layoutSubviews {
    %orig;
    if (!gDYEnhSpeedViews) return;
    [gDYEnhSpeedViews addObject:self];
    for (UIView *bg in @[self.bottomBlackView ?: NSNull.null, self.bottomBackGroundView ?: NSNull.null,
                         self.foldableBottomTextBackgroundView ?: NSNull.null]) {
        if ([bg isKindOfClass:UIView.class]) DYEnhanceClearBackground(bg, DYEnhPlaybackOverlayActive());
    }
}
- (void)didMoveToWindow {
    %orig;
    if (!gDYEnhSpeedViews) return;
    [gDYEnhSpeedViews addObject:self];
    for (UIView *bg in @[self.bottomBlackView ?: NSNull.null, self.bottomBackGroundView ?: NSNull.null,
                         self.foldableBottomTextBackgroundView ?: NSNull.null]) {
        if ([bg isKindOfClass:UIView.class]) DYEnhanceClearBackground(bg, DYEnhPlaybackOverlayActive());
    }
}
%end
%end
%group DYEnhBoxHooks
%hook AFDRoundRectangleBoxView
- (void)layoutSubviews { %orig; DYEnhPureSyncControl(self); }
- (void)didMoveToWindow { %orig; DYEnhPureSyncControl(self); }
%end
%end

%group DYEnhProgressUnderlineFeedHooks
%hook AWEDProgressFeedContainer
- (UIView *)progressSliderUnderView {
    UIView *view = %orig;
    if (gDYEnhUnderlineFeeds) [gDYEnhUnderlineFeeds addObject:self];
    if (view) {
        if (gDYEnhUnderlineViews) [gDYEnhUnderlineViews addObject:view];
        DYEnhanceFade(view, DYEnhanceVideoFullscreenOn() ? 0 : 1, CGSizeZero);
    }
    return view;
}
%end
%end
%group DYEnhProgressUnderlineStateHooks
%hook AWEDProgressStateChangeContainer
- (void)updateProgressSliderUnderView {
    if (gDYEnhUnderlineStates) [gDYEnhUnderlineStates addObject:self];
    %orig;
    if (DYEnhanceVideoFullscreenOn()) [self progressSliderUnderView].hidden = YES;
}
%end
%end

%group DYEnhTabBarHooks
%hook AWENormalModeTabBar
- (void)layoutSubviews { %orig; DYEnhApplyTabBarBackdrop(self); }
%end
%end

%group DYEnhCommentBarHooks
%hook AWECommentInputBackgroundView
- (void)didMoveToWindow { %orig; DYEnhApplyDetailBarTransparency(self); }
- (void)layoutSubviews { %orig; DYEnhApplyDetailBarTransparency(self); }
%end
%end

%group DYEnhDetailBarFillHooks
%hook AWEAwemeDetailBottomBarCoordinator
- (void)updateBottomBarBackgroundViewWithBottomBarView:(UIView *)bottomBarView {
    %orig;
    if (!gDYEnhBarBgViews) gDYEnhBarBgViews = [NSHashTable weakObjectsHashTable];
    UIView *backgroundView = self.bottomBarBackgroundView;
    if (backgroundView) [gDYEnhBarBgViews addObject:backgroundView];
    DYEnhApplyBarBackground(backgroundView, DYEnhanceVideoFullscreenOn());
}
%end
%end

%group DYEnhLandscapeEntryHooks
%hook AWEPlayInteractionLandscapeFeedController
- (void)viewDidLayoutSubviews {
    %orig;
    DYEnhScheduleLandscapeEntrySync(self.landscapeEntryView);
}
- (void)updateLandscapeFeedEntryView:(id)arg1 {
    %orig(arg1);
    DYEnhScheduleLandscapeEntrySync(self.landscapeEntryView);
}
- (void)realUpdateEntryLayoutIfNeededAnimated:(BOOL)animated forbidVideoMoveUp:(BOOL)forbidVideoMoveUp forceUpdate:(BOOL)forceUpdate {
    %orig(animated, forbidVideoMoveUp, forceUpdate);
    DYEnhScheduleLandscapeEntrySync(self.landscapeEntryView);
}
%end
%end

%group DYEnhQuickReplayHooks
%hook AWEIMFeedVideoQuickReplayInputViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *view = self.viewIfLoaded;
    if (!view) return;
    if (!gDYEnhReplayViews) gDYEnhReplayViews = [NSHashTable weakObjectsHashTable];
    [gDYEnhReplayViews addObject:view];
    DYEnhApplyBarBackground(view, DYEnhanceVideoFullscreenOn());
}
%end
%end

%ctor {
    gDYEnhStretchedTables = [NSHashTable weakObjectsHashTable];
    gDYEnhPurePages = [NSHashTable weakObjectsHashTable];
    gDYEnhSpeedViews = [NSHashTable weakObjectsHashTable];
    gDYEnhPureControls = [NSHashTable weakObjectsHashTable];
    gDYEnhPureProgressViews = [NSHashTable weakObjectsHashTable];
    gDYEnhUnderlineFeeds = [NSHashTable weakObjectsHashTable];
    gDYEnhUnderlineViews = [NSHashTable weakObjectsHashTable];
    gDYEnhUnderlineStates = [NSHashTable weakObjectsHashTable];
    gDYEnhPureUnderlines = [NSMapTable weakToWeakObjectsMapTable];
    gDYEnhLiveContainers = [NSHashTable weakObjectsHashTable];
    gDYEnhCommentBars = [NSHashTable weakObjectsHashTable];
    gDYEnhBarBgViews = [NSHashTable weakObjectsHashTable];
    gDYEnhReplayViews = [NSHashTable weakObjectsHashTable];
    %init(DYEnhGlobal);
    if (NSClassFromString(@"AWEFeedDataSafeTableView")) %init(DYEnhFeedHooks);
    if (NSClassFromString(@"AWEAwemeDetailTableViewController")) %init(DYEnhDetailHooks);
    if (NSClassFromString(@"AWEDetailFeedListContainer")) %init(DYEnhDetailListHooks);
    if (NSClassFromString(@"AWELivePostWorkLiveCardLayoutDataLayer")) %init(DYEnhLiveCardHook);
    if (NSClassFromString(@"AWELivePreStream4LayerContainerView")) %init(DYEnhLiveChromeHooks);
    if (NSClassFromString(@"AWEDPlayerViewController_Merge")) %init(DYEnhMergeHooks);
    if (NSClassFromString(@"AWEPlayVideoViewController")) %init(DYEnhPlayerBackdropHooks);
    if (NSClassFromString(@"AFDPureModePageContainerViewController")) %init(DYEnhPurePageHooks);
    if (NSClassFromString(@"AFDFastSpeedView")) %init(DYEnhSpeedHooks);
    if (NSClassFromString(@"AFDRoundRectangleBoxView")) %init(DYEnhBoxHooks);
    if (NSClassFromString(@"AWEDProgressFeedContainer")) %init(DYEnhProgressUnderlineFeedHooks);
    if (NSClassFromString(@"AWEDProgressStateChangeContainer")) %init(DYEnhProgressUnderlineStateHooks);
    if (NSClassFromString(@"AWENormalModeTabBar")) %init(DYEnhTabBarHooks);
    if (NSClassFromString(@"AWECommentInputBackgroundView")) %init(DYEnhCommentBarHooks);
    if (class_getInstanceMethod(NSClassFromString(@"AWEAwemeDetailBottomBarCoordinator"),
                                @selector(updateBottomBarBackgroundViewWithBottomBarView:))
        && class_getInstanceMethod(NSClassFromString(@"AWEAwemeDetailBottomBarCoordinator"),
                                   @selector(bottomBarBackgroundView))) {
        %init(DYEnhDetailBarFillHooks);
    }
    if (NSClassFromString(@"AWEIMFeedVideoQuickReplayInputViewController")) %init(DYEnhQuickReplayHooks);
    if (NSClassFromString(@"AWEPlayInteractionLandscapeFeedController") && NSClassFromString(@"AWELandscapeFeedEntryView")) {
        %init(DYEnhLandscapeEntryHooks);
    }
}

void DYEnhancementsRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhancementsRefresh(); });
        return;
    }
    DYEnhancePlaybackOverlayRefresh();
    DYEnhanceProgressUnderlineRefresh();
    DYEnhanceTabBarBackdropRefresh();
    DYEnhanceDetailBarsRefresh();
    DYEnhanceProgressAlwaysVisibleRefresh();
    DYEnhanceProgressPlayedOnlyRefresh();
    DYEnhanceProgressTimeRefresh();
    if (!DYEnhanceVideoFullscreenOn()) DYEnhanceVideoRestore();
}
