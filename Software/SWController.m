/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 */

#import "SWController.h"
#import "SWViews.h"

/* Marks text that is localized where it is used (extract-strings.py). */
#define NBMark(s) s
#import "NBAuthorization.h"
#import "NBAuthorizationPanel.h"
#import "NBSettingsHelper.h"
#import <GNUstepBase/GNUstep.h>

/* This computer and Network (nextbsd/apps-software#4): SettingsHelper's
   SoftwareInstall and SoftwareRemove, an administrator's. */
#define SWSoftwareRight @"org.nextbsd.settings.software"

/* Layout, in points, from the mockup. */
#define SWWindowWidth 1120.0
#define SWWindowHeight 760.0
#define SWToolbarHeight 36.0
#define SWStatusHeight 22.0
#define SWSourceWidth 200.0
#define SWPad 24.0
#define SWCardWidth 112.0
#define SWCardHeight 122.0
#define SWTileWidth 170.0
#define SWTileHeight 52.0
#define SWSideWidth 140.0

/* Spacing from the theme's AppearanceMetrics.h (nextbsd/nextbsd#871).
   SWPad above is METRICS_CONTENT_SIDE_MARGIN. */
#define SWTopMargin 15.0	/* METRICS_CONTENT_TOP_MARGIN */
#define SWBottomMargin 20.0	/* METRICS_CONTENT_BOTTOM_MARGIN */
#define SWButtonGap 12.0	/* METRICS_BUTTON_HORIZ_INTERSPACE */
#define SWButtonVGap 12.0	/* METRICS_BUTTON_VERT_INTERSPACE */
#define SWLabelGap 8.0		/* METRICS_SPACE_8: a control and its label */
#define SWGroupGap 20.0		/* METRICS_SPACE_20: two groups */
#define SWBoxInset 16.0		/* METRICS_SPACE_16: a box's edge and content */

/* Where new apps go unless the Install pop-up says otherwise. */
#define SWDefaultLocationKey @"SWDefaultLocation"

/* Featured, in order: NextBSD's own Browser (WebKit) and Server, then
   Colloquy and Quassel (nextbsd/nextbsd#743, #744). Any not in the
   catalog are skipped. */
#define SWHeroApps @"browser", @"server", @"colloquy", @"quassel"
#define SWNewApps @"quassel", @"world-clock", @"the-unarchiver", \
  @"scoremaker", @"server", @"stickies", @"colloquy", @"whisper", \
  @"flexisheet", @"laternamagica", @"talksoup", @"gomoku"
#define SWFeaturedCount 7

/* A row in the source list. */
@interface SWSourceItem : NSObject
{
@public
  NSString *key;		/* "featured", "category:Games", ... */
  NSString *title;
  NSImage *icon;
  NSArray *children;
  BOOL heading;
}
+ (SWSourceItem *)itemWithKey:(NSString *)key title:(NSString *)title
                         icon:(NSImage *)icon;
@end

@implementation SWSourceItem

+ (SWSourceItem *)itemWithKey:(NSString *)aKey title:(NSString *)aTitle
                         icon:(NSImage *)anIcon
{
  SWSourceItem *item = AUTORELEASE ([[self alloc] init]);

  item->key = [aKey copy];
  item->title = [aTitle copy];
  item->icon = RETAIN (anIcon);
  item->heading = anIcon == nil;
  return item;
}

- (void)dealloc
{
  RELEASE (key);
  RELEASE (title);
  RELEASE (icon);
  RELEASE (children);
  [super dealloc];
}

@end

static NSDictionary *
SWRoute (NSString *view, NSString *key, id value)
{
  return [NSDictionary dictionaryWithObjectsAndKeys:view, @"View",
                       value, key, nil];
}

/* Where the catalog entry came from, in words. */
static NSString *
SWListedInText (NSString *listedIn)
{
  if ([listedIn isEqual:@"Build.app"])
    return NSLocalizedString(@"Gershwin Build.app's catalog", nil);
  return listedIn;
}

static NSArray *
SWArray (NSString *first, ...)
{
  NSMutableArray *list = [NSMutableArray array];
  va_list ap;
  NSString *s;

  va_start (ap, first);
  for (s = first; s != nil; s = va_arg (ap, NSString *))
    [list addObject:s];
  va_end (ap);
  return list;
}

static NSScrollView *
SWScroll (NSRect frame)
{
  NSScrollView *scroll = AUTORELEASE ([[NSScrollView alloc] initWithFrame:frame]);

  [scroll setHasVerticalScroller:YES];
  [scroll setHasHorizontalScroller:NO];
  [scroll setBorderType:NSNoBorder];
  [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [scroll setDrawsBackground:YES];
  [scroll setBackgroundColor:SWBackgroundColor ()];
  return scroll;
}

/* A table in a scroll view; columns are {identifier, title, width}. */
static NSTableView *
SWTable (NSScrollView *scroll, NSArray *columns, id owner)
{
  NSTableView *table = AUTORELEASE ([[NSTableView alloc]
                                      initWithFrame:[[scroll contentView]
                                                      bounds]]);
  NSUInteger i;

  for (i = 0; i + 2 < [columns count]; i += 3)
    {
      NSTableColumn *column = AUTORELEASE ([[NSTableColumn alloc]
          initWithIdentifier:[columns objectAtIndex:i]]);

      [[column headerCell] setStringValue:
                             NSLocalizedString ([columns objectAtIndex:i + 1], nil)];
      [column setWidth:[[columns objectAtIndex:i + 2] floatValue]];
      [column setEditable:NO];
      [[column dataCell] setEditable:NO];
      [[column dataCell] setLineBreakMode:NSLineBreakByTruncatingTail];
      [column setResizingMask:NSTableColumnUserResizingMask
                              | NSTableColumnAutoresizingMask];
      [table addTableColumn:column];
    }
  [table setRowHeight:24];
  [table setGridStyleMask:NSTableViewGridNone];
  [table setAllowsEmptySelection:YES];
  [table setAllowsMultipleSelection:NO];
  [table setAllowsColumnReordering:NO];
  [table setColumnAutoresizingStyle:NSTableViewLastColumnOnlyAutoresizingStyle];
  [table setAutoresizingMask:NSViewWidthSizable];
  [table setDataSource:owner];
  [table setDelegate:owner];
  [table setTarget:owner];
  [scroll setDocumentView:table];
  [scroll setBorderType:NSBezelBorder];
  return table;
}

@interface SWController (Private)
- (void)buildMenu;
- (void)buildWindow;
- (void)buildSourceItems;
- (NSButton *)toolButton:(NSString *)title glyph:(NSString *)glyph
                       x:(CGFloat)x width:(CGFloat)width action:(SEL)action
                      in:(NSView *)bar;

- (void)go:(NSDictionary *)newRoute;
- (void)replaceRoute:(NSDictionary *)newRoute;
- (void)show;
- (NSString *)sourceKeyForRoute:(NSDictionary *)r;
- (void)syncChrome;
- (void)setStatus:(NSString *)text;
- (void)hostResized:(NSNotification *)note;
- (void)reshow:(id)unused;

- (NSView *)featuredView:(NSRect)frame;
- (NSView *)categoriesView:(NSRect)frame;
- (CGFloat)addTilesTo:(NSView *)view y:(CGFloat)y width:(CGFloat)width;
- (CGFloat)addCards:(NSArray *)apps to:(NSView *)view y:(CGFloat)y
              width:(CGFloat)width;
- (NSView *)listView:(NSRect)frame;
- (NSArray *)appsForRoute:(NSDictionary *)r;
- (NSString *)titleForRoute:(NSDictionary *)r;
- (void)sortList;
- (void)showDetail;
- (NSView *)detailFor:(NSDictionary *)app width:(CGFloat)width;
- (CGFloat)addActionsFor:(NSDictionary *)app to:(NSView *)view y:(CGFloat)y;
- (NSView *)installedView:(NSRect)frame;
- (NSView *)updatesView:(NSRect)frame;
- (NSView *)librariesView:(NSRect)frame;
- (NSView *)titledView:(NSRect)frame title:(NSString *)title
              subtitle:(NSString *)subtitle body:(NSView **)body;

- (SWLocation)defaultLocation;
- (SWLocation)locationFor:(NSDictionary *)app;
- (NSDictionary *)selectedApp;
- (void)openApp:(NSDictionary *)app;
- (void)showLogFor:(NSDictionary *)app;
@end

@implementation SWController

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  RELEASE (catalog);
  RELEASE (window);
  RELEASE (toolButtons);
  RELEASE (sourceItems);
  RELEASE (route);
  RELEASE (history);
  RELEASE (listApps);
  RELEASE (sortKey);
  RELEASE (installedApps);
  RELEASE (updates);
  RELEASE (updateApps);
  RELEASE (installers);
  RELEASE (logs);
  RELEASE (locationChoices);
  RELEASE (prefsPanel);
  RELEASE (logPanel);
  RELEASE (logShown);
  [super dealloc];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note
{
  NSImage *icon = [NSImage imageNamed:@"Software.png"];

  if (icon != nil)
    [NSApp setApplicationIconImage:icon];
  catalog = [[SWCatalog alloc] initWithBundle:[NSBundle mainBundle]];
  history = [[NSMutableArray alloc] init];
  historyIndex = -1;
  sortKey = @"Name";
  sortAscending = YES;
  installers = [[NSMutableDictionary alloc] init];
  logs = [[NSMutableDictionary alloc] init];
  locationChoices = [[NSMutableDictionary alloc] init];
  [self buildMenu];
  [self buildSourceItems];
  [self buildWindow];
  updates = [[SWUpdates alloc] initWithDelegate:self];
  [self go:SWRoute (@"Featured", nil, nil)];
  [window makeKeyAndOrderFront:self];
  [self checkForUpdates:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
  return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app
{
  NSEnumerator *e = [installers objectEnumerator];
  SWInstaller *installer;
  BOOL busy = NO;

  while ((installer = [e nextObject]) != nil)
    busy = busy || [installer isRunning];
  if (busy
      && NSRunAlertPanel (NSLocalizedString(@"Quit Software?", nil),
                          NSLocalizedString(@"An app is still being installed. Quitting stops "
                          @"its build.", nil),
                          NSLocalizedString(@"Keep Installing", nil), NSLocalizedString(@"Quit", nil), nil)
         == NSAlertDefaultReturn)
    return NSTerminateCancel;
  e = [installers objectEnumerator];
  while ((installer = [e nextObject]) != nil)
    [installer cancel];
  return NSTerminateNow;
}

/* ---- actions ---- */

- (void)back:(id)sender
{
  if (historyIndex > 0)
    {
      historyIndex--;
      ASSIGN (route, [history objectAtIndex:historyIndex]);
      [self show];
    }
}

- (void)forward:(id)sender
{
  if (historyIndex + 1 < (NSInteger) [history count])
    {
      historyIndex++;
      ASSIGN (route, [history objectAtIndex:historyIndex]);
      [self show];
    }
}

- (void)showFeatured:(id)sender
{
  [self go:SWRoute (@"Featured", nil, nil)];
}

- (void)showCategories:(id)sender
{
  [self go:SWRoute (@"Categories", nil, nil)];
}

- (void)showInstalled:(id)sender
{
  [self go:SWRoute (@"Installed", nil, nil)];
}

- (void)showUpdates:(id)sender
{
  [self go:SWRoute (@"Updates", nil, nil)];
}

- (void)showAllApps:(id)sender
{
  [self go:SWRoute (@"List", nil, nil)];
}

- (void)showGames:(id)sender
{
  [self go:SWRoute (@"List", @"Category", @"Games")];
}

- (void)findApps:(id)sender
{
  [window makeFirstResponder:searchField];
}

- (void)search:(id)sender
{
  NSString *text = [[searchField stringValue]
                     stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];

  if ([text length] == 0)
    {
      if ([route objectForKey:@"Search"] != nil)
        [self back:nil];
      return;
    }
  /* Typing refines the search; it doesn't add a step to go back to. */
  if ([route objectForKey:@"Search"] != nil)
    [self replaceRoute:SWRoute (@"List", @"Search", text)];
  else
    [self go:SWRoute (@"List", @"Search", text)];
}

/* A card or tile: an app's identifier or "category:Name". */
- (void)cardClicked:(id)sender
{
  NSString *what = [sender representedObject];

  if ([what hasPrefix:@"category:"])
    [self go:SWRoute (@"List", @"Category", [what substringFromIndex:9])];
  else
    [self go:SWRoute (@"List", @"App", what)];
}

- (void)heroDetails:(id)sender
{
  [self go:SWRoute (@"List", @"App", [[sender cell] representedObject])];
}

- (void)heroDot:(id)sender
{
  heroIndex = [sender tag];
  [self show];
}

- (void)sourceClicked:(id)sender
{
  SWSourceItem *item = [sourceList itemAtRow:[sourceList selectedRow]];
  NSString *key;

  if (selectingSource || item == nil || item->heading)
    return;
  key = item->key;
  if ([key hasPrefix:@"category:"])
    [self go:SWRoute (@"List", @"Category", [key substringFromIndex:9])];
  else if ([key isEqual:@"all"])
    [self go:SWRoute (@"List", nil, nil)];
  else
    [self go:SWRoute ([key capitalizedString], nil, nil)];
}

- (void)install:(id)sender
{
  [self installIdentifier:[[sender cell] representedObject]];
}

/* Installing an installed app builds it again from its newest source:
   that's how it's updated. */
- (void)installIdentifier:(NSString *)wanted
{
  NSDictionary *app = [catalog appWithIdentifier:wanted];
  NSString *identifier = [app objectForKey:@"Identifier"];
  NSMutableArray *libraries = [NSMutableArray array];
  NSArray *requires = [app objectForKey:@"Requires"];
  NSDictionary *info = [catalog installInfoForApp:app];
  /* An update goes where the app is; a new install where it's chosen. */
  SWLocation location = info != nil
    ? (SWLocation) [[info objectForKey:@"Location"] intValue]
    : [self locationFor:app];
  SWInstaller *installer;
  NSString *bundle;
  NSUInteger i;

  if (app == nil || [[installers objectForKey:identifier] isRunning])
    return;
  /* Installing puts AppName.app in the location's Applications, over
     whatever is there: never over NextBSD's own app, and only over
     another app when the user says so. */
  bundle = [[SWLocationPath (location)
              stringByAppendingPathComponent:[app objectForKey:@"AppName"]]
             stringByAppendingPathExtension:@"app"];
  if ([catalog isNextBSDAppName:[app objectForKey:@"AppName"]]
      && ![catalog isInstalled:app])
    {
      NSRunAlertPanel (NSLocalizedString(@"Can't Install", nil),
                       [NSString stringWithFormat:
                                   NSLocalizedString(@"%@ builds %@.app, the name of an app "
                                 @"NextBSD comes with. Installing it would "
                                 @"take that app's place, so Software "
                                 @"doesn't.", nil),
                                 [app objectForKey:@"Name"],
                                 [app objectForKey:@"AppName"]],
                       @"OK", nil, nil);
      return;
    }
  if ([[NSFileManager defaultManager] fileExistsAtPath:bundle]
      && ![catalog isInstalled:app]
      && NSRunAlertPanel (NSLocalizedString(@"Replace It?", nil),
                          [NSString stringWithFormat:
                                      NSLocalizedString(@"There's already a %@.app in "
                                    @"%@ that Software didn't "
                                    @"install for %@. Installing %@ "
                                    @"replaces it.", nil),
                                    [app objectForKey:@"AppName"],
                                    SWLocationDisplayPath (location),
                                    [app objectForKey:@"Name"],
                                    [app objectForKey:@"Name"]],
                          NSLocalizedString(@"Cancel", nil), NSLocalizedString(@"Replace", nil), nil)
         == NSAlertDefaultReturn)
    return;
  for (i = 0; i < [requires count]; i++)
    {
      NSDictionary *library = [catalog libraryWithIdentifier:
                                         [requires objectAtIndex:i]];

      if (library != nil)
        [libraries addObject:library];
    }
  installer = AUTORELEASE ([[SWInstaller alloc] initWithApp:app
                                                  libraries:libraries
                                                   location:location
                                                   delegate:self]);
  [installers setObject:installer forKey:identifier];
  [logs setObject:[NSMutableString string] forKey:identifier];
  [installer start];
  [self setStatus:[NSString stringWithFormat:
                              [catalog isInstalled:app]
                              ? NSLocalizedString(@"Updating %@ %@…", nil)
                              : NSLocalizedString(@"Installing %@ %@…", nil),
                            [app objectForKey:@"Name"],
                            location == SWLocationLocal
                            ? NSLocalizedString(@"for this computer", nil)
                            : location == SWLocationNetwork
                            ? NSLocalizedString(@"for the network", nil)
                            : NSLocalizedString(@"for you", nil)]];
  /* The Install button is in the detail: not from inside its action. */
  [self performSelector:@selector (showDetail) withObject:nil afterDelay:0];
}

- (void)cancelInstall:(id)sender
{
  [[installers objectForKey:[[sender cell] representedObject]] cancel];
}

- (void)locationChanged:(id)sender
{
  /* Each item carries the app's identifier: GNUstep's pop-up cell keeps
     its represented object in the selected item, so the cell's own is
     the new choice's, not the one set when the pop-up was made. */
  NSString *identifier = [[sender selectedItem] representedObject];

  if (identifier == nil)
    return;
  [locationChoices setObject:[NSNumber numberWithInteger:
                                         [sender indexOfSelectedItem]]
                      forKey:identifier];
  /* Not while the pop-up is still in its action: it's in the detail. */
  [self performSelector:@selector (showDetail) withObject:nil afterDelay:0];
}

- (void)open:(id)sender
{
  [self openApp:[catalog appWithIdentifier:[[sender cell] representedObject]]];
}

- (void)openInstalled:(id)sender
{
  NSInteger row = [installedTable selectedRow];

  if (row >= 0 && row < (NSInteger) [installedApps count])
    [self openApp:[installedApps objectAtIndex:row]];
}

/* Remove…: asks, then moves the app to the Trash (SWCatalog
   -removeApp:error:). Its documents and preferences stay, as on a Mac. */
- (void)removeApp:(NSDictionary *)app
{
  NSString *name = [app objectForKey:@"Name"];
  NSString *why = nil;

  if (app == nil)
    return;
  if (![catalog canRemoveApp:app])
    {
      NSRunAlertPanel (NSLocalizedString(@"Software", nil),
                       NSLocalizedString(@"%@ comes with NextBSD and can't be removed.", nil),
                       @"OK", nil, nil, name);
      return;
    }
  /* This computer, Network: an administrator, and SettingsHelper removes
     it (no Trash: it isn't the user's). */
  {
    NSDictionary *info = [catalog installInfoForApp:app];
    SWLocation where = (SWLocation) [[info objectForKey:@"Location"] intValue];

    if (SWLocationNeedsAdmin (where))
      {
        NBAuthorization *auth;
        int status;

        if ([[installers objectForKey:[app objectForKey:@"Identifier"]] isRunning])
          return;
        if (NSRunAlertPanel ([NSString stringWithFormat:NSLocalizedString(@"Remove %@?", nil), name],
                             NSLocalizedString(@"%@ is removed from %@ for everyone on this "
                             @"computer. Their documents and preferences stay.", nil),
                             NSLocalizedString(@"Remove", nil), NSLocalizedString(@"Cancel", nil), nil, name,
                             SWLocationDisplayPath (where))
            != NSAlertDefaultReturn)
          return;
        auth = [NBAuthorization authorizationWithRight:SWSoftwareRight];
        if (![NBAuthorizationPanel obtainAuthorization:auth
                                                reason:[NSString stringWithFormat:
                                                                   NSLocalizedString(@"remove %@", nil), name]
                                             forWindow:window])
          return;
        status = [NBSettingsHelper removeSoftware:
                                     [[info objectForKey:@"Path"] lastPathComponent]
                                         location:(int) where
                                    authorization:auth];
        if (status != NBAuthorizationOK)
          {
            NSRunAlertPanel (NSLocalizedString(@"Software", nil), NSLocalizedString(@"%@ couldn't be removed: %@", nil),
                             @"OK", nil, nil, name,
                             [NBAuthorization messageForStatus:status]);
            return;
          }
        [catalog forgetApp:app];
        [updates markCurrent:[app objectForKey:@"Identifier"]];
        [self setStatus:[NSString stringWithFormat:NSLocalizedString(@"%@ was removed.", nil), name]];
        [sourceList reloadData];
        if ([[route objectForKey:@"View"] isEqual:@"List"])
          {
            [appTable reloadData];
            [self showDetail];
          }
        else if (![[route objectForKey:@"View"] isEqual:@"Featured"])
          [self show];
        return;
      }
  }
  /* not while it's being built (a finished installer stays for its log) */
  if ([[installers objectForKey:[app objectForKey:@"Identifier"]] isRunning])
    return;
  if (NSRunAlertPanel ([NSString stringWithFormat:NSLocalizedString(@"Remove %@?", nil), name],
                       NSLocalizedString(@"%@ is moved to the Trash. Your documents and its "
                       @"preferences stay.", nil),
                       NSLocalizedString(@"Move to Trash", nil), NSLocalizedString(@"Cancel", nil), nil, name)
      != NSAlertDefaultReturn)
    return;
  if (![catalog removeApp:app error:&why])
    {
      NSRunAlertPanel (NSLocalizedString(@"Software", nil), NSLocalizedString(@"%@ couldn't be removed. %@", nil),
                       @"OK", nil, nil, name, why ?: @"");
      return;
    }
  [updates markCurrent:[app objectForKey:@"Identifier"]];
  [self setStatus:[NSString stringWithFormat:NSLocalizedString(@"%@ was moved to the Trash.", nil),
                            name]];
  [sourceList reloadData];
  if ([[route objectForKey:@"View"] isEqual:@"List"])
    {
      [appTable reloadData];
      [self showDetail];
    }
  else if (![[route objectForKey:@"View"] isEqual:@"Featured"])
    [self show];
}

- (void)remove:(id)sender
{
  [self removeApp:[catalog appWithIdentifier:[[sender cell] representedObject]]];
}

- (void)removeInstalled:(id)sender
{
  NSInteger row = [installedTable selectedRow];

  if (row >= 0 && row < (NSInteger) [installedApps count])
    [self removeApp:[installedApps objectAtIndex:row]];
}

- (void)showInstalledInStore:(id)sender
{
  NSInteger row = [installedTable selectedRow];

  if (row >= 0 && row < (NSInteger) [installedApps count])
    [self go:SWRoute (@"List", @"App", [[installedApps objectAtIndex:row]
                                          objectForKey:@"Identifier"])];
}

- (void)showLog:(id)sender
{
  [self showLogFor:[catalog appWithIdentifier:[[sender cell] representedObject]]];
}

- (void)showPreferences:(id)sender
{
  if (prefsPanel == nil)
    {
      NSView *content;
      NSBox *box;
      NSButtonCell *prototype;
      NSString *note;
      int i;

      /* The note at the bottom, the box over it, its radio buttons and
         their details inside it. */
      /* One row for each place offered: two, or three with Network
         (joined to a server). The details line up with their rows. */
      const CGFloat panelW = 520, noteH = 52;
      const CGFloat rowH = 34, matrixW = 130;
      const CGFloat matrixH = SWLocationsOffered () * rowH;
      const CGFloat boxH = matrixH + 2 * SWBoxInset + 20; /* + its title */
      const CGFloat boxY = SWBottomMargin + noteH + SWGroupGap;

      prefsPanel = [[NSPanel alloc]
          initWithContentRect:NSMakeRect (240, 300, panelW,
                                          boxY + boxH + SWTopMargin)
                    styleMask:NSTitledWindowMask | NSClosableWindowMask
                      backing:NSBackingStoreBuffered
                        defer:YES];
      [prefsPanel setTitle:NSLocalizedString(@"Software Preferences", nil)];
      [prefsPanel setReleasedWhenClosed:NO];
      content = [prefsPanel contentView];
      box = AUTORELEASE ([[NSBox alloc]
                           initWithFrame:NSMakeRect (SWPad, boxY,
                                                     panelW - 2 * SWPad,
                                                     boxH)]);
      [box setTitle:NSLocalizedString(@"Install new apps for", nil)];
      [content addSubview:box];
      prototype = AUTORELEASE ([[NSButtonCell alloc] init]);
      [prototype setButtonType:NSRadioButton];
      prefsMatrix = AUTORELEASE ([[NSMatrix alloc]
                                   initWithFrame:NSMakeRect (SWBoxInset,
                                                             SWBoxInset,
                                                             matrixW,
                                                             matrixH)
                                            mode:NSRadioModeMatrix
                                       prototype:prototype
                                    numberOfRows:SWLocationsOffered ()
                                 numberOfColumns:1]);
      [prefsMatrix setCellSize:NSMakeSize (matrixW, rowH)];
      for (i = 0; i < (int) SWLocationsOffered (); i++)
        {
          NSString *who = i == SWLocationUser ? NSLocalizedString(@"just you", nil)
            : (i == SWLocationLocal ? NSLocalizedString(@"every user of this computer", nil)
               : NSLocalizedString(@"every computer that shares it", nil));
          NSString *detail = [NSString stringWithFormat:@"%@ · %@%@",
                                       SWLocationDisplayPath ((SWLocation) i),
                                       who,
                                       SWLocationNeedsAdmin ((SWLocation) i)
                                         ? NSLocalizedString(@"\nNeeds an administrator", nil) : @""];

          [[prefsMatrix cellAtRow:i column:0]
            setTitle:SWLocationName ((SWLocation) i)];
          [[box contentView]
            addSubview:SWLabel (NSMakeRect (SWBoxInset + matrixW + SWLabelGap,
                                            SWBoxInset + matrixH
                                            - (i + 1) * rowH + 2, 290, 30),
                                detail, SWFont (11), SWSecondaryTextColor ())];
          [[[[[box contentView] subviews] lastObject] cell] setWraps:YES];
        }
      [prefsMatrix setTarget:self];
      [prefsMatrix setAction:@selector (defaultLocationChanged:)];
      [[box contentView] addSubview:prefsMatrix];
      note = NSLocalizedString(@"You can still choose a different place on each app's "
        @"Install pop-up. This computer and Network ask an administrator "
        @"to approve each install and removal. Network is offered when "
        @"this computer is joined to a server.", nil);
      [content addSubview:SWWrappingLabel (NSMakeRect (SWPad, SWBottomMargin,
                                                       panelW - 2 * SWPad,
                                                       noteH), note,
                                           SWSmallFont (),
                                           SWSecondaryTextColor ())];
    }
  [prefsMatrix selectCellAtRow:[self defaultLocation] column:0];
  [prefsPanel makeKeyAndOrderFront:self];
}

- (void)defaultLocationChanged:(id)sender
{
  [[NSUserDefaults standardUserDefaults]
    setInteger:[prefsMatrix selectedRow] forKey:SWDefaultLocationKey];
  [self showDetail];
}

/* ---- the installer ---- */

- (void)installer:(SWInstaller *)installer logged:(NSString *)text
{
  NSString *identifier = [[installer app] objectForKey:@"Identifier"];

  [[logs objectForKey:identifier] appendString:text];
  if (logPanel != nil && [logShown isEqual:identifier]
      && [logPanel isVisible])
    {
      NSTextStorage *storage = [logView textStorage];
      NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
                                            SWMonoFont (11), NSFontAttributeName,
                                          SWTextColor (),
                                          NSForegroundColorAttributeName, nil];
      NSAttributedString *line = [[NSAttributedString alloc]
                                   initWithString:text attributes:attrs];

      [storage appendAttributedString:line];
      RELEASE (line);
      [logView scrollRangeToVisible:NSMakeRange ([storage length], 0)];
    }
}

- (void)installerChanged:(SWInstaller *)installer
{
  if ([self selectedApp] != [installer app] || detailProgress == nil)
    return;
  [detailProgress setDoubleValue:[installer progress] * 100.0];
  [detailStep setStringValue:[installer step]];
}

/* This computer, Network: the build is in the installer's staging folder.
   An administrator approves (NBAuthorizationPanel), then SettingsHelper
   copies it into place. The staging folder goes either way. */
- (void)installStaged:(SWInstaller *)installer
{
  NSString *name = [[installer app] objectForKey:@"Name"];
  SWLocation where = [installer location];
  NBAuthorization *auth = [NBAuthorization authorizationWithRight:SWSoftwareRight];
  int status;

  if (![NBAuthorizationPanel obtainAuthorization:auth
                                          reason:[NSString stringWithFormat:
                                                             NSLocalizedString(@"install %@ for %@", nil),
                                                           name,
                                                           [SWLocationName (where)
                                                             lowercaseString]]
                                       forWindow:window])
    {
      [installer failAfterBuild:[NSString stringWithFormat:
                                            NSLocalizedString(@"Not installed: installing for %@ "
                                          @"needs an administrator's approval.", nil),
                                          SWLocationName (where)]];
      [installer removeStaging];
      return;
    }
  status = [NBSettingsHelper installSoftwareFrom:[installer stagingPath]
                                        location:(int) where
                                   authorization:auth];
  [installer removeStaging];
  if (status == NBAuthorizationOK)
    [installer noteInstalled];
  else
    [installer failAfterBuild:[NSString stringWithFormat:
                                          NSLocalizedString(@"Built, but it couldn't be copied "
                                        @"into %@: %@", nil),
                                        SWLocationDisplayPath (where),
                                        [NBAuthorization messageForStatus:status]]];
}

- (void)installerFinished:(SWInstaller *)installer
{
  NSString *name = [[installer app] objectForKey:@"Name"];

  if ([installer succeeded] && [installer stagingPath] != nil)
    [self installStaged:installer];
  if ([installer succeeded])
    {
      [catalog recordInstall:[installer app] atPath:[installer installedPath]
                      commit:[installer builtCommit]
                        date:[installer builtCommitDate]];
      [updates markCurrent:[[installer app] objectForKey:@"Identifier"]];
    }
  [catalog rescanInstalled];
  if ([installer succeeded])
    [self setStatus:[NSString stringWithFormat:NSLocalizedString(@"%@ is installed. %@", nil), name,
                              [installer result]]];
  else
    [self setStatus:[NSString stringWithFormat:@"%@: %@", name,
                              [installer result]]];
  [sourceList reloadData];
  if ([[route objectForKey:@"View"] isEqual:@"List"])
    {
      [appTable reloadData];
      [self showDetail];
    }
  else if (![[route objectForKey:@"View"] isEqual:@"Featured"])
    [self show];
}

/* ---- updates ---- */

- (void)checkForUpdates:(id)sender
{
  NSMutableArray *list = [NSMutableArray array];
  NSUInteger i;

  for (i = 0; i < [[catalog apps] count]; i++)
    if ([catalog isInstalled:[[catalog apps] objectAtIndex:i]])
      [list addObject:[[catalog apps] objectAtIndex:i]];
  [updates checkApps:list catalog:catalog];
  if (sender != nil)
    [self setStatus:NSLocalizedString(@"Checking for updates…", nil)];
  if ([[route objectForKey:@"View"] isEqual:@"Updates"])
    [self show];
}

- (void)updatesFinished:(SWUpdates *)checker
{
  NSUInteger n = [[checker identifiersWithUpdates] count];

  [sourceList reloadData];
  [self setStatus:n == 0 ? NSLocalizedString(@"Your apps are up to date.", nil)
                  : [NSString stringWithFormat:
                                n == 1 ? NSLocalizedString(@"An update is available.", nil)
                              : NSLocalizedString(@"%lu updates are available.", nil),
                              (unsigned long) n]];
  if ([[route objectForKey:@"View"] isEqual:@"Updates"])
    [self show];
}

- (void)updateSelected:(id)sender
{
  NSInteger row = [updatesTable selectedRow];

  if (row < 0 && [updateApps count] == 1)
    row = 0;
  if (row >= 0 && row < (NSInteger) [updateApps count])
    [self installIdentifier:[[updateApps objectAtIndex:row]
                              objectForKey:@"Identifier"]];
}

- (void)updateAll:(id)sender
{
  NSArray *list = AUTORELEASE (RETAIN (updateApps));
  NSUInteger i;

  for (i = 0; i < [list count]; i++)
    [self installIdentifier:[[list objectAtIndex:i]
                              objectForKey:@"Identifier"]];
}

/* ---- tables ---- */

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table
{
  if (table == appTable)
    return (NSInteger) [listApps count];
  if (table == installedTable)
    return (NSInteger) [installedApps count];
  if (table == libraryTable)
    return (NSInteger) [[catalog libraries] count];
  if (table == updatesTable)
    return (NSInteger) [updateApps count];
  return 0;
}

- (id)tableView:(NSTableView *)table
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row
{
  NSString *key = [column identifier];
  NSDictionary *item;

  if (table == libraryTable)
    {
      NSArray *users;
      NSMutableArray *names = [NSMutableArray array];
      NSUInteger i;

      item = [[catalog libraries] objectAtIndex:row];
      if (![key isEqual:@"UsedBy"])
        return [item objectForKey:key];
      users = [catalog appsRequiringLibrary:[item objectForKey:@"Identifier"]];
      for (i = 0; i < [users count]; i++)
        [names addObject:[[users objectAtIndex:i] objectForKey:@"Name"]];
      return [names count] > 0 ? [names componentsJoinedByString:@", "]
        : NSLocalizedString(@"No catalog app yet", nil);
    }
  if (table == updatesTable)
    {
      NSDictionary *r;
      NSDate *date;

      item = [updateApps objectAtIndex:row];
      if ([key isEqual:@"Name"])
        return [installers objectForKey:[item objectForKey:@"Identifier"]]
          && [[installers objectForKey:[item objectForKey:@"Identifier"]]
               isRunning]
          ? [NSString stringWithFormat:NSLocalizedString(@"%@  (updating…)", nil),
                      [item objectForKey:@"Name"]]
          : [item objectForKey:@"Name"];
      r = [[updates results] objectForKey:[item objectForKey:@"Identifier"]];
      if ([key isEqual:@"Built"])
        {
          date = [[catalog builtCommitForApp:item] objectForKey:@"Date"];
          if (date == nil)
            {
              /* Installed before Software recorded commits: when it was
                 built. */
              NSString *exe = [[[catalog installInfoForApp:item]
                                 objectForKey:@"Path"]
                                stringByAppendingPathComponent:
                                  [item objectForKey:@"AppName"]];

              date = [[[NSFileManager defaultManager]
                        attributesOfItemAtPath:exe error:NULL]
                       fileModificationDate];
              if (date != nil)
                return [NSString stringWithFormat:NSLocalizedString(@"built %@", nil),
                                 [date descriptionWithCalendarFormat:
                                         @"%b %e, %Y" timeZone:nil
                                                              locale:nil]];
            }
          return date != nil
            ? [date descriptionWithCalendarFormat:@"%b %e, %Y" timeZone:nil
                                           locale:nil]
            : @"—";
        }
      if ([key isEqual:@"Newest"])
        {
          date = [r objectForKey:SWUpdateDateKey];
          return date != nil
            ? [NSString stringWithFormat:@"%@   %@",
                        [date descriptionWithCalendarFormat:@"%b %e, %Y"
                                                   timeZone:nil locale:nil],
                        [[r objectForKey:SWUpdateCommitKey]
                          substringToIndex:7]]
            : [[r objectForKey:SWUpdateCommitKey] substringToIndex:7];
        }
      return nil;
    }
  item = (table == appTable ? listApps : installedApps) != nil
    ? [(table == appTable ? listApps : installedApps) objectAtIndex:row] : nil;
  if (item == nil)
    return nil;
  if ([key isEqual:@"Name"])
    return [catalog isInstalled:item] && table == appTable
      ? [NSString stringWithFormat:@"%@  ✓", [item objectForKey:@"Name"]]
      : [item objectForKey:@"Name"];
  if ([key isEqual:@"Category"])
    return SWCategoryLine (item);
  if ([key isEqual:@"Version"])
    {
      NSString *version = [[catalog installInfoForApp:item]
                            objectForKey:@"Version"];

      return version != nil ? version : @"—";
    }
  if ([key isEqual:@"Location"])
    {
      NSDictionary *info = [catalog installInfoForApp:item];

      return [NSString stringWithFormat:@"%@   %@",
                       SWLocationName ([[info objectForKey:@"Location"]
                                         intValue]),
                       [[info objectForKey:@"Path"]
                         stringByAbbreviatingWithTildeInPath]];
    }
  return [item objectForKey:key];
}

- (void)tableView:(NSTableView *)table
  willDisplayCell:(id)cell
   forTableColumn:(NSTableColumn *)column
              row:(NSInteger)row
{
  NSArray *list = table == appTable ? listApps
    : (table == installedTable ? installedApps
       : (table == updatesTable ? updateApps : nil));

  if ([cell isKindOfClass:[SWIconTextCell class]] && list != nil
      && row < (NSInteger) [list count])
    [cell setIcon:[catalog iconForApp:[list objectAtIndex:row]]];
  if ([cell respondsToSelector:@selector (setTextColor:)])
    [cell setTextColor:([[column identifier] isEqual:@"Name"]
                        || [table isRowSelected:row])
                       ? SWTextColor () : SWSecondaryTextColor ()];
}

- (BOOL)tableView:(NSTableView *)table shouldEditTableColumn:(NSTableColumn *)c
              row:(NSInteger)row
{
  return NO;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note
{
  NSInteger row;
  NSString *identifier = nil;
  NSMutableDictionary *r;

  if ([note object] != appTable)
    return;
  row = [appTable selectedRow];
  if (row >= 0 && row < (NSInteger) [listApps count])
    identifier = [[listApps objectAtIndex:row] objectForKey:@"Identifier"];
  if ((identifier == nil && [route objectForKey:@"App"] == nil)
      || [identifier isEqual:[route objectForKey:@"App"]])
    return;
  /* Choosing an app in the list keeps the step; Back leaves the list. */
  r = AUTORELEASE ([route mutableCopy]);
  if (identifier != nil)
    [r setObject:identifier forKey:@"App"];
  else
    [r removeObjectForKey:@"App"];
  ASSIGN (route, r);
  [history replaceObjectAtIndex:historyIndex withObject:route];
  [self showDetail];
}

- (void)tableView:(NSTableView *)table
    didClickTableColumn:(NSTableColumn *)column
{
  if (table != appTable)
    return;
  if ([sortKey isEqual:[column identifier]])
    sortAscending = !sortAscending;
  else
    {
      ASSIGN (sortKey, [column identifier]);
      sortAscending = YES;
    }
  [self sortList];
}

/* ---- the source list ---- */

- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item
{
  return (NSInteger) [(item == nil ? sourceItems
                       : ((SWSourceItem *) item)->children) count];
}

- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item
{
  return [(item == nil ? sourceItems : ((SWSourceItem *) item)->children)
           objectAtIndex:index];
}

- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item
{
  return [((SWSourceItem *) item)->children count] > 0;
}

- (id)outlineView:(NSOutlineView *)view
    objectValueForTableColumn:(NSTableColumn *)column
                       byItem:(id)item
{
  return ((SWSourceItem *) item)->title;
}

- (BOOL)outlineView:(NSOutlineView *)view shouldSelectItem:(id)item
{
  return !((SWSourceItem *) item)->heading;
}

- (BOOL)outlineView:(NSOutlineView *)view
    shouldEditTableColumn:(NSTableColumn *)column
                     item:(id)item
{
  return NO;
}

- (void)outlineView:(NSOutlineView *)view
    willDisplayCell:(id)cell
     forTableColumn:(NSTableColumn *)column
               item:(id)anItem
{
  SWSourceItem *item = anItem;
  NSString *key = item->key;
  NSUInteger count = 0;
  BOOL counted = YES;

  [cell setHeading:item->heading];
  [cell setIcon:item->icon];
  if ([key isEqual:@"all"])
    count = [[catalog apps] count];
  else if ([key hasPrefix:@"category:"])
    count = [[catalog appsInCategory:[key substringFromIndex:9]] count];
  else if ([key isEqual:@"installed"])
    count = [catalog installedCount];
  else if ([key isEqual:@"libraries"])
    count = [[catalog libraries] count];
  else if ([key isEqual:@"updates"])
    {
      count = [[updates identifiersWithUpdates] count];
      counted = count > 0;
    }
  else
    counted = NO;
  [cell setBadge:counted ? [NSString stringWithFormat:@"%lu",
                                     (unsigned long) count] : nil];
}

- (void)outlineViewSelectionDidChange:(NSNotification *)note
{
  [self sourceClicked:sourceList];
}

/* ---- menus ---- */

- (BOOL)validateMenuItem:(id<NSMenuItem>)item
{
  if ([item action] == @selector (back:))
    return historyIndex > 0;
  if ([item action] == @selector (forward:))
    return historyIndex + 1 < (NSInteger) [history count];
  return YES;
}

@end

@implementation SWController (Private)

- (void)buildMenu
{
  NSMenu *menu = AUTORELEASE ([[NSMenu alloc] initWithTitle:NSLocalizedString(@"Software", nil)]);
  NSMenu *edit = AUTORELEASE ([[NSMenu alloc] initWithTitle:NSLocalizedString(@"Edit", nil)]);
  NSMenu *store = AUTORELEASE ([[NSMenu alloc] initWithTitle:NSLocalizedString(@"Store", nil)]);
  NSMenu *windows = AUTORELEASE ([[NSMenu alloc] initWithTitle:NSLocalizedString(@"Window", nil)]);
  id<NSMenuItem> item;

  [menu addItemWithTitle:NSLocalizedString(@"About Software", nil)
                  action:@selector (orderFrontStandardAboutPanel:)
           keyEquivalent:@""];
  [menu addItemWithTitle:NSLocalizedString(@"Preferences…", nil)
                  action:@selector (showPreferences:)
           keyEquivalent:@","];

  item = [menu addItemWithTitle:NSLocalizedString(@"Edit", nil) action:NULL keyEquivalent:@""];
  [edit addItemWithTitle:NSLocalizedString(@"Cut", nil) action:@selector (cut:) keyEquivalent:@"x"];
  [edit addItemWithTitle:NSLocalizedString(@"Copy", nil) action:@selector (copy:) keyEquivalent:@"c"];
  [edit addItemWithTitle:NSLocalizedString(@"Paste", nil) action:@selector (paste:) keyEquivalent:@"v"];
  [edit addItemWithTitle:NSLocalizedString(@"Select All", nil) action:@selector (selectAll:)
           keyEquivalent:@"a"];
  [menu setSubmenu:edit forItem:item];

  item = [menu addItemWithTitle:NSLocalizedString(@"Store", nil) action:NULL keyEquivalent:@""];
  [store addItemWithTitle:NSLocalizedString(@"Featured", nil) action:@selector (showFeatured:)
            keyEquivalent:@"1"];
  [store addItemWithTitle:NSLocalizedString(@"Categories", nil) action:@selector (showCategories:)
            keyEquivalent:@"2"];
  [store addItemWithTitle:NSLocalizedString(@"Installed", nil) action:@selector (showInstalled:)
            keyEquivalent:@"3"];
  [store addItemWithTitle:NSLocalizedString(@"Updates", nil) action:@selector (showUpdates:)
            keyEquivalent:@"4"];
  [store addItemWithTitle:NSLocalizedString(@"Back", nil) action:@selector (back:) keyEquivalent:@"["];
  [store addItemWithTitle:NSLocalizedString(@"Forward", nil) action:@selector (forward:)
            keyEquivalent:@"]"];
  [store addItemWithTitle:NSLocalizedString(@"Search", nil) action:@selector (findApps:)
            keyEquivalent:@"f"];
  [menu setSubmenu:store forItem:item];

  item = [menu addItemWithTitle:NSLocalizedString(@"Window", nil) action:NULL keyEquivalent:@""];
  [windows addItemWithTitle:NSLocalizedString(@"Minimize", nil)
                     action:@selector (performMiniaturize:)
              keyEquivalent:@"m"];
  [windows addItemWithTitle:NSLocalizedString(@"Close", nil)
                     action:@selector (performClose:)
              keyEquivalent:@"w"];
  [menu setSubmenu:windows forItem:item];
  [NSApp setWindowsMenu:windows];
  [menu addItemWithTitle:NSLocalizedString(@"Hide", nil) action:@selector (hide:) keyEquivalent:@"h"];
  [menu addItemWithTitle:NSLocalizedString(@"Quit", nil) action:@selector (terminate:) keyEquivalent:@"q"];
  [NSApp setMainMenu:menu];
}

- (void)buildSourceItems
{
  NSMutableArray *items = [NSMutableArray array];
  NSMutableArray *categories = [NSMutableArray array];
  NSArray *names = [catalog categories];
  SWSourceItem *item;
  NSUInteger i;

  [items addObject:[SWSourceItem itemWithKey:@"store" title:NSLocalizedString(@"Store", nil) icon:nil]];
  [items addObject:[SWSourceItem itemWithKey:@"featured" title:NSLocalizedString(@"Featured", nil)
                                        icon:SWGlyph (@"star", 16, nil)]];
  [items addObject:[SWSourceItem itemWithKey:@"all" title:NSLocalizedString(@"All Apps", nil)
                                        icon:SWGlyph (@"all", 16, nil)]];
  item = [SWSourceItem itemWithKey:@"categories" title:NSLocalizedString(@"Categories", nil)
                              icon:SWGlyph (@"grid", 16, nil)];
  for (i = 0; i < [names count]; i++)
    {
      NSString *name = [names objectAtIndex:i];

      [categories addObject:
                    [SWSourceItem itemWithKey:[@"category:"
                                                stringByAppendingString:name]
                                        title:SWCategoryTitle (name)
                                         icon:SWCategoryIcon (name, 16)]];
    }
  item->children = [categories copy];
  categoriesItem = item;
  [items addObject:item];
  [items addObject:[SWSourceItem itemWithKey:@"computer" title:NSLocalizedString(@"This Computer", nil)
                                        icon:nil]];
  [items addObject:[SWSourceItem itemWithKey:@"installed" title:NSLocalizedString(@"Installed", nil)
                                        icon:SWGlyph (@"disk", 16, nil)]];
  [items addObject:[SWSourceItem itemWithKey:@"updates" title:NSLocalizedString(@"Updates", nil)
                                        icon:SWGlyph (@"update", 16, nil)]];
  [items addObject:[SWSourceItem itemWithKey:@"catalog" title:NSLocalizedString(@"Catalog", nil)
                                        icon:nil]];
  [items addObject:[SWSourceItem itemWithKey:@"libraries" title:NSLocalizedString(@"Libraries", nil)
                                        icon:SWGlyph (@"books", 16, nil)]];
  sourceItems = [items copy];
}

- (NSButton *)toolButton:(NSString *)title glyph:(NSString *)glyph
                       x:(CGFloat)x width:(CGFloat)width action:(SEL)action
                      in:(NSView *)bar
{
  NSButton *button = SWButton (NSMakeRect (x, 6, width, 24), title, self,
                               action);

  [button setButtonType:(title != nil ? NSPushOnPushOffButton
                         : NSMomentaryPushInButton)];
  [button setImage:SWGlyph (glyph, title != nil ? 16 : 10, nil)];
  [button setImagePosition:(title != nil ? NSImageLeft : NSImageOnly)];
  [button setFont:SWFont (12)];
  [button setAutoresizingMask:NSViewMaxXMargin | NSViewMinYMargin];
  [bar addSubview:button];
  return button;
}

- (void)buildWindow
{
  NSView *content, *bar;
  NSScrollView *sourceScroll;
  NSTableColumn *column;
  SWSourceCell *cell;
  NSSize size;
  CGFloat x, bodyY, bodyH;

  window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect (120, 80, SWWindowWidth, SWWindowHeight)
                styleMask:NSTitledWindowMask | NSClosableWindowMask
                          | NSMiniaturizableWindowMask | NSResizableWindowMask
                  backing:NSBackingStoreBuffered
                    defer:NO];
  [window setTitle:NSLocalizedString(@"Software", nil)];
  [window setReleasedWhenClosed:NO];
  [window setMinSize:NSMakeSize (760, 520)];
  [window setFrameAutosaveName:@"Software"];
  content = [window contentView];
  size = [content bounds].size;

  /* The toolbar, across the top. */
  bar = AUTORELEASE ([[NSView alloc]
                       initWithFrame:NSMakeRect (0, size.height
                                                 - SWToolbarHeight,
                                                 size.width,
                                                 SWToolbarHeight)]);
  [bar setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [content addSubview:bar];
  backButton = [self toolButton:nil glyph:@"back" x:10 width:28
                         action:@selector (back:) in:bar];
  [backButton setToolTip:NSLocalizedString(@"Back", nil)];
  forwardButton = [self toolButton:nil glyph:@"forward" x:38 width:28
                            action:@selector (forward:) in:bar];
  [forwardButton setToolTip:NSLocalizedString(@"Forward", nil)];
  x = 82;
  {
    /* Each button is as wide as its English one, or its title needs. */
    NSString *names[] = { @"Featured", @"Categories", @"Installed", @"Updates" };
    NSString *glyphs[] = { @"star", @"grid", @"disk", @"update" };
    CGFloat widths[] = { 96, 108, 96, 92 };
    SEL actions[] = { @selector (showFeatured:), @selector (showCategories:),
                      @selector (showInstalled:), @selector (showUpdates:) };
    NSDictionary *font = [NSDictionary dictionaryWithObject:
                                         [NSFont systemFontOfSize:
                                                   [NSFont systemFontSize]]
                                                     forKey:NSFontAttributeName];
    NSMutableDictionary *buttons = [NSMutableDictionary dictionary];
    int i;

    for (i = 0; i < 4; i++)
      {
        NSString *title = NSLocalizedString (names[i], nil);
        CGFloat w = MAX (widths[i],
                         ceil ([title sizeWithAttributes:font].width) + 44);

        [buttons setObject:[self toolButton:title glyph:glyphs[i] x:x width:w
                                     action:actions[i] in:bar]
                    forKey:names[i]];
        x += w + 6;
      }
    toolButtons = [buttons copy];
  }
  searchField = AUTORELEASE ([[NSSearchField alloc]
                               initWithFrame:NSMakeRect (size.width - 230, 6,
                                                         220, 24)]);
  [[searchField cell] setPlaceholderString:NSLocalizedString(@"Search apps", nil)];
  [[searchField cell] setSendsWholeSearchString:NO];
  [searchField setTarget:self];
  [searchField setAction:@selector (search:)];
  [searchField setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [bar addSubview:searchField];

  /* The source list at the left, the content at the right, the status
     line under them. */
  bodyY = SWStatusHeight;
  bodyH = size.height - SWToolbarHeight - SWStatusHeight;
  sourceScroll = SWScroll (NSMakeRect (0, bodyY, SWSourceWidth, bodyH));
  [sourceScroll setAutoresizingMask:NSViewHeightSizable];
  [sourceScroll setBorderType:NSBezelBorder];
  [sourceScroll setAutohidesScrollers:YES];
  sourceList = AUTORELEASE ([[NSOutlineView alloc]
                              initWithFrame:[[sourceScroll contentView]
                                              bounds]]);
  column = AUTORELEASE ([[NSTableColumn alloc] initWithIdentifier:@"source"]);
  [column setWidth:SWSourceWidth - 6];
  cell = AUTORELEASE ([[SWSourceCell alloc] initTextCell:@""]);
  [cell setEditable:NO];
  [column setDataCell:cell];
  [column setEditable:NO];
  [sourceList addTableColumn:column];
  [sourceList setOutlineTableColumn:column];
  [sourceList setHeaderView:nil];
  [sourceList setCornerView:nil];
  [sourceList setRowHeight:24];
  [sourceList setIndentationPerLevel:14];
  [sourceList setGridStyleMask:NSTableViewGridNone];
  [sourceList setBackgroundColor:SWBackgroundColor ()];
  [sourceList setAllowsEmptySelection:YES];
  [sourceList setDataSource:self];
  [sourceList setDelegate:self];
  [sourceScroll setDocumentView:sourceList];
  [content addSubview:sourceScroll];
  [sourceList reloadData];
  [sourceList expandItem:categoriesItem];

  host = AUTORELEASE ([[NSView alloc]
                        initWithFrame:NSMakeRect (SWSourceWidth, bodyY,
                                                  size.width - SWSourceWidth,
                                                  bodyH)]);
  [host setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [host setPostsFrameChangedNotifications:YES];
  [[NSNotificationCenter defaultCenter]
    addObserver:self selector:@selector (hostResized:)
           name:NSViewFrameDidChangeNotification object:host];
  [content addSubview:host];

  statusField = SWLabel (NSMakeRect (10, 3, size.width * 0.6, 16), @"",
                         SWBoldFont (11), SWTextColor ());
  [statusField setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [content addSubview:statusField];
  countField = SWLabel (NSMakeRect (size.width * 0.6 + 20, 3,
                                    size.width * 0.4 - 30, 16), @"",
                        SWFont (11), SWSecondaryTextColor ());
  [countField setAlignment:NSRightTextAlignment];
  [countField setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [content addSubview:countField];
}

/* ---- routes ---- */

- (void)go:(NSDictionary *)newRoute
{
  if ([newRoute isEqual:route])
    {
      [self show];
      return;
    }
  while ((NSInteger) [history count] > historyIndex + 1)
    [history removeLastObject];
  [history addObject:newRoute];
  historyIndex = [history count] - 1;
  ASSIGN (route, newRoute);
  [self show];
}

- (void)replaceRoute:(NSDictionary *)newRoute
{
  ASSIGN (route, newRoute);
  if (historyIndex >= 0)
    [history replaceObjectAtIndex:historyIndex withObject:route];
  [self show];
}

- (NSString *)sourceKeyForRoute:(NSDictionary *)r
{
  NSString *view = [r objectForKey:@"View"];

  if ([r objectForKey:@"Search"] != nil)
    return nil;
  if ([view isEqual:@"List"])
    return [r objectForKey:@"Category"] != nil
      ? [@"category:" stringByAppendingString:[r objectForKey:@"Category"]]
      : @"all";
  return [view lowercaseString];
}

/* The toolbar, source list and search field follow the route. */
- (void)syncChrome
{
  NSString *view = [route objectForKey:@"View"];
  NSString *key = [self sourceKeyForRoute:route];
  NSEnumerator *e = [toolButtons keyEnumerator];
  NSString *name;
  NSInteger row, i;

  while ((name = [e nextObject]) != nil)
    [[toolButtons objectForKey:name]
      setState:([name isEqual:view]
                || ([name isEqual:@"Categories"]
                    && [route objectForKey:@"Category"] != nil))
               ? NSOnState : NSOffState];
  [backButton setEnabled:historyIndex > 0];
  [forwardButton setEnabled:historyIndex + 1 < (NSInteger) [history count]];
  if ([route objectForKey:@"Search"] == nil)
    [searchField setStringValue:@""];
  else if (![[searchField stringValue]
              isEqual:[route objectForKey:@"Search"]])
    [searchField setStringValue:[route objectForKey:@"Search"]];

  selectingSource = YES;
  [sourceList reloadData];
  row = -1;
  for (i = 0; key != nil && i < [sourceList numberOfRows]; i++)
    if ([((SWSourceItem *) [sourceList itemAtRow:i])->key isEqual:key])
      row = i;
  if (row >= 0)
    [sourceList selectRow:row byExtendingSelection:NO];
  else
    [sourceList deselectAll:nil];
  selectingSource = NO;
}

- (void)show
{
  NSString *view = [route objectForKey:@"View"];
  NSRect frame = [host bounds];
  NSView *shown;
  NSString *count;
  NSUInteger n = [[catalog apps] count];

  [self syncChrome];
  appTable = nil;
  detailScroll = nil;
  detailProgress = nil;
  detailStep = nil;
  installedTable = nil;
  libraryTable = nil;
  updatesTable = nil;
  [AUTORELEASE ([[host subviews] copy]) makeObjectsPerformSelector:
                            @selector (removeFromSuperview)];
  if ([view isEqual:@"List"])
    {
      shown = [self listView:frame];
      count = [NSString stringWithFormat:@"%lu %@",
                        (unsigned long) [listApps count],
                        [route objectForKey:@"Search"] != nil
                          ? @"matches" : @"apps"];
    }
  else if ([view isEqual:@"Categories"])
    {
      shown = [self categoriesView:frame];
      count = [NSString stringWithFormat:NSLocalizedString(@"%lu categories", nil),
                        (unsigned long) [[catalog categories] count]];
    }
  else if ([view isEqual:@"Installed"])
    {
      shown = [self installedView:frame];
      count = [NSString stringWithFormat:NSLocalizedString(@"%lu installed", nil),
                        (unsigned long) [catalog installedCount]];
    }
  else if ([view isEqual:@"Updates"])
    {
      shown = [self updatesView:frame];
      count = @"";
    }
  else if ([view isEqual:@"Libraries"])
    {
      shown = [self librariesView:frame];
      count = [NSString stringWithFormat:NSLocalizedString(@"%lu libraries", nil),
                        (unsigned long) [[catalog libraries] count]];
    }
  else
    {
      shown = [self featuredView:frame];
      count = [NSString stringWithFormat:NSLocalizedString(@"%lu apps in the catalog", nil),
                        (unsigned long) n];
    }
  [shown setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [host addSubview:shown];
  shownWidth = NSWidth (frame);
  [countField setStringValue:count];
  if ([view isEqual:@"List"])
    [self showDetail];
}

- (void)setStatus:(NSString *)text
{
  [statusField setStringValue:text != nil ? text : @""];
}

/* The cards and the detail are laid out for a width: lay them out again
   once a resize settles. */
- (void)hostResized:(NSNotification *)note
{
  if (fabs (NSWidth ([host bounds]) - shownWidth) < 1)
    return;
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector (reshow:)
                                             object:nil];
  [self performSelector:@selector (reshow:) withObject:nil afterDelay:0.2];
}

- (void)reshow:(id)unused
{
  NSString *view = [route objectForKey:@"View"];

  if ([view isEqual:@"Featured"] || [view isEqual:@"Categories"])
    [self show];
  else if ([view isEqual:@"List"])
    {
      shownWidth = NSWidth ([host bounds]);
      [self showDetail];
    }
}

/* ---- Featured and Categories ---- */

- (CGFloat)addCards:(NSArray *)apps to:(NSView *)view y:(CGFloat)y
              width:(CGFloat)width
{
  NSUInteger columns = MAX (1, (NSUInteger) ((width - 20) / (SWCardWidth + 4)));
  CGFloat cardW = floor ((width - 20 - 4 * (columns - 1)) / columns);
  NSUInteger i;

  for (i = 0; i < [apps count]; i++)
    {
      NSDictionary *app = [apps objectAtIndex:i];
      SWCardView *card = AUTORELEASE ([[SWCardView alloc]
          initWithFrame:NSMakeRect (10 + (i % columns) * (cardW + 4),
                                    y + (i / columns) * (SWCardHeight + 4),
                                    cardW, SWCardHeight)
                  style:SWCardApp]);

      [card setImage:[catalog iconForApp:app]];
      [card setTitle:[app objectForKey:@"Name"]];
      [card setSubtitle:SWCategoryLine (app)];
      [card setNote:[catalog isInstalled:app] ? NSLocalizedString(@"✓ Installed", nil) : nil];
      [card setRepresentedObject:[app objectForKey:@"Identifier"]];
      [card setToolTip:[app objectForKey:@"Description"]];
      [card setTarget:self];
      [card setAction:@selector (cardClicked:)];
      [view addSubview:card];
    }
  return y + ((([apps count] + columns - 1) / columns)
              * (SWCardHeight + 4)) + 6;
}

- (CGFloat)addTilesTo:(NSView *)view y:(CGFloat)y width:(CGFloat)width
{
  NSArray *categories = [catalog categories];
  NSUInteger columns = MAX (1, (NSUInteger) ((width - 20 + 8)
                                             / (SWTileWidth + 8)));
  CGFloat tileW = floor ((width - 20 - 8 * (columns - 1)) / columns);
  NSUInteger i;

  for (i = 0; i < [categories count]; i++)
    {
      NSString *name = [categories objectAtIndex:i];
      SWCardView *tile = AUTORELEASE ([[SWCardView alloc]
          initWithFrame:NSMakeRect (10 + (i % columns) * (tileW + 8),
                                    y + (i / columns) * (SWTileHeight + 8),
                                    tileW, SWTileHeight)
                  style:SWCardCategory]);

      [tile setImage:SWCategoryIcon (name, 36)];
      [tile setTitle:SWCategoryTitle (name)];
      [tile setSubtitle:[NSString stringWithFormat:NSLocalizedString(@"%lu apps", nil),
                                  (unsigned long) [[catalog appsInCategory:name]
                                                    count]]];
      [tile setRepresentedObject:[@"category:" stringByAppendingString:name]];
      [tile setTarget:self];
      [tile setAction:@selector (cardClicked:)];
      [view addSubview:tile];
    }
  return y + (([categories count] + columns - 1) / columns)
    * (SWTileHeight + 8) + 2;
}

/* A box with its heading and, at the right of it, a link-like button. */
static SWBoxView *
SWAddBox (NSView *view, CGFloat y, CGFloat width, NSString *title,
          NSString *link, id target, SEL action)
{
  SWBoxView *box = AUTORELEASE ([[SWBoxView alloc]
                                  initWithFrame:NSMakeRect (SWPad, y, width, 100)
                                          title:title]);

  if (link != nil)
    {
      NSButton *button = SWButton (NSMakeRect (width - 130, 3, 124, 20), link,
                                   target, action);

      [button setBordered:NO];
      [button setFont:SWFont (11)];
      [button setAlignment:NSRightTextAlignment];
      [box addSubview:button];
    }
  [view addSubview:box];
  return box;
}

static void
SWFitBox (SWBoxView *box, CGFloat height)
{
  NSRect frame = [box frame];

  frame.size.height = height;
  [box setFrame:frame];
}

- (NSView *)featuredView:(NSRect)frame
{
  NSScrollView *scroll = SWScroll (frame);
  CGFloat width = NSWidth (frame) - [NSScroller scrollerWidth];
  CGFloat inner = width - 2 * SWPad, y = 18, h, heroH;
  SWFlippedView *doc = AUTORELEASE ([[SWFlippedView alloc]
                                      initWithFrame:NSMakeRect (0, 0, width,
                                                                1000)]);
  NSMutableArray *heroes = [NSMutableArray array];
  NSMutableArray *picks = [NSMutableArray array];
  NSMutableArray *games = [NSMutableArray array];
  NSArray *ids;
  NSDictionary *hero;
  SWBevelView *panel;
  SWBoxView *box;
  NSImageView *iconView;
  NSTextField *label;
  NSButton *button;
  NSUInteger i;

  ids = SWArray (SWHeroApps, nil);
  for (i = 0; i < [ids count]; i++)
    if ([catalog appWithIdentifier:[ids objectAtIndex:i]] != nil)
      [heroes addObject:[catalog appWithIdentifier:[ids objectAtIndex:i]]];
  ids = SWArray (SWNewApps, nil);
  for (i = 0; i < [ids count] && [picks count] < SWFeaturedCount; i++)
    if ([catalog appWithIdentifier:[ids objectAtIndex:i]] != nil)
      [picks addObject:[catalog appWithIdentifier:[ids objectAtIndex:i]]];
  ids = [catalog appsInCategory:@"Games"];
  for (i = 0; i < [ids count] && [games count] < SWFeaturedCount; i++)
    if (![picks containsObject:[ids objectAtIndex:i]]
        && ![heroes containsObject:[ids objectAtIndex:i]])
      [games addObject:[ids objectAtIndex:i]];

  /* The featured app, with a dot for each. */
  if ([heroes count] > 0)
    {
      hero = [heroes objectAtIndex:heroIndex % [heroes count]];
      panel = AUTORELEASE ([[SWBevelView alloc]
                             initWithFrame:NSMakeRect (SWPad, y, inner, 142)]);
      iconView = AUTORELEASE ([[NSImageView alloc]
                                initWithFrame:NSMakeRect (26, 23, 96, 96)]);
      [iconView setImage:[catalog iconForApp:hero]];
      [iconView setImageScaling:NSScaleProportionally];
      [iconView setEditable:NO];
      [panel addSubview:iconView];
      [panel addSubview:SWLabel (NSMakeRect (146, 20, inner - 170, 14),
                                 [[NSString stringWithFormat:NSLocalizedString(@"Featured · %@", nil),
                                            SWCategoryTitle ([hero objectForKey:@"Category"])]
                                   uppercaseString],
                                 SWBoldFont (10), SWSecondaryTextColor ())];
      [panel addSubview:SWLabel (NSMakeRect (146, 34, inner - 170, 34),
                                 [hero objectForKey:@"Name"], SWBoldFont (26),
                                 SWTextColor ())];
      label = SWWrappingLabel (NSMakeRect (146, 70, MIN (inner - 190, 420), 18),
                               [hero objectForKey:@"Description"],
                               SWFont (13), SWTextColor ());
      [panel addSubview:label];
      heroH = MAX (142, NSMaxY ([label frame]) + 10 + 24 + 20);
      button = SWButton (NSMakeRect (146, NSMaxY ([label frame]) + 10, 110, 24),
                         NSLocalizedString(@"See Details", nil), self, @selector (heroDetails:));
      [[button cell] setRepresentedObject:[hero objectForKey:@"Identifier"]];
      [panel addSubview:button];
      for (i = 0; [heroes count] > 1 && i < [heroes count]; i++)
        {
          NSButton *dot = AUTORELEASE ([[NSButton alloc]
              initWithFrame:NSMakeRect (inner - 14 - 16 * ([heroes count] - i),
                                        heroH - 22, 11, 11)]);

          [dot setTitle:@""];
          [dot setButtonType:NSOnOffButton];
          [dot setState:(i == heroIndex % [heroes count]) ? NSOnState
                                                         : NSOffState];
          [dot setTag:(NSInteger) i];
          [dot setToolTip:[NSString stringWithFormat:NSLocalizedString(@"Show %@", nil),
                                    [[heroes objectAtIndex:i]
                                      objectForKey:@"Name"]]];
          [dot setTarget:self];
          [dot setAction:@selector (heroDot:)];
          [panel addSubview:dot];
        }
      [panel setFrame:NSMakeRect (SWPad, y, inner, heroH)];
      [doc addSubview:panel];
      y += heroH + 20;
    }

  box = SWAddBox (doc, y, inner, NSLocalizedString(@"New & Noteworthy", nil), NSLocalizedString(@"See All Apps", nil),
                  self, @selector (showAllApps:));
  h = [self addCards:picks to:box y:SWBoxHeading + 10 width:inner];
  SWFitBox (box, h);
  y += h + 18;

  box = SWAddBox (doc, y, inner, NSLocalizedString(@"Games", nil), NSLocalizedString(@"See All Games", nil), self,
                  @selector (showGames:));
  h = [self addCards:games to:box y:SWBoxHeading + 10 width:inner];
  SWFitBox (box, h);
  y += h + 18;

  box = SWAddBox (doc, y, inner, NSLocalizedString(@"Browse by Category", nil), nil, nil, NULL);
  h = [self addTilesTo:box y:SWBoxHeading + 10 width:inner];
  SWFitBox (box, h + 8);
  y += h + 8 + 24;

  [doc setFrame:NSMakeRect (0, 0, width, MAX (y, NSHeight (frame)))];
  [scroll setDocumentView:doc];
  return scroll;
}

- (NSView *)categoriesView:(NSRect)frame
{
  NSScrollView *scroll = SWScroll (frame);
  CGFloat width = NSWidth (frame) - [NSScroller scrollerWidth];
  CGFloat inner = width - 2 * SWPad, h;
  SWFlippedView *doc = AUTORELEASE ([[SWFlippedView alloc]
                                      initWithFrame:NSMakeRect (0, 0, width,
                                                                1000)]);
  SWBoxView *box;

  [doc addSubview:SWLabel (NSMakeRect (SWPad, 16, 200, 24), NSLocalizedString(@"Categories", nil),
                           SWBoldFont (18), SWTextColor ())];
  [doc addSubview:SWLabel (NSMakeRect (SWPad + 130, 22, inner - 130, 16),
                           NSLocalizedString(@"Each app's category, from the catalog", nil),
                           SWFont (12), SWSecondaryTextColor ())];
  box = SWAddBox (doc, 52, inner, NSLocalizedString(@"Browse by Category", nil), nil, nil, NULL);
  h = [self addTilesTo:box y:SWBoxHeading + 10 width:inner];
  SWFitBox (box, h + 8);
  [doc setFrame:NSMakeRect (0, 0, width, MAX (52 + h + 32, NSHeight (frame)))];
  [scroll setDocumentView:doc];
  return scroll;
}

/* ---- the app list and the detail ---- */

- (NSArray *)appsForRoute:(NSDictionary *)r
{
  if ([r objectForKey:@"Search"] != nil)
    return [catalog appsMatching:[r objectForKey:@"Search"]];
  if ([r objectForKey:@"Category"] != nil)
    return [catalog appsInCategory:[r objectForKey:@"Category"]];
  return [catalog apps];
}

- (NSString *)titleForRoute:(NSDictionary *)r
{
  if ([r objectForKey:@"Search"] != nil)
    return [NSString stringWithFormat:NSLocalizedString(@"Results for “%@”", nil),
                     [r objectForKey:@"Search"]];
  if ([r objectForKey:@"Category"] != nil)
    return SWCategoryTitle ([r objectForKey:@"Category"]);
  return NSLocalizedString(@"All Apps", nil);
}

- (NSView *)listView:(NSRect)frame
{
  NSSplitView *split = AUTORELEASE ([[NSSplitView alloc] initWithFrame:frame]);
  CGFloat listH = floor (NSHeight (frame) * 0.48);
  CGFloat width = NSWidth (frame);
  NSScrollView *top = SWScroll (NSMakeRect (0, 0, width, listH));
  NSTableColumn *name;
  SWIconTextCell *cell;

  [split setVertical:NO];
  appTable = SWTable (top, [NSArray arrayWithObjects:
                                      @"Name", NBMark(@"Name"),
                                    [NSNumber numberWithFloat:width * 0.36],
                                    @"Category", NBMark(@"Category"),
                                    [NSNumber numberWithFloat:width * 0.26],
                                    @"Repository", NBMark(@"Source"),
                                    [NSNumber numberWithFloat:width * 0.34],
                                    nil],
                      self);
  name = [appTable tableColumnWithIdentifier:@"Name"];
  cell = AUTORELEASE ([[SWIconTextCell alloc] initTextCell:@""]);
  [cell setEditable:NO];
  [cell setLineBreakMode:NSLineBreakByTruncatingTail];
  [name setDataCell:cell];
  [split addSubview:top];
  detailScroll = SWScroll (NSMakeRect (0, listH + 8, width,
                                       NSHeight (frame) - listH - 8));
  [split addSubview:detailScroll];
  [split adjustSubviews];
  [top setFrame:NSMakeRect (0, 0, width, listH)];
  [detailScroll setFrame:NSMakeRect (0, listH + [split dividerThickness],
                                     width, NSHeight (frame) - listH
                                     - [split dividerThickness])];

  ASSIGN (listApps, [self appsForRoute:route]);
  [self sortList];
  return split;
}

/* Sorts the list by sortKey, marks the column heading and keeps the
   selected app selected. */
- (void)sortList
{
  NSArray *columns = [appTable tableColumns];
  NSString *selected = [route objectForKey:@"App"];
  NSArray *titles = [NSArray arrayWithObjects:@"Name", @"Category",
                             @"Source", nil];
  NSMutableArray *descriptors = [NSMutableArray array];
  NSUInteger i, row;

  [descriptors addObject:AUTORELEASE ([[NSSortDescriptor alloc]
                                        initWithKey:sortKey
                                          ascending:sortAscending
                                           selector:@selector (caseInsensitiveCompare:)])];
  if ([sortKey isEqual:@"Category"])
    [descriptors addObject:AUTORELEASE ([[NSSortDescriptor alloc]
                                          initWithKey:@"Origin"
                                            ascending:sortAscending
                                             selector:@selector (caseInsensitiveCompare:)])];
  [descriptors addObject:AUTORELEASE ([[NSSortDescriptor alloc]
                                        initWithKey:@"Name"
                                          ascending:YES
                                           selector:@selector (caseInsensitiveCompare:)])];
  ASSIGN (listApps, [listApps sortedArrayUsingDescriptors:descriptors]);
  for (i = 0; i < [columns count] && i < [titles count]; i++)
    {
      NSTableColumn *column = [columns objectAtIndex:i];
      NSString *title = [titles objectAtIndex:i];

      if ([[column identifier] isEqual:sortKey])
        title = [title stringByAppendingString:sortAscending ? @"  ▲" : @"  ▼"];
      [[column headerCell] setStringValue:title];
    }
  [[appTable headerView] setNeedsDisplay:YES];
  [appTable reloadData];
  row = NSNotFound;
  for (i = 0; selected != nil && i < [listApps count]; i++)
    if ([[[listApps objectAtIndex:i] objectForKey:@"Identifier"]
          isEqual:selected])
      row = i;
  if (row != NSNotFound)
    {
      [appTable selectRow:(NSInteger) row byExtendingSelection:NO];
      [appTable scrollRowToVisible:(NSInteger) row];
    }
}

- (void)showDetail
{
  NSDictionary *app = [self selectedApp];
  CGFloat width;
  NSView *doc;

  if (detailScroll == nil)
    return;
  detailProgress = nil;
  detailStep = nil;
  width = [detailScroll contentSize].width;
  if (app != nil)
    doc = [self detailFor:app width:width];
  else
    {
      NSSize size = [detailScroll contentSize];
      NSImageView *glyph;
      NSString *text;

      doc = AUTORELEASE ([[SWFlippedView alloc]
                           initWithFrame:NSMakeRect (0, 0, size.width,
                                                     size.height)]);
      glyph = AUTORELEASE ([[NSImageView alloc]
                             initWithFrame:NSMakeRect (size.width / 2 - 20,
                                                       size.height / 2 - 50,
                                                       40, 40)]);
      [glyph setImage:SWGlyph (@"grid", 40, SWLineColor ())];
      [glyph setEditable:NO];
      [doc addSubview:glyph];
      text = [NSString stringWithFormat:NSLocalizedString(@"%@ · %lu apps\n"
                       @"Select an app to see its details.", nil),
                       [self titleForRoute:route],
                       (unsigned long) [listApps count]];
      if ([listApps count] == 0)
        text = [NSString stringWithFormat:NSLocalizedString(@"No apps match “%@”.\nTry a "
                         @"shorter word, or a category like “games”.", nil),
                         [route objectForKey:@"Search"]];
      [doc addSubview:SWWrappingLabel (NSMakeRect (20, size.height / 2,
                                                   size.width - 40, 34),
                                       text, SWFont (12.5),
                                       SWSecondaryTextColor ())];
      [[[[doc subviews] lastObject] cell] setAlignment:NSCenterTextAlignment];
    }
  [detailScroll setDocumentView:doc];
}

/* One row of the facts: a label at the right of its column, the value
   after it. */
static CGFloat
SWAddFact (NSView *view, CGFloat y, CGFloat width, NSString *label,
           NSString *value, NSFont *font)
{
  NSTextField *field;

  [view addSubview:SWLabel (NSMakeRect (10, y, 76, 16), label, SWFont (12),
                            SWSecondaryTextColor ())];
  [[[[view subviews] lastObject] cell] setAlignment:NSRightTextAlignment];
  field = SWWrappingLabel (NSMakeRect (94, y, width - 104, 16), value,
                           font != nil ? font : SWFont (12), SWTextColor ());
  [field setSelectable:YES];
  [view addSubview:field];
  return y + NSHeight ([field frame]) + 4;
}

- (NSView *)detailFor:(NSDictionary *)app width:(CGFloat)width
{
  SWFlippedView *doc = AUTORELEASE ([[SWFlippedView alloc]
                                      initWithFrame:NSMakeRect (0, 0, width,
                                                                400)]);
  NSDictionary *info = [catalog installInfoForApp:app];
  NSArray *requires = [app objectForKey:@"Requires"];
  NSMutableArray *names = [NSMutableArray array];
  NSImageView *iconView;
  NSTextField *field;
  SWBevelView *facts;
  NSString *source;
  CGFloat x = SWPad + SWSideWidth + 22;
  CGFloat mainW = MAX (300, width - x - SWPad);
  CGFloat factsW = MIN (580, mainW), y, sideBottom, fy;
  NSUInteger i;

  iconView = AUTORELEASE ([[NSImageView alloc]
                            initWithFrame:NSMakeRect (SWPad + 22, 18, 96, 96)]);
  [iconView setImage:[catalog iconForApp:app]];
  [iconView setImageScaling:NSScaleProportionally];
  [iconView setEditable:NO];
  [doc addSubview:iconView];
  sideBottom = [self addActionsFor:app to:doc y:126];

  [doc addSubview:SWLabel (NSMakeRect (x, 16, mainW, 26),
                           [app objectForKey:@"Name"], SWBoldFont (20),
                           SWTextColor ())];
  [doc addSubview:SWLabel (NSMakeRect (x, 44, mainW, 16),
                           [NSString stringWithFormat:NSLocalizedString(@"%@ · Application", nil),
                                     SWCategoryLine (app)],
                           SWFont (13), SWSecondaryTextColor ())];
  field = SWWrappingLabel (NSMakeRect (x, 68, MIN (mainW, 480), 16),
                           [app objectForKey:@"Description"], SWFont (13),
                           SWTextColor ());
  [doc addSubview:field];
  y = NSMaxY ([field frame]) + 14;

  facts = AUTORELEASE ([[SWBevelView alloc]
                         initWithFrame:NSMakeRect (x, y, factsW, 100)]);
  [facts setSunken:YES];
  fy = 10;
  source = [app objectForKey:@"Repository"];
  if ([app objectForKey:@"RepositoryPath"] != nil)
    source = [NSString stringWithFormat:@"%@ / %@", source,
                       [app objectForKey:@"RepositoryPath"]];
  fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Source", nil), source, SWMonoFont (11.5));
  /* NextBSD's fork of someone else's app: credit whose work it is. */
  if ([app objectForKey:@"BasedOn"] != nil)
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Based on", nil),
                    [app objectForKey:@"BasedOn"], nil);
  if ([[app objectForKey:@"Alternatives"] count] > 0)
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Also at", nil),
                    [[app objectForKey:@"Alternatives"]
                      componentsJoinedByString:@", "], SWMonoFont (11.5));
  fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Catalog", nil),
                  SWListedInText ([app objectForKey:@"ListedIn"]), nil);
  if ([info objectForKey:@"Version"] != nil)
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Version", nil),
                    [NSString stringWithFormat:NSLocalizedString(@"%@ installed; installing "
                              @"builds the latest source", nil),
                              [info objectForKey:@"Version"]], nil);
  else
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Version", nil),
                    NSLocalizedString(@"Built from the latest source when installed", nil), nil);
  if (info != nil)
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Location", nil),
                    [NSString stringWithFormat:@"%@   %@",
                              SWLocationName ([[info objectForKey:@"Location"]
                                                intValue]),
                              [[info objectForKey:@"Path"]
                                stringByAbbreviatingWithTildeInPath]], nil);
  for (i = 0; i < [requires count]; i++)
    {
      NSDictionary *library = [catalog libraryWithIdentifier:
                                         [requires objectAtIndex:i]];

      [names addObject:library != nil ? [library objectForKey:@"Name"]
                                      : [requires objectAtIndex:i]];
    }
  if ([names count] > 0)
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Requires", nil),
                    [NSString stringWithFormat:NSLocalizedString(@"%@ (built and installed "
                              @"with it)", nil),
                              [names componentsJoinedByString:@", "]], nil);
  if ([[app objectForKey:@"MakeArgs"] count] > 0)
    fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Builds with", nil),
                    [NSString stringWithFormat:NSLocalizedString(@"gmake %@", nil),
                              [[app objectForKey:@"MakeArgs"]
                                componentsJoinedByString:@" "]],
                    SWMonoFont (11.5));
  fy = SWAddFact (facts, fy, factsW, NSLocalizedString(@"Icon", nil),
                  [NSString stringWithFormat:NSLocalizedString(@"From the repository: %@", nil),
                            [app objectForKey:@"IconSource"]], nil);
  [facts setFrame:NSMakeRect (x, y, factsW, fy + 6)];
  [doc addSubview:facts];
  y += fy + 6;

  [doc setFrame:NSMakeRect (0, 0, width,
                            MAX (MAX (y, sideBottom) + SWPad,
                                 [detailScroll contentSize].height))];
  return doc;
}

/* Under the icon: Install and where, its progress, or Open. Returns the
   bottom. */
- (CGFloat)addActionsFor:(NSDictionary *)app to:(NSView *)view y:(CGFloat)y
{
  NSString *identifier = [app objectForKey:@"Identifier"];
  SWInstaller *installer = [installers objectForKey:identifier];
  NSDictionary *info = [catalog installInfoForApp:app];
  CGFloat x = SWPad, w = SWSideWidth;
  NSButton *button;
  NSTextField *label;

  if ([installer isRunning])
    {
      detailProgress = AUTORELEASE ([[NSProgressIndicator alloc]
                                      initWithFrame:NSMakeRect (x + 10, y + 4,
                                                                w - 20, 14)]);
      [detailProgress setIndeterminate:NO];
      [detailProgress setMinValue:0];
      [detailProgress setMaxValue:100];
      [detailProgress setDoubleValue:[installer progress] * 100.0];
      [view addSubview:detailProgress];
      detailStep = SWWrappingLabel (NSMakeRect (x, y + 24, w, 30),
                                    [installer step], SWFont (11),
                                    SWSecondaryTextColor ());
      [detailStep setAlignment:NSCenterTextAlignment];
      [view addSubview:detailStep];
      y += 60;
      button = SWButton (NSMakeRect (x + 20, y, w - 40, 24), NSLocalizedString(@"Show Log", nil),
                         self, @selector (showLog:));
      [[button cell] setRepresentedObject:identifier];
      [view addSubview:button];
      button = SWButton (NSMakeRect (x + 20, y + 24 + SWButtonVGap, w - 40,
                                     24), NSLocalizedString(@"Cancel", nil),
                         self, @selector (cancelInstall:));
      [[button cell] setRepresentedObject:identifier];
      [view addSubview:button];
      return y + 24 + SWButtonVGap + 24;
    }

  if (info != nil)
    {
      SWLocation where = [[info objectForKey:@"Location"] intValue];

      button = SWButton (NSMakeRect (x + 15, y, w - 30, 26), NSLocalizedString(@"Open", nil), self,
                         @selector (open:));
      [button setKeyEquivalent:@"\r"];
      [[button cell] setRepresentedObject:identifier];
      [view addSubview:button];
      y += 32;
      label = SWLabel (NSMakeRect (x, y, w, 16), SWLocationName (where),
                       SWFont (11), SWSecondaryTextColor ());
      [label setAlignment:NSCenterTextAlignment];
      [view addSubview:label];
      label = SWWrappingLabel (NSMakeRect (x, y + 15, w, 16),
                               SWLocationDisplayPath (where), SWMonoFont (10.5),
                               SWSecondaryTextColor ());
      [label setAlignment:NSCenterTextAlignment];
      [view addSubview:label];
      y += 15 + NSHeight ([label frame]) + 6;
      /* Removing: the user's own apps; the others need an administrator
         (nextbsd/apps-software#4). */
      if ([catalog canRemoveApp:app])
        {
          button = SWButton (NSMakeRect (x + 15, y, w - 30, 24), NSLocalizedString(@"Remove…", nil),
                             self, @selector (remove:));
          [[button cell] setRepresentedObject:identifier];
          [view addSubview:button];
          y += 30;
        }
    }
  else
    {
      SWLocation location = [self locationFor:app];
      NSPopUpButton *popup;
      int i;

      button = SWButton (NSMakeRect (x + 15, y, w - 30, 26), NSLocalizedString(@"Install", nil), self,
                         @selector (install:));
      [button setKeyEquivalent:@"\r"];
      [[button cell] setRepresentedObject:identifier];
      [view addSubview:button];
      y += 32;
      label = SWLabel (NSMakeRect (x, y, w, 16), NSLocalizedString(@"Install for:", nil), SWFont (11.5),
                       SWSecondaryTextColor ());
      [label setAlignment:NSCenterTextAlignment];
      [view addSubview:label];
      y += 17;
      popup = AUTORELEASE ([[NSPopUpButton alloc]
                             initWithFrame:NSMakeRect (x + 15, y, w - 30, 22)
                                 pullsDown:NO]);
      for (i = 0; i < (int) SWLocationsOffered (); i++)
        {
          [popup addItemWithTitle:SWLocationName ((SWLocation) i)];
          [[popup lastItem] setRepresentedObject:identifier];
        }
      [popup selectItemAtIndex:location];
      [popup setTarget:self];
      [popup setAction:@selector (locationChanged:)];
      [popup setFont:SWFont (12)];
      [view addSubview:popup];
      y += 26;
      label = SWLabel (NSMakeRect (x, y, w, 16), SWLocationDisplayPath (location),
                       SWMonoFont (10.5), SWSecondaryTextColor ());
      [label setAlignment:NSCenterTextAlignment];
      [view addSubview:label];
      y += 18;
      if (SWLocationNeedsAdmin (location))
        {
          label = SWWrappingLabel (NSMakeRect (x, y, w, 16),
                                   NSLocalizedString(@"For everyone: an administrator "
                                   @"approves it.", nil),
                                   SWFont (11), SWSecondaryTextColor ());
          [label setAlignment:NSCenterTextAlignment];
          [view addSubview:label];
          y += NSHeight ([label frame]) + 4;
        }
    }

  /* The last install's outcome if it didn't work, and its log. */
  if (installer != nil && ![installer succeeded])
    {
      label = SWWrappingLabel (NSMakeRect (x, y + 4, w, 16), [installer result],
                               SWFont (11), SWWarningColor ());
      [label setAlignment:NSCenterTextAlignment];
      [view addSubview:label];
      y += NSHeight ([label frame]) + 8;
    }
  if (installer != nil)
    {
      button = SWButton (NSMakeRect (x + 20, y, w - 40, 24), NSLocalizedString(@"Show Log", nil),
                         self, @selector (showLog:));
      [[button cell] setRepresentedObject:identifier];
      [view addSubview:button];
      y += 28;
    }
  return y;
}

/* ---- Installed, Updates, Libraries ---- */

/* A heading and a line under it, over a body that fills the rest. */
- (NSView *)titledView:(NSRect)frame title:(NSString *)title
              subtitle:(NSString *)subtitle body:(NSView **)body
{
  NSView *view = AUTORELEASE ([[NSView alloc] initWithFrame:frame]);
  CGFloat w = NSWidth (frame), h = NSHeight (frame);
  NSTextField *label;
  NSSize titleSize;

  label = SWLabel (NSMakeRect (SWPad, h - 42, w / 2, 24), title,
                   SWBoldFont (18), SWTextColor ());
  [label setAutoresizingMask:NSViewMinYMargin];
  [view addSubview:label];
  titleSize = [[label cell] cellSize];
  label = SWLabel (NSMakeRect (SWPad + titleSize.width + 10, h - 38,
                               w - titleSize.width - 2 * SWPad - 10, 16),
                   subtitle, SWFont (12), SWSecondaryTextColor ());
  [label setAutoresizingMask:NSViewMinYMargin | NSViewWidthSizable];
  [view addSubview:label];
  *body = AUTORELEASE ([[NSView alloc]
                         initWithFrame:NSMakeRect (SWPad, SWBottomMargin,
                                                   w - 2 * SWPad,
                                                   h - 56 - SWBottomMargin)]);
  [*body setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [view addSubview:*body];
  return view;
}

- (NSView *)installedView:(NSRect)frame
{
  NSView *body, *view;
  NSScrollView *scroll;
  NSTableColumn *name;
  SWIconTextCell *cell;
  NSButton *button;
  NSRect b;
  NSMutableArray *list = [NSMutableArray array];
  NSUInteger i;

  for (i = 0; i < [[catalog apps] count]; i++)
    if ([catalog isInstalled:[[catalog apps] objectAtIndex:i]])
      [list addObject:[[catalog apps] objectAtIndex:i]];
  ASSIGN (installedApps, list);
  view = [self titledView:frame title:NSLocalizedString(@"Installed", nil)
                 subtitle:[NSString stringWithFormat:
                                      SWLocationsOffered () > SWLocationNetwork
                                      ? NSLocalizedString(@"%lu catalog apps in your, this "
                                        @"computer's and the network's "
                                        @"Applications folders", nil)
                                      : NSLocalizedString(@"%lu catalog apps in your and this "
                                        @"computer's Applications folders", nil),
                                    (unsigned long) [list count]]
                     body:&body];
  b = [body bounds];
  if ([list count] == 0)
    {
      NSTextField *label = SWLabel (NSMakeRect (0, NSHeight (b) - 30,
                                                NSWidth (b), 18),
                                    NSLocalizedString(@"Nothing from the catalog is installed "
                                    @"yet.", nil), SWFont (13),
                                    SWSecondaryTextColor ());

      [label setAutoresizingMask:NSViewMinYMargin | NSViewWidthSizable];
      [body addSubview:label];
      button = SWButton (NSMakeRect (0, NSHeight (b) - 62, 140, 24),
                         NSLocalizedString(@"Browse Featured", nil), self, @selector (showFeatured:));
      [button setAutoresizingMask:NSViewMinYMargin];
      [body addSubview:button];
      return view;
    }
  scroll = SWScroll (NSMakeRect (0, 34, NSWidth (b), NSHeight (b) - 34));
  installedTable = SWTable (scroll, [NSArray arrayWithObjects:
                                               @"Name", NBMark(@"Name"),
                                             [NSNumber numberWithFloat:
                                                         NSWidth (b) * 0.34],
                                             @"Version", NBMark(@"Version"),
                                             [NSNumber numberWithFloat:90],
                                             @"Location", NBMark(@"Location"),
                                             [NSNumber numberWithFloat:
                                                         NSWidth (b) * 0.5],
                                             nil],
                            self);
  [installedTable setRowHeight:30];
  [installedTable reloadData];
  [installedTable setDoubleAction:@selector (openInstalled:)];
  name = [installedTable tableColumnWithIdentifier:@"Name"];
  cell = AUTORELEASE ([[SWIconTextCell alloc] initTextCell:@""]);
  [cell setEditable:NO];
  [name setDataCell:cell];
  [body addSubview:scroll];
  button = SWButton (NSMakeRect (NSWidth (b) - 100, 0, 100, 24), NSLocalizedString(@"Open", nil),
                     self, @selector (openInstalled:));
  [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [body addSubview:button];
  button = SWButton (NSMakeRect (NSWidth (b) - 100 - SWButtonGap - 128, 0,
                                 128, 24),
                     NSLocalizedString(@"Show in Store", nil), self, @selector (showInstalledInStore:));
  [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [body addSubview:button];
  button = SWButton (NSMakeRect (NSWidth (b) - 100 - 128 - 100
                                 - 2 * SWButtonGap, 0, 100, 24),
                     NSLocalizedString(@"Remove…", nil), self, @selector (removeInstalled:));
  [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [body addSubview:button];
  return view;
}

- (NSView *)updatesView:(NSRect)frame
{
  NSView *body, *view;
  NSScrollView *scroll;
  NSTableColumn *name;
  SWIconTextCell *cell;
  NSButton *button;
  NSTextField *label;
  NSRect b;
  NSMutableArray *list = [NSMutableArray array];
  NSArray *ids = [updates identifiersWithUpdates];
  NSUInteger i, unknown = [updates unknownCount];
  NSString *subtitle, *footnote;

  for (i = 0; i < [[catalog apps] count]; i++)
    {
      NSDictionary *app = [[catalog apps] objectAtIndex:i];

      if ([ids containsObject:[app objectForKey:@"Identifier"]]
          && [catalog isInstalled:app])
        [list addObject:app];
    }
  ASSIGN (updateApps, list);
  if ([updates isChecking])
    subtitle = NSLocalizedString(@"Checking your apps' sources…", nil);
  else if ([updates lastChecked] == nil)
    subtitle = NSLocalizedString(@"Not checked yet", nil);
  else
    subtitle = [NSString stringWithFormat:NSLocalizedString(@"Checked at %@", nil),
                         [[updates lastChecked]
                           descriptionWithCalendarFormat:@"%H:%M"
                                                timeZone:nil locale:nil]];
  view = [self titledView:frame title:NSLocalizedString(@"Updates", nil) subtitle:subtitle
                     body:&body];
  b = [body bounds];
  footnote = unknown == 0 ? @""
    : [NSString stringWithFormat:
                  unknown == 1 ? NSLocalizedString(@"1 app couldn't be checked.", nil)
                : NSLocalizedString(@"%lu apps couldn't be checked.", nil),
                (unsigned long) unknown];
  button = SWButton (NSMakeRect (NSWidth (b) - 120, 0, 120, 24),
                     NSLocalizedString(@"Check Now", nil), self, @selector (checkForUpdates:));
  [button setEnabled:![updates isChecking]];
  [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [body addSubview:button];
  if ([list count] == 0)
    {
      label = SWLabel (NSMakeRect (0, NSHeight (b) - 30, NSWidth (b), 18),
                       [updates isChecking] ? NSLocalizedString(@"Checking for updates…", nil)
                       : ([updates lastChecked] == nil
                          ? NSLocalizedString(@"Updates haven't been checked yet.", nil)
                          : NSLocalizedString(@"Your apps are up to date.", nil)),
                       SWFont (13), SWSecondaryTextColor ());
      [label setAutoresizingMask:NSViewMinYMargin | NSViewWidthSizable];
      [body addSubview:label];
      [body addSubview:SWLabel (NSMakeRect (0, 4, NSWidth (b) - 130, 16),
                                footnote, SWFont (11),
                                SWSecondaryTextColor ())];
      return view;
    }
  scroll = SWScroll (NSMakeRect (0, 34, NSWidth (b), NSHeight (b) - 34));
  updatesTable = SWTable (scroll, [NSArray arrayWithObjects:
                                             @"Name", NBMark(@"Name"),
                                           [NSNumber numberWithFloat:
                                                       NSWidth (b) * 0.4],
                                           @"Built", NBMark(@"Installed"),
                                           [NSNumber numberWithFloat:
                                                       NSWidth (b) * 0.22],
                                           @"Newest", NBMark(@"Available"),
                                           [NSNumber numberWithFloat:
                                                       NSWidth (b) * 0.3],
                                           nil],
                          self);
  [updatesTable setRowHeight:30];
  [updatesTable reloadData];
  [updatesTable setDoubleAction:@selector (updateSelected:)];
  name = [updatesTable tableColumnWithIdentifier:@"Name"];
  cell = AUTORELEASE ([[SWIconTextCell alloc] initTextCell:@""]);
  [cell setEditable:NO];
  [name setDataCell:cell];
  [body addSubview:scroll];
  button = SWButton (NSMakeRect (NSWidth (b) - 120 - SWButtonGap - 100, 0,
                                 100, 24), NSLocalizedString(@"Update", nil),
                     self, @selector (updateSelected:));
  [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [body addSubview:button];
  button = SWButton (NSMakeRect (NSWidth (b) - 120 - 200
                                 - 2 * SWButtonGap, 0, 100, 24),
                     NSLocalizedString(@"Update All", nil), self, @selector (updateAll:));
  [button setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [body addSubview:button];
  [body addSubview:SWLabel (NSMakeRect (0, 4, NSWidth (b) - 320
                                        - 3 * SWButtonGap, 16),
                            [NSString stringWithFormat:
                                        NSLocalizedString(@"Updating builds the app again from "
                                      @"its newest source. %@", nil), footnote],
                            SWFont (11), SWSecondaryTextColor ())];
  return view;
}

- (NSView *)librariesView:(NSRect)frame
{
  NSView *body, *view;
  NSScrollView *scroll;
  NSRect b;

  view = [self titledView:frame title:NSLocalizedString(@"Libraries", nil)
                 subtitle:NSLocalizedString(@"Built and installed with the apps that need "
                          @"them, in the same place", nil)
                     body:&body];
  b = [body bounds];
  scroll = SWScroll (b);
  libraryTable = SWTable (scroll, [NSArray arrayWithObjects:
                                             @"Name", NBMark(@"Library"),
                                           [NSNumber numberWithFloat:110],
                                           @"Description", NBMark(@"Description"),
                                           [NSNumber numberWithFloat:
                                                       NSWidth (b) * 0.42],
                                           @"Repository", NBMark(@"Source"),
                                           [NSNumber numberWithFloat:170],
                                           @"UsedBy", NSLocalizedString(@"Used by", nil),
                                           [NSNumber numberWithFloat:
                                                       NSWidth (b) * 0.2],
                                           nil],
                          self);
  [libraryTable reloadData];
  [body addSubview:scroll];
  return view;
}

/* ---- helpers ---- */

- (SWLocation)defaultLocation
{
  NSInteger value = [[NSUserDefaults standardUserDefaults]
                      integerForKey:SWDefaultLocationKey];

  /* Network, saved while this computer was joined to a server, falls back
     to User once it isn't. */
  return value >= 0 && (NSUInteger) value < SWLocationsOffered ()
    ? (SWLocation) value : SWLocationUser;
}

- (SWLocation)locationFor:(NSDictionary *)app
{
  NSNumber *choice = [locationChoices objectForKey:
                                        [app objectForKey:@"Identifier"]];

  return choice != nil && (NSUInteger) [choice intValue] < SWLocationsOffered ()
    ? (SWLocation) [choice intValue] : [self defaultLocation];
}

- (NSDictionary *)selectedApp
{
  if (![[route objectForKey:@"View"] isEqual:@"List"])
    return nil;
  return [catalog appWithIdentifier:[route objectForKey:@"App"]];
}

/* As Workspace's launcher: a running app is asked over Distributed
   Objects to come forward; otherwise its binary is started. NSWorkspace
   would ask the workspace manager, which NextBSD's Workspace isn't. */
- (void)openApp:(NSDictionary *)app
{
  NSString *path = [[catalog installInfoForApp:app] objectForKey:@"Path"];
  NSString *binary = path != nil
    ? [[NSWorkspace sharedWorkspace] locateApplicationBinary:path] : nil;
  NSString *port = [[path lastPathComponent] stringByDeletingPathExtension];
  BOOL opened = NO;

  if (binary == nil)
    {
      NSRunAlertPanel (NSLocalizedString(@"Software", nil),
                       [NSString stringWithFormat:NSLocalizedString(@"Couldn't find %@'s "
                                 @"program in %@.", nil), [app objectForKey:@"Name"],
                                 [path stringByAbbreviatingWithTildeInPath]],
                       @"OK", nil, nil);
      return;
    }
  NS_DURING
    {
      NSConnection *connection = [NSConnection
                                   connectionWithRegisteredName:port host:@""];
      id running;

      [connection setRequestTimeout:5];
      [connection setReplyTimeout:5];
      running = [connection rootProxy];
      if (running != nil)
        {
          [running activateIgnoringOtherApps:YES];
          opened = YES;
        }
    }
  NS_HANDLER
    {
      opened = NO;
    }
  NS_ENDHANDLER
  if (opened)
    return;
  NS_DURING
    {
      NSTask *task = AUTORELEASE ([[NSTask alloc] init]);

      [task setLaunchPath:binary];
      [task setCurrentDirectoryPath:NSHomeDirectory ()];
      [task launch];
    }
  NS_HANDLER
    {
      NSRunAlertPanel (NSLocalizedString(@"Software", nil),
                       [NSString stringWithFormat:NSLocalizedString(@"Couldn't open %@: %@", nil),
                                 [app objectForKey:@"Name"],
                                 [localException reason]],
                       @"OK", nil, nil);
    }
  NS_ENDHANDLER
}

- (void)showLogFor:(NSDictionary *)app
{
  NSString *identifier = [app objectForKey:@"Identifier"];
  NSString *text = [logs objectForKey:identifier];

  if (logPanel == nil)
    {
      NSScrollView *scroll;

      logPanel = [[NSPanel alloc]
          initWithContentRect:NSMakeRect (260, 200, 680, 420)
                    styleMask:NSTitledWindowMask | NSClosableWindowMask
                              | NSResizableWindowMask
                      backing:NSBackingStoreBuffered
                        defer:YES];
      [logPanel setReleasedWhenClosed:NO];
      [logPanel setFrameAutosaveName:@"Install Log"];
      scroll = AUTORELEASE ([[NSScrollView alloc]
                              initWithFrame:[[logPanel contentView] bounds]]);
      [scroll setHasVerticalScroller:YES];
      [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
      logView = AUTORELEASE ([[NSTextView alloc]
                               initWithFrame:[[scroll contentView] bounds]]);
      [logView setEditable:NO];
      [logView setRichText:NO];
      [logView setFont:SWMonoFont (11)];
      [logView setAutoresizingMask:NSViewWidthSizable];
      [scroll setDocumentView:logView];
      [[logPanel contentView] addSubview:scroll];
    }
  ASSIGN (logShown, identifier);
  [logPanel setTitle:[NSString stringWithFormat:NSLocalizedString(@"Install Log — %@", nil),
                               [app objectForKey:@"Name"]]];
  [logView setString:text != nil ? text : @""];
  [logView setFont:SWMonoFont (11)];
  [logView scrollRangeToVisible:NSMakeRange ([[logView string] length], 0)];
  [logPanel makeKeyAndOrderFront:self];
}

@end
