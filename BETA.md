# starlight beta testing checklist

## moonlight ios feature parity

| moonlight ios feature | status | notes |
| --- | --- | --- |
| add host by ip / hostname, mdns discovery (`_nvstream._tcp`), remove host, online/offline/paired status | done | `HostDiscovery` (`NWBrowser` + `DNSServiceResolve`), `HostListView`, `AddHostSheet` |
| wake-on-lan for offline hosts using mac from `serverinfo` | done | `WakeOnLAN` sends 102-byte magic packets to host and broadcast on ports 9, 47009, 47998–48002, 48010 |
| pairing (keychain cert/key, 4-digit pin, 5-stage http/https handshake) | done | `ClientIdentityStore`, `PairingCrypto`, `PairingService`, `PairingSheet` |
| network connectivity test (`LiTestClientConnectivity`) + help link | done | `NetworkTester`, accessible from host list toolbar and settings |
| app list with disk-cached box art, running indicator, launch / resume / quit | done | `HostDetailView`, `BoxArtDiskCache` |
| hide apps and toggle hidden apps back into view | done | persisted per host in `SettingsStore`, context menu hide/unhide + toolbar eye toggle |
| resolution presets, safe area, full native, and custom width/height | done | `ResolutionPreset` + live scene bounds tracking for iphone duo and ipad |
| frame rate (30 / 60 / 120 fps, capped to display max refresh rate) | done | `FrameRateOption` + `DisplayCapabilitiesObserver` |
| bitrate slider with automatic default from resolution and fps | done | 26-step scale (0.5–150 mbps) matching moonlight defaults |
| codec selection (auto / h.264 / hevc / av1) | done | `VideoCodecNegotiator`, VideoToolbox hardware decode for h.264, hevc, and av1 (`AV1BitstreamParser` + `av1C`) |
| hdr (hevc main10, av1 main10, bt.2020 pq, mastering/cll metadata, edr layer, mid-stream switch, sdr fallback) | done | `VideoDecoder.setHDRMode`, `HDRMetadataPacker`, `preferredDynamicRange = .high` |
| frame pacing (lowest latency vs smoothest video) | done | `FramePacingMode` toggles immediate display vs presentation-timestamp pacing |
| video scaling (fill, fit, stretch) | done | `VideoScalingMode` mapped to `AVSampleBufferDisplayLayer.videoGravity` |
| audio channels (stereo, 5.1, 7.1 surround) + play audio on pc | done | `AudioChannelConfiguration` + RFC 7845 `OpusHead` multistream cookie + `localAudioPlayMode` |
| non-fatal audio fallback (starlight improvement) | done | `AudioPipeline` always returns `0` to `moonlight-common-c`, continues muted with retry notice |
| optimize game settings (`sops`) | done | persisted in `StreamSettings` and passed in `/launch` and `/resume` |
| touch modes (relative trackpad + direct touchscreen), tap click, two-finger right-click and scroll | done | `TouchMouseInputView` |
| on-screen controls (off, auto, simple, full) | done | `OnScreenControlsView`, respects `ReservedRegion` and hides in `auto` when a hardware pad is connected |
| multi-controller mode and swap a/b and x/y buttons | done | `GameControllerInput` |
| controller rumble, trigger rumble, gyro/accel motion, dualsense touchpad, rgb led, battery state, exit combo (`L1+R1+Start+Select`) | done | `GameControllerInput` + `MoonlightCallbackRegistry` |
| hardware keyboard (`GCKeyboard`), hardware mouse/trackpad (`GCMouse`) with pointer lock, software keyboard toggle | done | `HardwareKeyboardMouseInput`, `SoftwareKeyboardBridge`, `prefersPointerLocked` |
| full-screen stream view, deferred home indicator & edge gestures, left-edge swipe to disconnect, in-stream menu | done | `StreamView`, `StreamOverlayView`, `StreamChromeViewController` |
| stats overlay (resolution, codec/hdr, fps, decode & network latency, dropped frames) + poor / slow connection warnings | done | `StreamStats`, `StreamOverlayView` |
| backgrounding ends stream cleanly and offers resume on return | done | `MoonlightSession.handleDidEnterBackground` -> `.pausedForResume` resume prompt |
| plain-language connection errors | done | `StreamError` maps host offline, not paired, ports blocked, no video received, stream ended, launch failed |
| iphone duo adaptive layouts (`NavigationSplitView`, `ReservedRegion`, full-bleed poses) (starlight improvement) | done | verified in simulator; untested on physical iphone duo hardware |
| custom on-screen control button layout editor | gap | moonlight ios does not ship a drag-to-reposition editor either; starlight offers off/auto/simple/full presets |
| remote wan / stun auto-discovery helper | gap | not included in beta; manual hostname/ip and vpn/lan addresses work directly |
| apple tv (tvos) target | gap | explicitly out of scope for this beta (iphone duo, regular iphone, and ipad are supported) |

## on-device test checklist (real iphone / ipad + sunshine / moonshine)

### discovery, wol, and network test
- [ ] grant local network permission and confirm your pc appears under "nearby on network" via `_nvstream._tcp`
- [ ] add a host manually by ip address and by `.local` hostname
- [ ] run "test network" and confirm plain-language port status and connection help link
- [ ] put the pc to sleep and test "wake pc" (wake-on-lan) from the offline host row and detail view

### pairing
- [ ] tap pair on an unpaired host and verify the 4-digit pin displays cleanly in light mode, dark mode, and large dynamic type sizes
- [ ] enter the pin in sunshine / moonshine and confirm pairing completes with success haptic feedback
- [ ] test a wrong pin and confirm starlight reports a pin mismatch and sends `/unpair`
- [ ] cancel pairing mid-handshake and confirm the host exits pairing mode cleanly
- [ ] restart the app and confirm the host stays paired (cert, key, and unique id persist in keychain)

### app library and settings
- [ ] confirm `/applist` loads apps and `/appasset` caches box art to disk
- [ ] search the app list, hide an app via context menu, toggle "show hidden apps", and unhide it
- [ ] test resolution presets (including safe area, native, custom), frame rate (30 / 60 / 120 capped to display), auto-updating bitrate slider, codec (auto / h.264 / hevc / av1), hdr toggle, frame pacing, scaling, audio channels (stereo / 5.1 / 7.1), play audio on pc, touch mode, on-screen controls, multi-controller, swap a/b & x/y, optimize games, and stats overlay; relaunch and verify persistence

### streaming, hdr, audio fallback, and input
- [ ] launch an app and verify full-screen landscape playback with hidden status bar and deferred home indicator
- [ ] test h.264, hevc, and av1 (on a17 pro / m-series or newer hardware) decoding
- [ ] enable hdr on an edr-capable display with an hdr host; confirm bt.2020 pq edr output, test toggling hdr on/off mid-stream on the pc, and confirm clean sdr fallback when hdr is off
- [ ] test stereo, 5.1, and 7.1 surround audio, plus "play audio on pc"
- [ ] test audio fallback: start a phone call, switch bluetooth output, or hold audio with another app while connecting; confirm streaming continues muted with the non-blocking notice and recovers via "retry" or when audio frees up
- [ ] test mfi, xbox, and dualsense controllers (multiple pads, swap a/b & x/y, rumble, trigger rumble, gyro/accel motion, dualsense touchpad, led color, battery reporting, and `L1+R1+Start+Select` exit combo)
- [ ] test trackpad mode (drag, tap, two-finger right-click, two-finger scroll), direct touchscreen mode, left-edge swipe to disconnect, and on-screen controls (`auto`, `simple`, `full`)
- [ ] test hardware keyboard, hardware mouse/trackpad with pointer lock, and the software keyboard toggle from the stream menu
- [ ] verify the stats overlay (resolution, codec/hdr, fps, decode latency, rtt, dropped frames) and poor/slow connection warnings
- [ ] background the app mid-stream and return to foreground; confirm the stream ends cleanly on backgrounding and offers to resume on return

### connection errors
- [ ] verify plain-language errors for offline host, unpaired host, blocked udp/tcp ports, no video traffic, and host-ended stream

## known hardware gaps
- **iphone duo hardware**: iphone duo layouts, hinge fold avoidance (`ReservedRegion`), vertical toolbars, and full-bleed stream poses are untested on real iphone duo hardware.
- **av1 hardware decode**: requires a device with apple hardware av1 decode (a17 pro / m3 or newer); older devices fall back to hevc/h.264 automatically.
