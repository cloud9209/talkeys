// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Talkeys",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Cohere Transcribe 2를 앱 안에서 MLX로 돌린다. 버전을 고정한다 (v0.0.31에서 Transcribe 2와 Nano를 지원).
        .package(url: "https://github.com/soniqo/speech-swift", exact: "0.0.31"),
    ],
    targets: [
        .executableTarget(
            name: "Talkeys",
            dependencies: [
                .product(name: "CohereTranscribeASR", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
            ],
            path: "Sources/Talkeys",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
