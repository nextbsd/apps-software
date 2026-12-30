# Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
# SPDX-License-Identifier: BSD-2-Clause
#
# Software.app: NextBSD's app store. The catalog (Resources/Catalog.plist,
# made by ../catalog/make-catalog.py) and every listed app's icon
# (Resources/CatalogIcons, fetched by ../catalog/fetch-icons.py, with
# their CREDITS) are bundled, so it opens instantly and offline.
# Installed like the other desktop apps, in the USER domain
# (~/Applications) for now.

ifeq ($(GNUSTEP_MAKEFILES),)
 GNUSTEP_MAKEFILES := $(shell gnustep-config --variable=GNUSTEP_MAKEFILES)
endif
include $(GNUSTEP_MAKEFILES)/common.make

APP_NAME = Software
Software_LANGUAGES = English Japanese
Software_LOCALIZED_RESOURCE_FILES = Localizable.strings
Software_OBJC_FILES = main.m SWController.m SWCatalog.m SWInstaller.m \
	SWUpdates.m SWViews.m
Software_HEADER_FILES = SWController.h SWCatalog.h SWInstaller.h SWUpdates.h SWViews.h
Software_RESOURCE_FILES = Resources/Software.png Resources/Catalog.plist \
	Resources/CatalogIcons Resources/Software.help \
	Resources/universal-cc Resources/universal-merge.sh \
	Resources/user-install.sh
Software_APPLICATION_ICON = Software.png
Software_OBJCFLAGS = -Wall -Wextra -Wno-unused-parameter

# This computer and Network (nextbsd/apps-software#4) go through
# SettingsHelper's SoftwareInstall and SoftwareRemove, with an
# administrator's approval: NBSettings/ is apps-settings'
# Frameworks/NBSettings, copied unchanged (nextbsd/apps-settings#28), its
# client and authorization panel.
Software_SUBPROJECTS = NBSettings
Software_INCLUDE_DIRS = -INBSettings

# NextBSD's system libraries live in /usr/lib/system.
SYSTEM_LIBDIR = /usr/lib/system
ADDITIONAL_LDFLAGS += -L$(SYSTEM_LIBDIR) -Wl,-rpath,$(SYSTEM_LIBDIR)
Software_GUI_LIBS += -llaunch -lsystem_kernel

include $(GNUSTEP_MAKEFILES)/application.make
