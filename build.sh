#!/bin/zsh
# Builds Cubby with Xcode (the project comes from project.yml, via XcodeGen). The same steps run in CI.
#   ./build.sh           Release build, signed (Apple Development if you have it, else ad hoc), self-tested → build/Cubby.app
#   ./build.sh run       the same, then launch it
#   ./build.sh release   Developer ID + hardened runtime, self-test, DMG, notarize, staple → build/Cubby-<version>.dmg,
#                        then the Sparkle appcast and release notes (build/appcast.xml, build/notes.md)
#   PUBLISH=1 ./build.sh release   …and publishes the draft GitHub release v<version> with the DMG and appcast.
#                        release-please makes that draft when its release PR merges; .github/workflows/release.yml runs this.
# Notarization uses the notarytool keychain profile "notary"; override with NOTARY_PROFILE, or (CI) an App Store Connect
# API key: NOTARY_KEY (the .p8's path), NOTARY_KEY_ID, NOTARY_ISSUER.
# The appcast is signed with Sparkle's EdDSA key: SPARKLE_KEY_FILE (CI), else the login keychain, account "cubby".
set -euo pipefail
cd "${0:A:h}"
MODE="${1:-}"
REPO=Patels-Labs/cubby
if [[ "$MODE" == release && "${PUBLISH:-}" == 1 ]]; then   # before the long build: is this really the release's commit?
  TAG="v$(sed -nE 's/^MARKETING_VERSION = ([0-9.]+).*/\1/p' Resources/Version.xcconfig)"
  git fetch -q --tags origin
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse -q --verify "$TAG^{commit}")" ]] || { echo "HEAD isn't $TAG. Merge the release PR, then: git checkout $TAG && git submodule update" >&2; exit 1; }
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "Uncommitted changes (or submodules not at $TAG's commits)" >&2; exit 1; }
  [[ "$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft)" == true ]] || { echo "$TAG has no draft release (already published?)" >&2; exit 1; }
fi
BUILD_NUMBER=$(git rev-list --count HEAD)   # rises with every release, as Sparkle needs

[[ -d Packages/NightKit/Sources ]] || git submodule update --init
[[ ! -d Cubby.xcodeproj || project.yml -nt Cubby.xcodeproj/project.pbxproj ]] && xcodegen -q
xcodebuild -project Cubby.xcodeproj -scheme Cubby -configuration Release -derivedDataPath build/DerivedData -destination 'generic/platform=macOS' \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" CODE_SIGNING_ALLOWED=NO build -quiet 2> >(grep -v -e "AppIntents" -e "\[MT\]" >&2)
APP=build/Cubby.app
rm -rf "$APP"
cp -R build/DerivedData/Build/Products/Release/Cubby.app "$APP"
strip "$APP/Contents/MacOS/Cubby"   # before signing; the symbols stay in the dSYM

# A stable identity keeps the Accessibility grant (direct paste) across rebuilds; release needs Developer ID.
KIND="Apple Development"; [[ "$MODE" == release ]] && KIND="Developer ID Application"
IDENTITY="${CUBBY_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -v k="$KIND" 'index($0, k) {print $2; exit}')}"
if [[ "$MODE" == release ]]; then
  [[ -n "$IDENTITY" ]] || { echo "No Developer ID Application certificate in the keychain" >&2; exit 1; }
  SIGN=(codesign --force --options runtime --timestamp --sign "$IDENTITY")
else
  SIGN=(codesign --force --sign "${IDENTITY:--}")
fi
# Inside out: Sparkle's helpers, the framework, then the app. Its XPC services are only for sandboxed apps, which Cubby isn't.
SPK="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$SPK/Versions/B/XPCServices" "$SPK/XPCServices"
for f in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater; do   # as the app: no Intel half
  [[ "$(lipo -archs "$SPK/Versions/B/$f")" == arm64 ]] || lipo "$SPK/Versions/B/$f" -thin arm64 -output "$SPK/Versions/B/$f"
done
"${SIGN[@]}" "$SPK/Versions/B/Autoupdate" "$SPK/Versions/B/Updater.app"
"${SIGN[@]}" "$SPK"
"${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"
"$APP/Contents/MacOS/Cubby" --self-test
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"

if [[ "$MODE" == run ]]; then
  pkill -x Cubby || true
  open "$APP"
fi

if [[ "$MODE" == release ]]; then
  VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
  DMG="build/Cubby-$VERSION.dmg"
  SYMS="$PWD/build/Cubby-$VERSION-symbols.zip"; rm -f "$SYMS"   # keep it: this release's crash reports need it
  (cd build/DerivedData/Build/Products/Release && zip -qry "$SYMS" Cubby.app.dSYM)
  rm -rf build/dmg "$DMG"
  mkdir -p build/dmg
  cp -R "$APP" build/dmg/
  ln -s /Applications build/dmg/Applications
  hdiutil create -quiet -volname Cubby -srcfolder build/dmg -ov -format UDZO "$DMG"
  rm -rf build/dmg
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"

  AUTH=(--keychain-profile "${NOTARY_PROFILE:-notary}")
  [[ -n "${NOTARY_KEY:-}" ]] && AUTH=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
  # Upload, then poll: a long --wait dies on any network blip, and first submissions can take an hour.
  ID=$(xcrun notarytool submit "$DMG" "${AUTH[@]}" --output-format json | plutil -extract id raw -)
  echo "Submitted $DMG to Apple's notary service ($ID); waiting…"
  STATUS="" MISSES=0
  while [[ -z "$STATUS" || "$STATUS" == "In Progress" ]]; do
    sleep 30
    STATUS=$(xcrun notarytool info "$ID" "${AUTH[@]}" --output-format json 2>/dev/null | plutil -extract status raw - 2>/dev/null || true)
    # A blip is fine; ten unanswered polls in a row (five minutes) is a wrong key or no network, not a slow notary.
    if [[ -z "$STATUS" ]]; then (( ++MISSES < 10 )) || { echo "notarytool stopped answering about $ID" >&2; exit 1; }; else MISSES=0; fi
  done
  if [[ "$STATUS" != Accepted ]]; then
    echo "Notarization $STATUS:" >&2
    xcrun notarytool log "$ID" "${AUTH[@]}" >&2 || true
    exit 1
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler staple "$APP" || echo "Couldn't staple $APP (the DMG is stapled; it's what ships)" >&2
  spctl --assess --type open --context context:primary-signature -v "$DMG"
  echo "Notarized $DMG"

  # Sparkle: an appcast with just this release, signed over the final (stapled) DMG.
  BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
  MIN_OS=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$APP/Contents/Info.plist")
  SIGN_UPDATE=build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update
  KEYARG=(--account cubby); [[ -n "${SPARKLE_KEY_FILE:-}" ]] && KEYARG=(--ed-key-file "$SPARKLE_KEY_FILE")
  SIG=$("$SIGN_UPDATE" "${KEYARG[@]}" "$DMG")
  TAG="v$VERSION"
  URL="https://github.com/$REPO/releases/download/$TAG/$(basename "$DMG")"
  # Hand-written notes if there are any, else release-please's (less its PR and commit links), else none yet.
  if [[ -f "release-notes/$VERSION.md" ]]; then cp "release-notes/$VERSION.md" build/notes.md
  elif BODY=$(gh release view "$TAG" --repo "$REPO" --json body -q .body 2>/dev/null); then
    sed -E 's/,? \(\[[^]]*\]\([^)]*\)\)//g; s/^## .*/# Cubby '"$VERSION"'/' <<<"$BODY" > build/notes.md
  else echo "# Cubby $VERSION" > build/notes.md; fi
  NOTES=$(release-notes/render.sh build/notes.md)
  cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Cubby</title>
    <item>
      <title>Cubby $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <description><![CDATA[$NOTES]]></description>
      <sparkle:fullReleaseNotesLink>https://github.com/$REPO/releases</sparkle:fullReleaseNotesLink>
      <enclosure url="$URL" $SIG type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
  echo "Wrote build/appcast.xml and build/notes.md for $TAG"
  if [[ "${PUBLISH:-}" == 1 ]]; then
    gh release upload "$TAG" "$DMG" build/appcast.xml --repo "$REPO" --clobber
    gh release edit "$TAG" --repo "$REPO" --title "Cubby $VERSION" --notes-file build/notes.md --draft=false --latest
  else
    echo "To publish: merge the release PR; GitHub's release workflow builds, notarizes and publishes it."
  fi
fi
