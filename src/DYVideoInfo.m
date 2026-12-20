#import "DYVideoInfo.h"
#import <math.h>

// Douyin's private model classes change between app versions, and the same
// values surface under slightly different keys (NSNumber properties on the
// video model, entries in the bitrate-model list, or the videoExtraDic /
// metaInDicForm dictionaries). Everything below therefore reads defensively
// through KVC inside @try/@catch and validates ranges before formatting.
// No network access and no writes: this only reads the already-loaded model.

static id DYPIValue(id object, NSString *key) {
    if (!object || key.length == 0) return nil;
    if ([object isKindOfClass:NSDictionary.class]) return [(NSDictionary *)object objectForKey:key];
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static double DYPINumberFromValue(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value doubleValue];
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:
                          NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length == 0) return NAN;
        // Frame rates occasionally arrive as a fraction, e.g. "30000/1001".
        NSRange slash = [text rangeOfString:@"/"];
        if (slash.location != NSNotFound) {
            double numerator = [[text substringToIndex:slash.location] doubleValue];
            double denominator = [[text substringFromIndex:slash.location + 1] doubleValue];
            if (denominator > 0) return numerator / denominator;
            return NAN;
        }
        return [text doubleValue];
    }
    return NAN;
}

static double DYPIReadNumber(id object, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        double number = DYPINumberFromValue(DYPIValue(object, key));
        if (isfinite(number) && number > 0) return number;
    }
    return NAN;
}

// The timestamp element's model is not always the aweme model itself; unwrap
// one level through the keys Douyin uses on its element/plugin models.
static id DYPIUnwrapAwemeModel(id model) {
    if (!model || [model isKindOfClass:NSDictionary.class]) return model;
    if (DYPIValue(model, @"video") || DYPIValue(model, @"createTime")) return model;
    for (NSString *key in @[ @"awemeModel", @"model", @"aweme", @"data", @"item" ]) {
        id inner = DYPIValue(model, key);
        if (inner && inner != model &&
            (DYPIValue(inner, @"video") || DYPIValue(inner, @"createTime"))) {
            return inner;
        }
    }
    return model;
}

static id DYPIVideoModel(id awemeModel) {
    awemeModel = DYPIUnwrapAwemeModel(awemeModel);
    for (NSString *key in @[ @"video", @"videoModel", @"awemeVideo", @"playVideo" ]) {
        id video = DYPIValue(awemeModel, key);
        if (video) return video;
    }
    return awemeModel;
}

static NSArray *DYPIBitrateModels(id video, id awemeModel) {
    for (id owner in @[ video ?: NSNull.null, awemeModel ?: NSNull.null ]) {
        if (owner == NSNull.null) continue;
        for (NSString *key in @[ @"bitrateModels", @"bitrateModels_origin", @"manualBitrateModels" ]) {
            id models = DYPIValue(owner, key);
            if ([models isKindOfClass:NSArray.class] && [(NSArray *)models count] > 0) {
                return models;
            }
            if ([models isKindOfClass:NSDictionary.class] && [(NSDictionary *)models count] > 0) {
                return [(NSDictionary *)models allValues];
            }
        }
    }
    return nil;
}

static BOOL DYPIValidDimension(double value) {
    return isfinite(value) && value >= 16 && value <= 16384;
}

static BOOL DYPIReadSize(id object, double *width, double *height) {
    double w = DYPIReadNumber(object, @[ @"width", @"videoWidth", @"w",
                                         @"resolutionWidth", @"playWidth" ]);
    double h = DYPIReadNumber(object, @[ @"height", @"videoHeight", @"h",
                                         @"resolutionHeight", @"playHeight" ]);
    if (!DYPIValidDimension(w) || !DYPIValidDimension(h)) {
        // Metadata dictionaries sometimes carry the size instead.
        for (NSString *dictKey in @[ @"videoExtraDic", @"metaInDicForm", @"extraDic" ]) {
            id dictionary = DYPIValue(object, dictKey);
            if (![dictionary isKindOfClass:NSDictionary.class]) continue;
            w = DYPIReadNumber(dictionary, @[ @"width", @"video_width", @"w" ]);
            h = DYPIReadNumber(dictionary, @[ @"height", @"video_height", @"h" ]);
            if (DYPIValidDimension(w) && DYPIValidDimension(h)) break;
        }
    }
    if (!DYPIValidDimension(w) || !DYPIValidDimension(h)) return NO;
    if (width) *width = w;
    if (height) *height = h;
    return YES;
}

// The aweme model's own video size; when that is missing, the largest
// bitrate variant is the closest thing to the original resolution.
static BOOL DYPIVideoSize(id awemeModel, double *width, double *height) {
    id video = DYPIVideoModel(awemeModel);
    if (DYPIReadSize(video, width, height)) return YES;
    if (video != awemeModel && DYPIReadSize(awemeModel, width, height)) return YES;

    // Cover art is rendered at the video's aspect/size on most payloads.
    for (NSString *key in @[ @"cover", @"originCover", @"dynamicCover", @"playAddr" ]) {
        id cover = DYPIValue(video, key) ?: DYPIValue(awemeModel, key);
        if (cover && DYPIReadSize(cover, width, height)) return YES;
    }

    // Image posts: use the first image's size so every image post can
    // show a resolution badge.
    for (NSString *key in @[ @"images", @"imageList", @"photoList" ]) {
        id list = DYPIValue(awemeModel, key);
        if ([list isKindOfClass:NSArray.class] && [(NSArray *)list count] > 0) {
            id first = [(NSArray *)list firstObject];
            if (DYPIReadSize(first, width, height)) return YES;
            for (NSString *sub in @[ @"urlList", @"image", @"photo" ]) {
                id inner = DYPIValue(first, sub);
                if (inner && DYPIReadSize(inner, width, height)) return YES;
            }
        }
    }

    double bestArea = 0;
    for (id model in DYPIBitrateModels(video, awemeModel)) {
        double w = 0, h = 0;
        if (DYPIReadSize(model, &w, &h) && w * h > bestArea) {
            bestArea = w * h;
            if (width) *width = w;
            if (height) *height = h;
        }
    }
    return bestArea > 0;
}

NSString *DYVideoResolutionText(id awemeModel) {
    if (!awemeModel) return nil;
    double width = 0, height = 0;
    if (!DYPIVideoSize(awemeModel, &width, &height)) return nil;
    return [NSString stringWithFormat:@"%ld×%ld", lround(width), lround(height)];
}

static double DYPINormalizeFrameRate(double fps) {
    if (!isfinite(fps) || fps <= 0) return NAN;
    // Some payloads carry milli-fps (30000 meaning 30fps).
    if (fps >= 1000) fps /= 1000.0;
    if (fps < 1 || fps > 240) return NAN;
    return fps;
}

static double DYPIFrameRateFromObject(id object) {
    NSArray<NSString *> *keys = @[ @"fps", @"videoFPS", @"video_fps", @"frameRate",
                                   @"frame_rate", @"videoFps", @"framerate",
                                   @"avg_frame_rate", @"r_frame_rate" ];
    double fps = DYPINormalizeFrameRate(DYPIReadNumber(object, keys));
    if (isfinite(fps)) return fps;

    for (NSString *dictKey in @[ @"videoExtraDic", @"metaInDicForm", @"extraDic" ]) {
        id dictionary = DYPIValue(object, dictKey);
        if (![dictionary isKindOfClass:NSDictionary.class]) continue;
        fps = DYPINormalizeFrameRate(DYPIReadNumber(dictionary, keys));
        if (isfinite(fps)) return fps;
    }
    return NAN;
}

NSString *DYVideoResolutionNameText(id awemeModel) {
    awemeModel = DYPIUnwrapAwemeModel(awemeModel);
    if (!awemeModel) return nil;
    double width = 0, height = 0;
    if (!DYPIVideoSize(awemeModel, &width, &height)) return nil;
    // Snap the short side to the nearest standard tier, matching the
    // reference badge (864 is kept exact instead of snapping to 720/1080).
    double shortSide = MIN(width, height);
    if (lround(shortSide) == 864) return @"864P";
    static const double tiers[] = { 360, 720, 1080, 1440, 2160 };
    NSArray<NSString *> *names = @[ @"360P", @"720P", @"1080P", @"2K", @"4K" ];
    NSUInteger best = 0;
    for (NSUInteger i = 1; i < sizeof(tiers) / sizeof(tiers[0]); i++) {
        if (fabs(shortSide - tiers[i]) < fabs(shortSide - tiers[best])) {
            best = i;
        }
    }
    return [names objectAtIndex:best];
}

// Frame rate from a metadata dictionary, trying the keys the reference
// implementation uses, in order.
static double DYPIFrameRateFromDictionary(id dictionary) {
    if (![dictionary isKindOfClass:NSDictionary.class]) return NAN;
    return DYPINormalizeFrameRate(
        DYPIReadNumber(dictionary, @[ @"fps", @"video_fps", @"frame_rate",
                                      @"frameRate", @"videoFps", @"framerate",
                                      @"avg_frame_rate", @"r_frame_rate" ]));
}

NSString *DYVideoFrameRateText(id awemeModel) {
    awemeModel = DYPIUnwrapAwemeModel(awemeModel);
    if (!awemeModel) return nil;
    id video = DYPIVideoModel(awemeModel);

    // Reference order: first bitrate variant with a valid videoFPS or
    // videoExtraDic entry, then the video model's metaInDicForm.
    double fps = NAN;
    for (id model in DYPIBitrateModels(video, awemeModel)) {
        fps = DYPINormalizeFrameRate(DYPIReadNumber(model, @[ @"videoFPS" ]));
        if (isfinite(fps)) break;
        fps = DYPIFrameRateFromDictionary(DYPIValue(model, @"videoExtraDic"));
        if (isfinite(fps)) break;
    }
    if (!isfinite(fps)) {
        fps = DYPIFrameRateFromDictionary(DYPIValue(video, @"metaInDicForm"));
    }

    // Extra fallbacks beyond the reference implementation.
    if (!isfinite(fps)) fps = DYPIFrameRateFromObject(video);
    if (!isfinite(fps) && video != awemeModel) fps = DYPIFrameRateFromObject(awemeModel);

    if (!isfinite(fps)) {
        // Prefer the variant matching the displayed resolution, then the
        // highest-bitrate variant, then any plausible value.
        double width = 0, height = 0;
        BOOL hasSize = DYPIVideoSize(awemeModel, &width, &height);
        double bestBitrate = -1;
        double fallback = NAN;
        for (id model in DYPIBitrateModels(video, awemeModel)) {
            double candidate = DYPIFrameRateFromObject(model);
            if (!isfinite(candidate)) continue;
            if (!isfinite(fallback) || candidate > fallback) fallback = candidate;

            double w = 0, h = 0;
            if (hasSize && DYPIReadSize(model, &w, &h) &&
                lround(w) == lround(width) && lround(h) == lround(height)) {
                fps = candidate;
                break;
            }
            double bitrate = DYPIReadNumber(model, @[ @"bitrate", @"realBitrate" ]);
            if (isfinite(bitrate) && bitrate > bestBitrate) {
                bestBitrate = bitrate;
                fps = candidate;
            }
        }
        if (!isfinite(fps)) fps = fallback;
    }

    if (!isfinite(fps)) return nil;
    if (fabs(fps - round(fps)) < 0.005) {
        return [NSString stringWithFormat:@"%.0ffps", fps];
    }
    return [NSString stringWithFormat:@"%.2ffps", fps];
}
