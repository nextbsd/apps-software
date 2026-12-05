/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 */

#import "SWInstaller.h"
#import <GNUstepBase/GNUstep.h>

#include <stdlib.h>
#include <string.h>

/* The GNUstep domain for a location, and its top folder in a staging
   folder (DESTDIR) and on disk. */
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
  ASSIGN (result, ([NSString stringWithFormat:@"Installed in %@.",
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
  [self setStep:[NSString stringWithFormat:@"Preparing to build %@…",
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

@implementation SWInstaller (Thread)

- (void)run:(id)unused
{
  CREATE_AUTORELEASE_POOL (pool);
  BOOL ok;

  RETAIN (self);
  ok = [self work];
  [lock lock];
  if (cancelled)
    ok = NO;
  [lock unlock];
  succeeded = ok;
  /* A failed build's folder stays for a look; the log says where. A
     staged one stays for SettingsHelper to copy (-removeStaging). */
  if (ok && workDir != nil && stagingDir == nil)
    [[NSFileManager defaultManager] removeItemAtPath:workDir error:NULL];
  [self performSelectorOnMainThread:@selector (mainFinished:)
                         withObject:nil
                      waitUntilDone:NO];
  RELEASE (pool);
  RELEASE (self);
}

- (BOOL)work
{
  NSString *name = [app objectForKey:@"Name"];
  NSString *appName = [app objectForKey:@"AppName"];
  NSString *home = NSHomeDirectory ();
  NSString *source, *directory, *makefile, *product;
  char *path;
  NSUInteger i;

  /* USER puts it in the home folder; never let that be /System. */
  if ([home length] < 2 || [home hasPrefix:@"/System"])
    {
      [self fail:[NSString stringWithFormat:
                             @"Won't install into %@: it isn't a home folder "
                           @"Software may write to.", home]];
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
      [self fail:@"Couldn't make a folder to build in."];
      return NO;
    }
  ASSIGN (workDir, [[NSFileManager defaultManager]
                     stringWithFileSystemRepresentation:path
                                                 length:strlen (path)]);
  free (path);
  [self log:[NSString stringWithFormat:@"Building %@ (%@) in %@\n", name,
                      [app objectForKey:@"GitURL"], workDir]];
  /* This computer, Network: everything installs into a staging folder in
     the build folder (which mkdtemp made the user's, 0700), for
     SettingsHelper to copy into place. */
  if (location != SWLocationUser)
    {
      ASSIGN (stagingDir, [workDir stringByAppendingPathComponent:@"stage"]);
      if (![[NSFileManager defaultManager] createDirectoryAtPath:stagingDir
                                     withIntermediateDirectories:NO
                                                      attributes:nil
                                                           error:NULL])
        {
          [self fail:@"Couldn't make a folder to install into."];
          return NO;
        }
    }

  [self setStep:[NSString stringWithFormat:@"Downloading %@…", name]
       progress:0.02];
  source = [workDir stringByAppendingPathComponent:@"source"];
  if (![self clone:app into:source])
    {
      [self fail:[NSString stringWithFormat:
                             @"Couldn't download %@ from %@.", name,
                           [app objectForKey:@"Repository"]]];
      return NO;
    }
  [self setProgress:SWCloneDone];
  [self noteCommitIn:source];

  for (i = 0; i < [libraries count]; i++)
    {
      NSDictionary *library = [libraries objectAtIndex:i];
      NSString *libName = [library objectForKey:@"Name"];
      NSString *libDir;
      double share = (SWLibrariesDone - SWCloneDone) / [libraries count];

      [self setStep:[NSString stringWithFormat:@"Building %@, which %@ needs…",
                              libName, name]
           progress:SWCloneDone + share * i];
      if ([[library objectForKey:@"GitURL"]
            isEqual:[app objectForKey:@"GitURL"]])
        libDir = source;
      else
        {
          libDir = [workDir stringByAppendingPathComponent:
                              [library objectForKey:@"Identifier"]];
          if (![self clone:library into:libDir])
            {
              [self fail:[NSString stringWithFormat:
                                     @"Couldn't download %@, which %@ needs.",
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
                                 @"Couldn't build %@, which %@ needs. "
                               @"The log has the details.", libName, name]];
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
                             @"%@'s configure script failed. The log has "
                           @"the details.", name]];
      return NO;
    }

  [self setStep:[NSString stringWithFormat:@"Building %@…", name]
       progress:([libraries count] > 0 ? SWLibrariesDone : SWCloneDone)];
  trackCompiles = YES;
  if (![self make:[NSArray arrayWithObject:@"all"] in:directory entry:app])
    {
      [self fail:[NSString stringWithFormat:
                             @"%@ didn't build. The log has the details.",
                           name]];
      return NO;
    }

  trackCompiles = NO;
  [self setStep:[NSString stringWithFormat:@"Installing %@…", name]
       progress:SWBuildDone];
  if (![self make:[NSArray arrayWithObject:@"install"] in:directory
            entry:app])
    {
      [self fail:[NSString stringWithFormat:
                             @"%@ built, but didn't install. The log has "
                           @"the details.", name]];
      return NO;
    }

  if (stagingDir != nil)
    {
      NSString *staged = [[[stagingDir
                             stringByAppendingPathComponent:SWDomainFolder (location)]
                            stringByAppendingPathComponent:@"Applications"]
                           stringByAppendingPathComponent:
                             [appName stringByAppendingPathExtension:@"app"]];

      if (![[NSFileManager defaultManager] fileExistsAtPath:staged])
        {
          [self fail:[NSString stringWithFormat:
                                 @"%@ built, but installed no %@.app. The "
                               @"log says where it went.", name, appName]];
          return NO;
        }
      ASSIGN (installedPath, [SWLocationPath (location)
                               stringByAppendingPathComponent:
                                 [appName stringByAppendingPathExtension:@"app"]]);
      ASSIGN (result, ([NSString stringWithFormat:
                                   @"Built. Installing it for %@ needs an "
                                 @"administrator.", SWLocationName (location)]));
      [self log:[NSString stringWithFormat:@"\n%@\n", result]];
      [self setStep:result progress:SWBuildDone];
      return YES;
    }
  product = [[home stringByAppendingPathComponent:@"Applications"]
              stringByAppendingPathComponent:
                [appName stringByAppendingPathExtension:@"app"]];
  if (![[NSFileManager defaultManager] fileExistsAtPath:product])
    {
      [self fail:[NSString stringWithFormat:
                             @"%@ installed, but there's no %@.app in "
                           @"~/Applications. The log says where it went.",
                           name, appName]];
      return NO;
    }
  ASSIGN (installedPath, product);
  ASSIGN (result, ([NSString stringWithFormat:@"Installed in %@.",
                             [product stringByAbbreviatingWithTildeInPath]]));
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
  if (stagingDir != nil)
    {
      /* The libraries built for this app are in the staging folder, not
         yet in /Local: build against them there. */
      NSString *lib = [[stagingDir stringByAppendingPathComponent:
                                     SWDomainFolder (location)]
                        stringByAppendingPathComponent:@"Library"];

      [env setObject:[NSString stringWithFormat:@"%@ -L%@/Libraries",
                               SWLibraryDirs, lib]
              forKey:@"ADDITIONAL_LIB_DIRS"];
      [env setObject:[NSString stringWithFormat:@"%@ -I%@/Headers",
                               SWIncludeDirs, lib]
              forKey:@"ADDITIONAL_INCLUDE_DIRS"];
      [env setObject:[NSString stringWithFormat:@"%@/Libraries", lib]
              forKey:@"LD_LIBRARY_PATH"];
    }
  else
    {
      [env setObject:SWLibraryDirs forKey:@"ADDITIONAL_LIB_DIRS"];
      [env setObject:SWIncludeDirs forKey:@"ADDITIONAL_INCLUDE_DIRS"];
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
      [self log:[NSString stringWithFormat:@"Couldn't run it: %@\n",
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
    [self log:[NSString stringWithFormat:@"(exit status %d)\n", status]];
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
  [self log:[NSString stringWithFormat:@"Commit %@\n", builtCommit]];
}

- (BOOL)make:(NSArray *)targets
          in:(NSString *)directory
       entry:(NSDictionary *)entry
{
  NSMutableArray *args = [NSMutableArray arrayWithObject:@"gmake"];
  NSArray *extra = [entry objectForKey:@"MakeArgs"];

  if ([extra isKindOfClass:[NSArray class]])
    [args addObjectsFromArray:extra];
  [args addObject:SWDomainArgument (location)];
  if (SWAppsArgument (location) != nil)
    [args addObject:SWAppsArgument (location)];
  if (stagingDir != nil)
    [args addObject:[@"DESTDIR=" stringByAppendingString:stagingDir]];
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

  [lock lock];
  wasCancelled = cancelled;
  [lock unlock];
  if (wasCancelled)
    reason = @"Cancelled.";
  ASSIGN (result, reason);
  [self log:[NSString stringWithFormat:@"\n%@\n", reason]];
  if (workDir != nil && !wasCancelled)
    [self log:[NSString stringWithFormat:@"The build folder is kept at %@.\n",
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
