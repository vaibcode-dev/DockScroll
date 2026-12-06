# DockScroll — прокручиваемый док для iPhone 7 / iOS 15.x (rootless)
#
# Сборка: make package FINALPACKAGE=1
# На Windows нативно Theos не собирается, используйте WSL/Linux или GitHub Actions.

export ARCHS = arm64
export TARGET = iphone:clang:15.6:15.0
export THEOS_PACKAGE_SCHEME = rootless
export INSTALL_TARGET_PROCESSES = SpringBoard

# Объявляем сабпроект ДО include common.mk, иначе Theos его не увидит.
SUBPROJECTS += app

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = DockScroll
DockScroll_FILES = Tweak.x DSPrefsShared.m
DockScroll_CFLAGS = -fobjc-arc -Wall -Ishared
DockScroll_FRAMEWORKS = UIKit QuartzCore CoreFoundation

include $(THEOS_MAKE_PATH)/tweak.mk

# Без aggregate.mk подпроект app не собирается.
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 SpringBoard"
	install.exec "/var/jb/usr/bin/uicache -p /var/jb/Applications/DockScroll.app"
