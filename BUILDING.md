# Build R. Eto 1.17 (16) for iOS

Start in the root of the [extracted source](https://github.com/tjd-dev/r-eto/archive/refs/tags/v1.17-16.tar.gz) on an Apple Silicon Mac. Use Xcode 27 with the iOS SDK and Metal toolchain. The app uses iOS 27 APIs for direct Claude authentication. Earlier systems can use a separate provider. Apple App Attest requires a supported physical device with matching registration.

## Prepare the tools

Install Homebrew and Python 3. From the source directory, run

```sh
xcodebuild -downloadComponent MetalToolchain
brew install ninja llvm libarchive pkg-config go
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install meson
export PATH="$(brew --prefix llvm)/bin:$PATH"
xcrun -sdk iphoneos metal --version
```

## Build the dependencies

The archive includes iSH, libapps and libarchive at the revisions in [BUILD-16.txt](BUILD-16.txt). The release script checks for them locally. No Git submodule initialization is required. Keep the order below so FFmpeg finds LAME. The scripts need network access for dependency downloads.

```sh
./deps/build_lame.sh
./deps/build_ffmpeg.sh
./deps/build_ish.sh
./deps/prepare_alpine_rootfs.sh
./deps/build_rclone_ios.sh
```

For an Apple Silicon simulator, also run the following commands before building the app.

```sh
./deps/build_lame.sh --simulator
./deps/build_ffmpeg.sh --simulator
./deps/build_ish.sh --simulator
```

## Compile the app

Use the checked-in Xcode workspace package pins and the included configuration files. The build phases generate the Swift files in `src/ios/Generated`. For an unsigned device build, run

```sh
xcodebuild -project src/ios/Minis.xcodeproj -scheme Minis \
  -configuration Release -destination 'generic/platform=iOS' \
  -onlyUsePackageVersionsFromResolvedFile \
  CURRENT_PROJECT_VERSION=16 CODE_SIGNING_ALLOWED=NO build
```

To install your own build, open `src/ios/Minis.xcodeproj`, select Minis, and configure your own development team, unique bundle identifiers, app groups, capabilities and entitlements for the app and extensions. Review `fork.conf`, `src/ios/Configs`, [connected apps](docs/connected-apps.md) and the [Claude integration](src/ios/Vendor/ClaudeAppAttest/README.md). Register your own service identifiers for features you enable. A separately signed app does not inherit access to R. Eto services. Keep private keys out of the project and app bundle.
