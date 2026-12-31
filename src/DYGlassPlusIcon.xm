// DYGlassPlusIcon.xm — 拍摄按钮自定义圆形图标：选图、圆形裁剪、PNG 持久化与设置弹窗。

#import "DYGlassAppearance.h"
#import "DYGlassIconCropper.h"
#import "DYNativeSettings.h"
#import "DY778Core.h"

#import <PhotosUI/PhotosUI.h>
#import <objc/runtime.h>

static char kDYGlassPickerRelayKey;

static const CGFloat kDYGlassPreviewSide = 88.0;
static const CGFloat kDYGlassPreviewPadding = 8.0;
static const CGFloat kDYGlassPreviewWidth = 250.0;

#pragma mark - 存储

// 磁盘文件作为唯一状态源。
static NSString *DYGlassPlusIconPath(void) {
    static NSString *path = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *support = [NSSearchPathForDirectoriesInDomains(
            NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
        NSString *directory = [support stringByAppendingPathComponent:@"Dycs"];
        [NSFileManager.defaultManager createDirectoryAtPath:directory
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:NULL];
        path = [directory stringByAppendingPathComponent:@"plus-icon.png"];
    });
    return path;
}

static UIImage *gDYGlassCustomIcon = nil;
static BOOL gDYGlassCustomIconLoaded = NO;

UIImage *DYGlassPlusIconCustom(void) {
    if (!gDYGlassCustomIconLoaded) {
        gDYGlassCustomIconLoaded = YES;
        gDYGlassCustomIcon = [UIImage imageWithContentsOfFile:DYGlassPlusIconPath()];
    }
    return gDYGlassCustomIcon;
}

// 写盘失败时内存也不改：界面显示的与磁盘上的必须是同一件事。
static void DYGlassPlusIconStore(UIImage *icon) {
    NSString *path = DYGlassPlusIconPath();
    if (!icon) {
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        gDYGlassCustomIconLoaded = YES;
        gDYGlassCustomIcon = nil;
        return;
    }
    NSData *data = UIImagePNGRepresentation(icon);
    if (!data || ![data writeToFile:path atomically:YES]) return;
    gDYGlassCustomIconLoaded = YES;
    gDYGlassCustomIcon = icon;
}

NSString *DYGlassPlusIconDetail(void) {
    return DYGlassPlusIconCustom() ? @"已自定义" : @"抖音默认";
}

#pragma mark - 裁剪

static void DYGlassPlusIconPresentCropper(UIViewController *presenter, UIImage *image, void (^completion)(BOOL picked)) {
    if (!presenter || !image) {
        if (completion) completion(NO);
        return;
    }
    DYGlassIconCropper *cropper = [[DYGlassIconCropper alloc] initWithImage:image completion:^(UIImage *cropped) {
        BOOL stored = NO;
        if (cropped) {
            DYGlassPlusIconStore(cropped);
            stored = DYGlassPlusIconCustom() == cropped;
        }
        if (completion) completion(stored);
    }];
    if (cropper) [presenter presentViewController:cropper animated:YES completion:nil];
    else if (completion) completion(NO);
}

#pragma mark - 相册

@interface DYGlassIconPickerRelay : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, copy) void (^completion)(BOOL picked);
@end

@implementation DYGlassIconPickerRelay

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    NSItemProvider *provider = results.firstObject.itemProvider;
    // 仅弱捕获 presenter，避免异步回调时挂在 picker 上的 relay 已释放。
    __weak UIViewController *presenter = self.presenter;
    void (^completion)(BOOL) = self.completion;

    // 裁剪页要等相册收完再开：present 不能压在别人的 dismiss 动画上。
    [picker dismissViewControllerAnimated:YES completion:^{
        if (![provider canLoadObjectOfClass:UIImage.class]) {
            if (completion) completion(NO);
            return;
        }
        [provider loadObjectOfClass:UIImage.class
                  completionHandler:^(UIImage *image, __unused NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (![image isKindOfClass:UIImage.class]) {
                    if (completion) completion(NO);
                    return;
                }
                DYGlassPlusIconPresentCropper(presenter, image, completion);
            });
        }];
    }];
}

@end

// 走进程外选取：不申请相册权限，也就不弹权限请求。
void DYGlassPlusIconPick(UIViewController *presenter, void (^completion)(BOOL picked)) {
    if (!presenter) {
        if (completion) completion(NO);
        return;
    }

    PHPickerConfiguration *configuration = [[PHPickerConfiguration alloc] init];
    configuration.filter = PHPickerFilter.imagesFilter;
    configuration.selectionLimit = 1;

    PHPickerViewController *picker =
        [[PHPickerViewController alloc] initWithConfiguration:configuration];
    DYGlassIconPickerRelay *relay = [[DYGlassIconPickerRelay alloc] init];
    relay.presenter = presenter;
    relay.completion = completion;
    picker.delegate = relay;
    // delegate 是弱引用，relay 得跟着 picker 一起活着。
    objc_setAssociatedObject(picker, &kDYGlassPickerRelayKey, relay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [presenter presentViewController:picker animated:YES completion:nil];
}

#pragma mark - 弹窗

// 使用 Auto Layout 居中，避免 alert 收窄视图宽度时 autoresizing 产生偏移。
static UIViewController *DYGlassPlusIconPreviewBox(UIImage *icon) {
    UIViewController *box = [[UIViewController alloc] init];
    box.preferredContentSize = CGSizeMake(kDYGlassPreviewWidth, kDYGlassPreviewSide + kDYGlassPreviewPadding * 2.0);

    UIView *content = nil;
    if (icon) {
        UIImageView *thumbnail = [[UIImageView alloc] initWithImage:icon];
        thumbnail.contentMode = UIViewContentModeScaleAspectFit;
        content = thumbnail;
    } else {
        UILabel *label = [[UILabel alloc] init];
        label.text = @"选择图标";
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont systemFontOfSize:15.0];
        label.textColor = UIColor.secondaryLabelColor;
        content = label;
    }

    content.translatesAutoresizingMaskIntoConstraints = NO;
    [box.view addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.centerXAnchor constraintEqualToAnchor:box.view.centerXAnchor],
        [content.topAnchor constraintEqualToAnchor:box.view.topAnchor constant:kDYGlassPreviewPadding],
        [content.widthAnchor constraintEqualToConstant:kDYGlassPreviewSide],
        [content.heightAnchor constraintEqualToConstant:kDYGlassPreviewSide]
    ]];
    return box;
}

static void DYGlassPlusIconClear(void) {
    DYGlassPlusIconStore(nil);
    if ((NSInteger)DY778Number(DYGlassPlusStyleKey) == DYGlassPlusStyleCustom) {
        DY778Set(DYGlassPlusStyleKey, @(DYGlassPlusStyleDefault));
    }
    DYGlassTabBarAppearanceRefresh();
}

void DYGlassPlusIconShowDialog(UIViewController *presenter, void (^changed)(void)) {
    if (!presenter) return;
    UIImage *icon = DYGlassPlusIconCustom();
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"更换拍摄图标"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert setValue:DYGlassPlusIconPreviewBox(icon) forKey:@"contentViewController"];

    __weak UIViewController *weakPresenter = presenter;

    UIAlertAction *clear = [UIAlertAction actionWithTitle:@"清除"
                                                    style:UIAlertActionStyleDestructive
                                                  handler:^(__unused UIAlertAction *action) {
        DYGlassPlusIconClear();
        if (changed) changed();
    }];
    clear.enabled = icon != nil;
    [alert addAction:clear];

    [alert addAction:[UIAlertAction actionWithTitle:@"选择"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        // 退一拍再开相册：直接 present 会压在 alert 自己的消失动画上。
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *host = weakPresenter;
            if (!host) return;
            DYGlassPlusIconPick(host, ^(BOOL picked) {
                if (picked) {
                    DYGlassTabBarAppearanceRefresh();
                    if (changed) changed();
                }
            });
        });
    }]];

    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    alert.overrideUserInterfaceStyle = DYNativeSettingsThemeStyle();
    [presenter presentViewController:alert animated:YES completion:nil];
}
