# native mac app plan

patrick's call (12-20-2026): build the mac version as a native macOS app rather than Mac Catalyst. the first mac release goes through TestFlight, with direct distribution (Developer ID and notarization) planned later too.

this plan covers the shared local Swift package split, the native macOS target and its AppKit pieces, the xcodegen and App Store Connect setup, what happens to the Catalyst commits on `agy-platforms`, the implementation order, and open questions.

## 1. shared local swift package (`Packages/StarlightCore`)

put shared non-UI code in a local Swift package at `Packages/StarlightCore` with two targets:

- `CMoonlightCommon`: C target holding `ThirdParty/moonlight-common-c` (`src`, `enet`, `nanors` with the same `HAS_*` and `NDEBUG` defines currently in `project.yml`) plus `ApplePlatformCrypto.c` and a public umbrella header `include/CMoonlightCommon.h` (replacing `Starlight-Bridging-Header.h`).
- `StarlightCore`: Swift 6 target depending on `CMoonlightCommon`. exposes the session, pairing, discovery, HTTP client, video decoder, audio pipeline, controller input, models and shared policies as `public` types for both `Starlight` (iOS/iPadOS) and `StarlightMac` (macOS).

one link detail to handle in `CMoonlightCommon`: `ApplePlatformCrypto.c` currently calls `extern bool starlight_aes_gcm_encrypt` and `starlight_aes_gcm_decrypt`, which live in Swift (`AppleCryptoBridge.swift`) via `@_cdecl`. registering those two functions through a C callback setter at startup (the same pattern `starlight_set_log_bridge` already uses) avoids undefined-symbol errors if `CMoonlightCommon` is ever linked dynamically or used in SwiftUI previews and package tests.

### file-by-file classification of `Starlight/`

every code file (55 total) and resource in `Starlight/`:

#### shared (22 code files, move to `StarlightCore` / `CMoonlightCommon` directly)

- `Starlight/Bridge/AppleCryptoBridge.swift`: CryptoKit AES-GCM implementation, zero UIKit.
- `Starlight/Bridge/ApplePlatformCrypto.c`: CommonCrypto and `SecRandomCopyBytes` bridge, moves into `CMoonlightCommon`.
- `Starlight/Input/GameControllerInput.swift`: `GameController` and `CoreHaptics` controller input, rumble, motion, touchpad, LED and battery; both frameworks are native on macOS.
- `Starlight/Input/HardwareKeyboardMouseInput.swift`: `GCKeyboard` and `GCMouse` forwarding, zero UIKit (stays available on iPad and as a secondary path on macOS alongside AppKit capture).
- `Starlight/Input/OnScreenGamepad.swift`: pure `Foundation` virtual gamepad state owned by `MoonlightSession`; keeping it in `StarlightCore` avoids splitting `MoonlightSession`.
- `Starlight/Media/AV1BitstreamParser.swift`: `CoreMedia` and `Foundation` AV1 OBU parser.
- `Starlight/Media/VideoCodecNegotiator.swift`: `VideoToolbox` and `CoreMedia` hardware decode probing.
- `Starlight/Media/VideoDecoder.swift`: `VideoToolbox`, `CoreVideo` and `AVFoundation` (`AVSampleBufferDisplayLayer`, `AVSampleBufferRenderSynchronizer`, `preferredDynamicRange`) decoder and HDR metadata packer, zero UIKit.
- `Starlight/Models/Host.swift`: pure `Foundation` host model.
- `Starlight/Models/StreamApp.swift`: pure `Foundation` app model.
- `Starlight/Models/StreamError.swift`: pure `Foundation` error types.
- `Starlight/Models/StreamSettings.swift`: `Foundation` and `CoreGraphics` settings, resolution presets, bitrate scaling and `VideoProfile`.
- `Starlight/Models/StreamStats.swift`: pure `Foundation` stats model.
- `Starlight/Networking/HostDiscovery.swift`: `Network`, `dnssd` and `Observation` Bonjour discovery.
- `Starlight/Networking/HostHTTPClient.swift`: `Network`, `Security`, `CoreGraphics` and `GameController` HTTP/HTTPS client and box art downloader.
- `Starlight/Networking/HostXMLParser.swift`: pure `Foundation` XML parser.
- `Starlight/Networking/NetworkTester.swift`: pure `Foundation` port reachability check.
- `Starlight/Networking/PairingCrypto.swift`: `CommonCrypto`, `CryptoKit` and `Security` pairing crypto.
- `Starlight/Networking/PairingService.swift`: pure `Foundation` pairing state machine.
- `Starlight/Networking/StreamNetworkPolicy.swift`: `Foundation` and `Network` VPN and remote detection.
- `Starlight/Networking/WakeOnLAN.swift`: `Darwin` and `Foundation` UDP magic packet sender.
- `Starlight/Views/HostRailPolicy.swift`: pure `Foundation` contextual action policy for host list and host detail toolbars.

#### needs a split (9 code files)

- `Starlight/App/AppModel.swift`: all host, discovery, pairing and settings state is shared, and `UIKit` is imported only for `boxArtByKey: [String: UIImage]` and `BoxArtCache`. store raw `Data` (or `CGImage`) in `StarlightCore`, and decode to `UIImage` or `NSImage` in each app target.
- `Starlight/Bridge/MoonlightSession.swift`: session lifecycle is shared, and `UIKit` is imported only for `UIApplication.shared.beginBackgroundTask` when stopping a stream. inject a small `BackgroundTaskRunner` closure (iOS calls `beginBackgroundTask`, macOS uses a no-op or `ProcessInfo.beginActivity`) and move `MoonlightSession` into `StarlightCore`.
- `Starlight/Networking/PairingAttemptController.swift`: pairing attempt state is shared, and `UIKit` is imported only for `UIApplication.shared.beginBackgroundTask`. reuse the same `BackgroundTaskRunner` hook and move it into `StarlightCore`.
- `Starlight/Networking/ClientIdentity.swift`: `Security` Keychain APIs exist on macOS, but `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` requires `kSecUseDataProtectionKeychain: true` on macOS (per `SecItem.h`) so sandboxed apps use the Data Protection Keychain rather than the legacy file-based login keychain. move to `StarlightCore` with a `#if os(macOS)` helper for keychain query attributes.
- `Starlight/Media/AudioPipeline.swift`: Opus/PCM decode and `AudioQueue` (`AudioToolbox`) playback work on both platforms, while `AVAudioSession` activation, interruption notifications and route-change handling are iOS-only. split out an audio session adapter: iOS keeps `AVAudioSession` and the muted fallback banner, and macOS watches `kAudioHardwarePropertyDefaultOutputDevice` via `AudioObjectAddPropertyListenerBlock` and runs `AudioQueue` directly.
- `Starlight/Models/StreamSceneMetrics.swift`: `StreamScreen`, `StreamScreenSizes` and `StreamSceneMetrics` (`CoreGraphics`, `Codable`) are referenced by `AppModel`, while two convenience initializers import `SwiftUI` (`EdgeInsets`) and `railWidthPixels` reads `StreamRailMetrics.width`. move the pure `CoreGraphics` data model to `StarlightCore` and keep the `EdgeInsets` initializers in an iOS extension (wait until job 6 on `main` finishes editing this file).
- `Starlight/Views/StreamSideRailView.swift`: mixes shared logic (`StreamRailMetrics`, `StreamRailButton`, `StreamRailDisplayState`, `StreamRailPolicy`, and `SpecialKeyShortcut` calling `LiSendKeyboardEvent`) with the iOS SwiftUI rail view (`Color(.secondarySystemBackground)`, `Color(.separator)`). move `SpecialKeyShortcut` (and `StreamRailMetrics`) into `StarlightCore` so macOS reuses the exact same `Esc`, `Win`, `Alt+Tab`, `Ctrl+Alt+Del` and `F1` through `F12` keystrokes in its menu bar; keep `StreamSideRailView` in the iOS target.
- `Starlight/Media/VideoDisplayView.swift`: `AVSampleBufferDisplayLayer` and `AVLayerVideoGravity` mapping are shared, while `SampleBufferHostView` and `VideoDisplayView` (`UIViewRepresentable`, `UIColor`) are iOS-only. keep the UIKit wrapper in iOS and add a thin `NSViewRepresentable` wrapper in `StarlightMac`.
- `Starlight/Bridge/Starlight-Bridging-Header.h`: replaced by the `CMoonlightCommon` umbrella header (`include/CMoonlightCommon.h`) and modulemap once the iOS target imports `StarlightCore`.

#### ios-only (24 code files, stay in the iOS app target)

- `Starlight/App/StarlightApp.swift`: iOS `@main` app, `UIApplicationDelegateAdaptor`, `UIScreen` capability observer, `StreamFullScreenPresenter` and iOS debug screenshot hook.
- `Starlight/App/OrientationManager.swift`: `StarlightAppDelegate`, `StreamOrientationPolicy`, `StreamHostingController` (`prefersStatusBarHidden`, `prefersPointerLocked`, `preferredScreenEdgesDeferringSystemGestures`) and `StreamFullScreenPresenter`.
- `Starlight/Input/LeftEdgeSwipeZone.swift`: UIKit edge-pan disconnect gesture.
- `Starlight/Input/SceneOrientationProbe.swift`: UIKit `UIWindowScene.effectiveGeometry` orientation observer for the outer screen rail bar.
- `Starlight/Input/SoftwareKeyboardBridge.swift`: UIKit `UIKeyInput` software keyboard bridge.
- `Starlight/Input/TouchMouseInputView.swift`: UIKit `UITouch` trackpad and direct-touch surface.
- `Starlight/Views/AddHostSheet.swift`: iOS sheet using `.keyboardType`, `.textInputAutocapitalization` and `.navigationBarTitleDisplayMode`.
- `Starlight/Views/HostDetailView.swift`: iOS grid using `UIImage`, `Color(.separator)`, `.topBarTrailing` and `.refreshable`.
- `Starlight/Views/HostListView.swift`: iOS list using `.topBarLeading`, `.topBarTrailing` and `.refreshable`.
- `Starlight/Views/PairingSheet.swift`: iOS sheet using `.navigationBarTitleDisplayMode` and `Color(.separator)`.
- `Starlight/Views/SettingsView.swift`: iOS form with Duo outer/inner screen groups, touch pickers and `.navigationBarTitleDisplayMode`.
- `Starlight/Views/StreamOverlayView.swift`: iOS HUD using `ReservedRegionInsets`, `Color(.systemBackground)` and `Color(.separator)`.
- `Starlight/Views/StreamView.swift`: iOS stream screen wiring `DeviceHinge`, Duo poses, touch deck, side rail and `UIApplication.shared.isIdleTimerDisabled`.
- `Starlight/Views/LibraryPoseContainer.swift`: iPhone Duo laptop-pose container (`DeviceHinge`).
- `Starlight/Views/ReservedRegionLayout.swift`: iPhone Duo `reservedRegions(kind: .division / .occlusion)`.
- `Starlight/Views/OnScreenControlsView.swift`: touch gamepad overlay.
- `Starlight/Views/StreamControlDeck.swift`: iPhone Duo lower-half gamepad and trackpad deck.
- `Starlight/Views/StreamControlsPolicy.swift`: iOS and Duo on-screen gamepad and rail visibility rules.
- `Starlight/Views/StreamPose.swift`: iPhone Duo pose resolver.
- `Starlight/Views/StreamPoseDemoView.swift`: iOS debug demo video card for pose UI tests.
- `Starlight/Views/StreamPoseFrames.swift`: iOS and Duo pose frame math.
- `Starlight/Views/StreamPoseInputs+SwiftUI.swift`: `DeviceHinge` and `reservedRegions` SwiftUI bridge.
- `Starlight/Views/StreamPoseLayouts.swift`: custom SwiftUI layouts for iOS and Duo poses.
- `Starlight/Views/StreamVideoScaling.swift`: Duo pose-to-scaling policy.

#### resources and plists

- `Starlight/Info.plist`: iOS-only; `StarlightMac` gets its own `StarlightMac/Info.plist`.
- `Starlight/Resources/AppIcon.icon` and `Starlight/Resources/Assets.xcassets`: shared by both app targets in `project.yml` (move to a shared `Resources/` folder or reference from both targets).

## 2. native mac target (`StarlightMac`)

SwiftUI app (`@main struct StarlightMacApp: App`) using native AppKit bridges (`NSViewRepresentable`, `NSWindowDelegate`, `NSEvent`, `NSCursor`, `NSScreen`) for the stream window and hardware input.

### mouse capture and release

- enter capture by calling `CGAssociateMouseAndMouseCursorPosition(false)` and `NSCursor.hide()` (paired strictly with `NSCursor.unhide()` and `CGAssociateMouseAndMouseCursorPosition(true)` on release). optionally warp once with `CGWarpMouseCursorPosition` to the window center before disassociating so the hidden cursor never sits on a window edge.
- read raw relative motion from `NSEvent.deltaX` and `NSEvent.deltaY`, button presses from left/right/other mouse down/up events, and scroll wheel motion from `NSEvent.scrollingDeltaX` and `NSEvent.scrollingDeltaY` (`hasPreciseScrollingDeltas` for trackpad vs notched wheel scaling), forwarded to `LiSendMouseMoveEvent`, `LiSendMouseButtonEvent` and `LiSendHighResScrollEvent` / `LiSendHighResHScrollEvent`.
- receive those events via `NSEvent.addLocalMonitorForEvents(matching:)` covering `.mouseMoved`, `.leftMouseDragged`, `.rightMouseDragged`, `.otherMouseDragged`, `.leftMouseDown`, `.leftMouseUp`, `.rightMouseDown`, `.rightMouseUp`, `.otherMouseDown`, `.otherMouseUp` and `.scrollWheel` while the stream window is key and captured. `CGAssociateMouseAndMouseCursorPosition` and local event monitors both work inside macOS App Sandbox without Accessibility or Input Monitoring permissions (avoid global `CGEventTapCreate` for the sandboxed App Store build).
- release capture automatically on `NSWindowDelegate.windowDidResignKey(_:)`, `NSApplication.didResignActiveNotification`, stream end, or an explicit release chord (such as `Ctrl+Option+Shift`). while uncaptured, clicking the stream view re-enters capture (or sends absolute position events if the user prefers uncaptured pointer mode).

### keyboard capture

- install `NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged])` while the stream window is key and captured, returning `nil` to consume events before AppKit routes them to the responder chain or `NSApp.mainMenu`.
- also override `NSView.performKeyEquivalent(with:)` to return `true` on the stream host `NSView` while captured, so AppKit never triggers `Cmd+W`, `Cmd+Q`, `Cmd+M`, `Cmd+H`, `Cmd+,`, `Cmd+N` or `Cmd+R` menu equivalents during gameplay.
- translate hardware `NSEvent.keyCode` (layout-independent macOS virtual key codes) to Windows virtual key codes for `LiSendKeyboardEvent`, and handle `.flagsChanged` so standalone Shift, Control, Option and Command presses reach the host. intercept the release/disconnect chord locally before forwarding, and send key-up for any held keys on release or focus loss so nothing sticks on the host.
- system-global shortcuts owned by WindowServer (`Cmd+Tab`, Spotlight, Mission Control) remain handled by macOS inside App Sandbox; document that limit rather than asking for Accessibility in the App Store build.

### menu bar commands

- use SwiftUI's `Settings` scene for `StarlightSettingsView`, which wires `Starlight > Settings...` (`Cmd+,`) automatically.
- attach `.commands` to the main `WindowGroup` with:
  - `CommandGroup(replacing: .newItem)` for `Add Host...` (`Cmd+N`).
  - `CommandMenu("Host")` for `Refresh Hosts` (`Cmd+R`), `Wake PC`, `Pair Host` and `Rename Host`.
  - `CommandMenu("Stream")` for `Release Mouse & Keyboard` (or `Capture Mouse & Keyboard`), `Enter Full Screen` (`Cmd+Ctrl+F`), `Show Performance Stats`, a `Special Keys` submenu backed by `SpecialKeyShortcut` from `StarlightCore` (`Esc`, `Win`, `Alt+Tab`, `Ctrl+Alt+Del`, `F1` through `F12`), `Disconnect`, and `Quit App on PC`.
- when keyboard capture is active, the local event monitor consumes keystrokes before menu equivalents fire, so menu shortcuts never misfire mid-game while remaining clickable from the menu bar once released.

### native full screen, window sizing and sleep prevention

- size the library `WindowGroup` with `.defaultSize(width: 1180, height: 760)` and `.windowResizability(.contentMinSize)` (minimum around `760x500`).
- host active streams with `NSWindow.collectionBehavior` containing `.fullScreenPrimary` and toggle native macOS full screen via `NSWindow.toggleFullScreen(_:)`.
- keep video aspect on any window resize with `AVSampleBufferDisplayLayer.videoGravity = .resizeAspect` (and optional `NSWindow.contentAspectRatio` matching the negotiated stream aspect if the user wants locked window proportions).
- during streaming, set `NSWindow.titleVisibility = .hidden` and `NSWindow.titlebarAppearsTransparent = true` (or `.windowStyle(.hiddenTitleBar)` for a dedicated stream window), and use `NSWindowDelegate.window(_:willUseFullScreenPresentationOptions:)` with `.fullScreen`, `.autoHideMenuBar` and `.autoHideDock` so full-screen streaming stays edge-to-edge until the cursor hits the top edge.
- prevent display sleep and App Nap while streaming by holding the token from `ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Game streaming")` (released on stream stop), avoiding a separate IOKit dependency unless testing shows `IOPMAssertionCreateWithName` (`kIOPMAssertionTypePreventUserIdleDisplaySleep`) is needed.

### EDR and HDR output

- wrap `AVSampleBufferDisplayLayer` in an `NSView` subclass with `wantsLayer = true` and `override func makeBackingLayer() -> CALayer { AVSampleBufferDisplayLayer() }`, bridged to SwiftUI with `NSViewRepresentable`.
- `VideoDecoder` already sets `displayLayer.preferredDynamicRange = currentHDR ? .high : .standard`. `CALayer.wantsExtendedDynamicRangeContent` is deprecated in macOS 26.0 (`CALayer.h`), so `preferredDynamicRange` is the right API on both iOS and macOS.
- probe the active display's EDR headroom and refresh rate from `window.screen` (`NSScreen`): `screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0` and `screen.maximumFramesPerSecond`.
- re-query on `NSWindowDelegate.windowDidChangeScreen(_:)`, `NSWindowDelegate.windowDidChangeScreenProfile(_:)` and `NSApplication.didChangeScreenParametersNotification` so dragging the window between a MacBook XDR display and an SDR external monitor updates HDR availability and frame rate options immediately.

## 3. xcodegen layout, entitlements and testflight path

### `project.yml` layout

- add a top-level `packages:` block pointing to the local Swift package:
  - `StarlightCore: { path: Packages/StarlightCore }`
- remove the standalone `MoonlightCommonC` target from `project.yml` once `CMoonlightCommon` lives inside `Packages/StarlightCore`, and replace the iOS `Starlight` target's `MoonlightCommonC` dependency and `SWIFT_OBJC_BRIDGING_HEADER` with `- package: StarlightCore`.
- keep `Starlight`, `StarlightTests` and `StarlightUITests` (`platform: iOS`, `IPHONEOS_DEPLOYMENT_TARGET: "27.3"`, `TARGETED_DEVICE_FAMILY: "1,2"`, `PRODUCT_BUNDLE_IDENTIFIER: com.patrickhere.starlight`) unchanged in signing, bundle id and version numbers.
- add `StarlightMac` (`type: application`, `platform: macOS`) and `StarlightMacTests` (`type: bundle.unit-test`, `platform: macOS`), plus a `StarlightMac` scheme:
  - `PRODUCT_BUNDLE_IDENTIFIER: com.patrickhere.starlight` (same universal bundle id as iOS).
  - `MACOSX_DEPLOYMENT_TARGET`: `"27.0"` to match macOS 27.0.1 on this build machine with no `#available` checks, or lower (such as `"15.0"` or `"26.0"`) if patrick wants older macOS versions on TestFlight.
  - `SWIFT_VERSION: "6.0"`, `SWIFT_STRICT_CONCURRENCY: complete`.
  - `CODE_SIGN_ENTITLEMENTS: StarlightMac/StarlightMac.entitlements`, `ENABLE_HARDENED_RUNTIME: YES` (for Release and direct distribution).
  - dependencies: `- package: StarlightCore` plus `AppKit`, `AudioToolbox`, `AVFoundation`, `CoreAudio`, `CoreMedia`, `GameController`, `Network`, `QuartzCore`, `Security`, `VideoToolbox`.

### sandbox entitlements and info.plist

`StarlightMac/StarlightMac.entitlements`:

- `com.apple.security.app-sandbox`: `true` (required for Mac App Store and Mac TestFlight; also works for notarized direct builds).
- `com.apple.security.network.client`: `true` (required for outgoing HTTPS/TCP, RTSP/ENet/UDP streams, Bonjour browsing and Wake-on-LAN UDP packets).
- do not add `com.apple.security.network.server` (Starlight makes only outbound connections).

`StarlightMac/Info.plist`:

- `NSLocalNetworkUsageDescription`: user-facing string explaining local PC discovery and streaming (required on macOS per TN3179 for sandboxed GUI apps).
- `NSBonjourServices`: `["_nvstream._tcp"]`.
- `NSAppTransportSecurity`: `NSAllowsLocalNetworking: true`.
- `ITSAppUsesNonExemptEncryption`: `false`.
- `LSApplicationCategoryType`: `public.app-category.games`.

note on Wake-on-LAN and multicast on macOS: unlike iOS, macOS does not use the restricted `com.apple.developer.networking.multicast` entitlement. local UDP broadcast still falls under macOS Local Network Privacy, so verify Wake-on-LAN in a sandboxed Mac build on the real LAN.

### testflight path in app store connect

the mac app shares the existing iOS App Store listing as a Universal Purchase under `com.patrickhere.starlight` (a separate macOS app record with its own bundle id is ruled out, since Apple cannot merge separate records later).

- set `PRODUCT_BUNDLE_IDENTIFIER: com.patrickhere.starlight` on `StarlightMac`.
- enable macOS on the existing `com.patrickhere.starlight` App ID in the Apple Developer portal, and create a Mac App Distribution certificate plus a Mac provisioning profile for `com.patrickhere.starlight` (and a Mac Development profile for local signed runs).
- in App Store Connect, open the existing Starlight app record and use Add Platform -> macOS.
- archive and upload the `StarlightMac` scheme (`platform=macOS`). macOS builds upload separately from iOS and get their own macOS TestFlight section under the same record while sharing one listing and Universal Purchase (including any future tip/IAP).
- for direct distribution later (Developer ID + notarization), archive the same `com.patrickhere.starlight` target with `Developer ID Application` signing and Hardened Runtime enabled, submit with `xcrun notarytool submit`, and staple with `xcrun stapler staple`.

## 4. what happens to the catalyst commits on `agy-platforms`

- `071eef2` (`ipad: keep all orientations unlocked during streams`): keep as-is. this is an iPad fix (`OrientationManager.swift`, `StreamPoseTests.swift`, `iPadAuditUITests.swift`) and stays regardless of the Mac approach.
- `121bed4` (`mac: enable Mac Catalyst build and guard Duo-only APIs`): drop.
  - remove `SUPPORTS_MACCATALYST: YES`, `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD: NO` and `IPHONEOS_DEPLOYMENT_TARGET[sdk=macosx*]: "27.0"` from `project.yml`.
  - remove the `#if targetEnvironment(macCatalyst)` guards in `LibraryPoseContainer.swift`, `ReservedRegionLayout.swift`, `StreamPoseInputs+SwiftUI.swift` and `StreamView.swift`, plus the `.onStreamHingeChange` / `StreamHingeSnapshot` wrapper, since those views stay iOS-only and never compile on macOS.
  - revert `OrientationManager.swift` back to `071eef2`'s `.pad` check so there is no dead `.mac` idiom assumption.
- `0d49bb6` (`mac: hide touch controls and keep video aspect in resizable windows`): drop the Catalyst guards, keep the behavior rules for the native Mac views.
  - remove `#if targetEnvironment(macCatalyst)` and `isMac` parameters from `SettingsView.swift`, `StreamControlsPolicy.swift`, `StreamSideRailView.swift`, `StreamVideoScaling.swift` and the macOS-only branch of `StarlightApp.swift` (and the Catalyst cases in their iOS unit tests), since `StarlightMac` builds its own stream view, settings view and menus rather than conditionally hiding iOS touch widgets.
  - carry the same UX decisions into `StarlightMac`: no on-screen touch pad, no software keyboard or touch-mode controls, `.resizeAspect` fit on window resize, and shared `SpecialKeyShortcut` sequences.
- `60a6bbb` (`docs: add ipad and mac platform plan`): update `docs/platforms.md` once the native split starts so it reflects the native Mac architecture while keeping the verified iPad section.

## 5. order of work

each step ends in a clean build and green tests.

1. sync with `main` after job 6 lands (avoids merge conflicts on `StreamSceneMetrics.swift`, `StreamView.swift`, `StreamPoseFrames.swift` and `StreamSideRailView.swift`), keep `071eef2` (iPad), and drop the Catalyst-only changes from `121bed4` and `0d49bb6`. verify `StarlightTests` and `StreamPoseUITests` pass on `Duo agy`.
2. create `Packages/StarlightCore` with `CMoonlightCommon` (`ThirdParty/moonlight-common-c` + `ApplePlatformCrypto.c` + umbrella header + crypto callback registration) and an empty `StarlightCore` Swift target; wire it into `project.yml` in place of `MoonlightCommonC` and `Starlight-Bridging-Header.h`. verify iOS builds and `StarlightTests` + `StreamPoseUITests` pass on `Duo agy`.
3. move the 22 zero-UIKit shared files (plus split `SpecialKeyShortcut`) into `StarlightCore`, add `public` access where the app targets call them, and move their unit tests or verify `StarlightTests` compiles against `StarlightCore`. verify `StarlightTests` + `StreamPoseUITests` pass on `Duo agy` and `swift test` passes on macOS.
4. split and move the remaining core files (`MoonlightSession`, `PairingAttemptController`, `AudioPipeline` with iOS `AVAudioSession` vs macOS CoreAudio route adapter, `ClientIdentity` with macOS Data Protection Keychain flag, `AppModel` with `Data` box art cache, `StreamSceneMetrics` core model). verify `StarlightTests` + `StreamPoseUITests` pass on `Duo agy` and `StarlightTests` pass on `iPad agy`.
5. add `StarlightMac`, `StarlightMacTests`, `StarlightMac.entitlements` and `StarlightMac/Info.plist` to `project.yml`. build the native Mac library UI (`StarlightMacApp`, `NavigationSplitView` sidebar, host detail app grid, Add Host sheet, Pairing sheet, `Settings` scene and menu bar commands). build, launch on macOS and run `StarlightMacTests`.
6. build `MacVideoDisplayView` (`NSViewRepresentable` + `AVSampleBufferDisplayLayer`), `MacStreamView`, HUD overlay, native full screen (`toggleFullScreen`), window sizing, `NSScreen` EDR/FPS observer and `ProcessInfo.beginActivity` sleep prevention. verify with the debug demo stream across window sizes and full screen.
7. build AppKit mouse capture (`CGAssociateMouseAndMouseCursorPosition`, `NSCursor.hide`/`unhide`, local event monitor raw deltas and scroll, resign-key/resign-active release) and keyboard capture (local event monitor + `performKeyEquivalent`, `NSEvent.keyCode` -> Windows VK table, `.flagsChanged` modifiers, release chord and `SpecialKeyShortcut` menu items). add unit tests for the macOS keycode map and capture state machine.
8. hardware verification on a real Mac against a real host (HEVC/AV1 decode, HDR/EDR on an XDR display, CoreAudio output and Bluetooth/speaker route switching, gamepad rumble and motion, mouse/keyboard capture in games, Wake-on-LAN under sandbox).
9. TestFlight setup (enable macOS on the `com.patrickhere.starlight` App ID, create the Mac provisioning profile, add the macOS platform in App Store Connect, archive and upload the first Mac TestFlight build), followed later by the Developer ID + `notarytool` direct distribution export script.

## 6. risks and open questions for patrick

### risks

- keychain under macOS App Sandbox vs unsigned local debug builds: `kSecUseDataProtectionKeychain: true` requires a signed app with a provisioning profile and team id on macOS; ad-hoc unsigned debug builds can hit `errSecMissingEntitlement` (`-34018`) unless local dev builds use development signing or a debug/test fallback.
- macOS system shortcuts during keyboard capture: local monitors and `performKeyEquivalent` catch app menu shortcuts inside App Sandbox, but `Cmd+Tab`, Spotlight and Mission Control are intercepted by WindowServer first. blocking those requires a global `CGEventTap` with Input Monitoring permission, which is not allowed in the Mac App Store sandbox.
- `NSEvent.keyCode` mapping: `HardwareKeyboardMouseInput.swift` maps USB HID `GCKeyCode`, while AppKit `NSEvent.keyCode` uses macOS virtual key codes. the translation table needs thorough unit tests, including ISO/JIS keys and modifier flags.
- CoreAudio route changes mid-stream: without `AVAudioSession`, switching audio output devices on macOS requires tearing down and rebuilding the `AudioQueue` from the `kAudioHardwarePropertyDefaultOutputDevice` callback without blocking `MoonlightSession` or dropping video.
- Wake-on-LAN broadcast under macOS App Sandbox: needs a real LAN check with `com.apple.security.network.client` and macOS Local Network Privacy consent.
- merge overlap with job 6 on `main`: `StreamSceneMetrics.swift`, `StreamView.swift`, `StreamPoseFrames.swift` and `StreamSideRailView.swift` are in flight right now, so step 1 should wait until job 6 lands on `main`.

### open questions for patrick

1. macOS deployment target: target `27.0` (matches this Mac's macOS 27.0.1 with zero `#available` branches, same policy as iOS 27.3) or target an older macOS release (such as 15.0 or 26.0) so more testers can run the Mac TestFlight?
2. capture release chord and Command key mapping: is `Ctrl+Option+Shift` good for releasing mouse and keyboard capture (matching Moonlight), and should `Command` map to the host Windows key by default?
3. stream window layout: should a stream replace the library inside the main window (like iOS) or open in its own resizable window so the host list stays open behind it?
4. direct distribution sandbox choice: when Developer ID builds come later, keep App Sandbox enabled (matching TestFlight) or ship an unsandboxed direct build to allow optional global `Cmd+Tab` capture?
