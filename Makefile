TARGET := iphone:clang:latest:14.0
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES := Aweme

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DYPublishInfo
DYPublishInfo_FILES = src/DYPublishInfo.xm src/DKPublishRegion.m src/DKPublishRegionTable.m src/DYVideoInfo.m src/DYVideoBadge.m \
	src/DY778Compat.m src/DY778AccountScope.m src/DY778ShareParser.m src/DY778ShareParserModel.m \
	src/DY778ShareMediaSaver.m src/DY778ShareDownload.m src/DY778ShareAvatar.m src/DY778ShareAvatarSource.m \
	src/DY778ShareMenuPolicy.m src/DY778ShareLegacyMenu.m src/DY778QuietUI.m src/DYShareParserSettings.m \
	src/DYShareLiveInfoSettings.m src/DY778LiveInfo.m src/DY778LiveAppearanceModel.m src/DY778LiveAppearance.m \
	src/DY778LivePreviewModel.m src/DY778LivePreviewSession.m src/DY778LivePreview.m \
	src/DY778LiveClockStyle.m src/DY778LiveClock.m src/DY778LiveBridge.m \
	src/DYEnhancementsSettings.m src/DYEnhancementsSupport.m src/DYEnhancementsVideo.xm src/DYEnhancementsProgress.xm \
	src/DYEnhancementsLongPress.xm src/DYEnhancementsOriginal.xm src/DYPlaybackClean.xm src/DYNativeSettings.xm \
	src/DYGlassTabBarIcons.m src/DYGlassIconCropper.m src/DYGlassAppearance.xm src/DYGlassPlusIcon.xm \
	src/DYGlassTabBar.xm src/DYGlassSettings.m
DYPublishInfo_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
DYPublishInfo_FRAMEWORKS = UIKit Foundation AVFoundation AudioToolbox CoreMedia Photos PhotosUI ImageIO UniformTypeIdentifiers QuartzCore CoreGraphics
DYPublishInfo_LIBRARIES = substrate
include $(THEOS_MAKE_PATH)/tweak.mk

BUNDLE_NAME = DYPublishInfoPrefs
DYPublishInfoPrefs_FILES = prefs/DYPublishInfoPrefs.m
DYPublishInfoPrefs_INSTALL_PATH = /Library/PreferenceBundles
DYPublishInfoPrefs_FRAMEWORKS = UIKit
# Preferences.framework is a private framework and is not present in the
# GitHub Actions iOS SDK stubs. Resolve its Objective-C classes at runtime.
DYPublishInfoPrefs_LDFLAGS = -undefined dynamic_lookup
include $(THEOS_MAKE_PATH)/bundle.mk

after-install::
	install.exec "killall -9 Aweme || true"

after-stage::
	mkdir -p "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences"
	cp DYPublishInfoPrefs.plist "$(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/DYPublishInfoPrefs.plist"
