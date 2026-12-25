#!/bin/zsh
# Releases the version in VERSION: builds a signed, notarized Vassy.app, publishes the zip as a
# GitHub release and opens a pull request with the update feed. Installed apps pick the new
# version up once that pull request is merged.
#
# Run it on an up-to-date main, after the change that bumps VERSION and adds its section to
# CHANGELOG.md has been merged. That section becomes the release notes.
#
# One-time setup on the release Mac:
#   1. A "Developer ID Application" certificate in the keychain
#      (Xcode › Settings › Accounts › Manage Certificates › +).
#   2. Notarization credentials stored under the profile name "vassy":
#      xcrun notarytool store-credentials vassy
#   3. The key that signs updates, in the login keychain under the account "vassy":
#      .build/artifacts/sparkle/Sparkle/bin/generate_keys --account vassy
#      Its public half is in build.sh (SUPublicEDKey). Keep a backup of the private key
#      (generate_keys --account vassy -x <file>): without it no installed app accepts an update.
#   4. The GitHub CLI, signed in with access to this repository and sukramb/homebrew-tap:
#      gh auth login
#
#   scripts/release.sh            sign with the only Developer ID identity found
#   VASSY_SIGN_IDENTITY="Developer ID Application: …" scripts/release.sh
set -euo pipefail
ROOT="${0:A:h:h}"
DIST="$ROOT/dist"
APP="$DIST/Vassy.app"
ZIP="$DIST/Vassy.zip"
PROFILE="${VASSY_NOTARY_PROFILE:-vassy}"

SIGN_UPDATE="$ROOT/.build/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -z "${VASSY_FEED_URL:-}" ]] || { echo "VASSY_FEED_URL is for local test builds only; unset it for a release." >&2; exit 1; }

IDENTITY="${VASSY_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
[[ -n "$IDENTITY" ]] || { echo "No Developer ID Application certificate found in the keychain." >&2; exit 1; }

VERSION="$(<"$ROOT/VERSION")"
TAG="v$VERSION"
REPO="sukramb/vassy"
ASSET_URL="https://github.com/$REPO/releases/download/$TAG/Vassy.zip"
NOTES="$("$ROOT/scripts/notes.sh" "$VERSION")"

# The release is tagged at the commit it is built from, so that must be what is on main.
cd "$ROOT"
git fetch -q origin main
[[ "$(git rev-parse --abbrev-ref HEAD)" == main ]] || { echo "Switch to main first." >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "The working tree has changes; commit or stash them first." >&2; exit 1; }
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "main differs from origin/main; pull or merge first." >&2; exit 1; }
gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1 && { echo "Release $TAG exists already. Bump VERSION first." >&2; exit 1; }

rm -rf "$DIST"; mkdir -p "$DIST"
VASSY_APP="$APP" VASSY_ARCHS="arm64 x86_64" VASSY_SIGN_IDENTITY="$IDENTITY" "$ROOT/build.sh"
codesign --verify --deep --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
# Zip again so the download carries the stapled ticket. Without extended attributes, so
# that plain `unzip` gives a valid app too.
rm "$ZIP"; ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose=2 "$APP"

# Installed apps read appcast.xml, download the zip and check this signature before installing.
[[ -x "$SIGN_UPDATE" ]] || swift package --package-path "$ROOT" resolve
SIGNATURE="$("$SIGN_UPDATE" --account vassy "$ZIP")"
[[ "$SIGNATURE" == sparkle:edSignature=* ]] || { echo "Could not sign the update: $SIGNATURE" >&2; exit 1; }

# Publish the download. The website's button and old links lead to the latest release.
gh release create "$TAG" "$ZIP" --repo "$REPO" --target "$(git rev-parse HEAD)" --title "Vassy $VERSION" \
  --notes "$NOTES

---

Signed and notarized build for Apple silicon and Intel Macs (macOS 15 or later). Unzip, move Vassy to Applications and open it. Installed copies of 1.1.0 and later update themselves."
# GitHub needs a moment before a new file is served; the feed must not point at a 404.
WANT="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
for i in {1..30}; do
  GOT="$(curl -sfL "$ASSET_URL" | shasum -a 256 | cut -d' ' -f1)"
  [[ "$GOT" == "$WANT" ]] && break
  sleep 10
done
[[ "$GOT" == "$WANT" ]] || { echo "The published file does not match the built one: $ASSET_URL" >&2; exit 1; }

cat > "$ROOT/site/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Vassy</title>
    <link>https://vassy.app</link>
    <item>
      <title>Vassy $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[$NOTES]]></description>
      <enclosure url="$ASSET_URL" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
xmllint --noout "$ROOT/site/appcast.xml"
# Versions before 1.1 only read version.json and show a link to the download.
print -r -- "{\"version\": \"$VERSION\"}" > "$ROOT/site/version.json"

# main only takes pull requests: put the feed on a branch and open one.
BRANCH="release-$VERSION"
git checkout -q -b "$BRANCH"
git add site/appcast.xml site/version.json
git commit -q -m "Publish Vassy $VERSION in the update feed"
git push -q -u origin "$BRANCH"
gh pr create --repo "$REPO" --title "Publish Vassy $VERSION in the update feed" \
  --body "Points appcast.xml and version.json at [Vassy $VERSION](https://github.com/$REPO/releases/tag/$TAG). Installed apps update once this is merged."
git checkout -q main

# Homebrew: point the cask in sukramb/homebrew-tap at this release (brew install --cask sukramb/tap/vassy).
TAP="$(mktemp -d)"
gh repo clone sukramb/homebrew-tap "$TAP" -- -q
sed -i '' -e "s/^  version \".*\"$/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"$/  sha256 \"$WANT\"/" "$TAP/Casks/vassy.rb"
grep -q "version \"$VERSION\"" "$TAP/Casks/vassy.rb" && grep -q "sha256 \"$WANT\"" "$TAP/Casks/vassy.rb" \
  || { echo "Could not update the Homebrew cask; edit sukramb/homebrew-tap by hand." >&2; exit 1; }
git -C "$TAP" commit -q -am "Update Vassy to $VERSION"
git -C "$TAP" push -q
rm -rf "$TAP"

echo "Released $TAG. Merge the pull request above to deliver it to installed apps."
