/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 */

#import "NBAuthorization.h"
#import <GNUstepBase/GNUstep.h>

#include "NBHelperClient.h"

#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#define NBAuthFormSize 32	/* SH_AUTH_FORM_SIZE */

NSTimeInterval
NBMonotonicTime (void)
{
  struct timespec ts;

  clock_gettime (CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec / 1e9;
}

@implementation NBAuthorization

+ (NBAuthorization *)authorizationWithRight:(NSString *)right
{
  NBAuthorization *auth = AUTORELEASE ([[self alloc] init]);

  ASSIGN (auth->_right, right);
  auth->_status = NBAuthorizationUnavailable;
  auth->_userHasPassword = YES;
  return auth;
}

- (void)dealloc
{
  RELEASE (_right);
  RELEASE (_consoleUser);
  [super dealloc];
}

- (NSString *)right
{
  return _right;
}

- (int)refresh
{
  NBHelperRightInfo info;
  NSTimeInterval now = NBMonotonicTime ();

  _status = NBHelperRightInfoGet ([_right UTF8String], &info);
  _rule = _status == NBAuthorizationOK ? (NBAuthorizationRule) info.rule
                                       : NBRuleDeny;
  _timeout = info.timeout;
  _forever = NO;
  _expires = 0;
  if (_status == NBAuthorizationOK && info.authorized)
    {
      if (_rule == NBRuleAllow || _rule == NBRuleIsAdmin)
        _forever = YES;
      else
        _expires = now + info.secondsLeft;
    }
  ASSIGN (_consoleUser, [NSString stringWithUTF8String:info.consoleUser]);
  _userIsAdmin = info.userIsAdmin ? YES : NO;
  _userHasPassword = info.userHasPassword ? YES : NO;
  return _status;
}

- (int)status
{
  return _status;
}

- (BOOL)isAuthorized
{
  return _forever || [self secondsLeft] > 0;
}

- (NSTimeInterval)secondsLeft
{
  NSTimeInterval left;

  if (_forever)
    return 1e9;
  if (_expires == 0)
    return 0;
  left = _expires - NBMonotonicTime ();
  return left > 0 ? left : 0;
}

- (NBAuthorizationRule)rule
{
  return _rule;
}

- (BOOL)needsAuthentication
{
  return _rule == NBRuleAuthenticateAdmin
    || _rule == NBRuleAuthenticateSessionOwner;
}

- (NSString *)consoleUser
{
  return _consoleUser;
}

- (BOOL)userIsAdmin
{
  return _userIsAdmin;
}

- (BOOL)userHasPassword
{
  return _userHasPassword;
}

- (int)authorizeUser:(NSString *)user password:(NSString *)password
{
  char *pw;
  int seconds = 0, status;

  /* A copy the helper's buffer can be wiped from. */
  pw = strdup (password != nil ? [password UTF8String] : "");
  if (pw == NULL)
    return NBAuthorizationChangeFailed;
  status = NBHelperAuthorize ([_right UTF8String],
                              user != nil ? [user UTF8String] : "",
                              pw, &seconds);
  explicit_bzero (pw, strlen (pw));
  free (pw);
  if (status == NBAuthorizationOK)
    {
      _status = NBAuthorizationOK;
      if (_rule == NBRuleAllow || _rule == NBRuleIsAdmin)
        _forever = YES;
      else
        _expires = NBMonotonicTime () + seconds;
    }
  return status;
}

- (void)relinquish
{
  NBHelperDeauthorize ();
  _expires = 0;
  _forever = NO;
}

- (NSData *)externalForm
{
  char form[NBAuthFormSize];

  memset (form, 0, sizeof (form));
  return [NSData dataWithBytes:form length:sizeof (form)];
}

+ (NSString *)messageForStatus:(int)status
{
  switch (status)
    {
    case NBAuthorizationOK:
      return NSLocalizedString(@"Done.", nil);
    case NBAuthorizationNotConsole:
      return NSLocalizedString(@"Only the user at the computer's screen can change this.", nil);
    case NBAuthorizationDenied:
      return NSLocalizedString(@"You aren't allowed to change this.", nil);
    case NBAuthorizationNeeded:
      return NSLocalizedString(@"Click the lock to make changes.", nil);
    case NBAuthorizationFailed:
      return NSLocalizedString(@"The name or password wasn't right.", nil);
    case NBAuthorizationNotAdmin:
      return NSLocalizedString(@"That account isn't an administrator's.", nil);
    case NBAuthorizationUnknownRight:
      return NSLocalizedString(@"This setting has no rule in SettingsRights.plist.", nil);
    case NBAuthorizationInvalid:
      return NSLocalizedString(@"That value isn't allowed.", nil);
    case NBAuthorizationUnsupported:
      return NSLocalizedString(@"This computer doesn't support that setting.", nil);
    case NBAuthorizationChangeFailed:
      return NSLocalizedString(@"The change couldn't be made.", nil);
    case NBAuthorizationExists:
      return NSLocalizedString(@"There's already an account with that name.", nil);
    case NBAuthorizationLastAdmin:
      return NSLocalizedString(@"That's the only administrator. Make another account an "
             @"administrator first.", nil);
    case NBAuthorizationLoggedIn:
      return NSLocalizedString(@"That account is logged in at the computer's screen.", nil);
    case NBAuthorizationBusy:
      return NSLocalizedString(@"An update is already being checked for, downloaded or "
             @"installed.", nil);
    case NBAuthorizationUnavailable:
    default:
      return NSLocalizedString(@"The settings helper (org.nextbsd.SettingsHelper) isn't "
             @"available.", nil);
    }
}

@end
