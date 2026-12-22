// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Chrono",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "ChronoCore", targets: ["ChronoCore"]),
        .executable(name: "Chrono", targets: ["Chrono"]),
        .executable(name: "ChronoWidgetsExtension", targets: ["ChronoWidgets"]),
        .executable(name: "ChronoTestRunner", targets: ["ChronoTestRunner"])
    ],
    targets: [
        .target(
            name: "ChronoCore",
            path: "Sources/ChronoCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("EventKit"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("WidgetKit")
            ]
        ),
        .executableTarget(
            name: "Chrono",
            dependencies: ["ChronoCore"],
            path: "Sources/Chrono",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("EventKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("WidgetKit")
            ]
        ),
        .executableTarget(
            name: "ChronoWidgets",
            dependencies: ["ChronoCore"],
            path: "Sources/ChronoWidgets",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("WidgetKit"),
                .linkedFramework("SwiftUI"),
                .unsafeFlags(["-Xlinker", "-application_extension"])
            ]
        ),
        .executableTarget(
            name: "ChronoTestRunner",
            dependencies: ["ChronoCore"],
            path: "Sources/ChronoTestRunner",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
