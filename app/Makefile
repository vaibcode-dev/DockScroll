include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = DockScroll

DockScroll_FILES = main.m DSAppDelegate.m DSSettingsController.m DSPickerController.m DSPrefs.m
DockScroll_FRAMEWORKS = UIKit Foundation CoreFoundation
DockScroll_CFLAGS = -fobjc-arc -Wall -I../shared
DockScroll_INSTALL_PATH = /Applications
DockScroll_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
