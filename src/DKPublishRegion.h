#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Administrative-region lookup tables implemented in DKPublishRegionTable.m.
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *DKPublishRegionProvinces(void);
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *DKPublishRegionPrefectures(void);
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *DKPublishRegionCounties(void);

/// Resolve a Douyin region/city code into a displayable region name.
/// geoNamesUsername may be nil; completion may be nil.
FOUNDATION_EXPORT NSString *DKPublishRegionName(NSString *code,
                                                NSString *region,
                                                NSString *ipAttribution,
                                                NSString *geoNamesUsername,
                                                void (^completion)(NSString *result));

#ifdef __cplusplus
}
#endif
