/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * SWInstaller: builds one catalog app from source and installs it for the
 * user, as Gershwin's Build.app builds its catalog apps, on a thread of
 * its own:
 *   1. git clone --depth=1 (--recurse-submodules where the catalog says
 *      Submodules) into a new folder under NSTemporaryDirectory();
 *   2. each library the app requires: cloned the same way (or taken from
 *      the app's own clone when it's the same repository), built and
 *      installed into the same domain first;
 *   3. configure, where the app's folder has one and no GNUmakefile yet
 *      (or a GNUmakefile.in);
 *   4. gmake with the catalog's MakeArgs, then gmake install.
 *
 * Every make runs with GNUSTEP_INSTALLATION_DOMAIN on its command line,
 * which overrides a makefile's own value (gershwin-components set
 * SYSTEM), and for This computer and Network with the domain's
 * Applications folder (GNUSTEP_LOCAL_APPS/GNUSTEP_NETWORK_APPS), which
 * overrides a makefile that moves the app into Applications/Utilities;
 * and with NextBSD's library folders (ADDITIONAL_LIB_DIRS).
 * The domain is USER, LOCAL or NETWORK, with DESTDIR=<build folder>/stage:
 * the app and its libraries land in the staging folder, which the
 * libraries' headers and the app's build are pointed at. Both are built
 * for each architecture NextBSD runs on and merged (nextbsd/nextbsd#839,
 * #894). For the user, Resources/user-install.sh then puts them in the
 * home folder; for This computer and Network (nextbsd/apps-software#4),
 * SettingsHelper's SoftwareInstall copies them into /Local or /Network
 * once an administrator approves (SWController). Nothing runs as root
 * here and nothing is written under /System.
 *
 * The tools run through GNUstep.sh, so gmake and gnustep-config are found
 * whatever the session's PATH. Progress is a share for each step, and in
 * the build step the compiled files against the sources in the folder.
 * The delegate hears everything on the main thread.
 */

#import <Foundation/Foundation.h>
#import "SWCatalog.h"

@class SWInstaller;

@protocol SWInstallerDelegate
- (void)installer:(SWInstaller *)installer logged:(NSString *)text;
- (void)installerChanged:(SWInstaller *)installer;
- (void)installerFinished:(SWInstaller *)installer;
@end

@interface SWInstaller : NSObject
{
  NSDictionary *app;
  NSArray *libraries;		/* catalog library dictionaries, in order */
  id<SWInstallerDelegate> delegate;	/* not retained */
  NSString *workDir;
  NSString *logPath;
  NSFileHandle *logFile;

  /* Shared with the thread, under lock. */
  NSLock *lock;
  NSTask *task;
  BOOL cancelled;
  double progress;
  NSString *step;

  BOOL trackCompiles;		/* the app's own build: count its files */
  BOOL running;
  BOOL succeeded;
  NSString *result;		/* the last line shown when it's done */
  NSString *installedPath;
  NSString *builtCommit;	/* the app's commit, from its clone */
  NSDate *builtCommitDate;
  SWLocation location;
  NSString *stagingDir;		/* DESTDIR */

  /* Built for each architecture NextBSD runs on and merged, so the copy a
     server shares, or in a home folder on one, starts on every client
     (nextbsd/nextbsd#839, #894). The pass being built: */
  NSString *buildRoot;		/* where its sources are cloned and built */
  NSString *buildStage;		/* its DESTDIR */
  NSString *passCPU;		/* aarch64 or x86_64; nil: an ordinary build */
  NSString *passSDK;		/* the other architecture's SDK, on its pass */
  NSString *shimDir;		/* clang and clang++ for the pass, first on PATH */
  BOOL softFail;		/* the other architecture's pass: a failure is
				   logged, and the app installs for this one */
  NSString *universalNote;	/* what the result says about it */
}

- (id)initWithApp:(NSDictionary *)app
        libraries:(NSArray *)libraries
         delegate:(id<SWInstallerDelegate>)delegate;
/* For This computer or Network: built into a staging folder for
   SettingsHelper to copy into place. */
- (id)initWithApp:(NSDictionary *)app
        libraries:(NSArray *)libraries
         location:(SWLocation)location
         delegate:(id<SWInstallerDelegate>)delegate;

- (void)start;
- (void)cancel;

- (NSDictionary *)app;
- (BOOL)isRunning;
- (BOOL)succeeded;
- (double)progress;		/* 0 to 1 */
- (NSString *)step;		/* "Building GMines…" */
- (NSString *)result;
- (NSString *)logPath;		/* ~/Library/Logs/Software/<Identifier>.log */
- (NSString *)installedPath;	/* where it is, or goes for an admin
				   location */
- (SWLocation)location;
/* This computer, Network: the DESTDIR the build installed into, whose
   Local (or Network) folder SoftwareInstall copies; nil once it's done
   with. */
- (NSString *)stagingPath;
/* Done with the staging folder (copied, or given up): the build folder
   goes. */
- (void)removeStaging;
/* The copy into place failed or wasn't approved. */
- (void)failAfterBuild:(NSString *)reason;
/* The copy into place is done. */
- (void)noteInstalled;
/* The commit the app was built from and its date; nil if git couldn't
   say. */
- (NSString *)builtCommit;
- (NSDate *)builtCommitDate;

@end
