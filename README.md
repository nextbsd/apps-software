# Software

Software is NextBSD's app store: one place to find, install, update and
remove GNUstep apps. It brings together three sources:

- **Build.app's catalog** from Gershwin
  ([Catalog.plist](https://github.com/gershwin-desktop/gershwin-components/blob/dev/Build/Resources/Catalog.plist)).
- **[gershwin-components](https://github.com/gershwin-desktop/gershwin-components)**
  itself: its apps, such as Processes, Console, DiskUtility and Stickies.
- **[nu-gap](https://github.com/nu-gap)**: the GAP apps and libraries carried
  forward.

Software is planned in
[nextbsd/nextbsd#655](https://github.com/nextbsd/nextbsd/issues/655) (epic
E43), with design notes in the [wiki](https://github.com/nextbsd/apps-software/wiki).
The first version of the app is in [`Software/`](Software).

## Building

```sh
gmake ADDITIONAL_LIB_DIRS="-L/usr/X11/lib"
gmake install    # Software.app in ~/Applications
```

Software.app shows the bundled catalog: Featured, Categories, a sortable app
list with each app's details, Installed, Updates and the libraries, and
Software → Preferences… for where new apps go. **Install** builds the app
from source for the user, as Gershwin's Build.app does: a shallow `git
clone`, the libraries it needs, `configure` where there is one, then `gmake`
and `gmake install` with the catalog's make arguments and
`GNUSTEP_INSTALLATION_DOMAIN=USER` on the command line, so it lands in
`~/Applications` even for gershwin-components. The build runs on a thread of
its own, with progress and a log (also in `~/Library/Logs/Software`). For
This computer and Network, the app is built into a staging folder and
SettingsHelper copies it into place after an administrator approves.

**Updates:** Software records the commit each app was built from. At
launch, and when you click Check Now, it compares that commit with the newest
one in the app's repository: for a GitHub repository, from the GitHub API
(for an app in one folder of a larger repository, only commits touching that
folder), and otherwise from `git ls-remote`. Apps installed before Software
recorded commits are compared by when they were built. **Update** builds the
app again from its newest source, and **Update All** does every app with
an update.

**Removal:** Remove… takes an app away from its location, asking an
administrator for `/Local/Applications` and `/Network/Applications`. Its
documents and preferences stay.

**Libraries:** an app's required libraries are built and installed with it,
in the same domain, from a folder of a larger repository where that's where
they live. Catalog → Libraries lists each one with the apps that use it.
Libraries stay installed when their last app is removed.

**Forks:** where an app needs a fix to build or show its icon on NextBSD,
the catalog uses a NextBSD fork and says whose work it's based on
(`origin` and `basedOn` in `catalog/apps.json`).

Installed apps are found in `~/Applications`, `/Local/Applications` and
`/Network/Applications`. Software doesn't install an app that would take
the place of one NextBSD ships (Terminal.app, say).

## Mockup

[`mockups/software.html`](mockups/software.html) is an interactive HTML
prototype in the NextBSD theme. Download it and open it in a browser; it's a
single file with the app icons built in. Ratings, sizes, versions and
download counts in it are made up, and administrator authentication is
simulated.

## Rules

- **Where apps go:** the user picks, per app and as a default:
  - **User**: `~/Applications`, just for them, no password.
  - **This computer**: `/Local/Applications`, for all users; needs an
    administrator.
  - **Network**: `/Network/Applications`, shared over the network; needs an
    administrator.

  Removing an app from the last two needs an administrator too.
- **Never /System.** Software never installs into or changes anything under
  `/System`, which belongs to NextBSD. gershwin-components builds into the
  SYSTEM domain by default; Software builds it for the domain the user chose
  instead, and leaves out components that copy files into `/System`
  themselves.
- **Not listed:** apps NextBSD already ships, in `/System/Applications` or
  `/System/Library/CoreServices` (Workspace, the Dock, loginwindow); the
  desktop's own parts (Menu, Dock, file managers, virtual desktops, login
  panels, window managers); preference panes, which NextBSD's settings apps
  cover; apps without an app icon; and apps that change the desktop's
  settings for every app (MarkdownViewer sets its own theme, #824).
- **Every app shows its origin** (nu-gap or Gershwin) after its category.
- **The catalog ships with Software.** The catalog and every listed app's icon
  are bundled in Software.app, so the store opens instantly and offline.
  Adding an app is a PR to this repository; users get it with the next
  Software package through `pkg upgrade`.

## Catalog data

- [`catalog/software-data.json`](catalog/software-data.json): the three
  sources as collected for the mockup (`buildCatalog`, `gershwinComponents`,
  `nuGap`).
- [`catalog/apps.json`](catalog/apps.json): every app and library from
  them, with its category, as the mockup has them, plus Ycode from
  NextBSD's fork of libs-xcode. Adding an app starts here.
- [`catalog/icon-sources.json`](catalog/icon-sources.json): where each app's
  icon was found in its repository, or why none was.
- [`catalog/build-catalog.plist`](catalog/build-catalog.plist): Build.app's
  `Resources/Catalog.plist` (gershwin-components `dev`, f9e6712), for the
  make arguments.
- [`catalog/make-catalog.py`](catalog/make-catalog.py) makes
  `Software/Resources/Catalog.plist` from them, applying the rules above;
  [`catalog/fetch-icons.py`](catalog/fetch-icons.py) fetches the listed
  apps' icons into `Software/Resources/CatalogIcons` and writes its
  `CREDITS`.

## License

BSD 2-Clause. See [LICENSE](LICENSE). This covers Software's own code.

The app icons in the mockup, and the catalog icons Software will ship, belong
to their projects. [`catalog/icon-sources.json`](catalog/icon-sources.json)
lists where each one comes from.
