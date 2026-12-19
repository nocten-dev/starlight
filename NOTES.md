# starlight development notes

## architecture and technical decisions

- **moonlight-common-c bridge without openssl/expat**: `ThirdParty/moonlight-common-c` (with `enet` and `nanors` submodules) is compiled as an isolated static library target (`MoonlightCommonC`) in `project.yml` so upstream C warnings are silenced without weakening warnings on Starlight's own code. Instead of bundling OpenSSL/MbedTLS and expat for iOS, `Starlight/Bridge/ApplePlatformCrypto.c` and `Starlight/Bridge/AppleCryptoBridge.swift` implement `PlatformCrypto.h` directly on Apple's `CommonCrypto` (AES-CBC), `CryptoKit` (AES-GCM with the 512-bit replay protection window), `SecRandomCopyBytes`, and `memset_s`, while pairing runs natively in Swift (`PairingCrypto`, `ClientIdentityStore`, `PairingService`).
- **keychain client identity and mTLS**: `ClientIdentityStore` generates an RSA-2048 keypair in the iOS Keychain, constructs a DER-encoded self-signed X.509 v3 certificate (`CN=NVIDIA GameStream Client`) in pure Swift, stores the certificate and persistent 16-hex-character `uniqueId` in Keychain, and retrieves the paired `SecIdentity` for mutual TLS over port 47984 (`HostTLSDelegate`) with server certificate pinning.
- **hardware video decode, hdr, and av1**: `VideoDecoder` uses VideoToolbox (`VTDecompressionSession`) feeding `AVSampleBufferDisplayLayer` via the iOS 27 `AVSampleBufferRenderSynchronizer` + `AVSampleBufferVideoRenderer.Receiver` (`CMReadySampleBuffer`) API. `AV1BitstreamParser` parses AV1 `OBU_SEQUENCE_HEADER` frames and builds ISO BMFF `av1C` codec configuration boxes in pure Swift without FFmpeg. `VideoCodecNegotiator` requests `VIDEO_FORMAT_H265_MAIN10` and `VIDEO_FORMAT_AV1_MAIN10` only when HDR is enabled and the display reports EDR headroom, and falls back to SDR cleanly otherwise. Mid-stream `setHdrMode` callbacks read `LiGetHdrMetadata`, pack big-endian SMPTE ST 2086 mastering display color volume (GBR order) and content light level info, tag pixel buffers as BT.2020 PQ, toggle `preferredDynamicRange = .high` / `.standard`, and request an IDR frame.
- **surround audio and non-fatal audio fallback**: `AudioPipeline` decodes stereo, 5.1, and 7.1 Opus streams using `AudioConverterRef` (`kAudioFormatOpus` with RFC 7845 `OpusHead` channel mapping family 0/1 decompression magic cookies) feeding `AVAudioEngine` (`connectNode` / `playAudio`). `AudioPipeline.initialize` always returns `0` to `moonlight-common-c` so an `AVAudioSession`, decoder, or engine failure (another app holding audio, active call, Bluetooth route switch) degrades cleanly to muted streaming with a compact retry notice instead of aborting the connection with error `-1`. Session interruptions use the iOS 27 `AVAudioSession.didBecomeInactiveNotification` and `resumptionRecommendationNotification` APIs.
- **full input parity**: `GameControllerInput` handles multi-controller slots (or combined slot 0), A/B & X/Y swap, dual-motor and trigger rumble, gyro/accelerometer motion reporting, DualSense touchpad events, RGB LED color, battery state reporting, and the `L1+R1+Start+Select` disconnect combo. `HardwareKeyboardMouseInput` handles `GCKeyboard` Win32 VK translation and `GCMouse` relative movement, buttons, and high-res scrolling with `prefersPointerLocked = true`. `SoftwareKeyboardBridge` provides an on-demand software keyboard, `TouchMouseInputView` provides both relative trackpad and direct touchscreen modes plus left-edge swipe disconnect, and `OnScreenControlsView` provides `off` / `auto` / `simple` / `full` virtual gamepads.
- **ios 27.3 deployment target**: `project.yml` targets iOS 27.3 directly with no `#available` checks or older-iOS fallbacks, using `ReservedRegion` (`.division` and `.occlusion`), Liquid Glass (`glassEffect`, `GlassEffectContainer`), and iOS 27 AVFoundation/AVFAudio APIs directly.

## apple human interface guidelines and xcode guides applied

- **Designing for iPhone Duo** (`designing-for-iphone-duo.json`) and **Preparing your app for iPhone Duo** (`preparing-your-app-for-iphone-duo.json`):
  - Root `NavigationSplitView` adapts between compact outer display (single pane) and regular inner display (hosts sidebar + app library detail side-by-side) with state held in `AppModel` above the split view so folding/unfolding preserves selection and open sheets.
  - Every toolbar action provides both a title and an SF Symbol (`Label`) inside `ToolbarItemGroup` so iPhone Duo automatically renders vertical side bars on the outer display and inner detail view.
  - App library uses even column counts (`2` compact, `4` regular) so tiles split cleanly across the hinge without straddling the center fold.
  - `ReservedRegionLayout` queries `GeometryProxy.reservedRegions(kind: .division)` and `.occlusion` to keep floating stream HUD controls, audio-muted notices, on-screen controls, and status cards clear of the hinge and cameras.
  - `VideoDisplayView` defaults to `.fill` (`.resizeAspectFill`) so the game stream fills the screen in every pose rather than letterboxing, with scene-based resolution calculation via `onGeometryChange` instead of fixed screen constants.
- **Materials & Liquid Glass** (`SwiftUI-Implementing-Liquid-Glass-Design.md`):
  - Standard SwiftUI `NavigationSplitView`, `List`, `Form`, sheets, and toolbars adopt Liquid Glass automatically without opaque custom bar backgrounds.
  - Custom floating in-stream controls (Stream Controls trigger, stats pill, audio-muted notice, connection warnings) use `GlassEffectContainer` and `.glassEffect(.regular.interactive(), in: .capsule)`, falling back to solid semantic surfaces when `accessibilityReduceTransparency` is enabled.
- **Toolbars & Search** (`SwiftUI-New-Toolbar-Features.md`):
  - `HostDetailView` uses `.navigationSubtitle(...)`, `.searchable(...)`, and `.searchToolbarBehavior(.minimize)` for compact search on iPhone and Duo.
- **Lists, Forms, Settings, Modality, Sheets, Empty States, Alerts**:
  - Stock `Form`, `Picker`, `Toggle`, `Slider`, `Stepper`, `ContentUnavailableView`, `.swipeActions`, `.contextMenu`, `.confirmationDialog`, and `.sheet` throughout.
- **Playing Haptics / Sensory Feedback**:
  - `.sensoryFeedback(.success / .error)` used strictly for meaningful state outcomes (pairing completion/failure and invalid add-host submission).
- **Games**:
  - `StreamView` locks to landscape, hides status bar and persistent system overlays, defers home indicator and all screen-edge gestures (`StreamChromeViewController`), and keeps the in-stream menu compact and out of the way.
- **Typography, Color & Accessibility**:
  - Dynamic Type text styles throughout (no fixed point sizes), semantic system colors, one cohesive `AccentColor` (light, dark, and high-contrast variants), VoiceOver labels/hints/values on every control, `ViewThatFits` for AX sizes, and `accessibilityReduceMotion` / `accessibilityReduceTransparency` respected.
- **App Icons**:
  - Original layered Icon Composer bundle (`Starlight/Resources/AppIcon.icon`) with multi-layer SVG starlight beacon, `glass: true` foreground layer, and explicit light, dark, and tinted `fill-specializations`.

## limitations and items not testable in simulator

- **real hardware & lan streaming**: per rules, no LAN (`10.x`) host was contacted. HTTP/HTTPS networking and the 5-stage pairing handshake were verified against a local mock host and a real `127.0.0.1` loopback HTTP server in unit tests.
- **physical iphone duo hardware**: layouts, displays (`--display=1` outer and `--display=3` inner), and hinge angles (`0`, `2π/3`, `π` radians) were verified on the iPhone Duo (iOS 27.3) simulator, not physical hardware (recorded in `BETA.md`).
- **hdr edr output & hardware av1 decode in simulator**: iOS Simulator reports `potentialEDRHeadroom == 1.0`, so live EDR display rendering and hardware AV1/HEVC bitstream decoding require on-device testing (codec/HDR negotiation, SMPTE ST 2086 metadata packing, and AV1 `av1C` parsing are covered by unit tests).
- **xcode mcp tools**: the `xcode` MCP server tools were not exposed in this CLI session, so all builds, tests, and simulator captures ran through `xcodegen`, `xcodebuild`, and `xcrun simctl`.

## denied or blocked commands

- No commands were denied by the user.
- Standard sandbox execution failed at shell launch on this Nix system (`sandbox-exec: execvp() of '/run/current-system/sw/bin/zsh' failed: Operation not permitted`), so shell commands ran outside the sandbox.
- During the owner's in-place Xcode 27.0 -> 27.3 upgrade, one simulator build temporarily failed with `CoreSimulator is out of date (1171.7.0 < 1215.3.0)`; once the upgrade finished, all builds, tests, archives, and simulator screenshots succeeded cleanly.

## verification evidence

- **project generation & simulator build (zero warnings in starlight code)**:
  - `xcodegen generate` -> `Created project at /Users/admin/projects/starlight/Starlight.xcodeproj`
  - `xcodebuild -scheme Starlight -destination 'platform=iOS Simulator,name=iPhone Duo,OS=27.3' -derivedDataPath build/DerivedData build` -> `** BUILD SUCCEEDED **` with zero warnings in Starlight's own code.
- **unit and ui tests**:
  - `xcodebuild -scheme Starlight -destination 'platform=iOS Simulator,name=iPhone Duo,OS=27.3' -derivedDataPath build/DerivedData test` -> `StarlightTests` (37/37 passed: XML parsing, pairing crypto fixed test vectors + Keychain identity + local mock/loopback host, settings/hidden apps/bitrate persistence, codec/HDR negotiation + SMPTE ST 2086 metadata + AV1 OBU/`av1C` + WoL + OpusHead + network test, audio-failure fallback & recovery, ApplePlatformCrypto AES-CBC/AES-GCM/replay protection) and `StarlightUITests` (`DuoHingeUITests` passed across 0°, 120°, 180° hinge angles on all 5 screens).
- **unsigned generic ios device archive**:
  - `xcodebuild -scheme Starlight -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData -archivePath build/Starlight.xcarchive archive CODE_SIGNING_ALLOWED=NO` -> `** ARCHIVE SUCCEEDED **` with zero warnings in Starlight's own code.
- **simulator screenshots (`docs/screens/`)**:
  - iPhone Duo outer display (`--display=1`, 1398×2034): `duo-outer-host-list.png`, `duo-outer-add-host.png`, `duo-outer-settings.png`, `duo-outer-pairing-pin.png`
  - iPhone Duo inner display (`--display=3`, 2007×2853): `duo-inner-host-list.png`, `duo-inner-host-detail.png`, `duo-inner-add-host.png`, `duo-inner-settings.png`, `duo-inner-pairing-pin.png`
  - Regular iPhone (`iPhone 18 Pro`, iOS 27.3): `iphone-host-list.png`, `iphone-add-host.png`, `iphone-settings.png`, `iphone-pairing-pin.png`
  - Additional visual verification performed in Dark Mode and `extra-extra-extra-large` Dynamic Type (all visually inspected with zero clipping or overlap).
