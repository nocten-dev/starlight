# starlight beta testing checklist

## moonlight ios feature parity

| moonlight ios feature | status | notes |
| --- | --- | --- |
| add host by ip or hostname, mdns discovery (`_nvstream._tcp`), rename host, remove host, online/offline/paired status | done | `HostDiscovery` (`NWBrowser` + `DNSServiceResolve`), `HostListView`, `AddHostSheet`, custom host names survive refresh |
| wake-on-lan for offline hosts using mac from `serverinfo` | partial | `WakeOnLAN` sends 102-byte magic packets on ports 9, 47009, 47998, 47999, 48000, 48001, 48002, 48010 to the host ip and best-effort local subnet broadcasts; ad hoc sideloaded builds cannot hold the `com.apple.developer.networking.multicast` entitlement, so ios blocks broadcast packets once a sleeping pc drops out of router arp |
| pairing (keychain cert/key, 4-digit pin, 5-stage http/https handshake) | done | `ClientIdentityStore` (`ThisDeviceOnly` keychain items), `PairingCrypto` (constant-time hash check), single-flight `PairingService`, `PairingSheet` |
| server certificate pinning over https | done | `HostTLSDelegate` fails closed without a valid pinned leaf cert; unauthenticated http `PairStatus` never marks a host paired |
| network connectivity test (`LiTestClientConnectivity`) and help link | done | `NetworkTester`, available under settings -> host and diagnostics |
| app list with disk-cached box art, running indicator, launch, resume, quit | done | `HostDetailView`, `BoxArtDiskCache` |
| hide apps and toggle hidden apps back into view | done | persisted per host in `SettingsStore`, hide/unhide in app tile context menu, contextual rail toggle appears when hidden apps exist |
| resolution presets, safe area, full native, and custom width/height | done | `ResolutionPreset` with live scene bounds tracking for iphone duo and ipad |
| frame rate (30, 60, 120 fps, capped to display max refresh rate) | done | `FrameRateOption` and `DisplayCapabilitiesObserver` |
| bitrate slider with automatic default from resolution and fps | done | 26-step scale (0.5 to 150 mbps), scales automatically with native/selected resolution and fps while keeping manual slider overrides |
| codec selection (auto, h.264, hevc, av1) | done | `VideoCodecNegotiator`, VideoToolbox hardware decode for h.264, hevc, and av1 (`AV1BitstreamParser` + `av1C` with color range and bit depth) |
| hdr (hevc main10, av1 main10, bt.2020 pq, mastering/cll metadata, edr layer, mid-stream switch, sdr fallback) | done | sends `hdrMode=1` and `clientHdrCap*` at `/launch` and `/resume`, recreates decoder session on bit-depth change, tags bt.2020 pq and `preferredDynamicRange = .high` |
| frame pacing (lowest latency vs smoothest video) | done | `FramePacingMode` toggles immediate display vs timebase-aligned presentation pacing |
| video scaling (fill, fit, stretch) | done | `VideoScalingMode` mapped to `AVSampleBufferDisplayLayer.videoGravity` |
| audio channels (stereo, 5.1, 7.1 surround) and play audio on pc | partial | stereo, 5.1 (`MPEG_5_1_A`), and 7.1 (`WAVE_7_1`) with RFC 7845 `OpusHead` cookies and `localAudioPlayMode`; 5.1/7.1 channel ordering after Apple's Opus multistream decoder is untested on surround hardware |
| non-fatal audio fallback (starlight improvement) | done | `AudioPipeline` always returns `0` to `moonlight-common-c`, continues muted with retry notice, deactivates `AVAudioSession` on stop |
| optimize game settings (`sops`) | done | persisted in `StreamSettings` and passed in `/launch` and `/resume` |
| touch modes (relative trackpad and direct touchscreen), tap click, two-finger right-click and scroll | done | `TouchMouseInputView` maps direct touches through the rendered video rect for fill/fit/stretch without double-clicking |
| on-screen controls (off, auto, simple, full) | done | `OnScreenControlsView` respects `ReservedRegion`, hides in `auto` when a hardware pad is connected, and picks a free controller slot alongside physical gamepads |
| multi-controller mode and swap a/b and x/y buttons | done | `GameControllerInput` keeps slot 0 active in single-controller mode until the last connected pad disconnects |
| controller rumble, trigger rumble, gyro/accel motion, dualsense touchpad, rgb led, battery state, exit combo (`L1+R1+Start+Select`) | done | looping `CHHapticAdvancedPatternPlayer` with dynamic parameters for sustained rumble and trigger rumble |
| hardware keyboard (`GCKeyboard`), hardware mouse/trackpad (`GCMouse`) with pointer lock, software keyboard toggle | done | `HardwareKeyboardMouseInput` (including numpad, F13 to F20, print screen, pause, scroll lock), `SoftwareKeyboardBridge` skips input when a hardware keyboard is active |
| full-screen stream view, deferred home indicator and edge gestures, left-edge swipe to disconnect, stream side rail | done | presented `StreamHostingController` overrides system chrome and pointer lock; right-side stream rail sits beside the video and dims while a controller drives |
| stats overlay (resolution, codec/hdr, fps, decode and network latency, dropped frames) and poor/slow connection warnings | done | `StreamStats`, `StreamOverlayView` |
| backgrounding ends stream cleanly and offers resume on return | done | serialized `NativeConnectionCoordinator` with background task teardown and `.pausedForResume` prompt |
| plain-language connection errors | done | `StreamError` maps host offline, not paired, ports blocked, no video received, stream ended, launch failed |
| iphone duo adaptive layouts (`NavigationSplitView`, `ReservedRegion`, contextual rails, full-bleed poses) (starlight improvement) | done | verified on iphone duo simulator; untested on physical iphone duo hardware |
| custom on-screen control button layout editor | gap | moonlight ios does not ship a drag-to-reposition editor either; starlight offers off/auto/simple/full presets |
| remote wan / stun auto-discovery helper | gap | not included in beta; manual hostname/ip and vpn/lan addresses work directly |
| apple tv (tvos) target | gap | out of scope for this beta (iphone duo, regular iphone, and ipad are supported) |

## not yet tested on real hardware

- live lan streaming against a physical sunshine or moonshine pc
- physical iphone duo hardware (all layouts, rails, and hinge angles were tested on the iphone duo ios 27.3 simulator)
- live hdr edr output and hardware av1 decode (ios simulator reports `potentialEDRHeadroom == 1.0`)
- 5.1 and 7.1 surround channel ordering on real multi-channel audio output
- physical gamepad rumble, trigger rumble, gyro/accel motion, dualsense touchpad, rgb led, and hardware mouse pointer lock
- wake-on-lan waking a sleeping pc after router arp expiry (blocked on sideloaded builds without the multicast entitlement)

## on-device test checklist (real iphone / ipad + sunshine / moonshine)

### discovery, wol, and network test
- [ ] grant local network permission and confirm your pc appears under "nearby on network" via `_nvstream._tcp`
- [ ] add a host manually by ip address and by `.local` hostname, check the visible port label
- [ ] rename a host from the host context menu and detail rail, refresh status, and confirm the custom name persists
- [ ] run "test network" under settings and confirm plain-language port status and connection help link
- [ ] put the pc to sleep and test "wake pc" (unicast works while arp is warm; broadcast requires the multicast entitlement)

### pairing
- [ ] tap pair on an unpaired host and verify only one pair request hits the host while the 4-digit pin is shown
- [ ] enter the pin in sunshine or moonshine and confirm pairing completes with success haptic feedback
- [ ] test a wrong pin and confirm starlight reports a pin mismatch and sends `/unpair`
- [ ] cancel pairing mid-handshake and confirm the host exits pairing mode cleanly
- [ ] restart the app and confirm the host stays paired (cert, key, and unique id persist in keychain)

### app library and settings
- [ ] confirm `/applist` loads apps and `/appasset` caches box art to disk
- [ ] search the app list, hide an app via context menu, toggle "show hidden apps" in the rail, and unhide it
- [ ] verify the contextual rail shows wake only when offline with mac, resume/quit only while an app is running, and no greyed-out buttons
- [ ] verify default bitrate scales with resolution and fps (for example 50 mbps at 2600x1904@60) and respects manual slider changes
- [ ] test resolution presets, frame rate, codec, hdr toggle, frame pacing, scaling, audio channels, play audio on pc, touch mode, on-screen controls, multi-controller, swap a/b and x/y, optimize games, and stats overlay; relaunch and verify persistence

### streaming, hdr, audio fallback, and input
- [ ] launch an app and verify full-screen landscape playback with hidden status bar, deferred home indicator, and the right-side control rail beside the video
- [ ] test all 5 stream rail buttons (keyboard, touch mode, stats, special keys menu, tap disconnect / long-press quit app) and confirm the rail dims when a controller drives and returns on touch
- [ ] test h.264, hevc, and av1 (on a17 pro / m-series or newer hardware) decoding
- [ ] enable hdr on an edr-capable display with an hdr host; confirm `hdrMode=1` switches the host to hdr, test toggling hdr mid-stream, and confirm clean sdr fallback when hdr is off
- [ ] test stereo, 5.1, and 7.1 surround audio, plus "play audio on pc", and confirm other apps' audio resumes when the stream stops
- [ ] test audio fallback during a phone call or bluetooth route switch; confirm streaming continues muted with the retry notice and recovers when audio frees up
- [ ] test mfi, xbox, and dualsense controllers (sustained rumble, trigger rumble, multi-controller and single-controller disconnect, motion, touchpad, led, battery, `L1+R1+Start+Select` exit combo)
- [ ] test trackpad mode, direct touchscreen mode across fill/fit/stretch scaling (no offset or double-click), left-edge swipe to disconnect, and on-screen controls alongside a physical pad
- [ ] test hardware keyboard (including numpad and F-keys), hardware mouse with pointer lock, and the software keyboard toggle
- [ ] background the app mid-stream and return to foreground; confirm clean teardown without hang and working resume
- [ ] end a stream from the host pc and immediately start a second stream in the same app launch
