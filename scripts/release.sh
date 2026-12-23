#!/bin/bash
# Builds, signs, notarizes and publishes to the central distribution repository. See docs/RELEASING.md.
#   scripts/release.sh 2.1.0 [--dry-run]
set -euo pipefail
cd "$(dirname "$0")/.."

repository=hwajin-me/fanner
distribution=hwajin-me/homebrew-tap
version="${1:-}"
# The keychain profile for notarytool. Create it once with:
#   xcrun notarytool store-credentials fanner --apple-id ID --team-id TEAM
# An older profile, from before the app was called Fanner, still works as a fallback.
notary_works() { xcrun notarytool history --keychain-profile "$1" ${NOTARY_KEYCHAIN:+--keychain "$NOTARY_KEYCHAIN"} > /dev/null 2>&1; }
if [[ -z ${NOTARY_PROFILE:-} ]]; then
    NOTARY_PROFILE=fanner
    notary_works "$NOTARY_PROFILE" || ! notary_works open-caffeine-notary || NOTARY_PROFILE=open-caffeine-notary
fi
export NOTARY_PROFILE

fail() { echo "Error: $*" >&2; exit 1; }
# Uses the login of `gh`, which also works on networks that block SSH.
git_github() { git -c credential.helper= -c credential.helper='!gh auth git-credential' "$@"; }

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $# -le 2 && ${2:---dry-run} == --dry-run ]] || fail 'Usage: scripts/release.sh MAJOR.MINOR.PATCH [--dry-run]'
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" ${NOTARY_KEYCHAIN:+--keychain "$NOTARY_KEYCHAIN"} > /dev/null \
    || fail "The notary profile $NOTARY_PROFILE does not work. Create it with: xcrun notarytool store-credentials fanner --apple-id ID --team-id TEAM"
if [[ ${2:-} != --dry-run ]]; then
    [[ -s ${NOTES_FILE:-} ]] || fail 'Set NOTES_FILE to the Fanner release notes.'
    [[ -z $(git status --porcelain) && $(git branch --show-current) == main ]] || fail 'Release from a clean main branch.'
    git_github fetch -q "https://github.com/$repository.git" main
    [[ $(git rev-list --count HEAD..FETCH_HEAD) == 0 ]] || fail 'Pull first: GitHub has newer commits.'
    ! gh release view "fanner-v$version" --repo "$distribution" > /dev/null 2>&1 || fail "v$version is already published."
fi

scripts/test.sh
config=Config/Version.xcconfig
current=$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3}' "$config")
[[ $current =~ ^[0-9]+$ ]] || fail 'Invalid Xcode build number.'
build=$((current + 1))
VERSION="$version" BUILD_NUMBER="$build" scripts/notarize.sh

contents="Fanner.app/Contents"
[[ $(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist") == "$version" ]] || fail 'Unexpected app version.'
[[ $(plutil -extract CFBundleVersion raw "$contents/Info.plist") == "$build" ]] || fail 'Unexpected build number.'
[[ -s "$contents/Resources/AppIcon.icns" ]] || fail 'Missing app icon.'
for language in en fr de es ko zh-Hans; do
    [[ -s "$contents/Resources/$language.lproj/Localizable.strings" ]] || fail "Missing localization: $language"
done
for executable in Fanner smc-helper; do
    architectures=" $(lipo -archs "$contents/MacOS/$executable") "
    [[ $architectures == *" arm64 "* && $architectures == *" x86_64 "* ]] || fail "Incomplete universal binary: $executable"
done

if [[ ${2:-} == --dry-run ]]; then
    echo "Fanner.dmg is ready. Nothing was published."
    exit 0
fi

sed -i '' -E "s/^MARKETING_VERSION = .*/MARKETING_VERSION = $version/; s/^CURRENT_PROJECT_VERSION = .*/CURRENT_PROJECT_VERSION = $build/" "$config"
git commit -m "Release $version" -- "$config"
git_github push --atomic "https://github.com/$repository.git" main "HEAD:refs/tags/v$version"
gh release create "fanner-v$version" Fanner.dmg --repo "$distribution" --title "Fanner $version" --latest=false --notes-file "${NOTES_FILE:?Set NOTES_FILE to the Fanner release notes}"

if [[ ${LEGACY_BRIDGE:-0} == 1 ]]; then
    gh release create "v$version" Fanner.dmg --repo "$repository" --title "Fanner $version" --verify-tag --notes-file "$NOTES_FILE"
fi
