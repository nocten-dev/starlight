// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StarlightCore",
    platforms: [
        .iOS("27.3"),
        .macOS("27.0"),
        .tvOS("27.3")
    ],
    products: [
        .library(name: "StarlightCore", targets: ["StarlightCore"])
    ],
    targets: [
        .target(
            name: "CMoonlightCommon",
            path: "ThirdParty/moonlight-common-c",
            sources: [
                "src/AudioStream.c",
                "src/ByteBuffer.c",
                "src/Connection.c",
                "src/ConnectionTester.c",
                "src/ControlStream.c",
                "src/FakeCallbacks.c",
                "src/InputStream.c",
                "src/LinkedBlockingQueue.c",
                "src/Misc.c",
                "src/Platform.c",
                "src/PlatformSockets.c",
                "src/RecorderCallbacks.c",
                "src/RtpAudioQueue.c",
                "src/RtpVideoQueue.c",
                "src/RtspConnection.c",
                "src/RtspParser.c",
                "src/SdpGenerator.c",
                "src/SimpleStun.c",
                "src/VideoDepacketizer.c",
                "src/VideoFormats.c",
                "src/VideoStream.c",
                "enet/callbacks.c",
                "enet/compress.c",
                "enet/host.c",
                "enet/list.c",
                "enet/packet.c",
                "enet/peer.c",
                "enet/protocol.c",
                "enet/unix.c",
                "nanors/rs.c",
                "nanors/deps/obl/oblas_common.c",
                "nanors/deps/obl/oblas_lite.c"
            ],
            publicHeadersPath: "cmake",
            cSettings: [
                .headerSearchPath("src"),
                .headerSearchPath("enet/include"),
                .headerSearchPath("nanors"),
                .headerSearchPath("nanors/deps"),
                .headerSearchPath("nanors/deps/obl"),
                .define("HAS_FCNTL", to: "1"),
                .define("HAS_IOCTL", to: "1"),
                .define("HAS_POLL", to: "1"),
                .define("HAS_GETADDRINFO", to: "1"),
                .define("HAS_GETNAMEINFO", to: "1"),
                .define("HAS_INET_PTON", to: "1"),
                .define("HAS_INET_NTOP", to: "1"),
                .define("HAS_MSGHDR_FLAGS", to: "1"),
                .define("HAS_SOCKLEN_T", to: "1"),
                .define("NDEBUG", to: "1"),
                .unsafeFlags(["-w"])
            ]
        ),
        .target(
            name: "CStarlightBridge",
            dependencies: ["CMoonlightCommon"],
            path: "Packages/StarlightCore/Sources/CStarlightBridge",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("../../../../ThirdParty/moonlight-common-c/src")
            ]
        ),
        .target(
            name: "StarlightCore",
            dependencies: ["CStarlightBridge"],
            path: "Packages/StarlightCore/Sources/StarlightCore"
        ),
        .testTarget(
            name: "StarlightCoreTests",
            dependencies: ["StarlightCore"],
            path: "Packages/StarlightCore/Tests/StarlightCoreTests"
        )
    ],
    cLanguageStandard: .gnu11
)
