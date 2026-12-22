TARGET = iphone:clang:9.3:7.0
ARCHS = armv7 arm64
GO_EASY_ON_ME = 1
include $(THEOS)/makefiles/common.mk
APPLICATION_NAME = MakasounderLegacy
MakasounderLegacy_FILES = App/main.m $(wildcard App/*.m)
MakasounderLegacy_OBJCFLAGS = -iframework $(SYSROOT)/System/Library/Frameworks
MakasounderLegacy_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore AVFoundation MediaPlayer CoreMedia AudioToolbox JavaScriptCore ImageIO
MakasounderLegacy_LDFLAGS = -lz
MakasounderLegacy_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-parameter -Wno-unused-variable -Wno-unused-function -Wno-nullability-completeness
include $(THEOS_MAKE_PATH)/application.mk
