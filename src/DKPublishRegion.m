#import "DKPublishRegion.h"

static const NSTimeInterval kDKGeoNamesRetryInterval = 600;

static NSString *DKTrimmed(id value) {
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *s = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return s.length ? s : nil;
}
static BOOL DKAsciiDigits(NSString *s) {
    static NSCharacterSet *bad; static dispatch_once_t once;
    dispatch_once(&once, ^{ bad = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet; });
    return s.length && [s rangeOfCharacterFromSet:bad].location == NSNotFound;
}
NSString *DKPublishRegionChinaName(NSString *code) {
    code = DKTrimmed(code);
    if (code.length != 6 || !DKAsciiDigits(code)) return nil;
    NSString *province = DKPublishRegionProvinces()[[code substringToIndex:2]];
    if (!province) return nil;
    NSString *city = DKPublishRegionCounties()[code] ?: DKPublishRegionPrefectures()[[code substringToIndex:4]];
    return city && ![city isEqualToString:province] ? [NSString stringWithFormat:@"%@ %@", province, city] : province;
}
NSString *DKPublishRegionCountryName(NSString *region) {
    region = DKTrimmed(region).uppercaseString;
    if (region.length != 2) return nil;
    NSDictionary *special = @{@"CN":@"中国", @"HK":@"中国香港", @"MO":@"中国澳门", @"TW":@"中国台湾"};
    NSString *v = special[region]; if (v) return v;
    NSString *name = [[NSLocale localeWithLocaleIdentifier:@"zh_Hans_CN"] localizedStringForCountryCode:region];
    return name.length && ![name isEqualToString:region] ? name : nil;
}
static NSString *DKAttributionText(NSString *s) {
    s = DKTrimmed(s);
    for (NSString *p in @[@"IP属地：", @"IP属地:"]) if ([s hasPrefix:p]) s = DKTrimmed([s substringFromIndex:p.length]);
    return s;
}
static NSCache<NSString *, NSString *> *DKForeignNames(void) {
    static NSCache *c; static dispatch_once_t once; dispatch_once(&once, ^{ c=[NSCache new]; c.countLimit=300; }); return c;
}
static NSMutableSet<NSString *> *DKInFlight(void) {
    static NSMutableSet *s; static dispatch_once_t once; dispatch_once(&once, ^{ s=[NSMutableSet set]; }); return s;
}
static NSMutableDictionary<NSString *, NSDate *> *DKFailures(void) {
    static NSMutableDictionary *d; static dispatch_once_t once; dispatch_once(&once, ^{ d=[NSMutableDictionary dictionary]; }); return d;
}
static NSURLSession *DKGeoNamesSession(void) {
    static NSURLSession *s; static dispatch_once_t once; dispatch_once(&once, ^{
        NSURLSessionConfiguration *c=NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.timeoutIntervalForRequest=10; c.timeoutIntervalForResource=15; s=[NSURLSession sessionWithConfiguration:c];
    }); return s;
}
static NSString *DKGeoNamesCompose(NSDictionary *j) {
    NSMutableArray *a=[NSMutableArray array];
    for (NSString *k in @[@"countryName",@"adminName1",@"name"]) {
        NSString *v=DKTrimmed(j[k]); if (v && ![a containsObject:v]) [a addObject:v];
    }
    return a.count ? [a componentsJoinedByString:@" "] : nil;
}
static void DKGeoNamesFetch(NSString *gid, NSString *user, void (^resolved)(NSString *)) {
    NSURLComponents *c=[NSURLComponents componentsWithString:@"https://secure.geonames.org/getJSON"];
    c.queryItems=@[[NSURLQueryItem queryItemWithName:@"geonameId" value:gid],
                   [NSURLQueryItem queryItemWithName:@"lang" value:@"zh"],
                   [NSURLQueryItem queryItemWithName:@"username" value:user]];
    if (!c.URL) return;
    NSString *failureKey=[NSString stringWithFormat:@"%@|%@",user,gid]; [DKInFlight() addObject:gid];
    void (^callback)(NSString *)=[resolved copy];
    [[DKGeoNamesSession() dataTaskWithURL:c.URL completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *name=nil; NSInteger status=[response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (!error && status==200 && data.length) {
            id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if ([json isKindOfClass:NSDictionary.class] && !json[@"status"]) name=DKGeoNamesCompose(json);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [DKInFlight() removeObject:gid];
            if (!name) { DKFailures()[failureKey]=[NSDate date]; return; }
            [DKFailures() removeObjectForKey:failureKey]; [DKForeignNames() setObject:name forKey:gid];
            if (callback) callback(gid);
        });
    }] resume];
}
static BOOL DKShouldFetch(NSString *gid, NSString *user) {
    if ([DKInFlight() containsObject:gid]) return NO;
    NSDate *failed=DKFailures()[[NSString stringWithFormat:@"%@|%@",user,gid]];
    return !failed || -failed.timeIntervalSinceNow >= kDKGeoNamesRetryInterval;
}
NSString *DKPublishRegionName(NSString *cityCode, NSString *region, NSString *ipAttribution,
                              NSString *username, void (^resolved)(NSString *)) {
    NSString *code=DKTrimmed(cityCode), *country=DKTrimmed(region).uppercaseString, *attr=DKAttributionText(ipAttribution);
    BOOL domestic=!country || [@[@"CN",@"HK",@"MO",@"TW"] containsObject:country];
    if (domestic) return DKPublishRegionChinaName(code) ?: attr ?: DKPublishRegionCountryName(country);
    if (DKAsciiDigits(code) && code.integerValue>0) {
        NSString *cached=[DKForeignNames() objectForKey:code]; if (cached) return cached;
        NSString *u=DKTrimmed(username); if (u && DKShouldFetch(code,u)) DKGeoNamesFetch(code,u,resolved);
    }
    return DKPublishRegionCountryName(country) ?: attr;
}
NSString *DKPublishRegionStatus(void) {
    return [NSString stringWithFormat:@"国外地名：进行中=%lu 失败记录=%lu\n",
            (unsigned long)DKInFlight().count, (unsigned long)DKFailures().count];
}
