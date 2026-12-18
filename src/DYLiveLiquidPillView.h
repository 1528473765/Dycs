#import <UIKit/UIKit.h>

/// Display mode for the live floating pill, matching the settings segment:
/// 0 = off, 1 = standard liquid glass, 2 = clear (transparent) liquid.
typedef NS_ENUM(NSInteger, DYLiquidPillStyle) {
    DYLiquidPillStyleOff = 0,
    DYLiquidPillStyleStandard = 1,
    DYLiquidPillStyleClear = 2,
};

NS_ASSUME_NONNULL_BEGIN

/// A small rounded liquid-glass pill shown on top of the live room / live
/// preview page. Ported from the standalone DILiveLiquidInfoPillView design:
/// a background glass view, an optional leading dot and a text label.
@interface DYLiveLiquidPillView : UIView

@property (nonatomic, assign) DYLiquidPillStyle style;
@property (nonatomic, readonly) UILabel *textLabel;
@property (nonatomic, readonly) UIView *dotView;
/// When YES the pill can be dragged; position is reported back through the
/// move block. Disabled by default to match the preview-page pills.
@property (nonatomic, assign, getter=isDraggable) BOOL draggable;
/// Leading dot color. Viewer pill uses green, duration pill uses red.
@property (nonatomic, strong) UIColor *dotColor;
@property (nonatomic, copy, nullable) void (^onMoved)(CGPoint center);

- (instancetype)initWithStyle:(DYLiquidPillStyle)style;
- (void)setText:(NSString *)text;
/// Re-apply background / label colors after the style or app theme changes.
- (void)applyStyle;

@end

NS_ASSUME_NONNULL_END
