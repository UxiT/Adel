#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=UxiT/Adel
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
PLIST=Resources/Info.plist

VERSION="" NOTES="" DRY=0
while (( $# )); do
  case $1 in
    --notes) NOTES=${2:?--notes needs a file}; shift ;;
    --dry-run) DRY=1 ;;
    -*) echo "unknown option: $1" >&2; exit 1 ;;
    *) VERSION=$1 ;;
  esac
  shift
done
fail() { echo "release: $*" >&2; exit 1; }
[[ $VERSION =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || fail "usage: scripts/release.sh X.Y.Z [--notes file.md] [--dry-run]"
[[ -z $NOTES || -f $NOTES ]] || fail "no such notes file: $NOTES"
TAG=v$VERSION
plist() { /usr/libexec/PlistBuddy -c "$1" $PLIST; }

[[ -n "$(plist 'Print :SUPublicEDKey')" ]] || fail "SUPublicEDKey in $PLIST is empty — see Release setup in README.md"
CURRENT=$(plist 'Print :CFBundleShortVersionString')
[[ $(printf '%s\n' $CURRENT $VERSION | sort -V | tail -1) == $VERSION ]] || fail "$VERSION is older than the current $CURRENT"
if (( ! DRY )); then
  command -v gh >/dev/null || fail "gh is not installed: brew install gh && gh auth login"
  gh auth status >/dev/null 2>&1 || fail "gh is not logged in: gh auth login"
  [[ -z "$(git status --porcelain)" ]] || fail "the working tree has uncommitted changes"
  git fetch -q --tags origin
  ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || fail "tag $TAG already exists"
fi

if (( DRY )); then
  BACKUP=$(mktemp)
  cp $PLIST $BACKUP
  trap 'cp $BACKUP $PLIST; rm -f $BACKUP' EXIT
fi
perl -pi -e "s|(<key>CFBundle(?:ShortVersionString\|Version)</key><string>)[^<]*(</string>)|\${1}$VERSION\${2}|" $PLIST
[[ $(plist 'Print :CFBundleShortVersionString') == $VERSION && $(plist 'Print :CFBundleVersion') == $VERSION ]] \
  || fail "couldn't set the version in $PLIST"
if (( ! DRY )) && ! git diff --quiet -- $PLIST; then
  git commit -qm "Adel $VERSION" -- $PLIST
fi

scripts/build-app.sh

OUT=$PWD/build/release/$VERSION
rm -rf $OUT
mkdir -p $OUT
ZIP=$OUT/Adel-$VERSION.zip
ditto -c -k --sequesterRsrc --keepParent build/Adel.app $ZIP

NOTES_FILE=$OUT/Adel-$VERSION.md
if [[ -n $NOTES ]]; then
  cp $NOTES $NOTES_FILE
elif PREV=$(git describe --tags --abbrev=0 2>/dev/null); then
  git log --no-merges --pretty='- %s' $PREV..HEAD > $NOTES_FILE
else
  echo "First Adel release." > $NOTES_FILE
fi

KEY_ARGS=()
[[ -n ${SPARKLE_KEY_FILE:-} ]] && KEY_ARGS=(--ed-key-file $SPARKLE_KEY_FILE)
$SPARKLE_BIN/generate_appcast $KEY_ARGS --embed-release-notes \
  --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
  --link "https://github.com/$REPO" \
  -o $OUT/appcast.xml $OUT
echo "Signed $ZIP and wrote $OUT/appcast.xml"

DMG=$OUT/Adel-$VERSION.dmg
STAGE=$(mktemp -d)
ditto build/Adel.app $STAGE/Adel.app
ln -s /Applications $STAGE/Applications
textutil -convert rtf -inputencoding UTF-8 Resources/FirstLaunch.html -output "$STAGE/First Launch.rtf"
hdiutil create -quiet -volname Adel -srcfolder $STAGE -fs HFS+ -format ULMO $DMG
rm -rf $STAGE
hdiutil verify -quiet $DMG
echo "Packed $DMG"

if (( DRY )); then
  echo "Dry run: nothing published."
  exit 0
fi

git push -q origin HEAD
gh release create $TAG $DMG $ZIP $OUT/appcast.xml --repo $REPO --target "$(git rev-parse HEAD)" \
  --title "Adel $VERSION" --notes-file $NOTES_FILE
git fetch -q --tags origin
echo "Published https://github.com/$REPO/releases/tag/$TAG"
