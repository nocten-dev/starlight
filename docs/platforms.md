# ipad and mac groundwork

this note tracks what works on ipad and mac after the groundwork commits on `agy-platforms`, what is left for each platform in the order to tackle it, and the choices needed before shipping either one.

## ipad

### what works now

- builds and passes unit tests on the iPad Pro 11-inch simulator (iOS 27.3).
- host list and host detail open in a `NavigationSplitView` side by side at full width and collapse to a stack in a narrow Stage Manager window.
- settings shows a single `Video` section instead of the iPhone Duo outer and inner groups, and recalculates `Native` resolution and automatic bitrate when the window resizes.
- pairing sheet, add host sheet and demo stream fit portrait, landscape and resized Stage Manager windows without clipping.
- `StreamPoseResolver` takes the single-screen `.overlay` path on every ipad window size because there is no fold.
- `StarlightAppDelegate` keeps `.all` orientations unlocked on ipad and skips `requestGeometryUpdate` during streams so Stage Manager windows stay the size the user picked.
- `StreamControlsPolicy` hides the on-screen gamepad automatically when a hardware controller is connected, same as on iphone.

### what is left on ipad (in order)

1. test hardware keyboard and mouse input on a real ipad. `HardwareKeyboardMouseInput.swift` already hooks `GCKeyboard.coalesced` and `GCMouse.current`, and `StreamHostingController` already sets `prefersPointerLocked = true`, but none of it has run against real ipad hardware yet. verify pointer lock in full screen and Stage Manager windows, add a clean way to release pointer lock to reach the side rail, and handle indirect trackpad hover or clicks when pointer lock is unavailable.
2. verify real streaming on ipad hardware: 120 Hz ProMotion pacing, EDR headroom and HDR10/AV1 decode, and streaming in a window on an external display.
3. check ipad keyboard shortcuts for library navigation (`Cmd+R` refresh, `Cmd+N` add host, `Cmd+,` settings) so a Magic Keyboard user does not have to reach for the screen.

## mac (mac catalyst)

### what works now

- `project.yml` enables `SUPPORTS_MACCATALYST: YES` with `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD: NO`.
- iPhone and iPad stay at `IPHONEOS_DEPLOYMENT_TARGET: 27.3`, while Mac Catalyst uses `IPHONEOS_DEPLOYMENT_TARGET[sdk=macosx*]: 27.0` and `MACOSX_DEPLOYMENT_TARGET: 27.0` so the app builds and launches on macOS 27.0.1.
- iPhone Duo APIs (`DeviceHinge`, `onHingeChange`, `reservedRegions`) are gated out on `macCatalyst` in `StreamPoseInputs+SwiftUI.swift`, `ReservedRegionLayout.swift` and `LibraryPoseContainer.swift`.
- the built Catalyst app launches on macOS and renders the split view host list, host detail app grid, settings sheet, pairing sheet and demo stream window.
- on Mac Catalyst, `StreamControlsPolicy` always hides the on-screen touch pad, `StreamRailPolicy` drops the software keyboard and touch-mode buttons (keeping stats, special keys and disconnect/quit), `SettingsView` hides touch-only and scaling rows, and `StreamVideoScaling` fits the stream to keep video aspect when the window resizes.

### what is left on mac (in order)

1. keyboard and mouse forwarding plus pointer capture. verify whether `GCKeyboard` and `GCMouse` deliver every key and click reliably in a Catalyst window on macOS, add a key responder fallback (`pressesBegan` / `pressesEnded`) if `GCKeyboard` misses keys, add an explicit capture and release shortcut (such as Ctrl+Option+Shift) so the cursor can leave the stream window, and keep macOS menu shortcuts from eating keys while captured.
2. verify live streaming and audio on macOS hardware. `AudioPipeline.swift` compiles against Catalyst's `AVAudioSession` API, but audio session activation, route changes and `AVAudioEngine` output need a real test on macOS speakers and headphones.
3. menu bar commands. wire SwiftUI `.commands` for Settings (`Cmd+,`), Add Host (`Cmd+N`), Refresh Hosts (`Cmd+R`), Disconnect, Quit App and Toggle Performance Stats.
4. full screen and window sizing. test native macOS full-screen streaming, set minimum and default window sizes, and hide the title bar during a stream.
5. HDR and EDR on Mac displays. `DisplayCapabilitiesObserver` reads `screen.potentialEDRHeadroom`, which reported SDR on this build machine; test on an XDR or external HDR display to confirm `CAMetalLayer` / `AVSampleBufferDisplayLayer` EDR output works under Catalyst.

## decisions patrick has to make

- mac testflight vs direct distribution. Xcode 27 removed `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER` and builds Catalyst with `com.patrickhere.starlight` by default. shipping mac testflight requires adding the macOS platform in App Store Connect (under the same universal bundle id or a conditional `PRODUCT_BUNDLE_IDENTIFIER[sdk=macosx*]`), creating a Mac Catalyst provisioning profile and Mac distribution certificate, and adding App Sandbox entitlements (`com.apple.security.app-sandbox` and `com.apple.security.network.client`) to the target. direct distribution outside the App Store needs a Developer ID certificate and notarization instead.
- ipad in the current testflight track. the iOS archive already builds with `TARGETED_DEVICE_FAMILY "1,2"`, so ipad can ride the existing iPhone TestFlight builds once tested on a real ipad, with no new App Store Connect record.
- mac catalyst long term. Catalyst shares almost all UI and streaming code today; if pointer capture, raw mouse polling or full-screen window control hits Catalyst limits during step 1 above, decide whether to add a small AppKit plugin bundle (`NSPrincipalClass` bridge) or split a native macOS target later.
