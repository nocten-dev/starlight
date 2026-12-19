# starlight

a native swiftui ios client for streaming pc games from sunshine, moonshine, and other gamestream/moonlight hosts. built for ios 27 and iphone duo first, regular iphones and ipads second.

## building

requires xcode 27.3 (ios 27.3 sdk) and xcodegen (`/opt/homebrew/bin/xcodegen`).

```sh
git submodule update --init --recursive
xcodegen generate
```

build for the iphone duo simulator:

```sh
xcodebuild -scheme Starlight \
  -destination 'platform=iOS Simulator,name=iPhone Duo,OS=27.3' \
  -derivedDataPath build/DerivedData \
  build
```

run unit and iphone duo hinge ui tests:

```sh
xcodebuild -scheme Starlight \
  -destination 'platform=iOS Simulator,name=iPhone Duo,OS=27.3' \
  -derivedDataPath build/DerivedData \
  test
```

archive an unsigned build for sideloading on a device:

```sh
xcodebuild -scheme Starlight \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  -archivePath build/Starlight.xcarchive \
  archive CODE_SIGNING_ALLOWED=NO
```

## license

gpl-3.0, matching `moonlight-common-c`. see [LICENSE](LICENSE).
