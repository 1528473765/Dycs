#import "DYVideoBadge.h"
#import <math.h>

// Metrics match the reference badge: 14pt tall, resolution text at 10pt and
// frame-rate text at 9pt (semibold), each segment is the text width rounded
// up plus 9pt of total horizontal padding, 2.2pt corner radius and a 1pt
// white outline.
UIImage *DYVideoBadgeImage(NSString *resolutionName, NSString *frameRateText) {
    if (resolutionName.length == 0 && frameRateText.length == 0) return nil;

    static NSMutableDictionary<NSString *, UIImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    NSString *cacheKey = [NSString stringWithFormat:@"%@/%@",
                          resolutionName ?: @"", frameRateText ?: @""];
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

    if (resolutionName.length) {
        CGRect segment = CGRectMake(0, 0, resolutionWidth, height);
        [UIColor.whiteColor setFill];
        UIRectFill(segment);
        CGFloat textHeight = ceil(resolutionFont.lineHeight);
        [resolutionName drawInRect:CGRectMake(segment.origin.x,
                                              (height - textHeight) / 2.0,
                                              segment.size.width, textHeight)
                    withAttributes:@{NSFontAttributeName: resolutionFont,
                                     NSForegroundColorAttributeName: UIColor.blackColor,
                                     NSParagraphStyleAttributeName: centered}];
    }
    if (frameRateText.length) {
        CGRect segment = CGRectMake(resolutionWidth, 0, frameRateWidth, height);
        [UIColor.blackColor setFill];
        UIRectFill(segment);
        CGFloat textHeight = ceil(frameRateFont.lineHeight);
        [frameRateText drawInRect:CGRectMake(segment.origin.x,
                                             (height - textHeight) / 2.0,
                                             segment.size.width, textHeight)
                   withAttributes:@{NSFontAttributeName: frameRateFont,
                                    NSForegroundColorAttributeName: UIColor.whiteColor,
                                    NSParagraphStyleAttributeName: centered}];
    }

    CGContextSetStrokeColorWithColor(context, UIColor.whiteColor.CGColor);
    CGContextSetLineWidth(context, 1.0);
    UIBezierPath *border = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5)
                                                      cornerRadius:cornerRadius];
    [border stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) cache[cacheKey] = image;
    return image;
}
