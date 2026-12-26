#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
for arg in "$@"; do
  case $arg in
    debug) CONFIG=debug ;;
    release|--install) ;;
    *) echo "Unknown build option: $arg" >&2; exit 1 ;;
  esac
done

scripts/build-tmux.sh
scripts/fetch-docs-web.sh
swift build -c "$CONFIG" --arch arm64 --product Adel
swift build -c "$CONFIG" --arch arm64 --product artel-hook
BIN=$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)

APP=build/Adel.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Adel" "$BIN/artel-hook" "$APP/Contents/MacOS/"
if [[ $CONFIG == release ]]; then
  for exe in "$APP/Contents/MacOS/Adel" "$APP/Contents/MacOS/artel-hook"; do
    codesign --remove-signature "$exe"
    strip -S -x "$exe"
  done
fi
cp build/vendor/tmux "$APP/Contents/MacOS/tmux"
cp Resources/Info.plist "$APP/Contents/Info.plist"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Adel"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
ditto Resources/DocsRenderer "$APP/Contents/Resources/DocsRenderer"
ditto build/vendor/docs-web "$APP/Contents/Resources/DocsRenderer/vendor"
rm -f "$APP/Contents/Resources/DocsRenderer/vendor/.complete-"*
for b in "$BIN"/*.bundle(N); do cp -R "$b" "$APP/Contents/Resources/"; done
LIC="$APP/Contents/Resources/Licenses"
rm -rf "$LIC"
mkdir -p "$LIC"
cp LICENSE "$LIC/Adel.txt"
for loc in ${(f)"$(sed -n 's/.*"location" : "\(.*\)".*/\1/p' Package.resolved)"}; do
  name=${${loc:t}%.git}
  dir=.build/checkouts/$name
  [[ -d $dir ]] || { echo "no checkout for $name" >&2; exit 1; }
  for f in $dir/(LICENSE|COPYING)*(N.); do cp "$f" "$LIC/$name.txt"; break; done
done
cp build/vendor/licenses/*.txt "$LIC/"

codesign --force --sign - "$APP/Contents/MacOS/artel-hook"
codesign --force --sign - "$APP/Contents/MacOS/tmux"
codesign --force --sign - "$APP"
echo "Built $APP"

DEST=/Applications/Adel.app
if [[ -e "$DEST" || -L "$DEST" ]]; then
  [[ ! -L "$DEST" && "$(plutil -extract CFBundleIdentifier raw -o - "$DEST/Contents/Info.plist")" == \
    "$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")" ]] || {
    echo "Path $DEST is occupied by another app or symlink." >&2
    exit 1
  }
fi
STAGE=$(mktemp -d /Applications/.adel-install.XXXXXXXX)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Adel.app"
codesign --verify --deep --strict "$STAGE/Adel.app"
swift -e '
import Darwin
let source = CommandLine.arguments[1], target = CommandLine.arguments[2]
let mode = access(target, F_OK) == 0 ? RENAME_SWAP : RENAME_EXCL
if renamex_np(source, target, UInt32(mode)) != 0 {
    perror("Failed to install Adel")
    exit(1)
}
' "$STAGE/Adel.app" "$DEST"
echo "Installed $DEST"
