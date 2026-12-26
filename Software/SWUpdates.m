/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 */

#import "SWUpdates.h"
#import "SWCatalog.h"

#include <sys/stat.h>
#include <time.h>

/* Runs a tool and returns what it printed, or nil when it failed. */
static NSString *
SWOutput (NSString *tool, NSArray *arguments)
{
  NSTask *t = AUTORELEASE ([[NSTask alloc] init]);
  NSPipe *pipe = [NSPipe pipe];
  NSMutableDictionary *env = [NSMutableDictionary dictionaryWithDictionary:
                                [[NSProcessInfo processInfo] environment]];
  NSData *data;

  [env setObject:@"0" forKey:@"GIT_TERMINAL_PROMPT"];
  [t setLaunchPath:tool];
  [t setArguments:arguments];
  /* Not the app's working directory, which may be one the user can't
     read: NSTask won't start a tool there. */
  [t setCurrentDirectoryPath:@"/"];
  [t setEnvironment:env];
  [t setStandardOutput:pipe];
  [t setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  [t setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [t launch];
  NS_HANDLER
    NSLog (@"Software: couldn't run %@: %@", tool, localException);
    return nil;
  NS_ENDHANDLER
  data = [[pipe fileHandleForReading] readDataToEndOfFile];
  [t waitUntilExit];
  if ([t terminationStatus] != 0)
    {
      NSLog (@"Software: %@ %@ exited with %d", tool,
             [arguments lastObject], [t terminationStatus]);
      return nil;
    }
  return AUTORELEASE ([[NSString alloc] initWithData:data
                                            encoding:NSUTF8StringEncoding]);
}

/* "2026-11-29T06:11:02Z", as GitHub gives dates. */
static NSDate *
SWDateFromISO8601 (NSString *text)
{
  struct tm tm;
  const char *s = [text UTF8String];

  memset (&tm, 0, sizeof tm);
  if (s == NULL || strptime (s, "%Y-%m-%dT%H:%M:%SZ", &tm) == NULL)
    return nil;
  return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval) timegm (&tm)];
}

/* "owner/name" for a github.com URL, or nil. */
static NSString *
SWGitHubRepository (NSString *url)
{
  NSString *prefix = @"https://github.com/";
  NSString *rest;
  NSArray *parts;

  if (![url hasPrefix:prefix])
    return nil;
  rest = [url substringFromIndex:[prefix length]];
  if ([rest hasSuffix:@".git"])
    rest = [rest substringToIndex:[rest length] - 4];
  parts = [rest componentsSeparatedByString:@"/"];
  if ([parts count] < 2 || [[parts objectAtIndex:0] length] == 0
      || [[parts objectAtIndex:1] length] == 0)
    return nil;
  return [NSString stringWithFormat:@"%@/%@", [parts objectAtIndex:0],
                   [parts objectAtIndex:1]];
}

/* The newest commit (and its date) of a GitHub repository, or of one
   folder in it. */
static NSDictionary *
SWGitHubNewest (NSString *repository, NSString *folder)
{
  NSString *url = [NSString stringWithFormat:
                              @"https://api.github.com/repos/%@/commits"
                            @"?per_page=1", repository];
  NSString *json;
  id list, commit;
  NSString *sha, *date;

  if ([folder length] > 0)
    url = [url stringByAppendingFormat:@"&path=%@",
               [folder stringByAddingPercentEscapesUsingEncoding:
                         NSUTF8StringEncoding]];
  json = SWOutput (@"/usr/bin/curl",
                   [NSArray arrayWithObjects:@"-fsSL", @"--max-time", @"20",
                            @"-H", @"Accept: application/vnd.github+json",
                            url, nil]);
  if (json == nil)
    return nil;
  list = [NSJSONSerialization JSONObjectWithData:
                                [json dataUsingEncoding:NSUTF8StringEncoding]
                                         options:0 error:NULL];
  if (![list isKindOfClass:[NSArray class]] || [list count] == 0)
    return nil;
  commit = [list objectAtIndex:0];
  if (![commit isKindOfClass:[NSDictionary class]])
    return nil;
  sha = [commit objectForKey:@"sha"];
  date = [[[commit objectForKey:@"commit"] objectForKey:@"committer"]
           objectForKey:@"date"];
  if (![sha isKindOfClass:[NSString class]]
      || ![date isKindOfClass:[NSString class]]
      || SWDateFromISO8601 (date) == nil)
    return nil;
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         sha, SWUpdateCommitKey,
                       SWDateFromISO8601 (date), SWUpdateDateKey, nil];
}

/* The default branch's commit, from any git server. */
static NSString *
SWRemoteHead (NSString *gitURL)
{
  NSString *out = SWOutput (@"/usr/bin/git",
                            [NSArray arrayWithObjects:@"ls-remote", gitURL,
                                     @"HEAD", nil]);
  NSArray *fields;

  if (out == nil)
    return nil;
  fields = [out componentsSeparatedByCharactersInSet:
                  [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([fields count] == 0 || [[fields objectAtIndex:0] length] != 40)
    return nil;
  return [fields objectAtIndex:0];
}

/* When the installed app was built: its executable's modification time. */
static NSDate *
SWBuildDate (NSString *bundlePath, NSString *appName)
{
  NSString *exe = [bundlePath stringByAppendingPathComponent:appName];
  struct stat st;

  if (stat ([exe fileSystemRepresentation], &st) != 0)
    return nil;
  return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval) st.st_mtime];
}

static NSDictionary *
SWResult (NSString *status, NSDictionary *newest, NSString *reason)
{
  NSMutableDictionary *r = [NSMutableDictionary dictionaryWithObject:status
                                                              forKey:
                                                  SWUpdateStatusKey];

  if (newest != nil)
    [r addEntriesFromDictionary:newest];
  if (reason != nil)
    [r setObject:reason forKey:SWUpdateReasonKey];
  return r;
}

/* One app. job holds what the main thread knew: App, Installed (the
   catalog's install info) and Built (the recorded commit, or nil). */
static NSDictionary *
SWCheckOne (NSDictionary *job)
{
  NSDictionary *app = [job objectForKey:@"App"];
  NSDictionary *built = [job objectForKey:@"Built"];
  NSString *builtCommit = [built objectForKey:@"Commit"];
  NSDate *builtDate = [built objectForKey:@"Date"];
  NSString *gitURL = [app objectForKey:@"GitURL"];
  NSString *github = SWGitHubRepository (gitURL);
  NSDictionary *newest = nil;
  NSString *head;

  if (builtDate == nil)
    builtDate = SWBuildDate ([[job objectForKey:@"Installed"]
                               objectForKey:@"Path"],
                             [app objectForKey:@"AppName"]);
  if (github != nil)
    newest = SWGitHubNewest (github, [app objectForKey:@"RepositoryPath"]);
  if (newest != nil)
    {
      NSString *commit = [newest objectForKey:SWUpdateCommitKey];
      NSDate *date = [newest objectForKey:SWUpdateDateKey];

      if (builtCommit != nil && [commit isEqual:builtCommit])
        return SWResult (SWUpdateCurrent, newest, nil);
      if (builtDate == nil)
        return SWResult (SWUpdateUnknown, newest,
                         NSLocalizedString(@"Software doesn't know when it was built.", nil));
      return SWResult ([date compare:builtDate] == NSOrderedDescending
                       ? SWUpdateAvailable : SWUpdateCurrent, newest, nil);
    }

  /* No GitHub answer: the default branch's commit is all there is. */
  head = SWRemoteHead (gitURL);
  if (head == nil)
    return SWResult (SWUpdateUnknown, nil,
                     [NSString stringWithFormat:NSLocalizedString(@"Couldn't reach %@.", nil),
                               [app objectForKey:@"Repository"]]);
  newest = [NSDictionary dictionaryWithObject:head forKey:SWUpdateCommitKey];
  if (builtCommit == nil)
    return SWResult (SWUpdateUnknown, newest,
                     NSLocalizedString(@"Software doesn't know which version it was built "
                     @"from.", nil));
  /* A folder of a larger repository changes less often than the
     repository: without GitHub, a new commit may not touch the app. */
  if ([[app objectForKey:@"RepositoryPath"] length] > 0)
    return SWResult ([head isEqual:builtCommit] ? SWUpdateCurrent
                     : SWUpdateUnknown, newest,
                     [head isEqual:builtCommit] ? nil
                     : NSLocalizedString(@"Its repository changed; maybe not this app.", nil));
  return SWResult ([head isEqual:builtCommit] ? SWUpdateCurrent
                   : SWUpdateAvailable, newest, nil);
}

@interface SWUpdates (Thread)
- (void)run:(NSArray *)jobs;
- (void)mainFinished:(NSArray *)found;
@end

@implementation SWUpdates

- (id)initWithDelegate:(id<SWUpdatesDelegate>)aDelegate
{
  if ((self = [super init]) != nil)
    {
      delegate = aDelegate;
      results = [[NSDictionary alloc] init];
    }
  return self;
}

- (void)dealloc
{
  RELEASE (results);
  RELEASE (checked);
  [super dealloc];
}

- (void)checkApps:(NSArray *)apps catalog:(SWCatalog *)catalog
{
  NSMutableArray *jobs = [NSMutableArray array];
  NSUInteger i;

  if (checking)
    return;
  for (i = 0; i < [apps count]; i++)
    {
      NSDictionary *app = [apps objectAtIndex:i];
      NSDictionary *installed = [catalog installInfoForApp:app];
      NSDictionary *built = [catalog builtCommitForApp:app];
      NSMutableDictionary *job;

      if (installed == nil || [[app objectForKey:@"GitURL"] length] == 0)
        continue;
      job = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                                   app, @"App", installed, @"Installed",
                                 nil];
      if (built != nil)
        [job setObject:built forKey:@"Built"];
      [jobs addObject:job];
    }
  checking = YES;
  [NSThread detachNewThreadSelector:@selector (run:) toTarget:self
                         withObject:jobs];
}

- (BOOL)isChecking
{
  return checking;
}

- (NSDate *)lastChecked
{
  return checked;
}

- (NSDictionary *)results
{
  return results;
}

- (NSArray *)identifiersWithUpdates
{
  NSMutableArray *list = [NSMutableArray array];
  NSEnumerator *e = [results keyEnumerator];
  NSString *identifier;

  while ((identifier = [e nextObject]) != nil)
    if ([[[results objectForKey:identifier] objectForKey:SWUpdateStatusKey]
          isEqual:SWUpdateAvailable])
      [list addObject:identifier];
  return list;
}

- (NSUInteger)unknownCount
{
  NSEnumerator *e = [results objectEnumerator];
  NSDictionary *r;
  NSUInteger n = 0;

  while ((r = [e nextObject]) != nil)
    if ([[r objectForKey:SWUpdateStatusKey] isEqual:SWUpdateUnknown])
      n++;
  return n;
}

- (void)markCurrent:(NSString *)identifier
{
  NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:
                                                    results];
  NSMutableDictionary *r = [NSMutableDictionary dictionaryWithDictionary:
                                                  [all objectForKey:
                                                         identifier]];

  if ([all objectForKey:identifier] == nil)
    return;
  [r setObject:SWUpdateCurrent forKey:SWUpdateStatusKey];
  [r removeObjectForKey:SWUpdateReasonKey];
  [all setObject:r forKey:identifier];
  ASSIGN (results, all);
}

@end

@implementation SWUpdates (Thread)

- (void)run:(NSArray *)jobs
{
  CREATE_AUTORELEASE_POOL (pool);
  NSMutableArray *found = [NSMutableArray array];
  NSUInteger i;

  RETAIN (self);
  for (i = 0; i < [jobs count]; i++)
    {
      NSDictionary *job = [jobs objectAtIndex:i];

      [found addObject:[NSArray arrayWithObjects:
                                  [[job objectForKey:@"App"]
                                    objectForKey:@"Identifier"],
                                SWCheckOne (job), nil]];
    }
  [self performSelectorOnMainThread:@selector (mainFinished:)
                         withObject:found
                      waitUntilDone:YES];
  RELEASE (self);
  RELEASE (pool);
}

- (void)mainFinished:(NSArray *)found
{
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  NSUInteger i;

  for (i = 0; i < [found count]; i++)
    [all setObject:[[found objectAtIndex:i] objectAtIndex:1]
            forKey:[[found objectAtIndex:i] objectAtIndex:0]];
  ASSIGN (results, all);
  ASSIGN (checked, [NSDate date]);
  checking = NO;
  for (i = 0; i < [found count]; i++)
    {
      NSDictionary *r = [[found objectAtIndex:i] objectAtIndex:1];

      NSLog (@"Software: %@: %@ %@", [[found objectAtIndex:i] objectAtIndex:0],
             [r objectForKey:SWUpdateStatusKey],
             [r objectForKey:SWUpdateReasonKey] != nil
             ? [r objectForKey:SWUpdateReasonKey]
             : ([r objectForKey:SWUpdateCommitKey] != nil
                ? [r objectForKey:SWUpdateCommitKey] : @""));
    }
  [delegate updatesFinished:self];
}

@end
