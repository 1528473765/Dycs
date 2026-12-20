#import "DYVideoBadge.h"
#import <math.h>

// Metrics match the reference badge: 14pt tall, resolution text at 10pt and
// frame-rate text at 9pt (semibold), each segment is the text width rounded
// up plus 9pt of total horizontal padding, 2.2pt corner radius and a 1pt
// white outline.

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
    NSString *cacheKey = [NSString stringWithFormat:@"%@/%@/#%02X%02X%02X%02X",
                          resolutionName ?: @"", frameRateText ?: @"",
                          (unsigned)lround(red * 255), (unsigned)lround(green * 255),
                          (unsigned)lround(blue * 255), (unsigned)lround(alpha * 255)];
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
            [[UIColor colorWithRed:red green:green blue:blue alpha:alpha] setFill];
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
            [resolutionName drawInRect:CGRectMake(segment.origin.x,
                                                  (height - textHeight) / 2.0,
                                                  segment.size.width, textHeight)
                        withAttributes:@{NSFontAttributeName: resolutionFont,
                                         NSForegroundColorAttributeName: [UIColor colorWithRed:red green:green blue:blue alpha:alpha],
                                         NSParagraphStyleAttributeName: centered}];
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
                                    NSForegroundColorAttributeName: [UIColor colorWithRed:red green:green blue:blue alpha:alpha],
                                    NSParagraphStyleAttributeName: centered}];
    }

    CGContextSetStrokeColorWithColor(context, [UIColor colorWithRed:red green:green blue:blue alpha:alpha].CGColor);
    CGContextSetLineWidth(context, 1.0);
    UIBezierPath *border = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5)
                                                      cornerRadius:cornerRadius];
    [border stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) cache[cacheKey] = image;
    return image;
}
