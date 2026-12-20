#import "DYVideoBadge.h"
#import <math.h>

// Metrics match the reference badge: 14pt tall, resolution text at 10pt and
// frame-rate text at 9pt (semibold), each segment is the text width rounded
// up plus 9pt of total horizontal padding, 2.2pt corner radius and a 1pt
// white outline.

// Hand-drawn vector glyphs for the single-segment badge, like the reference
// plugin's standalone resolution badge. Each glyph is stroked on a 4x6 grid.
static void DYStrokeGlyph(NSString *text, CGRect segment, UIColor *color) {
    const CGFloat glyphW = 4.0, glyphH = 6.0, spacing = 1.6;
    CGFloat totalW = text.length * glyphW + (text.length - 1) * spacing;
    CGFloat originX = segment.origin.x + (segment.size.width - totalW) / 2.0;
    CGFloat originY = segment.origin.y + (segment.size.height - glyphH) / 2.0;
    [color setStroke];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        CGFloat x = originX + i * (glyphW + spacing);
        CGFloat y = originY;
        UIBezierPath *path = [UIBezierPath bezierPath];
        path.lineWidth = 1.35;
        path.lineCapStyle = kCGLineCapRound;
        path.lineJoinStyle = kCGLineJoinRound;
        #define P(px, py) CGPointMake(x + (px), y + (py))
        switch (c) {
            case '0':
                [path moveToPoint:P(1.2, 0)]; [path addLineToPoint:P(2.8, 0)];
                [path addQuadCurveToPoint:P(4, 1.2) controlPoint:P(4, 0)];
                [path addLineToPoint:P(4, 4.8)];
                [path addQuadCurveToPoint:P(2.8, 6) controlPoint:P(4, 6)];
                [path addLineToPoint:P(1.2, 6)];
                [path addQuadCurveToPoint:P(0, 4.8) controlPoint:P(0, 6)];
                [path addLineToPoint:P(0, 1.2)];
                [path addQuadCurveToPoint:P(1.2, 0) controlPoint:P(0, 0)];
                break;
            case '1':
                [path moveToPoint:P(1.2, 1.2)]; [path addLineToPoint:P(2.6, 0)];
                [path addLineToPoint:P(2.6, 6)];
                break;
            case '2':
                [path moveToPoint:P(0.4, 1.4)];
                [path addQuadCurveToPoint:P(2, 0) controlPoint:P(0.6, 0)];
                [path addQuadCurveToPoint:P(3.8, 1.6) controlPoint:P(3.6, 0.1)];
                [path addLineToPoint:P(0.2, 5.8)]; [path addLineToPoint:P(4, 5.8)];
                break;
            case '3':
                [path moveToPoint:P(0.4, 0.6)]; [path addLineToPoint:P(3.2, 0.2)];
                [path addQuadCurveToPoint:P(3.4, 2.8) controlPoint:P(4.2, 1.2)];
                [path addLineToPoint:P(1.6, 3)];
                [path moveToPoint:P(1.6, 3)];
                [path addQuadCurveToPoint:P(3.6, 5.6) controlPoint:P(4.4, 4)];
                [path addQuadCurveToPoint:P(0.4, 5.4) controlPoint:P(2, 6.2)];
                break;
            case '4':
                [path moveToPoint:P(3, 6)]; [path addLineToPoint:P(3, 0)];
                [path addLineToPoint:P(0.2, 4)]; [path addLineToPoint:P(4, 4)];
                break;
            case '5':
                [path moveToPoint:P(3.8, 0.2)]; [path addLineToPoint:P(0.4, 0.2)];
                [path addLineToPoint:P(0.4, 2.6)]; [path addLineToPoint:P(2.6, 2.6)];
                [path addQuadCurveToPoint:P(3.4, 5.4) controlPoint:P(4.2, 3.4)];
                [path addQuadCurveToPoint:P(0.4, 5.4) controlPoint:P(1.8, 6.2)];
                break;
            case '6':
                [path moveToPoint:P(3.6, 0.8)];
                [path addQuadCurveToPoint:P(0.4, 3) controlPoint:P(1.2, 0.4)];
                [path addQuadCurveToPoint:P(2, 6) controlPoint:P(0, 5.2)];
                [path addQuadCurveToPoint:P(3.8, 4.4) controlPoint:P(3.8, 6)];
                [path addQuadCurveToPoint:P(0.6, 3.2) controlPoint:P(3.6, 2.8)];
                break;
            case '7':
                [path moveToPoint:P(0.2, 0.2)]; [path addLineToPoint:P(4, 0.2)];
                [path addLineToPoint:P(1.8, 6)];
                break;
            case '8':
                [path moveToPoint:P(2, 0)];
                [path addQuadCurveToPoint:P(3.6, 1.5) controlPoint:P(3.8, 0.2)];
                [path addQuadCurveToPoint:P(2, 3) controlPoint:P(3.2, 2.8)];
                [path addQuadCurveToPoint:P(0.4, 1.5) controlPoint:P(0.8, 2.8)];
                [path addQuadCurveToPoint:P(2, 0) controlPoint:P(0.2, 0.2)];
                [path moveToPoint:P(2, 3)];
                [path addQuadCurveToPoint:P(4, 4.6) controlPoint:P(3.8, 3.2)];
                [path addQuadCurveToPoint:P(2, 6) controlPoint:P(3.8, 6)];
                [path addQuadCurveToPoint:P(0, 4.6) controlPoint:P(0.2, 6)];
                [path addQuadCurveToPoint:P(2, 3) controlPoint:P(0.2, 3.2)];
                break;
            case '9':
                [path moveToPoint:P(0.4, 5.2)];
                [path addQuadCurveToPoint:P(3.6, 3) controlPoint:P(2.8, 5.6)];
                [path addQuadCurveToPoint:P(2, 0) controlPoint:P(4, 0.8)];
                [path addQuadCurveToPoint:P(0.2, 1.6) controlPoint:P(0.2, 0)];
                [path addQuadCurveToPoint:P(3.4, 2.8) controlPoint:P(0.4, 3.2)];
                break;
            case 'K':
                [path moveToPoint:P(0.4, 0)]; [path addLineToPoint:P(0.4, 6)];
                [path moveToPoint:P(3.8, 0)]; [path addLineToPoint:P(0.6, 3.2)];
                [path moveToPoint:P(1.6, 2.4)]; [path addLineToPoint:P(4, 6)];
                break;
            case 'P':
                [path moveToPoint:P(0.4, 6)]; [path addLineToPoint:P(0.4, 0)];
                [path addLineToPoint:P(2.6, 0)];
                [path addQuadCurveToPoint:P(2.6, 3) controlPoint:P(4.2, 0.6)];
                [path addLineToPoint:P(0.4, 3)];
                break;
            default:
                break;
        }
        #undef P
        [path stroke];
    }
}

UIImage *DYVideoBadgeImage(NSString *resolutionName, NSString *frameRateText, UIColor *tintColor) {
    if (resolutionName.length == 0 && frameRateText.length == 0) return nil;

    static NSMutableDictionary<NSString *, UIImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    CGFloat red = 1, green = 1, blue = 1, alpha = 1;
    if (![tintColor getRed:&red green:&green blue:&blue alpha:&alpha]) {
        red = green = blue = alpha = 1;
    }
    NSString *cacheKey = [NSString stringWithFormat:@"%@/%@/#%02X%02X%02X",
                          resolutionName ?: @"", frameRateText ?: @"",
                          (unsigned)lround(red * 255), (unsigned)lround(green * 255),
                          (unsigned)lround(blue * 255)];
    UIImage *cached = cache[cacheKey];
    if (cached) return cached;

    UIFont *resolutionFont = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
    UIFont *frameRateFont = [UIFont systemFontOfSize:9.0 weight:UIFontWeightSemibold];
    const CGFloat height = 14.0;
    const CGFloat segmentPadding = 9.0;
    const CGFloat cornerRadius = 2.2;

    CGFloat resolutionWidth = resolutionName.length
        ? ceil([resolutionName sizeWithAttributes:@{NSFontAttributeName: resolutionFont}].width) + segmentPadding
        : 0;
    CGFloat frameRateWidth = frameRateText.length
        ? ceil([frameRateText sizeWithAttributes:@{NSFontAttributeName: frameRateFont}].width) + segmentPadding
        : 0;
    CGSize size = CGSizeMake(resolutionWidth + frameRateWidth, height);

    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect bounds = CGRectMake(0, 0, size.width, size.height);
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:bounds
                                                       cornerRadius:cornerRadius];
    [outline addClip];

    NSMutableParagraphStyle *centered = [NSMutableParagraphStyle new];
    centered.alignment = NSTextAlignmentCenter;

    BOOL dualSegment = resolutionName.length && frameRateText.length;
    if (resolutionName.length) {
        CGRect segment = CGRectMake(0, 0, resolutionWidth, height);
        CGFloat textHeight = ceil(resolutionFont.lineHeight);
        if (dualSegment) {
            [[UIColor colorWithRed:red green:green blue:blue alpha:1.0] setFill];
            UIRectFill(segment);
            // Punch the resolution text out of the filled segment so the
            // video shows through the glyphs, matching the reference badge.
            CGContextSetBlendMode(context, kCGBlendModeDestinationOut);
            [resolutionName drawInRect:CGRectMake(segment.origin.x,
                                                  (height - textHeight) / 2.0,
                                                  segment.size.width, textHeight)
                        withAttributes:@{NSFontAttributeName: resolutionFont,
                                         NSForegroundColorAttributeName: UIColor.blackColor,
                                         NSParagraphStyleAttributeName: centered}];
            CGContextSetBlendMode(context, kCGBlendModeNormal);
        } else {
            // Single-segment badge (e.g. image posts with no frame rate):
            // fully transparent fill, tinted text and outline, like the
            // reference plugin's standalone resolution badge.
            (void)textHeight;
            DYStrokeGlyph(resolutionName, segment,
                          [UIColor colorWithRed:red green:green blue:blue alpha:1.0]);
        }
    }
    if (frameRateText.length) {
        CGRect segment = CGRectMake(resolutionWidth, 0, frameRateWidth, height);
        // Right segment stays transparent like the reference badge; only
        // the white frame-rate text and outline are drawn.
        CGFloat textHeight = ceil(frameRateFont.lineHeight);
        [frameRateText drawInRect:CGRectMake(segment.origin.x,
                                             (height - textHeight) / 2.0,
                                             segment.size.width, textHeight)
                   withAttributes:@{NSFontAttributeName: frameRateFont,
                                    NSForegroundColorAttributeName: [UIColor colorWithRed:red green:green blue:blue alpha:1.0],
                                    NSParagraphStyleAttributeName: centered}];
    }

    CGContextSetStrokeColorWithColor(context, [UIColor colorWithRed:red green:green blue:blue alpha:1.0].CGColor);
    CGContextSetLineWidth(context, 1.0);
    UIBezierPath *border = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5)
                                                      cornerRadius:cornerRadius];
    [border stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) cache[cacheKey] = image;
    return image;
}
