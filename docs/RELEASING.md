# Releasing A.D.A

TestFlight and App Store Connect builds of A.D.A (Autonomous Displayed Agent) from Jack's MacBook. The upload uses a shared App Store Connect API key, so Xcode does not need a signed-in Apple ID.

The on-device name is A.D.A. Archive the existing Xcode project and scheme, which stay `COGOS`. The bundle identifier stays `com.jackhu.cogos`. `ci_scripts` and Xcode Cloud workflow names stay `COGOS`.

The App Store Connect listing name is metadata on the existing app record. This repo only changes the name installed on the phone (`CFBundleDisplayName`).

## API key

A shared App Store Connect Team API Key with the Admin role (Team ID `GQNYY47R5M`) is configured at `~/.appstoreconnect/config.env`. That file defines:

- `ASC_TEAM_ID`
- `ASC_KEY_ID`
- `ASC_ISSUER_ID`
- `ASC_KEY_PATH`

The private key is `~/.appstoreconnect/private_keys/AuthKey_K4X55Z276B.p8` and must stay mode `600` (`chmod 600`).

Never commit, log, or print the `.p8` contents. Do not `cat`, `echo`, or paste the key. `*.p8` and `.appstoreconnect/` are in `.gitignore`. Do not copy the key into the repo.

## 1. Load the key environment

From the repo root:

```bash
source ~/.appstoreconnect/config.env
```

Confirm the key file is present without printing it:

```bash
test -f "$ASC_KEY_PATH" && stat -f "%Sp %N" "$ASC_KEY_PATH"
```

`stat` prints the mode and path only. The mode should be `-rw-------`.

## 2. Archive and upload

Pass these flags to both `xcodebuild archive` and `xcodebuild -exportArchive`:

```text
-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
```

plus `DEVELOPMENT_TEAM="$ASC_TEAM_ID"` and `CODE_SIGN_STYLE=Automatic`.

[`ExportOptions.plist`](../ExportOptions.plist) sets `signingStyle` to `automatic`, `teamID` to `GQNYY47R5M`, `method` to `app-store-connect`, and `destination` to `upload`. Because `destination` is `upload`, `-exportArchive` sends the build to App Store Connect.

Use the shared `COGOS` scheme. Its Archive pre-action enables SwiftAgent macros; leave that pre-action in place.

```bash
source ~/.appstoreconnect/config.env

xcodebuild archive \
  -project COGOS.xcodeproj \
  -scheme COGOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$PWD/build/COGOS.xcarchive" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  DEVELOPMENT_TEAM="$ASC_TEAM_ID" \
  CODE_SIGN_STYLE=Automatic

xcodebuild -exportArchive \
  -archivePath "$PWD/build/COGOS.xcarchive" \
  -exportPath "$PWD/build/export" \
  -exportOptionsPlist "$PWD/ExportOptions.plist" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  DEVELOPMENT_TEAM="$ASC_TEAM_ID" \
  CODE_SIGN_STYLE=Automatic
```

Do not commit `build/`. After processing, the build shows up under TestFlight for `com.jackhu.cogos`.

## `xcrun altool` or the App Store Connect REST API

Use the same `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `ASC_KEY_PATH`. Do not print the key.

`xcrun altool` looks up `AuthKey_<ASC_KEY_ID>.p8` in `~/.appstoreconnect/private_keys`, which is where `$ASC_KEY_PATH` already points. Upload a local IPA with:

```bash
source ~/.appstoreconnect/config.env

xcrun altool --upload-app \
  --file "$PWD/build/export/COGOS.ipa" \
  --type ios \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID"
```

With `destination` set to `upload`, the export step above already uploads, so this `altool` command is the fallback when you have an IPA on disk.

For an App Store Connect REST call, sign an ES256 JWT with the file at `$ASC_KEY_PATH`. Set the JWT header `kid` to `$ASC_KEY_ID` and the `iss` claim to `$ASC_ISSUER_ID`, with audience `appstoreconnect-v1`. Pass that token as the bearer token. Read the key only inside the signing process. Do not write it to a log, the repo, or the terminal.
