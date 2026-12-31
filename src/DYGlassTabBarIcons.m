// DYGlassTabBarIcons.m — 底栏图标 CoreGraphics 绘制、出图缓存与非透明区域扫描。

#import "DYGlassTabBarIcons.h"

#import <math.h>
#import <stdlib.h>
#import <objc/runtime.h>

static const CGFloat kDYGlassLineWidth = 1.75;

#pragma mark - SVG path 解析

typedef struct {
    const char *cursor;
} DYGlassPathScanner;

static void DYGlassSkipSeparators(DYGlassPathScanner *scanner) {
    while (*scanner->cursor == ' ' || *scanner->cursor == ',' || *scanner->cursor == '\t' ||
           *scanner->cursor == '\n' || *scanner->cursor == '\r') {
        scanner->cursor++;
    }
}

// strtod 自然处理紧凑写法：".65.65" 读到第二个点停下，"1-.84" 读到负号停下。
static BOOL DYGlassReadNumber(DYGlassPathScanner *scanner, CGFloat *value) {
    DYGlassSkipSeparators(scanner);
    char *end = NULL;
    double number = strtod(scanner->cursor, &end);
    if (end == scanner->cursor) return NO;
    scanner->cursor = end;
    *value = (CGFloat)number;
    return YES;
}

static BOOL DYGlassNextIsNumber(DYGlassPathScanner *scanner) {
    DYGlassSkipSeparators(scanner);
    char c = *scanner->cursor;
    return (c >= '0' && c <= '9') || c == '-' || c == '+' || c == '.';
}

// 端点参数化的圆弧转为三次贝塞尔（SVG 规范 F.6.5），每段不超过 90°。
static void DYGlassAddArc(CGMutablePathRef path, CGPoint from, CGFloat rx, CGFloat ry, CGFloat rotation,
                          BOOL largeArc, BOOL sweep, CGPoint to) {
    if (CGPointEqualToPoint(from, to)) return;
    rx = fabs(rx);
    ry = fabs(ry);
    if (rx == 0 || ry == 0) {
        CGPathAddLineToPoint(path, NULL, to.x, to.y);
        return;
    }
    CGFloat phi = rotation * M_PI / 180.0;
    CGFloat cosPhi = cos(phi), sinPhi = sin(phi);
    CGFloat dx = (from.x - to.x) / 2.0, dy = (from.y - to.y) / 2.0;
    CGFloat x1 = cosPhi * dx + sinPhi * dy;
    CGFloat y1 = -sinPhi * dx + cosPhi * dy;

    CGFloat lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
    if (lambda > 1) {
        rx *= sqrt(lambda);
        ry *= sqrt(lambda);
    }
    CGFloat numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
    CGFloat denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1;
    // 弦长恰为直径时分子可能是 -ε，钳到 0。
    CGFloat coefficient = denominator > 0 ? sqrt(fmax(0, numerator / denominator)) : 0;
    if (largeArc == sweep) coefficient = -coefficient;
    CGFloat cxPrime = coefficient * rx * y1 / ry;
    CGFloat cyPrime = -coefficient * ry * x1 / rx;
    CGFloat cx = cosPhi * cxPrime - sinPhi * cyPrime + (from.x + to.x) / 2.0;
    CGFloat cy = sinPhi * cxPrime + cosPhi * cyPrime + (from.y + to.y) / 2.0;

    CGFloat ux = (x1 - cxPrime) / rx, uy = (y1 - cyPrime) / ry;
    CGFloat vx = (-x1 - cxPrime) / rx, vy = (-y1 - cyPrime) / ry;
    CGFloat start = atan2(uy, ux);
    CGFloat delta = atan2(ux * vy - uy * vx, ux * vx + uy * vy);
    if (!sweep && delta > 0) delta -= 2 * M_PI;
    if (sweep && delta < 0) delta += 2 * M_PI;

    NSInteger segments = (NSInteger)ceil(fabs(delta) / (M_PI / 2.0) - 1e-9);
    if (segments < 1) segments = 1;
    CGFloat step = delta / segments;
    CGFloat handle = 4.0 / 3.0 * tan(step / 4.0);
    CGFloat angle = start;
    for (NSInteger i = 0; i < segments; i++) {
        CGFloat a1 = angle, a2 = angle + step;
        CGFloat c1x = cos(a1) - handle * sin(a1), c1y = sin(a1) + handle * cos(a1);
        CGFloat c2x = cos(a2) + handle * sin(a2), c2y = sin(a2) - handle * cos(a2);
        CGFloat ex = cos(a2), ey = sin(a2);
        CGPoint p1 = CGPointMake(cx + rx * (cosPhi * c1x) - ry * (sinPhi * c1y), cy + rx * (sinPhi * c1x) + ry * (cosPhi * c1y));
        CGPoint p2 = CGPointMake(cx + rx * (cosPhi * c2x) - ry * (sinPhi * c2y), cy + rx * (sinPhi * c2x) + ry * (cosPhi * c2y));
        CGPoint p3 = (i == segments - 1) ? to
            : CGPointMake(cx + rx * (cosPhi * ex) - ry * (sinPhi * ey), cy + rx * (sinPhi * ex) + ry * (cosPhi * ey));
        CGPathAddCurveToPoint(path, NULL, p1.x, p1.y, p2.x, p2.y, p3.x, p3.y);
        angle = a2;
    }
}

static CGPathRef DYGlassSVGPathCreate(const char *data) {
    if (!data) return NULL;
    CGMutablePathRef path = CGPathCreateMutable();
    DYGlassPathScanner scanner = { data };
    CGPoint current = CGPointZero, start = CGPointZero, lastControl = CGPointZero;
    char command = 0, previous = 0;

    while (1) {
        DYGlassSkipSeparators(&scanner);
        char c = *scanner.cursor;
        if (c == '\0') break;
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) {
            command = c;
            scanner.cursor++;
        } else if (!command || !DYGlassNextIsNumber(&scanner)) {
            CGPathRelease(path);
            return NULL;
        }
        BOOL relative = command >= 'a' && command <= 'z';
        char upper = relative ? (char)(command - 32) : command;
        CGFloat ox = relative ? current.x : 0, oy = relative ? current.y : 0;
        CGFloat v[7];

        switch (upper) {
            case 'Z':
                CGPathCloseSubpath(path);
                current = start;
                command = 0;                       // Z 不带参数，后面必须是新的命令字母
                break;
            case 'M':
                if (!DYGlassReadNumber(&scanner, &v[0]) || !DYGlassReadNumber(&scanner, &v[1])) goto fail;
                current = CGPointMake(ox + v[0], oy + v[1]);
                start = current;
                CGPathMoveToPoint(path, NULL, current.x, current.y);
                command = relative ? 'l' : 'L';     // 之后的坐标对是隐式 L
                break;
            case 'L':
                if (!DYGlassReadNumber(&scanner, &v[0]) || !DYGlassReadNumber(&scanner, &v[1])) goto fail;
                current = CGPointMake(ox + v[0], oy + v[1]);
                CGPathAddLineToPoint(path, NULL, current.x, current.y);
                break;
            case 'H':
                if (!DYGlassReadNumber(&scanner, &v[0])) goto fail;
                current.x = ox + v[0];
                CGPathAddLineToPoint(path, NULL, current.x, current.y);
                break;
            case 'V':
                if (!DYGlassReadNumber(&scanner, &v[0])) goto fail;
                current.y = oy + v[0];
                CGPathAddLineToPoint(path, NULL, current.x, current.y);
                break;
            case 'C':
                for (int i = 0; i < 6; i++) if (!DYGlassReadNumber(&scanner, &v[i])) goto fail;
                CGPathAddCurveToPoint(path, NULL, ox + v[0], oy + v[1], ox + v[2], oy + v[3], ox + v[4], oy + v[5]);
                lastControl = CGPointMake(ox + v[2], oy + v[3]);
                current = CGPointMake(ox + v[4], oy + v[5]);
                break;
            case 'S': {
                for (int i = 0; i < 4; i++) if (!DYGlassReadNumber(&scanner, &v[i])) goto fail;
                BOOL smooth = previous == 'C' || previous == 'S';
                CGPoint c1 = smooth ? CGPointMake(2 * current.x - lastControl.x, 2 * current.y - lastControl.y) : current;
                CGPathAddCurveToPoint(path, NULL, c1.x, c1.y, ox + v[0], oy + v[1], ox + v[2], oy + v[3]);
                lastControl = CGPointMake(ox + v[0], oy + v[1]);
                current = CGPointMake(ox + v[2], oy + v[3]);
                break;
            }
            case 'A': {
                for (int i = 0; i < 7; i++) if (!DYGlassReadNumber(&scanner, &v[i])) goto fail;
                CGPoint to = CGPointMake(ox + v[5], oy + v[6]);
                DYGlassAddArc(path, current, v[0], v[1], v[2], v[3] != 0, v[4] != 0, to);
                current = to;
                break;
            }
            default:
                goto fail;
        }
        previous = upper;
    }
    return path;

fail:
    CGPathRelease(path);
    return NULL;
}

#pragma mark - 绘制原语（24 单位坐标）

typedef NS_ENUM(NSInteger, DYGlassTabBarGlyph) {
    DYGlassTabBarGlyphHome = 0,
    DYGlassTabBarGlyphMall,
    DYGlassTabBarGlyphFriends,
    DYGlassTabBarGlyphMessage,
    DYGlassTabBarGlyphMe,
};

static void DYGlassDrawPath(CGContextRef context, const char *data, CGPathDrawingMode mode, CGFloat lineWidth) {
    CGPathRef path = DYGlassSVGPathCreate(data);
    if (!path) return;
    CGContextAddPath(context, path);
    CGContextSetLineWidth(context, lineWidth);
    CGContextDrawPath(context, mode);
    CGPathRelease(path);
}

static void DYGlassDrawCircle(CGContextRef context, CGFloat cx, CGFloat cy, CGFloat r, CGPathDrawingMode mode, CGFloat lineWidth) {
    CGContextAddEllipseInRect(context, CGRectMake(cx - r, cy - r, r * 2, r * 2));
    CGContextSetLineWidth(context, lineWidth);
    CGContextDrawPath(context, mode);
}

// 设计稿里 mask 的「黑」：Clear 混合把已画内容挖掉。
static void DYGlassBeginCut(CGContextRef context) {
    CGContextSetBlendMode(context, kCGBlendModeClear);
}

static void DYGlassEndCut(CGContextRef context) {
    CGContextSetBlendMode(context, kCGBlendModeNormal);
}

static void DYGlassBeginGlyph(CGContextRef context, CGRect rect, CGColorRef color) {
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, CGRectGetMinX(rect), CGRectGetMinY(rect));
    CGFloat scale = CGRectGetWidth(rect) / 24.0;
    CGContextScaleCTM(context, scale, scale);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    if (color) {
        CGContextSetFillColorWithColor(context, color);
        CGContextSetStrokeColorWithColor(context, color);
    }
}

#pragma mark - 路径（与设计稿一致）

static const char *const kDYGlassHouse = "M4.75 10.05 11.1 4.7a1.4 1.4 0 0 1 1.8 0l6.35 5.35a1.9 1.9 0 0 1 .68 1.45v6.1a2.25 2.25 0 0 1-2.25 2.25H6.32a2.25 2.25 0 0 1-2.25-2.25v-6.1a1.9 1.9 0 0 1 .68-1.45Z";
static const char *const kDYGlassArchDoor = "M9.9 19.85v-3.45a2.1 2.1 0 0 1 4.2 0v3.45";
static const char *const kDYGlassArchDoorCut = "M9.9 21.3v-4.9a2.1 2.1 0 0 1 4.2 0v4.9Z";
static const char *const kDYGlassBag = "M6.15 8.55h11.7a1 1 0 0 1 1 1.08l-.7 8.95a2.1 2.1 0 0 1-2.1 1.92H7.95a2.1 2.1 0 0 1-2.1-1.92l-.7-8.95a1 1 0 0 1 1-1.08Z";
static const char *const kDYGlassHandle = "M9.1 8.55V7.3a2.9 2.9 0 0 1 5.8 0v1.25";
static const char *const kDYGlassSmile = "M9.55 12.35a2.45 2.45 0 0 0 4.9 0";
static const char *const kDYGlassFrontBody = "M3.65 19.6c.5-3.15 2.85-5.3 5.75-5.3s5.25 2.15 5.75 5.3";
static const char *const kDYGlassFrontBodyFill = "M3.65 19.6c.5-3.15 2.85-5.3 5.75-5.3s5.25 2.15 5.75 5.3a.85.85 0 0 1-.84.98H4.49a.85.85 0 0 1-.84-.98Z";
static const char *const kDYGlassBackHead = "M14.85 5.79a2.7 2.7 0 1 1 0 4.42";
static const char *const kDYGlassBackBody = "M16.9 14.25c2.15.45 3.6 2.35 3.85 5.35";
static const char *const kDYGlassBackBodyFill = "M14.6 14.35c3.4-1.15 5.95.95 6.15 5.2a.85.85 0 0 1-.85.95h-5.3Z";
static const char *const kDYGlassBubble = "M12 4.4c4.5 0 8.15 3.1 8.15 6.95S16.5 18.3 12 18.3c-.95 0-1.86-.13-2.7-.38l-3.6 1.83a.5.5 0 0 1-.7-.58l.88-3.2C4.6 14.73 3.85 13.1 3.85 11.35 3.85 7.5 7.5 4.4 12 4.4Z";
static const char *const kDYGlassMeBody = "M4.9 19.75c.6-3.6 3.55-5.75 7.1-5.75s6.5 2.15 7.1 5.75";
static const char *const kDYGlassMeBodyFill = "M4.9 19.75c.6-3.6 3.55-5.75 7.1-5.75s6.5 2.15 7.1 5.75a.8.8 0 0 1-.79.93H5.69a.8.8 0 0 1-.79-.93Z";
static const char *const kDYGlassCamera = "M5.6 6.8h2.4l1.15-1.8a1.6 1.6 0 0 1 1.35-.75h3a1.6 1.6 0 0 1 1.35.75L16 6.8h2.4a2.85 2.85 0 0 1 2.85 2.85v7.25a2.85 2.85 0 0 1-2.85 2.85H5.6a2.85 2.85 0 0 1-2.85-2.85V9.65A2.85 2.85 0 0 1 5.6 6.8Z";

// 照相机镜头与闪光点：镜头半径 3.45，镜头环挖空到描边外沿，环内补回镜片。
static const CGFloat kDYGlassLensX = 12.0, kDYGlassLensY = 13.2, kDYGlassLensRadius = 3.45;
static const CGFloat kDYGlassFlashX = 17.75, kDYGlassFlashY = 9.75, kDYGlassFlashRadius = 1.0;
static const CGFloat kDYGlassMessageDotsY = 11.35;
static const CGFloat kDYGlassMessageDotsX[3] = { 8.45, 12.0, 15.55 };

#pragma mark - tab 图标

static void DYGlassDrawHome(CGContextRef context, BOOL filled) {
    if (filled) {
        DYGlassDrawPath(context, kDYGlassHouse, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassBeginCut(context);
        DYGlassDrawPath(context, kDYGlassArchDoorCut, kCGPathFill, 0);
        DYGlassEndCut(context);
    } else {
        DYGlassDrawPath(context, kDYGlassHouse, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassArchDoor, kCGPathStroke, kDYGlassLineWidth);
    }
}

static void DYGlassDrawMall(CGContextRef context, BOOL filled) {
    if (filled) {
        DYGlassDrawPath(context, kDYGlassBag, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassHandle, kCGPathStroke, kDYGlassLineWidth);
        DYGlassBeginCut(context);
        DYGlassDrawPath(context, kDYGlassSmile, kCGPathStroke, kDYGlassLineWidth);
        DYGlassEndCut(context);
    } else {
        DYGlassDrawPath(context, kDYGlassBag, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassHandle, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassSmile, kCGPathStroke, kDYGlassLineWidth);
    }
}

// 实心版：先画后面的人，再按前面的人轮廓外扩一圈挖出缝隙，最后画前面的人。
static void DYGlassDrawFriends(CGContextRef context, BOOL filled) {
    if (filled) {
        DYGlassDrawCircle(context, 16.4, 8.0, 2.7, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassBackBodyFill, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassBeginCut(context);
        DYGlassDrawCircle(context, 9.4, 8.0, 3.0, kCGPathFillStroke, kDYGlassLineWidth + 2.2);
        DYGlassDrawPath(context, kDYGlassFrontBodyFill, kCGPathFillStroke, kDYGlassLineWidth + 2.2);
        DYGlassEndCut(context);
        DYGlassDrawCircle(context, 9.4, 8.0, 3.0, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassFrontBodyFill, kCGPathFillStroke, kDYGlassLineWidth);
    } else {
        DYGlassDrawCircle(context, 9.4, 8.0, 3.0, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassFrontBody, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassBackHead, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassBackBody, kCGPathStroke, kDYGlassLineWidth);
    }
}

static void DYGlassDrawMessage(CGContextRef context, BOOL filled) {
    if (filled) {
        DYGlassDrawPath(context, kDYGlassBubble, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassBeginCut(context);
        for (int i = 0; i < 3; i++) DYGlassDrawCircle(context, kDYGlassMessageDotsX[i], kDYGlassMessageDotsY, 1.2, kCGPathFill, 0);
        DYGlassEndCut(context);
    } else {
        DYGlassDrawPath(context, kDYGlassBubble, kCGPathStroke, kDYGlassLineWidth);
        for (int i = 0; i < 3; i++) DYGlassDrawCircle(context, kDYGlassMessageDotsX[i], kDYGlassMessageDotsY, 1.1, kCGPathFill, 0);
    }
}

static void DYGlassDrawMe(CGContextRef context, BOOL filled) {
    if (filled) {
        DYGlassDrawCircle(context, 12.0, 7.9, 3.45, kCGPathFillStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassMeBodyFill, kCGPathFillStroke, kDYGlassLineWidth);
    } else {
        DYGlassDrawCircle(context, 12.0, 7.9, 3.45, kCGPathStroke, kDYGlassLineWidth);
        DYGlassDrawPath(context, kDYGlassMeBody, kCGPathStroke, kDYGlassLineWidth);
    }
}

static void DYGlassDrawGlyph(CGContextRef context, DYGlassTabBarGlyph glyph, BOOL filled, CGRect rect, CGColorRef color) {
    if (!context) return;
    DYGlassBeginGlyph(context, rect, color);
    switch (glyph) {
        case DYGlassTabBarGlyphHome: DYGlassDrawHome(context, filled); break;
        case DYGlassTabBarGlyphMall: DYGlassDrawMall(context, filled); break;
        case DYGlassTabBarGlyphFriends: DYGlassDrawFriends(context, filled); break;
        case DYGlassTabBarGlyphMessage: DYGlassDrawMessage(context, filled); break;
        case DYGlassTabBarGlyphMe: DYGlassDrawMe(context, filled); break;
    }
    CGContextRestoreGState(context);
}

#pragma mark - 照相机

static void DYGlassCutLensAndFlash(CGContextRef context) {
    DYGlassBeginCut(context);
    DYGlassDrawCircle(context, kDYGlassLensX, kDYGlassLensY, kDYGlassLensRadius + kDYGlassLineWidth / 2.0, kCGPathFill, 0);
    DYGlassDrawCircle(context, kDYGlassFlashX, kDYGlassFlashY, kDYGlassFlashRadius, kCGPathFill, 0);
    DYGlassEndCut(context);
}

static void DYGlassDrawCamera(CGContextRef context, CGRect rect, CGColorRef color) {
    if (!context) return;
    DYGlassBeginGlyph(context, rect, color);
    DYGlassDrawPath(context, kDYGlassCamera, kCGPathFillStroke, kDYGlassLineWidth);
    DYGlassCutLensAndFlash(context);
    DYGlassDrawCircle(context, kDYGlassLensX, kDYGlassLensY, fmax(kDYGlassLensRadius - kDYGlassLineWidth / 2.0 - 0.3, 0.8), kCGPathFill, 0);
    CGContextRestoreGState(context);
}

// 青、红的取值与抖音拍摄键一致。镜头整圈挖空，彩色只在机身左右边缘露出。
static void DYGlassDrawCameraAccent(CGContextRef context, CGRect rect) {
    if (!context) return;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    const CGFloat cyan[4] = { 0x25 / 255.0, 0xF4 / 255.0, 0xEE / 255.0, 1.0 };
    const CGFloat red[4] = { 0xFE / 255.0, 0x2C / 255.0, 0x55 / 255.0, 1.0 };
    CGColorRef cyanColor = CGColorCreate(space, cyan);
    CGColorRef redColor = CGColorCreate(space, red);

    DYGlassBeginGlyph(context, rect, NULL);
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, -0.9, 0);
    CGContextSetFillColorWithColor(context, cyanColor);
    CGContextSetStrokeColorWithColor(context, cyanColor);
    DYGlassDrawPath(context, kDYGlassCamera, kCGPathFillStroke, kDYGlassLineWidth);
    CGContextRestoreGState(context);

    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 0.9, 0);
    CGContextSetFillColorWithColor(context, redColor);
    CGContextSetStrokeColorWithColor(context, redColor);
    DYGlassDrawPath(context, kDYGlassCamera, kCGPathFillStroke, kDYGlassLineWidth);
    CGContextRestoreGState(context);

    DYGlassCutLensAndFlash(context);
    CGContextRestoreGState(context);

    CGColorRelease(cyanColor);
    CGColorRelease(redColor);
    CGColorSpaceRelease(space);
}

#pragma mark - 按 tabID 出图与缓存

static BOOL DYGlassGlyphForTabID(NSString *tabID, DYGlassTabBarGlyph *glyph) {
    static NSDictionary<NSString *, NSNumber *> *glyphs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        glyphs = @{ @"homepage_home": @(DYGlassTabBarGlyphHome), @"homepage_mall": @(DYGlassTabBarGlyphMall),
                    @"homepage_familiar": @(DYGlassTabBarGlyphFriends), @"homepage_notification": @(DYGlassTabBarGlyphMessage),
                    @"homepage_profile": @(DYGlassTabBarGlyphMe) };
    });
    NSNumber *value = tabID ? glyphs[tabID] : nil;
    if (!value) return NO;
    if (glyph) *glyph = (DYGlassTabBarGlyph)value.integerValue;
    return YES;
}

BOOL DYGlassTabBarHasIcon(NSString *tabID) {
    return DYGlassGlyphForTabID(tabID, NULL);
}

static NSCache<NSString *, UIImage *> *DYGlassIconCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [[NSCache alloc] init]; });
    return cache;
}

static UIImage *DYGlassRender(NSString *cacheKey, CGFloat side, UIImageRenderingMode mode,
                              void (^draw)(CGContextRef context, CGRect rect)) {
    if (side <= 0) return nil;
    NSString *key = [NSString stringWithFormat:@"%@|%.2f", cacheKey, side];
    UIImage *cached = [DYGlassIconCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            draw(context.CGContext, CGRectMake(0, 0, side, side));
        }];
    image = [image imageWithRenderingMode:mode];
    if (image) [DYGlassIconCache() setObject:image forKey:key];
    return image;
}

UIImage *DYGlassTabBarIconTemplate(NSString *tabID, BOOL selected, CGFloat side) {
    DYGlassTabBarGlyph glyph;
    if (!DYGlassGlyphForTabID(tabID, &glyph)) return nil;
    NSString *key = [NSString stringWithFormat:@"tab|%@|%d", tabID, selected];
    return DYGlassRender(key, side, UIImageRenderingModeAlwaysTemplate, ^(CGContextRef context, CGRect rect) {
        DYGlassDrawGlyph(context, glyph, selected, rect, UIColor.blackColor.CGColor);
    });
}

UIImage *DYGlassTabBarCameraTemplate(CGFloat side) {
    return DYGlassRender(@"camera", side, UIImageRenderingModeAlwaysTemplate, ^(CGContextRef context, CGRect rect) {
        DYGlassDrawCamera(context, rect, UIColor.blackColor.CGColor);
    });
}

UIImage *DYGlassTabBarCameraAccent(CGFloat side) {
    return DYGlassRender(@"camera-accent", side, UIImageRenderingModeAlwaysOriginal, ^(CGContextRef context, CGRect rect) {
        DYGlassDrawCameraAccent(context, rect);
    });
}

#pragma mark - 非透明区域

static char kDYGlassImageOpaqueKey;

static CGRect DYGlassImageScanOpaque(CGImageRef source) {
    size_t width = CGImageGetWidth(source);
    size_t height = CGImageGetHeight(source);
    if (width == 0 || height == 0) return CGRectNull;

    uint8_t *alpha = (uint8_t *)calloc(width * height, sizeof(uint8_t));
    if (!alpha) return CGRectNull;
    CGContextRef context = CGBitmapContextCreate(alpha, width, height, 8, width, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context) {
        free(alpha);
        return CGRectNull;
    }
    CGContextDrawImage(context, CGRectMake(0.0, 0.0, width, height), source);
    CGContextRelease(context);

    size_t minX = width, minY = height, maxX = 0, maxY = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            if (alpha[y * width + x] == 0) continue;
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
        }
    }
    free(alpha);
    if (minX > maxX || minY > maxY) return CGRectNull;
    return CGRectMake(minX, minY, maxX - minX + 1, maxY - minY + 1);
}

CGRect DYGlassImageOpaquePixelRect(UIImage *image) {
    CGImageRef source = image.CGImage;
    if (!source) return CGRectNull;
    NSValue *cached = objc_getAssociatedObject(image, &kDYGlassImageOpaqueKey);
    if (cached) return cached.CGRectValue;
    CGRect rect = DYGlassImageScanOpaque(source);
    objc_setAssociatedObject(image, &kDYGlassImageOpaqueKey, [NSValue valueWithCGRect:rect], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return rect;
}
