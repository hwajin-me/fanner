# Fanner releases

Distribute the full macOS app through GitHub Releases and Homebrew only. Do not upload Fanner to TestFlight.

1. Run `scripts/test.sh` and verify the version in `Config/Version.xcconfig`. It also runs the coverage gate, which fails when tests cover less of the fan logic than `scripts/coverage-threshold.json` records. After adding tests, record the new level with `python3 -I scripts/coverage-gate.py .build/test.xcresult --record`.
2. Use `./build.sh` for local packaging. For distribution, configure Developer ID signing and a notarytool keychain profile. The default profile is `fanner`; create it with `xcrun notarytool store-credentials fanner --apple-id ID --team-id TEAM`, or set `NOTARY_PROFILE`. Run `scripts/release.sh VERSION --dry-run` to verify the notarized app and DMG without publishing.
3. From a clean main branch, `NOTES_FILE=release-notes.md scripts/release.sh VERSION` increments the build, commits the version, pushes main and the tag, and publishes Fanner.dmg to `hwajin-me/homebrew-tap`. Its release workflow updates Homebrew and the app update feed.
4. Check the cask SHA-256 against the published DMG and verify installation using the [Homebrew instructions](../README.md#install-and-update).

## Test on a Mac

Check the menu bar, sensor readings, helper authorization, manual control and return to automatic mode. Verify updates, location and iCloud sync separately. Keep personal data out of [reports](../SECURITY.md).
