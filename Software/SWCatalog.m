/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 */

#include <sys/stat.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#import "SWCatalog.h"
#import <GNUstepBase/GNUstep.h>

NSString *
SWLocationName (SWLocation location)
{
  switch (location)
    {
    case SWLocationLocal: return NSLocalizedString(@"This computer", nil);
    case SWLocationNetwork: return NSLocalizedString(@"Network", nil);
    default: return NSLocalizedString(@"User", nil);
    }
}

NSString *
SWLocationDisplayPath (SWLocation location)
{
  switch (location)
    {
    case SWLocationLocal: return @"/Local/Applications";
    case SWLocationNetwork: return @"/Network/Applications";
    default: return @"~/Applications";
    }
}

NSString *
SWLocationPath (SWLocation location)
{
  if (location == SWLocationUser)
    return [NSHomeDirectory () stringByAppendingPathComponent:@"Applications"];
  return SWLocationDisplayPath (location);
}

BOOL
SWLocationNeedsAdmin (SWLocation location)
{
  return location != SWLocationUser;
}

/* A computer bound to a directory server mounts the server's /Local on its
   own /Network, and the server's Domain.plist comes with it; that marker is
   how nextbsd-userland's dsstatus tells a client too (src/directory/ds.c).
   A server, a standalone computer, and a client whose /Network isn't
   mounted have no /Network/Applications to install into: on a server, the
   applications it shares are its own /Local/Applications, This computer. */
NSUInteger
SWLocationsOffered (void)
{
  BOOL bound = [[NSFileManager defaultManager] fileExistsAtPath:
                  @"/Network/Library/DirectoryServices/Domain.plist"];

  return bound ? SWLocationCount : SWLocationNetwork;
}

/* What the store shows under an app's name: its category only. Where it
   comes from is in the details (Source, Based on, Catalog), not in every
   list row and card. */
NSString *
SWCategoryLine (NSDictionary *app)
{
  return SWCategoryTitle ([app objectForKey:@"Category"]);
}

/* The catalog's categories, for the strings table (extract-strings.py);
   the catalog names them in English, and they are shown translated. */
#define NBMark(s) s
static NSString *SWCategoryNames[] __attribute__ ((unused)) = {
  NBMark(@"Games"), NBMark(@"Productivity"), NBMark(@"Graphics"),
  NBMark(@"Internet"), NBMark(@"Music & Video"), NBMark(@"Education"),
  NBMark(@"Science"), NBMark(@"Utilities"), NBMark(@"Developer Tools"),
  NBMark(@"System")
};

NSString *
SWCategoryTitle (NSString *category)
{
  return category == nil ? nil : NSLocalizedString (category, nil);
}

/* The version an installed bundle says it is. */
static NSString *
SWBundleVersion (NSDictionary *info)
{
  NSArray *keys = [NSArray arrayWithObjects:@"CFBundleShortVersionString",
                           @"ApplicationRelease", @"CFBundleVersion",
                           @"NSAppVersion", nil];
  NSUInteger i;

  for (i = 0; i < [keys count]; i++)
    {
      id value = [info objectForKey:[keys objectAtIndex:i]];

      if ([value isKindOfClass:[NSString class]] && [value length] > 0)
        return value;
    }
  return nil;
}

@implementation SWCatalog

- (id)initWithBundle:(NSBundle *)bundle
{
  if ((self = [super init]) != nil)
    {
      NSString *path = [bundle pathForResource:@"Catalog" ofType:@"plist"];
      NSDictionary *catalog = path != nil
        ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
      NSMutableDictionary *index = [NSMutableDictionary dictionary];
      NSSortDescriptor *byName;
      NSUInteger i;

      if (catalog == nil)
        NSLog (@"Software: no catalog at %@", path);
      byName = AUTORELEASE ([[NSSortDescriptor alloc]
                              initWithKey:@"Name" ascending:YES
                                 selector:@selector (caseInsensitiveCompare:)]);
      categories = RETAIN ([catalog objectForKey:@"Categories"]);
      apps = RETAIN ([[catalog objectForKey:@"Apps"]
                       sortedArrayUsingDescriptors:
                         [NSArray arrayWithObject:byName]]);
      libraries = RETAIN ([catalog objectForKey:@"Libraries"]);
      nextbsdApps = RETAIN ([catalog objectForKey:@"NextBSDApps"]);
      if (categories == nil)
        categories = [[NSArray alloc] init];
      if (apps == nil)
        apps = [[NSArray alloc] init];
      if (libraries == nil)
        libraries = [[NSArray alloc] init];
      for (i = 0; i < [apps count]; i++)
        {
          NSDictionary *app = [apps objectAtIndex:i];

          [index setObject:app forKey:[app objectForKey:@"Identifier"]];
        }
      byIdentifier = [index copy];
      icons = [[NSMutableDictionary alloc] init];
      [self rescanInstalled];
    }
  return self;
}

- (void)dealloc
{
  RELEASE (categories);
  RELEASE (apps);
  RELEASE (libraries);
  RELEASE (nextbsdApps);
  RELEASE (byIdentifier);
  RELEASE (icons);
  RELEASE (installed);
  [super dealloc];
}

- (NSArray *)categories
{
  return categories;
}

- (NSArray *)apps
{
  return apps;
}

- (NSArray *)appsInCategory:(NSString *)category
{
  NSMutableArray *list = [NSMutableArray array];
  NSUInteger i;

  for (i = 0; i < [apps count]; i++)
    {
      NSDictionary *app = [apps objectAtIndex:i];

      if ([[app objectForKey:@"Category"] isEqual:category])
        [list addObject:app];
    }
  return list;
}

/* Every word must be in the name, description, category, origin or
   repository, as the mockup's search. */
- (NSArray *)appsMatching:(NSString *)text
{
  NSArray *words = [[text lowercaseString]
                     componentsSeparatedByCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];
  NSMutableArray *list = [NSMutableArray array];
  NSUInteger i, j;

  for (i = 0; i < [apps count]; i++)
    {
      NSDictionary *app = [apps objectAtIndex:i];
      NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@ %@ %@",
                                      [app objectForKey:@"Name"],
                                      [app objectForKey:@"Description"],
                                      [app objectForKey:@"Category"],
                                      [app objectForKey:@"Origin"],
                                      [app objectForKey:@"Repository"]]
                             lowercaseString];
      BOOL match = YES;

      for (j = 0; j < [words count] && match; j++)
        {
          NSString *word = [words objectAtIndex:j];

          if ([word length] > 0
              && [haystack rangeOfString:word].location == NSNotFound)
            match = NO;
        }
      if (match)
        [list addObject:app];
    }
  return list;
}

- (NSDictionary *)appWithIdentifier:(NSString *)identifier
{
  return identifier != nil ? [byIdentifier objectForKey:identifier] : nil;
}

- (NSArray *)libraries
{
  return libraries;
}

- (NSDictionary *)libraryWithIdentifier:(NSString *)identifier
{
  NSUInteger i;

  for (i = 0; i < [libraries count]; i++)
    {
      NSDictionary *library = [libraries objectAtIndex:i];

      if ([[library objectForKey:@"Identifier"] isEqual:identifier])
        return library;
    }
  return nil;
}

- (NSArray *)appsRequiringLibrary:(NSString *)identifier
{
  NSMutableArray *list = [NSMutableArray array];
  NSUInteger i;

  for (i = 0; i < [apps count]; i++)
    {
      NSDictionary *app = [apps objectAtIndex:i];

      if ([[app objectForKey:@"Requires"] containsObject:identifier])
        [list addObject:app];
    }
  return list;
}

- (NSImage *)iconForApp:(NSDictionary *)app
{
  NSString *identifier = [app objectForKey:@"Identifier"];
  NSImage *icon = [icons objectForKey:identifier];

  if (icon == nil)
    {
      NSString *name = [app objectForKey:@"Icon"];
      NSString *path = [[NSBundle mainBundle]
                         pathForResource:[name stringByDeletingPathExtension]
                                  ofType:[name pathExtension]
                             inDirectory:@"CatalogIcons"];

      if (path != nil)
        icon = AUTORELEASE ([[NSImage alloc] initWithContentsOfFile:path]);
      if (icon == nil)
        icon = [NSImage imageNamed:@"NSApplicationIcon"];
      if (icon != nil)
        [icons setObject:icon forKey:identifier];
    }
  return icon;
}

#define SWInstalledAppsKey @"SWInstalledApps"
/* identifier -> {Commit, Date (seconds since 1970)}: kept apart from
   SWInstalledApps, whose values are paths. */
#define SWInstalledCommitsKey @"SWInstalledCommits"

- (void)rescanInstalled
{
  NSMutableDictionary *found = [NSMutableDictionary dictionary];
  NSFileManager *fm = [NSFileManager defaultManager];
  NSDictionary *receipts = [[NSUserDefaults standardUserDefaults]
                             dictionaryForKey:SWInstalledAppsKey];
  NSCountedSet *names = [NSCountedSet set];
  NSUInteger i;
  int location;

  for (i = 0; i < [apps count]; i++)
    [names addObject:[[apps objectAtIndex:i] objectForKey:@"AppName"]];
  for (i = 0; i < [apps count]; i++)
    {
      NSDictionary *app = [apps objectAtIndex:i];
      NSString *identifier = [app objectForKey:@"Identifier"];
      NSString *appName = [app objectForKey:@"AppName"];
      NSString *bundleName = [appName stringByAppendingPathExtension:@"app"];
      BOOL ambiguous = [names countForObject:appName] > 1
        || [nextbsdApps containsObject:appName];

      for (location = 0; location < SWLocationCount; location++)
        {
          NSString *path = [SWLocationPath ((SWLocation) location)
                             stringByAppendingPathComponent:bundleName];
          NSDictionary *info;
          NSString *version;
          BOOL isDir;

          if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir)
            continue;
          if (ambiguous && ![[receipts objectForKey:identifier] isEqual:path])
            continue;
          info = [[NSBundle bundleWithPath:path] infoDictionary];
          if ([[info objectForKey:@"CFBundleIdentifier"]
                hasPrefix:@"org.nextbsd."]
              && ![[receipts objectForKey:identifier] isEqual:path])
            continue;
          version = SWBundleVersion (info);
          [found setObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                           path, @"Path",
                                         [NSNumber numberWithInt:location],
                                         @"Location",
                                         version, @"Version", nil]
                    forKey:identifier];
          break;
        }
    }
  ASSIGN (installed, found);
}

/* Moves path into the user's Trash, ~/.Trash, as File Viewer does
   (FVOperations +trashPath:error:): under its own name, or "Name 2" and
   on if that's taken. */
static BOOL
SWTrashPath (NSString *path, NSString **why)
{
  NSString *trash = [NSHomeDirectory () stringByAppendingPathComponent:@".Trash"];
  NSString *name = [path lastPathComponent], *try = name;
  const char *t = [trash fileSystemRepresentation];
  struct stat st;
  int n;

  if (mkdir (t, 0700) != 0 && errno != EEXIST)
    {
      *why = [NSString stringWithFormat:NSLocalizedString(@"The Trash can't be made: %s.", nil),
                       strerror (errno)];
      return NO;
    }
  if (lstat (t, &st) != 0 || !S_ISDIR (st.st_mode) || st.st_uid != getuid ()
      || ((st.st_mode & 0077) != 0 && chmod (t, 0700) != 0))
    {
      *why = NSLocalizedString(@"The Trash isn't a folder of yours.", nil);
      return NO;
    }
  for (n = 2; lstat ([[trash stringByAppendingPathComponent:try]
                       fileSystemRepresentation], &st) == 0; n++)
    try = [[NSString stringWithFormat:@"%@ %d",
                     [name stringByDeletingPathExtension], n]
            stringByAppendingPathExtension:[name pathExtension]];
  if (rename ([path fileSystemRepresentation],
              [[trash stringByAppendingPathComponent:try]
                fileSystemRepresentation]) != 0)
    {
      *why = [NSString stringWithFormat:NSLocalizedString(@"It can't be moved to the Trash: %s.", nil),
                       strerror (errno)];
      return NO;
    }
  return YES;
}

- (BOOL)canRemoveApp:(NSDictionary *)app
{
  NSDictionary *info = [self installInfoForApp:app];
  NSString *path = [info objectForKey:@"Path"];
  struct stat st;

  if (info == nil)
    return NO;
  /* Not Workspace's links to NextBSD's own apps (~/Applications/TextEdit.app
     -> /System/Applications/TextEdit.app), nor anything under /System. */
  if (lstat ([path fileSystemRepresentation], &st) != 0 || S_ISLNK (st.st_mode))
    return NO;
  path = [path stringByResolvingSymlinksInPath];
  return ![path hasPrefix:@"/System/"];
}

- (void)forgetApp:(NSDictionary *)app
{
  NSString *identifier = [app objectForKey:@"Identifier"];
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *keys[2] = { SWInstalledAppsKey, SWInstalledCommitsKey };
  int i;

  for (i = 0; i < 2; i++)
    {
      NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:
                                  [defaults dictionaryForKey:keys[i]]];
      [d removeObjectForKey:identifier];
      [defaults setObject:d forKey:keys[i]];
    }
  [defaults synchronize];
  [self rescanInstalled];
}

- (BOOL)removeApp:(NSDictionary *)app error:(NSString **)why
{
  NSDictionary *info = [self installInfoForApp:app];
  NSString *identifier = [app objectForKey:@"Identifier"];
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *d;
  NSString *keys[2] = { SWInstalledAppsKey, SWInstalledCommitsKey };
  int i;

  if (info == nil)
    {
      *why = NSLocalizedString(@"It isn't installed.", nil);
      return NO;
    }
  if (![self canRemoveApp:app]
      || SWLocationNeedsAdmin ([[info objectForKey:@"Location"] intValue]))
    {
      *why = NSLocalizedString(@"It's installed for everyone, and removing it needs an "
             @"administrator.", nil);
      return NO;
    }
  if (!SWTrashPath ([info objectForKey:@"Path"], why))
    return NO;
  for (i = 0; i < 2; i++)
    {
      d = [NSMutableDictionary dictionaryWithDictionary:
                                 [defaults dictionaryForKey:keys[i]]];
      [d removeObjectForKey:identifier];
      [defaults setObject:d forKey:keys[i]];
    }
  [defaults synchronize];
  [self rescanInstalled];
  return YES;
}

- (BOOL)isNextBSDAppName:(NSString *)name
{
  return [nextbsdApps containsObject:name];
}

- (void)recordInstall:(NSDictionary *)app atPath:(NSString *)path
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *receipts = [NSMutableDictionary dictionaryWithDictionary:
                                     [defaults dictionaryForKey:
                                                 SWInstalledAppsKey]];
  NSEnumerator *e = [[receipts allKeys] objectEnumerator];
  NSString *key;

  /* One app per bundle: another that built the same name is gone. */
  while ((key = [e nextObject]) != nil)
    if ([[receipts objectForKey:key] isEqual:path])
      [receipts removeObjectForKey:key];
  [receipts setObject:path forKey:[app objectForKey:@"Identifier"]];
  [defaults setObject:receipts forKey:SWInstalledAppsKey];
  [defaults synchronize];
}

- (void)recordInstall:(NSDictionary *)app atPath:(NSString *)path
               commit:(NSString *)commit date:(NSDate *)date
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *commits = [NSMutableDictionary dictionaryWithDictionary:
                                    [defaults dictionaryForKey:
                                                SWInstalledCommitsKey]];
  NSString *identifier = [app objectForKey:@"Identifier"];

  [self recordInstall:app atPath:path];
  if ([commit length] > 0 && date != nil)
    [commits setObject:[NSDictionary dictionaryWithObjectsAndKeys:
                                       commit, @"Commit",
                                     [NSNumber numberWithDouble:
                                                 [date timeIntervalSince1970]],
                                     @"Date", nil]
                forKey:identifier];
  else
    [commits removeObjectForKey:identifier];
  [defaults setObject:commits forKey:SWInstalledCommitsKey];
  [defaults synchronize];
}

- (NSDictionary *)builtCommitForApp:(NSDictionary *)app
{
  NSDictionary *entry = [[[NSUserDefaults standardUserDefaults]
                           dictionaryForKey:SWInstalledCommitsKey]
                          objectForKey:[app objectForKey:@"Identifier"]];
  NSString *commit = [entry objectForKey:@"Commit"];
  id date = [entry objectForKey:@"Date"];

  if (![commit isKindOfClass:[NSString class]]
      || ![date respondsToSelector:@selector (doubleValue)])
    return nil;
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         commit, @"Commit",
                       [NSDate dateWithTimeIntervalSince1970:
                                 [date doubleValue]], @"Date", nil];
}

- (BOOL)isInstalled:(NSDictionary *)app
{
  return [self installInfoForApp:app] != nil;
}

- (NSDictionary *)installInfoForApp:(NSDictionary *)app
{
  return [installed objectForKey:[app objectForKey:@"Identifier"]];
}

- (NSUInteger)installedCount
{
  return [installed count];
}

@end
