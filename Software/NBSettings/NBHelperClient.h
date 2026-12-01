/*
 * Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * NBHelperClient: the plain C client of SettingsHelper
 * (org.nextbsd.SettingsHelper, nextbsd-userland src/SettingsHelper), over
 * the MIG stubs the build makes from mig/settingshelper.defs. It is C so
 * that the Mach headers stay out of the Objective-C files; the apps use it
 * through NBAuthorization and NBSettingsHelper.
 *
 * Every call looks the service up (launchd starts the helper on demand)
 * and returns an SH_* status from settingshelper_types.h, or
 * NBHelperUnavailable when there is no helper to ask.
 */

#ifndef _NB_HELPER_CLIENT_H_
#define _NB_HELPER_CLIENT_H_

#include <stdint.h>

#define NBHelperUnavailable 100

typedef struct
{
  int rule;			/* SH_RULE_* */
  int timeout;			/* seconds */
  int authorized;
  int secondsLeft;
  char consoleUser[256];
  int userIsAdmin;
  int userHasPassword;
} NBHelperRightInfo;

int NBHelperRightInfoGet (const char *right, NBHelperRightInfo *info);
int NBHelperAuthorize (const char *right, const char *user,
                       const char *password, int *secondsLeft);
int NBHelperDeauthorize (void);
/* form: SH_AUTH_FORM_SIZE bytes; values: SH_PM_VALUES entries. */
int NBHelperSetPMPreferences (const char *form, int source,
                              const int32_t *values);
/* The Date & Time operations; form as above. server: "" leaves
 * ntp.conf's servers alone. */
int NBHelperSetTimeZone (const char *form, const char *zone);
int NBHelperSetDate (const char *form, int64_t seconds, int microseconds);
int NBHelperSetNetworkTime (const char *form, int enabled,
                            const char *server);
/* The Users & Login operations; form as above. password: "" for none;
 * user: "" turns automatic login off. */
int NBHelperCreateUser (const char *form, const char *user,
                        const char *fullName, const char *password,
                        int admin);
int NBHelperDeleteUser (const char *form, const char *user, int keepHome);
int NBHelperSetPassword (const char *form, const char *user,
                         const char *password);
int NBHelperSetAdmin (const char *form, const char *user, int admin);
int NBHelperSetAutoLogin (const char *form, const char *user);
int NBHelperSetLoginWindowOptions (const char *form, int showNameFields,
                                   int showPowerButtons);
/* CUPSAdmin: op is SH_CUPS_ADD or SH_CUPS_DELETE; uri, info and
 * location are "" for a delete. */
int NBHelperCUPSAdmin (const char *form, int op, const char *printer,
                       const char *uri, const char *info,
                       const char *location);
/* The Network operations; form as above. Each string must fit its wire
 * field (settingshelper_types.h); a list has one entry a line, and NULL
 * is empty. */
typedef struct
{
  const char *serviceID;
  int ipv4Method;		/* SH_NET_V4_* */
  const char *ipv4Address, *ipv4Mask, *ipv4Router;
  int ipv6Method;		/* SH_NET_V6_* */
  const char *ipv6Address;
  int ipv6Prefix;
  const char *ipv6Router;
  const char *dnsServers;
  const char *searchDomains;
} NBHelperNetworkService;

int NBHelperCommitNetworkPreferences (const char *form,
                                      const NBHelperNetworkService *service);
int NBHelperSetComputerName (const char *form, const char *computerName,
                             const char *localHostName);
/* Language & Region's operation; form as above. locale: a name from
 * /usr/share/locale ("de_DE.UTF-8"). */
int NBHelperSetSystemLocale (const char *form, const char *locale);
/* Sound.app's operations; form as above. device: audiod's name for it, a
 * /dev/sndstat description plus " #n" for the nth alike; "" for the
 * built-in device. */
int NBHelperSetSoundOutput (const char *form, const char *device);
int NBHelperSetSoundInput (const char *form, const char *device);
/* Software.app's apps for This computer and Network
 * (nextbsd/apps-software#4); form as above. location: 1 /Local, 2
 * /Network. Install copies what `gmake install DESTDIR=staging` put in
 * staging/Local (or Network) into place; remove takes a bundle name. */
int NBHelperSoftwareInstall (const char *form, const char *staging,
                             int location);
int NBHelperSoftwareRemove (const char *form, const char *name,
                            int location);
/* Update.app's operations; form as above. The jobs start and return at
 * once; NBHelperUpdateStatusGet follows them. */
typedef struct
{
  int job;			/* SH_UPDATE_JOB_* */
  int state;			/* SH_UPDATE_* */
  int pending;			/* a check found an update */
  char available[64];		/* its version, "" if unknown */
  int64_t size;
  int64_t done;
  int64_t total;
  char line[128];
  int changed;
  int restart;			/* SH_UPDATE_RESTART_* */
  char restartVersion[64];	/* the update installed, "" if unknown */
} NBHelperUpdateStatus;

int NBHelperUpdateStatusGet (const char *form, NBHelperUpdateStatus *status);
int NBHelperUpdateCheck (const char *form);
int NBHelperUpdateDownload (const char *form);
int NBHelperUpdateInstall (const char *form);
int NBHelperUpdateCancel (const char *form);
int NBHelperUpdateRestart (const char *form);
/* Installed Versions: boot environments on a ZFS install
 * (nextbsd/nextbsd#703). */
int NBHelperUpdateStartVersion (const char *form, const char *version);
int NBHelperUpdateRemoveVersion (const char *form, const char *version);
int NBHelperUpdateSetKeep (const char *form, int keep);

#endif
