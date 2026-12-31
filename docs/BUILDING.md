# Building Cliptern

To install the public release, follow the [installation guide](../README.md#install). These instructions are for people who want to build from source or update an existing personally signed copy.

## Get the source

Use a Mac with Xcode 27.3 or later. For a new checkout, run

```sh
git clone https://github.com/iwitaly/Cliptern.git
cd Cliptern
```

The standalone repository uses `main`. If your checkout comes from the [archived fork](https://github.com/iwitaly/Cliptern-archive), keep it for any local changes and clone the standalone project into a separate source directory. The installer will still update your existing app in place.

Open `Cliptern.xcodeproj` and select the **Cliptern** scheme. The app target and Swift module are both named `Cliptern`. The test targets are `ClipternTests` and `ClipternUITests`.

Cliptern retains its existing bundle identifier so updates keep your local history and preferences. Reusing the same signing identity helps macOS recognize the update and retain your permissions.

## Sign and update in place

Create an **Apple Development** certificate in Xcode if you don't already have one. To check which certificate the installer will use, run this command from the repository root. It does not sign, build or launch anything.

```sh
./build-local.sh --check-signing
```

For the first signed build, the installer can select a single valid Apple Development certificate automatically. If you have several, run `security find-identity -v -p codesigning` and put the **40-character fingerprint** of the one you want in `Signing.local` in the installation directory. For a new installation, create `~/Downloads/Cliptern/` first. This local file is ignored by Git. Keep your private key in Keychain.

To build and install, run the following command.

```sh
./build-local.sh
```

For a fresh install, the script places the app at `~/Downloads/Cliptern/Cliptern.app`. It detects earlier local installations and updates them in their existing directory. After launch, it checks that exactly one instance is running from the installation path. The first switch from ad hoc signing may prompt you to grant paste access again.

Later builds reuse the installed app's signing certificate. Before quitting the running app, the installer verifies that the update satisfies the previous version's [designated requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). If the certificate is missing, the installer stops without falling back to ad hoc signing. To try a renewed certificate, run `CLIPTERN_SIGNING_IDENTITY="<fingerprint>" ./build-local.sh` with its actual fingerprint. The update must still pass the same verification.

## Test keyboard shortcuts

Run the isolated shortcut and formatting tests without starting the app.

```sh
test_dir="$(mktemp -d)"
swiftc Cliptern/ShelfCommands.swift Tests/ShelfCommandsTests.swift -o "$test_dir/test-shelf"
"$test_dir/test-shelf"
```

## Package a disk image

Run `./scripts/package-dmg.sh` or start [Test and package Cliptern](../.github/workflows/package.yml) manually in GitHub Actions. The script builds a universal app without using your personal signing identity, creates the disk image, verifies the mounted app and writes a SHA-256 file alongside it in `artifacts/`.

## Publish a signed update

The public configuration uses Sparkle 2, the installer and downloader XPC services, and a signed appcast bound to Cliptern's bundle identifier. Debug builds and the personal installer use the local channel. They never start Sparkle. The application itself has no outgoing network entitlement.

1. Increase both the version and the integer build number for each release. Keep the bundle identifier and Sparkle public key stable.
2. Build the universal DMG. For a Developer ID release, set `CLIPTERN_DEVELOPER_IDENTITY` to the Developer ID Application certificate fingerprint and `CLIPTERN_NOTARY_PROFILE` to the notarytool Keychain profile before packaging. The default public package is ad hoc signed and has no Apple notarization.
3. On the signing Mac, verify the mounted image and use the app inside that image with the final DMG. Set `SPARKLE_BIN` to the official Sparkle distribution's `bin` folder. The signing script looks up the Keychain account `io.iwitaly.Cliptern` by default. For a protected key file outside the checkout, set `CLIPTERN_SPARKLE_KEY_FILE` to the file path. Keep a secure backup of the key. Losing it breaks the update chain.
4. Run `scripts/sign-update.sh /Volumes/Cliptern/Cliptern.app artifacts/Cliptern-X.Y.Z.dmg` with the actual version. The script checks the signature with the public key embedded in the app, signs the feed and verifies it.
5. Upload the exact DMG and SHA-256 file to GitHub Releases at tag `vX.Y.Z`. Verify the public download against the checksum before publishing the generated `appcast.xml` at the root of the `updates` branch. Copy it byte for byte. Editing signed XML breaks the signature.
6. Compare the [live feed](https://raw.githubusercontent.com/iwitaly/Cliptern/updates/appcast.xml) with the local file. Test with an older public build and update the Homebrew cask checksum and version.

Only the public verification key belongs in the repository. Keep the private signing key and any notarization credentials off public build runners.
