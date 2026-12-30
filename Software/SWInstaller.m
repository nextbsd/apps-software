/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 */

#include <sys/stat.h>
#include <sys/utsname.h>
#include <string.h>
#import "SWInstaller.h"
#import <GNUstepBase/GNUstep.h>

#include <stdlib.h>
#include <string.h>

/* The GNUstep domain for a location, and its top folder in a staging
   folder (DESTDIR) and on disk: the home folder's path for the user. */
static NSString *
SWDomainArgument (SWLocation location)
{
  switch (location)
    {
    case SWLocationLocal:
      return @"GNUSTEP_INSTALLATION_DOMAIN=LOCAL";
    case SWLocationNetwork:
      return @"GNUSTEP_INSTALLATION_DOMAIN=NETWORK";
    default:
      return @"GNUSTEP_INSTALLATION_DOMAIN=USER";
    }
}

/* The domain's Applications folder, also on the command line: a makefile
   can't move the app elsewhere with its own := (gershwin-components'
   Stickies, Processes and others put it in Applications/Utilities, where
   Software doesn't look and the store doesn't list it). nil for USER,
   which none of them change. */
static NSString *
SWAppsArgument (SWLocation location)
{
  switch (location)
    {
    case SWLocationLocal:
      return @"GNUSTEP_LOCAL_APPS=/Local/Applications";
    case SWLocationNetwork:
      return @"GNUSTEP_NETWORK_APPS=/Network/Applications";
    default:
      return nil;
    }
}

static NSString *
SWDomainFolder (SWLocation location)
{
  if (location == SWLocationUser)
    {
      NSString *home = NSHomeDirectory ();

      return [home hasPrefix:@"/"] ? [home substringFromIndex:1] : home;
    }
  return location == SWLocationNetwork ? @"Network" : @"Local";
}

/* Where NextBSD keeps the libraries apps link besides GNUstep's own: X11's,
   which the linker doesn't search on its own. In the environment, not on
   the command line, so a makefile's own += still adds to it. GNUstep links
   the blocks runtime and libdispatch under NextBSD's own names
   (nextbsd/nextbsd#817). */
#define SWLibraryDirs @"-L/usr/X11/lib"
/* And their headers: X11's and GL's live in /usr/X11/include, which the
   compiler doesn't search on its own (Books, Screenshot: #22). */
#define SWIncludeDirs @"-I/usr/X11/include"

/* Each step's share of the progress bar. */
#define SWCloneDone 0.08
#define SWLibrariesDone 0.30
#define SWBuildDone 0.92

static NSString *
SWGNUstepScript (void)
{
  NSString *makefiles = [[[NSProcessInfo processInfo] environment]
                          objectForKey:@"GNUSTEP_MAKEFILES"];

  if ([makefiles length] == 0)
    makefiles = @"/System/Library/Makefiles";
  return [makefiles stringByAppendingPathComponent:@"GNUstep.sh"];
}

@interface SWInstaller (Thread)
- (void)run:(id)unused;
- (BOOL)work;
- (void)setStep:(NSString *)text progress:(double)value;
- (void)setProgress:(double)value;
- (void)log:(NSString *)text;
- (int)runTool:(NSArray *)arguments inDirectory:(NSString *)directory;
- (BOOL)clone:(NSDictionary *)entry into:(NSString *)directory;
- (void)noteCommitIn:(NSString *)source;
- (BOOL)make:(NSArray *)targets
          in:(NSString *)directory
       entry:(NSDictionary *)entry;
- (BOOL)configureIfNeeded:(NSString *)directory;
- (NSUInteger)countSourcesIn:(NSString *)directory;
- (void)fail:(NSString *)reason;
- (void)beginPass:(NSString *)cpu sdk:(NSString *)sdk;
- (NSString *)otherSDK;
- (void)buildOtherArchitecture;
- (BOOL)buildFrom:(NSString *)source;
- (BOOL)thisArchitectureOnly;
- (BOOL)putInHome;
- (void)mainLogged:(NSString *)text;
- (void)mainChanged:(id)unused;
- (void)mainFinished:(id)unused;
@end

@implementation SWInstaller

- (id)initWithApp:(NSDictionary *)anApp
        libraries:(NSArray *)theLibraries
         delegate:(id<SWInstallerDelegate>)aDelegate
{
  return [self initWithApp:anApp libraries:theLibraries
                  location:SWLocationUser delegate:aDelegate];
}

- (id)initWithApp:(NSDictionary *)anApp
        libraries:(NSArray *)theLibraries
         location:(SWLocation)aLocation
         delegate:(id<SWInstallerDelegate>)aDelegate
{
  if ((self = [super init]) != nil)
    {
      location = aLocation;
      app = RETAIN (anApp);
      libraries = RETAIN (theLibraries);
      delegate = aDelegate;
      lock = [[NSLock alloc] init];
      step = @"";
      result = @"";
    }
  return self;
}

- (void)dealloc
{
  RELEASE (app);
  RELEASE (libraries);
  RELEASE (workDir);
  RELEASE (logPath);
  RELEASE (logFile);
  RELEASE (lock);
  RELEASE (task);
  RELEASE (step);
  RELEASE (result);
  RELEASE (installedPath);
  RELEASE (builtCommit);
  RELEASE (builtCommitDate);
  RELEASE (stagingDir);
  RELEASE (buildRoot);
  RELEASE (buildStage);
  RELEASE (passCPU);
  RELEASE (passSDK);
  RELEASE (shimDir);
  RELEASE (universalNote);
  [super dealloc];
}

- (SWLocation)location
{
  return location;
}

- (NSString *)stagingPath
{
  return stagingDir;
}

- (void)removeStaging
{
  if (workDir != nil)
    [[NSFileManager defaultManager] removeItemAtPath:workDir error:NULL];
  DESTROY (stagingDir);
}

- (void)noteInstalled
{
  ASSIGN (result, ([NSString stringWithFormat:NSLocalizedString(@"Installed in %@.", nil),
                             installedPath]));
  ASSIGN (step, result);
  [self log:[NSString stringWithFormat:@"\n%@\n", result]];
}

- (void)failAfterBuild:(NSString *)reason
{
  succeeded = NO;
  ASSIGN (result, reason);
  ASSIGN (step, reason);
  [self log:[NSString stringWithFormat:@"\n%@\n", reason]];
}

- (void)start
{
  NSString *logs = [[NSHomeDirectory ()
                      stringByAppendingPathComponent:@"Library/Logs"]
                     stringByAppendingPathComponent:@"Software"];

  if (running)
    return;
  running = YES;
  succeeded = NO;
  cancelled = NO;
  [[NSFileManager defaultManager] createDirectoryAtPath:logs
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:NULL];
  ASSIGN (logPath, [logs stringByAppendingPathComponent:
                           [[app objectForKey:@"Identifier"]
                             stringByAppendingPathExtension:@"log"]]);
  [[NSFileManager defaultManager] createFileAtPath:logPath
                                          contents:[NSData data]
                                        attributes:nil];
  ASSIGN (logFile, [NSFileHandle fileHandleForWritingAtPath:logPath]);
  [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Preparing to build %@…", nil),
                          [app objectForKey:@"Name"]]
       progress:0.0];
  /* The thread retains self until it's done. */
  [NSThread detachNewThreadSelector:@selector (run:) toTarget:self
                         withObject:nil];
}

- (void)cancel
{
  [lock lock];
  cancelled = YES;
  if (task != nil && [task isRunning])
    [task terminate];
  [lock unlock];
}

- (NSDictionary *)app
{
  return app;
}

- (BOOL)isRunning
{
  return running;
}

- (BOOL)succeeded
{
  return succeeded;
}

- (double)progress
{
  double value;

  [lock lock];
  value = progress;
  [lock unlock];
  return value;
}

- (NSString *)step
{
  NSString *value;

  [lock lock];
  value = AUTORELEASE (RETAIN (step));
  [lock unlock];
  return value;
}

- (NSString *)result
{
  return result;
}

- (NSString *)logPath
{
  return logPath;
}

- (NSString *)installedPath
{
  return installedPath;
}

- (NSString *)builtCommit
{
  return builtCommit;
}

- (NSDate *)builtCommitDate
{
  return builtCommitDate;
}

@end

/* One install clones and builds at a time; the others wait their turn
   (nextbsd/nextbsd#867). Several at once fought over the network and the
   processor, and on a small machine one could sit at "Cloning into..." for
   as long as the others took. */
static NSLock *
SWBuildGate (void)
{
  static NSLock *gate = nil;

  @synchronized ([SWInstaller class])
    {
      if (gate == nil)
        gate = [[NSLock alloc] init];
    }
  return gate;
}

@implementation SWInstaller (Thread)

- (void)run:(id)unused
{
  CREATE_AUTORELEASE_POOL (pool);
  NSLock *gate = SWBuildGate ();
  BOOL ok = NO, mine = NO, waited = NO, stop = NO;

  RETAIN (self);
  while (!stop && !(mine = [gate tryLock]))
    {
      if (!waited)
        {
          waited = YES;
          [self log:NSLocalizedString(@"Waiting for another install to finish.\n", nil)];
          [self setStep:NSLocalizedString(@"Waiting for another install to finish…", nil)
               progress:0.0];
        }
      [NSThread sleepForTimeInterval:0.3];
      [lock lock];
      stop = cancelled;
      [lock unlock];
    }
  if (mine)
    {
      ok = [self work];
      [gate unlock];
    }
  else
    [self fail:NSLocalizedString(@"Cancelled.", nil)];
  [lock lock];
  if (cancelled)
    ok = NO;
  [lock unlock];
  succeeded = ok;
  /* A failed build's folder stays for a look; the log says where. A
     staged one SettingsHelper is to copy stays (-removeStaging). */
  if (ok && workDir != nil && stagingDir == nil)
    [[NSFileManager defaultManager] removeItemAtPath:workDir error:NULL];
  [self performSelectorOnMainThread:@selector (mainFinished:)
                         withObject:nil
                      waitUntilDone:NO];
  RELEASE (pool);
  RELEASE (self);
}

/* ---- both architectures (nextbsd/nextbsd#839) ----------------------- */

/* gnustep-make's name for this computer's processor, and the other one
   NextBSD runs on. */
static NSString *
SWThisCPU (void)
{
  struct utsname u;

  if (uname (&u) == 0 && (strcmp (u.machine, "arm64") == 0
                          || strcmp (u.machine, "aarch64") == 0))
    return @"aarch64";
  return @"x86_64";
}

static NSString *
SWOtherCPU (void)
{
  return [SWThisCPU () isEqual:@"aarch64"] ? @"x86_64" : @"aarch64";
}

/* The processors a CPU name stands for, in words. */
static NSString *
SWCPUWords (NSString *cpu)
{
  return [cpu isEqual:@"aarch64"] ? @"ARM" : NSLocalizedString(@"Intel and AMD", nil);
}

/* What NextBSD calls the architecture: the SDK is named by it. */
static NSString *
SWCPUArch (NSString *cpu)
{
  return [cpu isEqual:@"aarch64"] ? @"arm64" : @"amd64";
}

/* A pass builds for one architecture: clang and clang++ first on PATH
   are Resources/universal-cc, told which. With no universal-cc (an
   incomplete Software.app) the build is an ordinary one. */
- (void)beginPass:(NSString *)cpu sdk:(NSString *)sdk
{
  NSString *cc = [[NSBundle mainBundle] pathForResource:@"universal-cc"
                                                 ofType:nil];
  NSString *merge = [[NSBundle mainBundle]
                      pathForResource:@"universal-merge" ofType:@"sh"];
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *names = [NSArray arrayWithObjects:@"clang", @"clang++", @"cc",
                            @"c++", nil];
  NSString *dir;
  NSUInteger i;

  DESTROY (passCPU);
  DESTROY (passSDK);
  DESTROY (shimDir);
  if (cc == nil || merge == nil)
    return;
  dir = [workDir stringByAppendingPathComponent:
                   [@"compilers-" stringByAppendingString:cpu]];
  if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                      attributes:nil error:NULL])
    return;
  for (i = 0; i < [names count]; i++)
    {
      NSString *n = [names objectAtIndex:i];
      NSString *text = [NSString stringWithFormat:
        @"#!/bin/sh\nSW_UNIVERSAL_DRIVER=%@ exec /bin/sh '%@' \"$@\"\n",
        [n hasSuffix:@"++"] ? @"clang++" : @"clang", cc];
      NSString *p = [dir stringByAppendingPathComponent:n];

      if (![text writeToFile:p atomically:NO encoding:NSUTF8StringEncoding
                       error:NULL]
          || chmod ([p fileSystemRepresentation], 0755) != 0)
        return;
    }
  ASSIGN (passCPU, cpu);
  ASSIGN (passSDK, sdk);
  ASSIGN (shimDir, dir);
}

/* NextBSD's packages that make up what an app is compiled and linked
   against: a computer's headers and libraries. */
static NSArray *
SWSysrootPackages (void)
{
  return [NSArray arrayWithObjects:@"freebsd-compat", @"userland",
                  @"gnustep", @"gnustep-support", @"xlibs", @"mesa",
                  @"mesa-x11", @"displayserver-support", @"printing-support",
                  nil];
}

/* The other architecture's sysroot: NextBSD's own packages for it,
   unpacked, so an app is built against exactly what a computer of that
   kind has installed. Kept in the user's caches, named by the packages'
   version, and made again when a newer build is published. nil when it
   can't be had (no network, say). */
- (NSString *)otherSDK
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *arch = SWCPUArch (SWOtherCPU ());
  NSString *cache = [[[NSSearchPathForDirectoriesInDomains (
    NSCachesDirectory, NSUserDomainMask, YES) lastObject]
    stringByAppendingPathComponent:@"Software/Sysroot"]
    stringByAppendingPathComponent:arch];
  NSString *root = [cache stringByAppendingPathComponent:@"root"];
  NSString *stamp = [cache stringByAppendingPathComponent:@"VERSION"];
  NSString *base = [NSString stringWithFormat:
    @"https://github.com/nextbsd/nextbsd-pkg/releases/download/"
    @"continuous-%@", arch];
  NSString *api = [NSString stringWithFormat:
    @"https://api.github.com/repos/nextbsd/nextbsd-pkg/releases/tags/"
    @"continuous-%@", arch];
  NSString *have = [NSString stringWithContentsOfFile:stamp
                                             encoding:NSUTF8StringEncoding
                                                error:NULL];
  NSString *listing, *version = nil;
  NSArray *packages = SWSysrootPackages ();
  NSData *json;
  id release;
  NSUInteger i;

  if (cache == nil)
    return nil;
  have = [have stringByTrimmingCharactersInSet:
                 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  /* Which build is published. */
  listing = [cache stringByAppendingPathComponent:@"release.json"];
  if ([fm createDirectoryAtPath:cache withIntermediateDirectories:YES
                     attributes:nil error:NULL]
      && [self runTool:[NSArray arrayWithObjects:@"fetch", @"-q", @"-o",
                                listing, api, nil]
           inDirectory:cache] == 0
      && (json = [NSData dataWithContentsOfFile:listing]) != nil
      && (release = [NSJSONSerialization JSONObjectWithData:json options:0
                                                      error:NULL]) != nil
      && [release isKindOfClass:[NSDictionary class]])
    {
      NSEnumerator *e = [[release objectForKey:@"assets"] objectEnumerator];
      NSDictionary *a;

      while ((a = [e nextObject]) != nil)
        {
          NSString *n = [a objectForKey:@"name"];

          if ([n hasPrefix:@"NextBSD-gnustep-"] && [n hasSuffix:@".pkg"]
              && ![n hasPrefix:@"NextBSD-gnustep-support"])
            version = [n substringWithRange:
              NSMakeRange (16, [n length] - 16 - 4)];
        }
    }
  [fm removeItemAtPath:listing error:NULL];
  /* The one that's here will do when the published one can't be read. */
  if (version == nil)
    return [have length] > 0 && [fm fileExistsAtPath:root] ? root : nil;
  if ([have isEqual:version] && [fm fileExistsAtPath:root])
    return root;

  [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Getting what's needed to "
                          @"build for %@ computers (once for each NextBSD "
                          @"update)…", nil), SWCPUWords (SWOtherCPU ())]
       progress:[self progress]];
  [fm removeItemAtPath:stamp error:NULL];
  [fm removeItemAtPath:root error:NULL];
  if (![fm createDirectoryAtPath:root withIntermediateDirectories:YES
                      attributes:nil error:NULL])
    return nil;
  for (i = 0; i < [packages count]; i++)
    {
      NSString *p = [NSString stringWithFormat:@"NextBSD-%@-%@.pkg",
                              [packages objectAtIndex:i], version];
      NSString *file = [cache stringByAppendingPathComponent:p];
      BOOL ok;

      ok = [self runTool:[NSArray arrayWithObjects:@"fetch", @"-q", @"-o",
                                  file, [NSString stringWithFormat:@"%@/%@",
                                                  base, p], nil]
             inDirectory:cache] == 0
        && [self runTool:[NSArray arrayWithObjects:@"tar", @"-C", root,
                                  @"--exclude", @"+*", @"-xf", file, nil]
             inDirectory:cache] == 0;
      [fm removeItemAtPath:file error:NULL];
      if (!ok)
        {
          [fm removeItemAtPath:root error:NULL];
          return nil;
        }
    }
  if (![version writeToFile:stamp atomically:YES
                   encoding:NSUTF8StringEncoding error:NULL])
    return nil;
  return root;
}

/* After this computer's build is staged: the same again for the other
   architecture, into a staging folder of its own, then the two merged
   (Resources/universal-merge.sh). If that build fails the app still
   installs, for this kind of computer only, and the result says so. */
- (void)buildOtherArchitecture
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *other = SWOtherCPU ();
  NSString *root = [workDir stringByAppendingPathComponent:@"other"];
  NSString *stage = [workDir stringByAppendingPathComponent:@"stage-other"];
  NSString *source = [root stringByAppendingPathComponent:@"source"];
  NSString *merge = [[NSBundle mainBundle]
                      pathForResource:@"universal-merge" ofType:@"sh"];
  NSString *name = [app objectForKey:@"Name"];
  NSString *sdk;
  BOOL ok = NO;

  softFail = YES;
  trackCompiles = NO;
  sdk = [self otherSDK];
  if (sdk == nil)
    [self log:[NSString stringWithFormat:NSLocalizedString(@"\nCouldn't get NextBSD's "
                        @"packages for %@ computers to build against.\n", nil),
                        SWCPUWords (other)]];
  else if ([fm createDirectoryAtPath:root withIntermediateDirectories:NO
                          attributes:nil error:NULL]
           && [fm createDirectoryAtPath:stage withIntermediateDirectories:NO
                             attributes:nil error:NULL])
    {
      [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Building %@ for %@ "
                              @"computers too…", nil), name, SWCPUWords (other)]
           progress:SWBuildDone];
      [self beginPass:other sdk:sdk];
      ASSIGN (buildRoot, root);
      ASSIGN (buildStage, stage);
      ok = passCPU != nil && [self clone:app into:source]
        && [self buildFrom:source];
    }
  softFail = NO;
  [self beginPass:SWThisCPU () sdk:nil];
  ASSIGN (buildRoot, workDir);
  ASSIGN (buildStage, stagingDir);
  if (ok)
    ok = [self runTool:[NSArray arrayWithObjects:@"/bin/sh", merge,
                                stagingDir, stage, SWThisCPU (), other, nil]
           inDirectory:workDir] == 0;
  if (ok)
    ASSIGN (universalNote, ([NSString stringWithFormat:NSLocalizedString(@" It runs on %@ and "
                                      @"%@ computers.", nil),
                                      SWCPUWords (SWThisCPU ()),
                                      SWCPUWords (other)]));
  else
    ASSIGN (universalNote, ([NSString stringWithFormat:NSLocalizedString(@" It runs on %@ "
                                      @"computers only: it couldn't be built "
                                      @"for %@ ones (the log says why).", nil),
                                      SWCPUWords (SWThisCPU ()),
                                      SWCPUWords (other)]));
  [self log:[NSString stringWithFormat:@"\n%@\n", universalNote]];
  [fm removeItemAtPath:root error:NULL];
  [fm removeItemAtPath:stage error:NULL];
}

/* Whether the app, or a library it needs, is built for this computer's
   architecture only (ThisArchitectureOnly in the catalog): for one whose
   binaries can't be moved into a folder per architecture, as the
   universal layout does. (WebKit's engine was, until it could install
   itself into one: UniversalMakeArgs, nextbsd/apps-software#78.) */
- (BOOL)thisArchitectureOnly
{
  NSUInteger i;

  if ([[app objectForKey:@"ThisArchitectureOnly"] boolValue])
    return YES;
  for (i = 0; i < [libraries count]; i++)
    if ([[[libraries objectAtIndex:i] objectForKey:@"ThisArchitectureOnly"]
          boolValue])
      return YES;
  return NO;
}

/* The libraries the app needs, then the app: built and installed for the
   pass, from sources under buildRoot into buildStage. */
- (BOOL)buildFrom:(NSString *)source
{
  NSString *name = [app objectForKey:@"Name"];
  NSString *directory, *makefile;
  NSUInteger i;

  for (i = 0; i < [libraries count]; i++)
    {
      NSDictionary *library = [libraries objectAtIndex:i];
      NSString *libName = [library objectForKey:@"Name"];
      NSString *libDir;
      double share = (SWLibrariesDone - SWCloneDone) / [libraries count];

      [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Building %@, which %@ needs…", nil),
                              libName, name]
           progress:SWCloneDone + share * i];
      if ([[library objectForKey:@"GitURL"]
            isEqual:[app objectForKey:@"GitURL"]])
        libDir = source;
      else
        {
          libDir = [buildRoot stringByAppendingPathComponent:
                              [library objectForKey:@"Identifier"]];
          if (![self clone:library into:libDir])
            {
              [self fail:[NSString stringWithFormat:
                                     NSLocalizedString(@"Couldn't download %@, which %@ needs.", nil),
                                   libName, name]];
              return NO;
            }
        }
      /* A library in one folder of a larger repository (Pantomime in
         gnumail, ItemFlow in gershwin-components). */
      if ([[library objectForKey:@"MakefilePath"] length] > 0)
        libDir = [libDir stringByAppendingPathComponent:
                           [[library objectForKey:@"MakefilePath"]
                             stringByDeletingLastPathComponent]];
      if (![self configureIfNeeded:libDir]
          || ![self make:[NSArray arrayWithObject:@"all"] in:libDir
                   entry:library]
          || ![self make:[NSArray arrayWithObject:@"install"] in:libDir
                   entry:library])
        {
          [self fail:[NSString stringWithFormat:
                                 NSLocalizedString(@"Couldn't build %@, which %@ needs. "
                               @"The log has the details.", nil), libName, name]];
          return NO;
        }
    }

  directory = source;
  makefile = [app objectForKey:@"MakefilePath"];
  if ([makefile length] > 0)
    directory = [source stringByAppendingPathComponent:
                          [makefile stringByDeletingLastPathComponent]];
  if (![self configureIfNeeded:directory])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"%@'s configure script failed. The log has "
                           @"the details.", nil), name]];
      return NO;
    }

  [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Building %@…", nil), name]
       progress:([libraries count] > 0 ? SWLibrariesDone : SWCloneDone)];
  trackCompiles = YES;
  if (![self make:[NSArray arrayWithObject:@"all"] in:directory entry:app])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"%@ didn't build. The log has the details.", nil),
                           name]];
      return NO;
    }

  trackCompiles = NO;
  [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Installing %@…", nil), name]
       progress:SWBuildDone];
  if (![self make:[NSArray arrayWithObject:@"install"] in:directory
            entry:app])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"%@ built, but didn't install. The log has "
                           @"the details.", nil), name]];
      return NO;
    }

  return YES;
}

/* The user's app, staged: into the home folder (Resources/
   user-install.sh). */
- (BOOL)putInHome
{
  NSString *home = NSHomeDirectory ();
  NSString *name = [app objectForKey:@"Name"];
  NSString *appName = [app objectForKey:@"AppName"];
  NSString *staged = [stagingDir stringByAppendingPathComponent:
                                   SWDomainFolder (location)];
  NSString *script = [[NSBundle mainBundle] pathForResource:@"user-install"
                                                     ofType:@"sh"];
  NSString *bundle = [[staged stringByAppendingPathComponent:@"Applications"]
                       stringByAppendingPathComponent:
                         [appName stringByAppendingPathExtension:@"app"]];

  if (![[NSFileManager defaultManager] fileExistsAtPath:bundle])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"%@ built, but installed no %@.app. The "
                           @"log says where it went.", nil), name, appName]];
      return NO;
    }
  [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Installing %@…", nil), name]
       progress:SWBuildDone];
  if (script == nil
      || [self runTool:[NSArray arrayWithObjects:@"/bin/sh", script, staged,
                                home, nil]
           inDirectory:workDir] != 0)
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"%@ built, but couldn't be put in your "
                           @"Applications folder. The log has the details.", nil),
                           name]];
      return NO;
    }
  return YES;
}

- (BOOL)work
{
  NSString *name = [app objectForKey:@"Name"];
  NSString *appName = [app objectForKey:@"AppName"];
  NSString *home = NSHomeDirectory ();
  NSString *source, *product;
  char *path;

  /* USER puts it in the home folder; never let that be /System. */
  if ([home length] < 2 || [home hasPrefix:@"/System"])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"Won't install into %@: it isn't a home folder "
                           @"Software may write to.", nil), home]];
      return NO;
    }

  path = strdup ([[NSTemporaryDirectory ()
                    stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"Software-%@-XXXXXX",
                                [app objectForKey:@"Identifier"]]]
                   fileSystemRepresentation]);
  if (path == NULL || mkdtemp (path) == NULL)
    {
      free (path);
      [self fail:NSLocalizedString(@"Couldn't make a folder to build in.", nil)];
      return NO;
    }
  ASSIGN (workDir, [[NSFileManager defaultManager]
                     stringWithFileSystemRepresentation:path
                                                 length:strlen (path)]);
  free (path);
  [self log:[NSString stringWithFormat:NSLocalizedString(@"Building %@ (%@) in %@\n", nil), name,
                      [app objectForKey:@"GitURL"], workDir]];
  /* Everything installs into a staging folder in the build folder (which
     mkdtemp made the user's, 0700). SettingsHelper copies it into place
     for This computer and Network; for the user, Software does. */
  ASSIGN (stagingDir, [workDir stringByAppendingPathComponent:@"stage"]);
  if (![[NSFileManager defaultManager] createDirectoryAtPath:stagingDir
                                 withIntermediateDirectories:NO
                                                  attributes:nil
                                                       error:NULL])
    {
      [self fail:NSLocalizedString(@"Couldn't make a folder to install into.", nil)];
      return NO;
    }

  [self setStep:[NSString stringWithFormat:NSLocalizedString(@"Downloading %@…", nil), name]
       progress:0.02];
  source = [workDir stringByAppendingPathComponent:@"source"];
  if (![self clone:app into:source])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"Couldn't download %@ from %@.", nil), name,
                           [app objectForKey:@"Repository"]]];
      return NO;
    }
  [self setProgress:SWCloneDone];
  [self noteCommitIn:source];

  ASSIGN (buildRoot, workDir);
  ASSIGN (buildStage, stagingDir);
  /* For both architectures. */
  [self beginPass:SWThisCPU () sdk:nil];
  if (![self buildFrom:source])
    return NO;
  if (passCPU != nil && [self thisArchitectureOnly])
    {
      ASSIGN (universalNote, ([NSString stringWithFormat:NSLocalizedString(@" It runs on %@ "
                                        @"computers: it's built for this "
                                        @"kind only.", nil),
                                        SWCPUWords (SWThisCPU ())]));
      [self log:[NSString stringWithFormat:@"\n%@\n", universalNote]];
    }
  else if (passCPU != nil)
    [self buildOtherArchitecture];

  if (location != SWLocationUser)
    {
      NSString *staged = [[[stagingDir
                             stringByAppendingPathComponent:SWDomainFolder (location)]
                            stringByAppendingPathComponent:@"Applications"]
                           stringByAppendingPathComponent:
                             [appName stringByAppendingPathExtension:@"app"]];

      if (![[NSFileManager defaultManager] fileExistsAtPath:staged])
        {
          [self fail:[NSString stringWithFormat:
                                 NSLocalizedString(@"%@ built, but installed no %@.app. The "
                               @"log says where it went.", nil), name, appName]];
          return NO;
        }
      ASSIGN (installedPath, [SWLocationPath (location)
                               stringByAppendingPathComponent:
                                 [appName stringByAppendingPathExtension:@"app"]]);
      ASSIGN (result, ([NSString stringWithFormat:
                                   NSLocalizedString(@"Built. Installing it for %@ needs an "
                                 @"administrator.%@", nil), SWLocationName (location),
                                 universalNote != nil ? universalNote : @""]));
      [self log:[NSString stringWithFormat:@"\n%@\n", result]];
      [self setStep:result progress:SWBuildDone];
      return YES;
    }
  if (![self putInHome])
    return NO;
  product = [[home stringByAppendingPathComponent:@"Applications"]
              stringByAppendingPathComponent:
                [appName stringByAppendingPathExtension:@"app"]];
  if (![[NSFileManager defaultManager] fileExistsAtPath:product])
    {
      [self fail:[NSString stringWithFormat:
                             NSLocalizedString(@"%@ installed, but there's no %@.app in "
                           @"~/Applications. The log says where it went.", nil),
                           name, appName]];
      return NO;
    }
  ASSIGN (installedPath, product);
  ASSIGN (result, ([NSString stringWithFormat:NSLocalizedString(@"Installed in %@.%@", nil),
                             [product stringByAbbreviatingWithTildeInPath],
                             universalNote != nil ? universalNote : @""]));
  /* Nothing is left to copy: the build folder can go. */
  DESTROY (stagingDir);
  [self log:[NSString stringWithFormat:@"\n%@\n", result]];
  [self setStep:result progress:1.0];
  return YES;
}

- (void)setStep:(NSString *)text progress:(double)value
{
  [lock lock];
  ASSIGN (step, text);
  progress = value;
  [lock unlock];
  [self performSelectorOnMainThread:@selector (mainChanged:)
                         withObject:nil
                      waitUntilDone:NO];
}

- (void)setProgress:(double)value
{
  [lock lock];
  progress = value;
  [lock unlock];
  [self performSelectorOnMainThread:@selector (mainChanged:)
                         withObject:nil
                      waitUntilDone:NO];
}

- (void)log:(NSString *)text
{
  NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding
                    allowLossyConversion:YES];

  [logFile writeData:data];
  [self performSelectorOnMainThread:@selector (mainLogged:)
                         withObject:text
                      waitUntilDone:NO];
}

/* Runs a tool with GNUstep.sh's environment, logging what it prints. In
   the build step, each "Compiling file" moves the bar on. Returns its
   exit status, or -1 when it couldn't start or was cancelled. */
- (int)runTool:(NSArray *)arguments inDirectory:(NSString *)directory
{
  NSTask *t;
  NSPipe *pipe = [NSPipe pipe];
  NSMutableArray *argv = [NSMutableArray arrayWithObjects:
                                           @"-c",
                                         @". \"$0\" >/dev/null 2>&1; exec \"$@\"",
                                         SWGNUstepScript (), nil];
  NSMutableDictionary *env = [NSMutableDictionary dictionaryWithDictionary:
                                [[NSProcessInfo processInfo] environment]];
  NSFileHandle *output;
  NSMutableData *pending = [NSMutableData data];
  NSData *data;
  BOOL building = trackCompiles && [arguments containsObject:@"all"];
  NSUInteger sources = building ? [self countSourcesIn:directory] : 0;
  NSUInteger compiled = 0;
  double base = [self progress];
  double span = SWBuildDone - base;
  int status;

  [argv addObjectsFromArray:arguments];
  [env setObject:@"0" forKey:@"GIT_TERMINAL_PROMPT"];
  /* A download that stops moving ends with an error after a minute,
     where it used to wait for ever (nextbsd/nextbsd#867). */
  [env setObject:@"1000" forKey:@"GIT_HTTP_LOW_SPEED_LIMIT"];
  [env setObject:@"60" forKey:@"GIT_HTTP_LOW_SPEED_TIME"];
  if (buildStage != nil)
    {
      /* The libraries built for this app are in the staging folder, not
         yet in place: build against them there. */
      NSString *lib = [[buildStage stringByAppendingPathComponent:
                                     SWDomainFolder (location)]
                        stringByAppendingPathComponent:@"Library"];

      [env setObject:[NSString stringWithFormat:@"%@ -L%@/Libraries",
                               SWLibraryDirs, lib]
              forKey:@"ADDITIONAL_LIB_DIRS"];
      [env setObject:[NSString stringWithFormat:@"%@ -I%@/Headers",
                               SWIncludeDirs, lib]
              forKey:@"ADDITIONAL_INCLUDE_DIRS"];
      /* What a build runs of its own libraries is this computer's. */
      if (passSDK == nil)
        [env setObject:[NSString stringWithFormat:@"%@/Libraries", lib]
                forKey:@"LD_LIBRARY_PATH"];
    }
  else
    {
      [env setObject:SWLibraryDirs forKey:@"ADDITIONAL_LIB_DIRS"];
      [env setObject:SWIncludeDirs forKey:@"ADDITIONAL_INCLUDE_DIRS"];
    }
  if (passCPU != nil && shimDir != nil)
    {
      /* One architecture of a universal build: Resources/universal-cc
         is clang and clang++. GNUstep.sh keeps what's already first on
         PATH there. */
      NSString *p = [env objectForKey:@"PATH"];

      [env setObject:[NSString stringWithFormat:@"%@:%@", shimDir,
                               p != nil ? p : @"/usr/bin:/bin"]
              forKey:@"PATH"];
      [env setObject:passCPU forKey:@"SW_UNIVERSAL_CPU"];
      if (passSDK != nil)
        {
          /* A cross build. A configure script that isn't told --host
             (one a makefile runs) would try to run what it compiles:
             this says not to. */
          NSString *site = [shimDir stringByAppendingPathComponent:
                                      @"cross.site"];

          [@"cross_compiling=yes\n" writeToFile:site atomically:NO
                                       encoding:NSUTF8StringEncoding
                                          error:NULL];
          [env setObject:passSDK forKey:@"SW_UNIVERSAL_SDK"];
          [env setObject:site forKey:@"CONFIG_SITE"];
        }
      else
        [env removeObjectForKey:@"SW_UNIVERSAL_SDK"];
    }
  t = AUTORELEASE ([[NSTask alloc] init]);
  [t setLaunchPath:@"/bin/sh"];
  [t setArguments:argv];
  [t setCurrentDirectoryPath:directory];
  [t setEnvironment:env];
  [t setStandardOutput:pipe];
  [t setStandardError:pipe];
  [t setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  [self log:[NSString stringWithFormat:@"\n$ cd %@\n$ %@\n", directory,
                      [arguments componentsJoinedByString:@" "]]];

  [lock lock];
  if (cancelled)
    {
      [lock unlock];
      return -1;
    }
  ASSIGN (task, t);
  [lock unlock];
  NS_DURING
    [t launch];
  NS_HANDLER
    {
      [self log:[NSString stringWithFormat:NSLocalizedString(@"Couldn't run it: %@\n", nil),
                          [localException reason]]];
      [lock lock];
      DESTROY (task);
      [lock unlock];
      return -1;
    }
  NS_ENDHANDLER

  output = [pipe fileHandleForReading];
  while ((data = [output availableData]) != nil && [data length] > 0)
    {
      const char *bytes;
      NSUInteger length, start = 0, i;

      [pending appendData:data];
      bytes = [pending bytes];
      length = [pending length];
      for (i = 0; i < length; i++)
        {
          NSString *line;

          if (bytes[i] != '\n')
            continue;
          line = AUTORELEASE ([[NSString alloc]
                                initWithBytes:bytes + start
                                       length:i + 1 - start
                                     encoding:NSUTF8StringEncoding]);
          if (line == nil)
            line = AUTORELEASE ([[NSString alloc]
                                  initWithBytes:bytes + start
                                         length:i + 1 - start
                                       encoding:NSISOLatin1StringEncoding]);
          [self log:line];
          if (building && sources > 0
              && [line rangeOfString:@"Compiling file"].location != NSNotFound)
            {
              compiled++;
              [self setProgress:base + span * MIN (1.0, (double) compiled
                                                   / (double) sources)];
            }
          start = i + 1;
        }
      [pending replaceBytesInRange:NSMakeRange (0, start) withBytes:NULL
                            length:0];
    }
  if ([pending length] > 0)
    [self log:AUTORELEASE ([[NSString alloc]
                             initWithData:pending
                                 encoding:NSISOLatin1StringEncoding])];
  [t waitUntilExit];
  status = [t terminationStatus];
  [lock lock];
  DESTROY (task);
  if (cancelled)
    status = -1;
  [lock unlock];
  if (status != 0)
    [self log:[NSString stringWithFormat:NSLocalizedString(@"(exit status %d)\n", nil), status]];
  return status;
}

- (BOOL)clone:(NSDictionary *)entry into:(NSString *)directory
{
  NSMutableArray *args = [NSMutableArray arrayWithObjects:
                                           @"git", @"clone", @"--depth=1",
                                         nil];

  if ([[entry objectForKey:@"Submodules"] boolValue])
    [args addObject:@"--recurse-submodules"];
  [args addObject:[entry objectForKey:@"GitURL"]];
  [args addObject:directory];
  return [self runTool:args inDirectory:workDir] == 0;
}

/* Which commit the clone is, and when it was made, for updates. */
- (void)noteCommitIn:(NSString *)source
{
  NSTask *t = AUTORELEASE ([[NSTask alloc] init]);
  NSPipe *pipe = [NSPipe pipe];
  NSString *out;
  NSArray *fields;

  [t setLaunchPath:@"/usr/bin/git"];
  [t setCurrentDirectoryPath:source];
  [t setArguments:[NSArray arrayWithObjects:@"-C", source, @"log", @"-1",
                           @"--format=%H %ct", nil]];
  [t setStandardOutput:pipe];
  [t setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [t launch];
  NS_HANDLER
    return;
  NS_ENDHANDLER
  out = AUTORELEASE ([[NSString alloc]
                       initWithData:[[pipe fileHandleForReading]
                                      readDataToEndOfFile]
                           encoding:NSUTF8StringEncoding]);
  [t waitUntilExit];
  fields = [[out stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]]
             componentsSeparatedByString:@" "];
  if ([t terminationStatus] != 0 || [fields count] != 2
      || [[fields objectAtIndex:0] length] != 40)
    return;
  ASSIGN (builtCommit, [fields objectAtIndex:0]);
  ASSIGN (builtCommitDate, [NSDate dateWithTimeIntervalSince1970:
                                     [[fields objectAtIndex:1] doubleValue]]);
  [self log:[NSString stringWithFormat:NSLocalizedString(@"Commit %@\n", nil), builtCommit]];
}

- (BOOL)make:(NSArray *)targets
          in:(NSString *)directory
       entry:(NSDictionary *)entry
{
  NSMutableArray *args = [NSMutableArray arrayWithObject:@"gmake"];
  NSArray *extra = [entry objectForKey:@"MakeArgs"];
  NSArray *universal = [entry objectForKey:@"UniversalMakeArgs"];
  NSUInteger i;

  if ([extra isKindOfClass:[NSArray class]])
    [args addObjectsFromArray:extra];
  /* One pass of a universal build: what the catalog says to add, for this
     pass's architecture ({cpu}: x86_64, aarch64; {arch}: amd64, arm64).
     WebKit's engine, framework and plugins install into a folder per
     architecture so (nextbsd/apps-software#78). */
  if (passCPU != nil && [universal isKindOfClass:[NSArray class]])
    for (i = 0; i < [universal count]; i++)
      {
        NSString *a = [universal objectAtIndex:i];

        if (![a isKindOfClass:[NSString class]])
          continue;
        a = [a stringByReplacingOccurrencesOfString:@"{cpu}"
                                         withString:passCPU];
        a = [a stringByReplacingOccurrencesOfString:@"{arch}"
                                         withString:SWCPUArch (passCPU)];
        [args addObject:a];
      }
  [args addObject:SWDomainArgument (location)];
  if (SWAppsArgument (location) != nil)
    [args addObject:SWAppsArgument (location)];
  if (buildStage != nil)
    [args addObject:[@"DESTDIR=" stringByAppendingString:buildStage]];
  [args addObjectsFromArray:targets];
  return [self runTool:args inDirectory:directory] == 0;
}

/* As Build.app: configure when there's a GNUmakefile.in, or a configure
   script and no GNUmakefile yet. Also when configure would make a
   config.h or config.make the GNUmakefile needs and they aren't there
   yet (libs-webservices: #23). */
- (BOOL)configureIfNeeded:(NSString *)directory
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *configure = [directory stringByAppendingPathComponent:@"configure"];
  NSArray *made = [NSArray arrayWithObjects:@"config.h", @"config.make", nil];
  BOOL needed = NO;
  NSUInteger i;

  if (![fm fileExistsAtPath:configure])
    return YES;
  if ([fm fileExistsAtPath:[directory stringByAppendingPathComponent:
                                        @"GNUmakefile.in"]]
      || ![fm fileExistsAtPath:[directory stringByAppendingPathComponent:
                                            @"GNUmakefile"]])
    needed = YES;
  for (i = 0; i < [made count] && !needed; i++)
    {
      NSString *file = [directory stringByAppendingPathComponent:
                                    [made objectAtIndex:i]];

      if ([fm fileExistsAtPath:[file stringByAppendingPathExtension:@"in"]]
          && ![fm fileExistsAtPath:file])
        needed = YES;
    }
  if (!needed)
    return YES;
  /* The other architecture's pass is a cross build: say so, or
     configure tries to run what it compiles. */
  if (passSDK != nil)
    return [self runTool:[NSArray arrayWithObjects:@"/bin/sh", @"./configure",
                                  [NSString stringWithFormat:
                                    @"--host=%@-unknown-freebsd", passCPU],
                                  nil]
             inDirectory:directory] == 0;
  return [self runTool:[NSArray arrayWithObjects:@"/bin/sh", @"./configure",
                                nil]
           inDirectory:directory] == 0;
}

- (NSUInteger)countSourcesIn:(NSString *)directory
{
  NSDirectoryEnumerator *e = [[NSFileManager defaultManager]
                               enumeratorAtPath:directory];
  NSSet *kinds = [NSSet setWithObjects:@"m", @"c", @"mm", @"cc", @"cpp", nil];
  NSString *file;
  NSUInteger count = 0;

  while ((file = [e nextObject]) != nil)
    {
      if ([[file lastPathComponent] isEqual:@".git"])
        [e skipDescendents];
      else if ([kinds containsObject:[file pathExtension]])
        count++;
    }
  return count;
}

- (void)fail:(NSString *)reason
{
  BOOL wasCancelled;

  if (softFail)
    {
      [self log:[NSString stringWithFormat:@"\n%@\n", reason]];
      return;
    }

  [lock lock];
  wasCancelled = cancelled;
  [lock unlock];
  if (wasCancelled)
    reason = NSLocalizedString(@"Cancelled.", nil);
  ASSIGN (result, reason);
  [self log:[NSString stringWithFormat:@"\n%@\n", reason]];
  if (workDir != nil && !wasCancelled)
    [self log:[NSString stringWithFormat:NSLocalizedString(@"The build folder is kept at %@.\n", nil),
                        workDir]];
  [self setStep:reason progress:[self progress]];
}

- (void)mainLogged:(NSString *)text
{
  [delegate installer:self logged:text];
}

- (void)mainChanged:(id)unused
{
  [delegate installerChanged:self];
}

- (void)mainFinished:(id)unused
{
  running = NO;
  [logFile closeFile];
  DESTROY (logFile);
  [delegate installerFinished:self];
}

@end
