#!/bin/sh
# user-install.sh STAGE_HOME HOME
#
# Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
# SPDX-License-Identifier: BSD-2-Clause
#
# Puts an app Software built for the User in place. Like one for This
# computer it's built into a staging folder, once for each architecture
# (nextbsd/nextbsd#894); STAGE_HOME is the home folder there. Runs as the
# user: it needs no administrator.
#
#   - an app (Applications/NAME.app) takes the place of the one that's
#     there, which is put back if that fails;
#   - everything else (Library: the libraries the app needs) is added to
#     what's there, each file replacing the one of its name. A library
#     installed before, for this computer alone, stays for the apps that
#     were built with it.
set -eu
S=${1:?usage: user-install.sh STAGE_HOME HOME}
H=${2:?usage: user-install.sh STAGE_HOME HOME}
[ -d "$S/Applications" ] || { echo "user-install: no Applications in $S" >&2; exit 1; }
[ -d "$H" ] || { echo "user-install: no home folder $H" >&2; exit 1; }
mkdir -p "$H/Applications"

# The libraries first, so the app isn't there without them. tar unlinks a
# file before making the new one, so a running app keeps the one it has.
# Files and links only: the folders that are there keep their permissions.
list=$S/.user-install
(cd "$S" && find . ! -type d ! -name .user-install ! -path './Applications/*.app/*') > "$list"
if [ -s "$list" ]; then
    tar -C "$S" -cf "$list.tar" -n -T "$list"
    tar -C "$H" -xPf "$list.tar"
fi

for app in "$S"/Applications/*.app; do
    [ -d "$app" ] || continue
    name=${app##*/}
    new=$H/Applications/.$name.new-$$
    old=$H/Applications/.$name.old-$$
    if ! cp -Rp "$app" "$new"; then
        rm -rf "$new"
        exit 1
    fi
    if [ -e "$H/Applications/$name" ] || [ -L "$H/Applications/$name" ]; then
        mv "$H/Applications/$name" "$old"
    fi
    if ! mv "$new" "$H/Applications/$name"; then
        [ ! -e "$old" ] || mv "$old" "$H/Applications/$name"
        rm -rf "$new"
        exit 1
    fi
    rm -rf "$old"
done
