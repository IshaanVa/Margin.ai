# Notarizing Margin Anywhere

Notarization lets a copy of the app open on other Macs without the "cannot be verified" warning. It is only needed to share the app. The copy in `mac/build` works on this Mac without it.

Nothing here has been run. Every step needs your own Apple account, and you type the credentials yourself.

## What you need

1. **A paid Apple Developer Program membership** ($99 a year) at developer.apple.com/programs. The free account behind the current "Apple Development" certificate cannot notarize.
2. **A Developer ID Application certificate.** In Xcode, open Settings → Accounts, select the team, click Manage Certificates, then **+** → Developer ID Application. Check that it is installed:
   ```
   security find-identity -v -p codesigning | grep "Developer ID Application"
   ```
   The name looks like `Developer ID Application: Ishaan Vasudeva (TEAMID)`. The 10-character `TEAMID` appears in the brackets.
3. **An app-specific password** for notarytool. Create it at account.apple.com → Sign-In and Security → App-Specific Passwords. An App Store Connect API key also works.

## One-time setup

Store the credentials in your keychain under a profile name. The command prompts for the password, so it never appears in your shell history:

```
xcrun notarytool store-credentials margin-notary --apple-id YOUR_APPLE_ID --team-id TEAMID
```

## Each release

Run from `mac/`. Build into a separate `dist/` folder. **Leave `build/Margin Anywhere.app` alone.** Accessibility and Screen Recording grants are tied to that copy's signature. Re-signing it with Developer ID would make you approve both permissions again.

```
./build.sh
rm -rf dist && mkdir dist
ditto "build/Margin Anywhere.app" "dist/Margin Anywhere.app"

# 1. Sign with Developer ID, the hardened runtime and a secure timestamp.
codesign --force --options runtime --timestamp \
  --sign "Developer ID Application: Ishaan Vasudeva (TEAMID)" "dist/Margin Anywhere.app"
codesign --verify --strict --verbose=2 "dist/Margin Anywhere.app"

# 2. Zip and submit. --wait blocks until Apple answers, usually a few minutes.
ditto -c -k --keepParent "dist/Margin Anywhere.app" "dist/Margin Anywhere.zip"
xcrun notarytool submit "dist/Margin Anywhere.zip" --keychain-profile margin-notary --wait

# 3. Staple the ticket so the app verifies offline, then check it.
xcrun stapler staple "dist/Margin Anywhere.app"
xcrun stapler validate "dist/Margin Anywhere.app"
spctl --assess --type execute --verbose=4 "dist/Margin Anywhere.app"
# Expect: accepted, source=Notarized Developer ID

# 4. Re-zip the stapled app to share it.
rm "dist/Margin Anywhere.zip"
ditto -c -k --keepParent "dist/Margin Anywhere.app" "dist/Margin Anywhere.zip"
```

If the submission comes back **Invalid**, read the reason:

```
xcrun notarytool log SUBMISSION_ID --keychain-profile margin-notary
```

## Notes for this app

- **No entitlements file is needed.** The app is not sandboxed and does not use the microphone, camera, Apple Events or JIT. WebKit runs in its own processes. Accessibility, Screen Recording and posting ⌘C are granted by the person in System Settings, not by entitlements. If notarization ever reports a missing entitlement, add a `--entitlements` file with only that key.
- **Permissions on other Macs.** Each person approves Device Control and Data Access (Accessibility on macOS 26) and Screen & System Audio Recording for their own copy.
- **Launch at Login** uses `SMAppService.mainApp`. It works from a notarized copy in /Applications.
- **Version numbers.** `build.sh` sets the version (`0.2.0`) and a build number equal to the repository's commit count. Raise `version` in `build.sh` before a release you share. The About window and Settings show both.
- `build.sh` signs only with an Apple Development identity on purpose, so it can't overwrite the development copy with another identity. Keep Developer ID signing to the release steps above.
