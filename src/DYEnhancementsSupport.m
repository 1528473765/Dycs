// 可复位视图调整：用透明 mask / 关联对象记录基线，避免覆盖抖音原生状态。
#import "DYEnhancementsInternal.h"
#import <objc/runtime.h>
#import <math.h>

static char kDYEnhBackgroundKey;
static char kDYEnhBaseTransformKey;
static char kDYEnhAppliedTransformKey;
static char kDYEnhFadeMaskKey;

static BOOL DYEnhTransformEqual(CGAffineTransform a, CGAffineTransform b) {
    return fabs(a.a - b.a) < .0005 && fabs(a.b - b.b) < .0005
        && fabs(a.c - b.c) < .0005 && fabs(a.d - b.d) < .0005
        && fabs(a.tx - b.tx) < .05 && fabs(a.ty - b.ty) < .05;
}
void DYEnhanceSetTransform(UIView *view, CGAffineTransform delta) {
    if (!view) return;
    NSValue *applied = objc_getAssociatedObject(view, &kDYEnhAppliedTransformKey);
    NSValue *base = objc_getAssociatedObject(view, &kDYEnhBaseTransformKey);
    CGAffineTransform current = view.transform;
    CGAffineTransform original = current;
    if (applied && base && DYEnhTransformEqual(current, applied.CGAffineTransformValue))
        original = base.CGAffineTransformValue;
    if (DYEnhTransformEqual(delta, CGAffineTransformIdentity)) {
        if (applied && base) view.transform = original;
        objc_setAssociatedObject(view, &kDYEnhBaseTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDYEnhAppliedTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CGAffineTransform target = CGAffineTransformConcat(original, delta);
    if (!DYEnhTransformEqual(current, target)) view.transform = target;
    objc_setAssociatedObject(view, &kDYEnhBaseTransformKey,
        [NSValue valueWithCGAffineTransform:original], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kDYEnhAppliedTransformKey,
        [NSValue valueWithCGAffineTransform:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
void DYEnhanceFade(UIView *view, CGFloat factor, CGSize outset) {
    if (!view) return;
    factor = MIN(1.0, MAX(0.0, factor));
    CALayer *mask = objc_getAssociatedObject(view, &kDYEnhFadeMaskKey);
    BOOL owned = mask && view.layer.mask == mask;
    if (factor >= .9999) {
        if (owned) view.layer.mask = nil;
        objc_setAssociatedObject(view, &kDYEnhFadeMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (view.layer.mask && !owned) return;
    if (!mask) {
        mask = [CALayer layer];
        objc_setAssociatedObject(view, &kDYEnhFadeMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = CGRectInset(view.bounds, -outset.width, -outset.height);
    mask.backgroundColor = [UIColor colorWithWhite:1.0 alpha:factor].CGColor;
    if (!owned) view.layer.mask = mask;
    [CATransaction commit];
}
void DYEnhanceClearBackground(UIView *view, BOOL clear) {
    if (!view) return;
    id original = objc_getAssociatedObject(view, &kDYEnhBackgroundKey);
    BOOL isClear = [view.backgroundColor isEqual:UIColor.clearColor];
    if (clear) {
        if (!original || !isClear) {
            objc_setAssociatedObject(view, &kDYEnhBackgroundKey,
                view.backgroundColor ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!isClear) view.backgroundColor = UIColor.clearColor;
    } else if (original) {
        if (isClear) view.backgroundColor = original == NSNull.null ? nil : original;
        objc_setAssociatedObject(view, &kDYEnhBackgroundKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
