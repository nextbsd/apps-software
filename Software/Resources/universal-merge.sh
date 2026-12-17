#!/bin/sh
# universal-merge.sh NATIVE_STAGE OTHER_STAGE NATIVE_CPU OTHER_CPU
#
# Copyright (C) 2026 Joseph Maloney <pkgdemonteam@gmail.com>
# SPDX-License-Identifier: BSD-2-Clause
#
# Software stages an app (and the libraries it needs) once for each
# architecture, each in the usual flattened layout. This folds OTHER_STAGE
# into NATIVE_STAGE so that one tree holds both (nextbsd/nextbsd#839):
#
#   - every ELF file moves from DIR/NAME to DIR/<cpu>-freebsd/ng-gnu-gnu/NAME,
#     for each architecture. NSBundle looks there first for an app's, a
#     bundle's and a framework's binary.
#   - a program (an app's executable, a tool) leaves a launcher behind at
#     DIR/NAME that starts the one for the computer it runs on.
#   - a symbolic link to an ELF file is made again beside each copy.
#   - everything else (resources, headers) is NATIVE_STAGE's.
#   - what a build already put in a folder per architecture (a <cpu>-freebsd
#     folder anywhere: WebKit's engine, its runtime and plugins, installed
#     whole so, nextbsd/apps-software#78) stays as it is, and OTHER_STAGE's
#     such folders are copied in whole.
#
# Prints the number of files it moved. Fails if OTHER_STAGE lacks a binary
# NATIVE_STAGE has: the two builds didn't make the same things.
set -eu
N=${1:?usage: universal-merge.sh NATIVE_STAGE OTHER_STAGE NATIVE_CPU OTHER_CPU}
O=${2:?}; NC=${3:?}; OC=${4:?}
sub=ng-gnu-gnu
count=0

is_elf() {
    [ -f "$1" ] && [ ! -L "$1" ] && [ "$(head -c 4 "$1" 2>/dev/null | od -An -c | tr -d ' \n')" = '177ELF' ]
}

# Already per architecture: a path with a <cpu>-freebsd folder in it.
per_arch() {
    case /$1/ in
        */"$NC"-freebsd/*|*/"$OC"-freebsd/*) return 0 ;;
    esac
    return 1
}

# OTHER_STAGE's per-architecture folders, whole (links and modes kept).
(cd "$O" && find . -type d -name "$OC-freebsd" -prune | sed 's#^\./##') |
while IFS= read -r d; do
    mkdir -p "$N/$(dirname "$d")"
    (cd "$O" && tar -cf - "$d") | (cd "$N" && tar -xpf -)
done

# The links first: a link to a binary is made beside each copy, pointing
# at the copy when the two are in the same folder.
find "$N" -type l | sort > "$N/.universal-links"
find "$N" -type f ! -name .universal-links | sort > "$N/.universal-files"

while IFS= read -r f; do
    is_elf "$f" || continue
    rel=${f#"$N"/}
    per_arch "$rel" && continue
    dir=$(dirname "$f"); name=$(basename "$f")
    other="$O/$rel"
    is_elf "$other" || { echo "universal-merge: $rel was not built for $OC" >&2; exit 1; }
    mkdir -p "$dir/$NC-freebsd/$sub" "$dir/$OC-freebsd/$sub"
    mv "$f" "$dir/$NC-freebsd/$sub/$name"
    cp -p "$other" "$dir/$OC-freebsd/$sub/$name"
    count=$((count + 1))
    case $name in
        lib*.so|lib*.so.*|*.so) ;;
        *)
            if [ -x "$dir/$NC-freebsd/$sub/$name" ]; then
                # A program started by its path: an app's executable, a tool.
                cat > "$f" <<'L'
#!/bin/sh
# Start the binary built for this computer. One for each architecture
# NextBSD runs on is beside this, in <cpu>-freebsd/ng-gnu-gnu/.
# Found through a link too (Library/Tools/App is one to the app's).
me=$(realpath "$0") || exit 1
case $(uname -m) in
    amd64|x86_64)  cpu=x86_64 ;;
    arm64|aarch64) cpu=aarch64 ;;
    *) echo "${0##*/}: no binary for $(uname -m)" >&2; exit 1 ;;
esac
exec "${me%/*}/$cpu-freebsd/ng-gnu-gnu/${me##*/}" "$@"
L
                chmod 755 "$f"
            fi ;;
    esac
done < "$N/.universal-files"

# A link that pointed at a binary, or at such a link, is made again beside
# each architecture's copy. Repeated, since links chain (Name -> libName.so
# -> libName.so.1 -> libName.so.1.2).
pass=0
while [ $pass -lt 6 ]; do
    pass=$((pass + 1)); changed=no
    while IFS= read -r l; do
        [ -L "$l" ] || continue
        per_arch "${l#"$N"/}" && continue
        target=$(readlink "$l")
        dir=$(dirname "$l"); name=$(basename "$l")
        case $target in
            /*) continue ;;
        esac
        tdir=$(dirname "$target"); tname=$(basename "$target")
        # Still pointing at something: a file that stayed, or a launcher.
        [ -e "$l" ] && continue
        # Is what it pointed at per-architecture now?
        [ -e "$dir/$tdir/$NC-freebsd/$sub/$tname" ] || [ -L "$dir/$tdir/$NC-freebsd/$sub/$tname" ] || continue
        rm "$l"; changed=yes
        for c in "$NC" "$OC"; do
            mkdir -p "$dir/$c-freebsd/$sub"
            if [ "$tdir" = . ]; then
                ln -sf "$tname" "$dir/$c-freebsd/$sub/$name"
            else
                ln -sf "../../$tdir/$c-freebsd/$sub/$tname" "$dir/$c-freebsd/$sub/$name"
            fi
        done
    done < "$N/.universal-links"
    [ $changed = yes ] || break
done
rm -f "$N/.universal-links" "$N/.universal-files"
echo "$count"
