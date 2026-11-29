/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * SWUpdates: which installed catalog apps have newer source than the one
 * they were built from (nextbsd/apps-software#6).
 *
 * Software builds apps from the default branch of their repository, so an
 * app has an update when its repository has a commit newer than the one it
 * was built from. For each installed app, on a thread of its own:
 *
 *   - What it was built from: the commit and its date that Software
 *     recorded when it installed the app (SWCatalog's installed commits).
 *     An app installed before Software recorded them has only the time it
 *     was built, the modification time of its executable, and is compared
 *     by date alone.
 *   - What's there now: for a GitHub repository, its newest commit from
 *     the GitHub API (only those touching the app's folder, for an app in
 *     a folder of a larger repository, such as gershwin-components), with
 *     curl; otherwise, or when the API can't be reached, `git ls-remote`
 *     for the default branch's commit, which can be compared only with a
 *     recorded commit.
 *
 * An app has an update when the newest commit is not the one it was built
 * from and is newer than it. An app that can't be checked (offline, an
 * unknown commit) is reported as such, never as an update.
 */

#import <Foundation/Foundation.h>

@class SWCatalog, SWUpdates;

/* One app's result, keyed by its identifier in -results. */
#define SWUpdateStatusKey @"Status"	/* one of the three below */
#define SWUpdateAvailable @"Update"
#define SWUpdateCurrent @"Current"
#define SWUpdateUnknown @"Unknown"
#define SWUpdateCommitKey @"Commit"	/* the newest commit, when known */
#define SWUpdateDateKey @"Date"		/* its date (NSDate), when known */
#define SWUpdateReasonKey @"Reason"	/* why it couldn't be checked */

@protocol SWUpdatesDelegate
- (void)updatesFinished:(SWUpdates *)updates;
@end

@interface SWUpdates : NSObject
{
  id<SWUpdatesDelegate> delegate;	/* not retained */
  NSDictionary *results;		/* identifier -> result */
  NSDate *checked;
  BOOL checking;
}

- (id)initWithDelegate:(id<SWUpdatesDelegate>)delegate;

/* Checks every app installed now, in the background; the delegate hears
   when it's done. Does nothing while a check is running. */
- (void)checkApps:(NSArray *)apps catalog:(SWCatalog *)catalog;
- (BOOL)isChecking;
- (NSDate *)lastChecked;

- (NSDictionary *)results;
/* The installed apps with an update, by identifier. */
- (NSArray *)identifiersWithUpdates;
- (NSUInteger)unknownCount;
/* After an app is updated: it's current now. */
- (void)markCurrent:(NSString *)identifier;

@end
