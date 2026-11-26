#!/bin/sh
# Builds a self-contained build/PXCPlay.dmg: the app plus the Homebrew libraries it links, so it runs on Macs
# without Homebrew. Ad-hoc signed (not notarized).
set -eu
cd "$(dirname "$0")/.."

./scripts/make-app.sh

APP=build/PXCPlay.app
BIN="$APP/Contents/MacOS/PXCPlay"
FW="$APP/Contents/Frameworks"
mkdir -p "$FW"

# Homebrew libraries referenced by a Mach-O file: absolute /opt/homebrew paths, and @rpath ones
# (some Homebrew libraries load siblings that way) resolved next to the referencing library
brew_deps() {
    otool -L "$1" | awk 'NR > 1 { print $1 }' | while read -r dep; do
        case "$dep" in
            /opt/homebrew/*) echo "$dep" ;;
            @rpath/*) sibling="$(dirname "$(realpath "$1")")/${dep#@rpath/}"
                      [ -f "$sibling" ] && echo "$sibling" ;;
        esac
    done
}

# Copy every Homebrew library reachable from the app into Frameworks, then point all references at the copies.
todo=$(brew_deps "$BIN")
done_list=""
while [ -n "$todo" ]; do
    next=""
    for lib in $todo; do
        name=$(basename "$lib")
        case " $done_list " in *" $name "*) continue ;; esac
        done_list="$done_list $name"
        cp -L "$lib" "$FW/$name"
        chmod u+w "$FW/$name"
        install_name_tool -id "@executable_path/../Frameworks/$name" "$FW/$name" 2>/dev/null
        next="$next $(brew_deps "$lib")"
    done
    todo=$(echo $next | tr ' ' '\n' | sort -u)
done

for file in "$BIN" "$FW"/*.dylib; do
    for dep in $(otool -L "$file" | awk 'NR > 1 { print $1 }'); do
        case "$dep" in /opt/homebrew/*|@rpath/*) ;; *) continue ;; esac
        name=$(basename "$dep")
        [ -f "$FW/$name" ] && install_name_tool -change "$dep" "@executable_path/../Frameworks/$name" "$file" 2>/dev/null
    done
done

# nothing may still point into Homebrew or to an unresolved @rpath
if otool -L "$BIN" "$FW"/*.dylib | grep -E -q "/opt/homebrew/|@rpath/"; then
    echo "error: unbundled library references left:" >&2
    otool -L "$BIN" "$FW"/*.dylib | grep -E "/opt/homebrew/|@rpath/" >&2
    exit 1
fi

# install_name_tool invalidates signatures: re-sign the libraries, then the app
codesign --force --sign - "$FW"/*.dylib
codesign --force --sign - "$APP"

DMG=build/PXCPlay.dmg
STAGE=build/dmg
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname PXCPlay -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
rm -rf "$STAGE"
echo "built $DMG ($(du -h "$DMG" | cut -f1)) with $(ls "$FW" | wc -l | tr -d ' ') bundled libraries"
