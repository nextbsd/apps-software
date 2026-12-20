#!/usr/bin/env python3
# Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
# SPDX-License-Identifier: BSD-2-Clause
#
# Makes Software/Resources/Catalog.plist, the catalog bundled in
# Software.app, from:
#   - apps.json: every app and library collected from the three sources,
#     with its category (from the mockup);
#   - icon-sources.json: where each app's icon is in its repository;
#   - build-catalog.plist: Gershwin Build.app's Resources/Catalog.plist
#     (gershwin-components dev, f9e6712), for each app's make arguments.
# It applies the listing rules (README.md, "Not listed") and prints what
# it left out and why. Ycode is listed although NextBSD ships it in
# /System/Applications: it's NextBSD's own fork (nextbsd-apps/libs-xcode), and
# a user can install a newer one for themselves. Libraries an app
# requires are built and installed first, into the same domain as the
# app; they come from NextBSD's fork where it has one. Run it from anywhere after changing any of them:
#
#   python3 catalog/make-catalog.py
#
# The icons themselves are fetched by fetch-icons.py.

import json
import os
import plistlib
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "Software", "Resources", "Catalog.plist")

# The order the store shows them in.
CATEGORIES = ["Games", "Productivity", "Graphics", "Internet", "Music & Video",
              "Education", "Science", "Utilities", "Developer Tools", "System"]

# The desktop's own parts: users don't install these.
DESKTOP = {"menu", "dock", "gworkspace", "workspaces", "topbar", "loginpanel"}

# Gershwin components that copy files into /System themselves, whatever
# the installation domain (wiki: Building and Installing).
WRITES_SYSTEM = {
    "bootenvironments",  # its bundle into $(GNUSTEP_SYSTEM_LIBRARY)/Bundles
    "sharing",           # a bundle and sharing-helper into the SYSTEM library
    "icnsimagerep",      # itself into /System/Library/Bundles
    "assistants",        # AssistantFramework into the SYSTEM library, and
                         # BackupAssistant into $(GNUSTEP_SYSTEM_APPS)
    "packagemanager",    # its framework into $(GNUSTEP_SYSTEM_LIBRARY)
}


# Apps that don't build from their repository as it stands; listed again
# once they do.
DOES_NOT_BUILD = {
    "manopen",  # no GNUmakefile, only an Xcode project
    "resound",  # no GNUmakefile
    "vic20",    # only an Xcode project
    "build",    # links PackageManager.framework from /System, which
                # Software can't install (it copies into /System itself)
    "thelounge",  # QuasselSocket.m passes an fd as an object, an ARC error
                  # (nextbsd/nextbsd#808, 28.0)
    "timemon",  # loadave.c: strerror without string.h, an error in
                # clang 19 (nextbsd/nextbsd#809, 28.0)
    "gem",  # needs HighlighterKit as a catalog library (nextbsd/nextbsd#812)
    "flexisheet",  # help panel needs a WebView (nextbsd/nextbsd#813)
    "st-tos",  # plain Makefile, no gnustep-make install (nextbsd/nextbsd#814)
}

# Apps that can't work on NextBSD as written; listed again if they gain a
# NextBSD backend (nextbsd/apps-software#26).
NOT_FOR_NEXTBSD = {
    "screenshot",  # captures only through Xlib, which can't see
                   # WindowServer's screen; NextBSD has ScreenCaptureAgent
    "audiomixer",  # Linux only: linux/soundcard.h
    "systememulator",  # a QEMU front end; NextBSD has no QEMU or
                       # hypervisor yet (nextbsd/nextbsd#804, 28.0)
    "macbasic",  # exits at launch unless DISPLAY is set; a NextBSD
                 # session has no X display (nextbsd/nextbsd#830)
    "volumecontrol",  # exits at launch: it opens /dev/mixer, and NextBSD
                      # has no such device (nextbsd/nextbsd#830)
}

# Apps that need a third-party library NextBSD doesn't ship yet; listed
# again when it does (E65, nextbsd/nextbsd#805, 28.0).
NEEDS_LIBRARY = {
    "camera": "libgphoto2",
    "droidtransfer": "libmtp",
    "fontbook": "pango",
    "mediaplayer": "mpv",
    "modplugplay": "libmodplug",
    "simpleagenda": "libical",
    "remotedesktop": "libvncclient",
    "dingusppc": "SDL2",
    "whisper": "whisper.cpp",
    "mpdcon": "libmpdclient",
    "diskutility": "util-linux (libblkid, libmount, libfdisk) and e2fsprogs",
    "remotedesk": "rdesktop",        # nextbsd/nextbsd#830
    "dictionary": "dict and a dictionary",  # nextbsd/nextbsd#832, 28.0
    "cellconnect": "KDE Connect",    # nextbsd/nextbsd#830
}

# Apps NextBSD replaces with its own: TextEdit and Help ship in
# /System/Applications, Server.app manages file sharing, and its own Mail
# and Contacts are planned for 28.0 with Calendar and Chat. Libraries only
# they used are gone from apps.json too.
REPLACED_BY_NEXTBSD = {
    "mail",       # GNUMail; NextBSD's own Mail is planned
    "addresses",  # AddressManager; NextBSD's own Contacts is planned
    "nfsmanager",  # NFS shares; NextBSD's Server.app manages file sharing
    "nfsconfig",   # NFS sharing too: Server.app's job
    "helpviewer",  # NextBSD ships Help.app
    "textedit",    # NextBSD ships its own TextEdit (nextbsd/apps-textedit)
}

# Apps that change the desktop's settings for every app of the user
# (nextbsd/nextbsd#824, 28.0).
CHANGES_DESKTOP_SETTINGS = {
    "markdownviewer",  # writes GSTheme=Adwaita and Windows-95 menus into
                       # NSGlobalDomain on first launch
}

# Apps that build and install but whose bundle has no usable icon, so the
# Dock shows GNUstep's generic one (nextbsd/nextbsd#816, 28.0).
INSTALLS_WITHOUT_ICON = {
    "mandelbrot",  # NSIcon names assets/Mandelbrot.svg; installed flat, and SVG
    "nx-void",     # no NSIcon; NX_Void.tiff isn't named
}

# What NextBSD ships: the NextBSD-desktop package's apps in
# /System/Applications, and its system UI in /System/Library/CoreServices
# (Workspace, the Dock, loginwindow, Help, ScreenCaptureAgent, and
# NextBSD-gnustep's GSSpeechServer), which nextbsd-gnustep-apps also installs in ~/Applications
# for now. An app that builds one of these names isn't listed, since it would
# take NextBSD's app's place; and Software doesn't take a bundle of one of
# these names for a catalog app it didn't install itself.
NEXTBSD_APPS = ["Bluetooth", "Date & Time", "Displays", "Dock", "Energy",
                "GSSpeechServer", "Help", "InnerSpace", "Installer", "Keyboard",
                "Language & Region", "loginwindow", "Mouse", "Network",
                "Preview", "Printers", "Scanner", "ScreenCaptureAgent",
                "Screenshot", "Software", "Sound", "Terminal", "TextEdit",
                "Trackpad", "Update", "Users & Login", "Video", "Webcam",
                "Workspace", "XLibre"]


def left_out(app, icons):
    if app.get("shipsWithNextBSD"):
        return "ships in /System/Applications"
    if app["id"] in DESKTOP:
        return "part of the desktop"
    if app.get("kind") == "preference pane" or app["id"] == "systempreferences":
        return "preference pane (NextBSD's settings apps cover it)"
    if app["id"] in WRITES_SYSTEM:
        return "copies files into /System itself"
    if app["id"] in DOES_NOT_BUILD:
        return "doesn't build from its repository"
    if app["id"] in NOT_FOR_NEXTBSD:
        return "can't work on NextBSD as written"
    if app["id"] in CHANGES_DESKTOP_SETTINGS:
        return "changes the desktop's settings for every app"
    if app["id"] in INSTALLS_WITHOUT_ICON:
        return "installs without an icon"
    if app["id"] in REPLACED_BY_NEXTBSD:
        return "NextBSD is replacing it with its own app"
    if app["id"] in NEEDS_LIBRARY:
        return "needs %s, which NextBSD doesn't ship yet" % NEEDS_LIBRARY[app["id"]]
    if app.get("appName", app["name"]) in NEXTBSD_APPS:
        return "builds %s.app, which NextBSD ships" % app.get("appName",
                                                              app["name"])
    if icons.get(app["id"], {}).get("status") != "ok":
        return "no app icon in its repository"
    return None


def origin(repo):
    if repo.startswith("nu-gap/"):
        return "nu-gap"
    if repo.startswith("webkit-on-gnustep/"):
        return "webkit-on-gnustep"
    if (repo.startswith("nextbsd/") or repo.startswith("nextbsd-apps/")
            or repo.startswith("pkgdemon/")):
        # pkgdemon is NextBSD's author: those apps are NextBSD's own too.
        return "NextBSD"
    return "Gershwin"


def icon_file(app_id, source_path):
    """The icon's name in Resources/CatalogIcons: the app's id and its own
    format. An .icns is converted to PNG, which GNUstep reads unaided."""
    ext = os.path.splitext(source_path)[1].lower()
    if ext in (".tif", ".tiff"):
        ext = ".tiff"
    elif ext != ".png":
        ext = ".png"
    return app_id + ext


def main():
    with open(os.path.join(HERE, "apps.json"), encoding="utf-8") as f:
        data = json.load(f)
    with open(os.path.join(HERE, "icon-sources.json"), encoding="utf-8") as f:
        icons = json.load(f)
    with open(os.path.join(HERE, "build-catalog.plist"), "rb") as f:
        build = {}
        for entry in plistlib.load(f):
            url = entry["GitURL"].rstrip("/")
            if url.endswith(".git"):
                url = url[:-4]
            build[(entry["Name"], url)] = entry

    apps = []
    for app in data["apps"]:
        why = left_out(app, icons)
        if why:
            print("left out: %-24s %s" % (app["name"], why))
            continue
        repo = app["repo"]
        url = "https://github.com/" + repo
        entry = {
            "Identifier": app["id"],
            "Name": app["name"],
            "AppName": app.get("appName", app["name"]),
            "Description": app["description"],
            "Category": app["category"],
            # An app NextBSD carries in a fork keeps its maker's origin
            # ("origin") and says whose work it's built on ("basedOn").
            "Origin": app.get("origin", origin(repo)),
            "ListedIn": app["listedIn"],
            "Repository": repo,
            "GitURL": url,
        }
        if app.get("path"):
            entry["RepositoryPath"] = app["path"]
            entry["MakefilePath"] = app["path"] + "/GNUmakefile"
        # Build.app's make arguments, where it builds the same repository.
        b = build.get((app["name"], url))
        if b:
            for key in ("MakefilePath", "MakeArgs", "Submodules"):
                if key in b:
                    entry[key] = b[key]
        # Our own correction where Build.app's catalog is out of date: a
        # makefilePath of null builds from the top of the repository.
        if "makefilePath" in app:
            if app["makefilePath"]:
                entry["MakefilePath"] = app["makefilePath"]
            else:
                entry.pop("MakefilePath", None)
        alternatives = list(app.get("alternatives", []))
        for (name, burl), b in sorted(build.items()):
            if name == app["name"] and burl != url:
                alt = burl.replace("https://github.com/", "")
                if "MakefilePath" in b:
                    alt += "/" + os.path.dirname(b["MakefilePath"])
                alternatives.append(alt)
        if alternatives:
            entry["Alternatives"] = alternatives
        if app.get("basedOn"):
            entry["BasedOn"] = app["basedOn"]
        if app.get("requires"):
            entry["Requires"] = app["requires"]
        # Built for this computer's architecture only, not universal
        # (nextbsd/nextbsd#839): WebKit's engine finds its own libraries and
        # helper programs next to itself, which the universal layout moves.
        if app.get("thisArchitectureOnly"):
            entry["ThisArchitectureOnly"] = True
        if app.get("universalMakeArgs"):
            entry["UniversalMakeArgs"] = app["universalMakeArgs"]
        source = icons[app["id"]]["path"]
        entry["Icon"] = icon_file(app["id"], source)
        entry["IconSource"] = source
        apps.append(entry)

    for app in apps:
        if app["Category"] not in CATEGORIES:
            sys.exit("%s: unknown category %s" % (app["Name"], app["Category"]))

    libraries = []
    for lib in data["libraries"]:
        entry = {"Identifier": lib["id"], "Name": lib["name"],
                 "Description": lib["description"],
                 "Repository": lib["repo"],
                 "GitURL": "https://github.com/" + lib["repo"]}
        # A library in one folder of a larger repository.
        if lib.get("path"):
            entry["RepositoryPath"] = lib["path"]
            entry["MakefilePath"] = lib["path"] + "/GNUmakefile"
        if lib.get("thisArchitectureOnly"):
            entry["ThisArchitectureOnly"] = True
        # Make arguments for a universal build only, given once per
        # architecture with {cpu} (x86_64, aarch64) and {arch} (amd64, arm64)
        # filled in: WebKit's engine, framework and plugins install whole
        # into a folder per architecture (nextbsd/apps-software#78).
        if lib.get("universalMakeArgs"):
            entry["UniversalMakeArgs"] = lib["universalMakeArgs"]
        libraries.append(entry)

    catalog = {"Categories": CATEGORIES, "Apps": apps, "Libraries": libraries,
               "NextBSDApps": NEXTBSD_APPS}
    with open(OUT, "wb") as f:
        plistlib.dump(catalog, f, sort_keys=False)
    print("%d apps, %d libraries -> %s" % (len(apps), len(libraries),
                                           os.path.normpath(OUT)))


if __name__ == "__main__":
    main()
