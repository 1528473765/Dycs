#import "DYLiveLiquidPillView.h"

@interface DYLiveLiquidPillView ()
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, strong) UIView *plainBackground;
@property (nonatomic, strong) UIView *dotView;
@property (nonatomic, strong) UILabel *textLabel;
@property (nonatomic, assign) CGPoint panStartCenter;
@end

@implementation DYLiveLiquidPillView

- (instancetype)initWithStyle:(DYLiquidPillStyle)style {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _style = style;
        [self setupSubviews];
        [self applyStyle];
    }
    return self;
}

- (void)setupSubviews {
    const CGFloat radius = 17.0;
    self.layer.cornerRadius = radius;
    self.layer.masksToBounds = NO;
    self.clipsToBounds = NO;

    _glassView = [[UIVisualEffectView alloc] initWithEffect:nil];
    _glassView.layer.cornerRadius = radius;
    _glassView.clipsToBounds = YES;
    _glassView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_glassView];

    _plainBackground = [[UIView alloc] init];
    _plainBackground.layer.cornerRadius = radius;
    _plainBackground.clipsToBounds = YES;
    _plainBackground.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_plainBackground];

    _dotView = [[UIView alloc] init];
    _dotView.backgroundColor = [UIColor colorWithRed:0.19 green:0.82 blue:0.36 alpha:1.0];
    _dotView.layer.cornerRadius = 3.5;
    _dotView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_dotView];

    _textLabel = [[UILabel alloc] init];
    _textLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    _textLabel.textColor = UIColor.whiteColor;
    _textLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_textLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_glassView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_glassView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_glassView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_glassView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

        [_plainBackground.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_plainBackground.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_plainBackground.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_plainBackground.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

        [_dotView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12.0],
        [_dotView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_dotView.widthAnchor constraintEqualToConstant:6.0],
        [_dotView.heightAnchor constraintEqualToConstant:6.0],

        [_textLabel.leadingAnchor constraintEqualToAnchor:_dotView.trailingAnchor constant:6.0],
        [_textLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12.0],
        [_textLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];
}

- (void)setDotColor:(UIColor *)dotColor {
    _dotColor = dotColor;
    if (dotColor) _dotView.backgroundColor = dotColor;
}

- (void)applyStyle {
    BOOL clear = (self.style == DYLiquidPillStyleClear);

    if (clear) {
        // Clear liquid: no blur / no fill, text stays readable with a shadow.
        _glassView.effect = nil;
        _glassView.hidden = YES;
        _plainBackground.hidden = NO;
        _plainBackground.backgroundColor = [UIColor clearColor];
        self.layer.borderWidth = 0.0;
        self.layer.borderColor = nil;
        self.layer.shadowOpacity = 0.0;
        _textLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.6];
        _textLabel.shadowOffset = CGSizeMake(0, 1);
    } else {
        // Standard liquid: system regular blur with a dark frosted tint,
        // a faint light rim and a soft drop shadow, matching the reference pill.
        UIBlurEffectStyle style = UIBlurEffectStyleRegular;
        if (@available(iOS 13.0, *)) style = UIBlurEffectStyleSystemChromeMaterial;
        _glassView.effect = [UIBlurEffect effectWithStyle:style];
        _glassView.hidden = NO;
        _plainBackground.hidden = NO;
        _plainBackground.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.22];
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        self.layer.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.30].CGColor;
        self.layer.shadowOpacity = 0.30;
        self.layer.shadowRadius = 8.0;
        self.layer.shadowOffset = CGSizeMake(0, 2);
        _textLabel.shadowColor = nil;
        _textLabel.shadowOffset = CGSizeZero;
    }
}

- (void)setText:(NSString *)text {
    _textLabel.text = text;
    [self setNeedsLayout];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (!self.isDraggable) return;
    UIView *host = self.superview;
    if (!host) return;

    CGPoint translation = [pan translationInView:host];
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.panStartCenter = self.center;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        self.center = CGPointMake(self.panStartCenter.x + translation.x,
                                  self.panStartCenter.y + translation.y);
    } else if (pan.state == UIGestureRecognizerStateEnded ||
               pan.state == UIGestureRecognizerStateCancelled) {
        if (self.onMoved) self.onMoved(self.center);
    }
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize labelSize = [self.textLabel sizeThatFits:CGSizeMake(size.width, CGFLOAT_MAX)];
    CGFloat width = 12.0 + 6.0 + 6.0 + ceil(labelSize.width) + 12.0;
    CGFloat height = MAX(32.0, ceil(labelSize.height) + 14.0);
    return CGSizeMake(width, height);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize fit = [self sizeThatFits:self.bounds.size];
    if (self.bounds.size.width < fit.width || self.bounds.size.height < fit.height) {
        self.bounds = CGRectMake(0, 0, fit.width, fit.height);
    }
}

@end
