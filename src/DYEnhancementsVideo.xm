// 视频全屏（移植自 DYKiller）：撑高视频表、重钉视频容器、HUD 限高、底栏背景透明与清屏背景让位。
#import "DYEnhancementsInternal.h"
#import "DYEnhancementsDouyin.h"
#import <objc/runtime.h>
#import <math.h>

static const CGFloat kDYEnhGeometryTolerance = 0.5;
static const CGFloat kDYEnhMinFullscreenAspect = 1.70;
static const long long kDYEnhAwemeTypeImage = 68;
static char kDYEnhOriginalHeightKey;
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
static CGRect DYEnhVideoTargetFrame(UIView *view) {
    if (!DYEnhanceVideoFullscreenOn()) return CGRectNull;
    UIWindow *window = view.window;
    if (window && window.windowLevel != UIWindowLevelNormal) return CGRectNull;
    UIView *parent = view.superview;
    CGFloat width = CGRectGetWidth(parent.bounds), height = CGRectGetHeight(parent.bounds);
    if (width <= 0 || height <= 0) return CGRectNull;
    if (DYEnhMergeCanCoverScreen((AWEDPlayerViewController_Merge *)view.nextResponder)) {
        CGFloat full = DYEnhFullCellHeight(view);
        if (full > height) height = full;
    }
    return CGRectMake(0, 0, width, height);
}

#pragma mark - 视频表撑高与 HUD 限高

static NSNumber *DYEnhOriginalHeight(UITableView *table) {
    return objc_getAssociatedObject(table, &kDYEnhOriginalHeightKey);
}
static CGRect DYEnhTableAdjustFrame(UITableView *table, CGRect frame) {
    if (!DYEnhanceVideoFullscreenOn()) {
        objc_setAssociatedObject(table, &kDYEnhOriginalHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return CGRectNull;
    }
    CGFloat target = CGRectGetHeight(table.superview ? table.superview.bounds : table.bounds);
    CGFloat current = CGRectGetHeight(frame);
    if (!isfinite(target) || !isfinite(current) || target <= 0
        || current >= target - kDYEnhGeometryTolerance || current < target * 0.5) return CGRectNull;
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
static UIView *DYEnhTableForView(UIView *view) {
    Class cls = NSClassFromString(@"AWEFeedDataSafeTableView");
    if (!cls) return nil;
    UIView *ancestor = view.superview;
    for (NSUInteger i = 0; ancestor && i < 8; i++, ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:cls]) return ancestor;
    }
    return nil;
}
static CGRect DYEnhHUDAdjustFrame(UIView *view, CGRect frame) {
    if (!DYEnhanceVideoFullscreenOn()) return CGRectNull;
    UIView *table = DYEnhTableForView(view);
    NSNumber *original = DYEnhOriginalHeight((UITableView *)table);
    if (!table || !original) return CGRectNull;
    CGFloat pinned = original.doubleValue;
    if (CGRectGetHeight(frame) <= pinned + kDYEnhGeometryTolerance) return CGRectNull;
    frame.size.height = pinned;
    return frame;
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
}

#pragma mark - 全局布局钩子

static CGRect DYEnhAdjustSetFrame(UIView *view, CGRect frame) {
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
    if (original <= 0) return;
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
    NSNumber *original = DYEnhOriginalHeight(table);
    if (!original || !isfinite(nativeHeight) || !isfinite(target) || nativeHeight <= 0
        || target <= original.doubleValue + kDYEnhGeometryTolerance) return nativeHeight;
    if (fabs(nativeHeight - original.doubleValue) > kDYEnhGeometryTolerance
        && fabs(nativeHeight - target) > kDYEnhGeometryTolerance) return nativeHeight;
    return target;
}
- (double)cellHeightAtIndex:(long long)index {
    if (!DYEnhanceVideoFullscreenOn()) return %orig;
    DYEnhPrepareTableForController(self, self.tableView);
    return %orig;
}
- (double)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!DYEnhanceVideoFullscreenOn()) return %orig;
    DYEnhPrepareTableForController(self, table);
    double nativeHeight = %orig, target = CGRectGetHeight(table.bounds);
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
    %init(DYEnhGlobal);
    if (NSClassFromString(@"AWEFeedDataSafeTableView")) %init(DYEnhFeedHooks);
    if (NSClassFromString(@"AWEAwemeDetailTableViewController")) %init(DYEnhDetailHooks);
    if (NSClassFromString(@"AWEDetailFeedListContainer")) %init(DYEnhDetailListHooks);
    if (NSClassFromString(@"AWELivePostWorkLiveCardLayoutDataLayer")) %init(DYEnhLiveCardHook);
    if (NSClassFromString(@"AWEDPlayerViewController_Merge")) %init(DYEnhMergeHooks);
    if (NSClassFromString(@"AWEPlayVideoViewController")) %init(DYEnhPlayerBackdropHooks);
    if (NSClassFromString(@"AFDPureModePageContainerViewController")) %init(DYEnhPurePageHooks);
    if (NSClassFromString(@"AFDFastSpeedView")) %init(DYEnhSpeedHooks);
    if (NSClassFromString(@"AFDRoundRectangleBoxView")) %init(DYEnhBoxHooks);
    if (NSClassFromString(@"AWEDProgressFeedContainer")) %init(DYEnhProgressUnderlineFeedHooks);
    if (NSClassFromString(@"AWEDProgressStateChangeContainer")) %init(DYEnhProgressUnderlineStateHooks);
    if (NSClassFromString(@"AWENormalModeTabBar")) %init(DYEnhTabBarHooks);
}

void DYEnhancementsRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DYEnhancementsRefresh(); });
        return;
    }
    DYEnhancePlaybackOverlayRefresh();
    DYEnhanceProgressUnderlineRefresh();
    DYEnhanceTabBarBackdropRefresh();
    DYEnhanceProgressAlwaysVisibleRefresh();
    DYEnhanceProgressPlayedOnlyRefresh();
    DYEnhanceProgressTimeRefresh();
    if (!DYEnhanceVideoFullscreenOn()) DYEnhanceVideoRestore();
}
