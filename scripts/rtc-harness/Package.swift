// swift-tools-version:5.9
// A command-line Mac host for the Stage presenter path (docs/specs/stage-webrtc.md): the app's own PresenterRTC,
// PresenterPeer, PresenterVideoRenderer, StageRTCRules, PresentationFeed (symlinked from App/) without the app.
// See README.md here; `./run.sh` builds it and drives the real presenter page in headless Chrome.
import PackageDescription

let package = Package(
    name: "rtc-harness",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC", exact: "159.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "rtc-harness",
            dependencies: [.product(name: "WebRTC", package: "WebRTC")],
            path: "Sources/rtc-harness",
            // WebRTC.framework is copied next to the executable by the build.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path"])]
        ),
    ],
    swiftLanguageVersions: [.v5]
)
