// swift-tools-version: 5.9
import PackageDescription

// The MetalHorizon reports receiver: a small HTTP server on the developer's Mac that takes the reports players choose
// to send from MetalHorizon X (ratings, comments, the after-game survey, crash reports and diagnostics zips) and keeps
// them in ~/MetalHorizon Reports. See README.md.
let package = Package(
    name: "MetalHorizonReports",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "metalhorizon-reports", targets: ["metalhorizon-reports"])
    ],
    targets: [
        .target(name: "ReportsCore"),
        .executableTarget(name: "metalhorizon-reports", dependencies: ["ReportsCore"]),
        .testTarget(name: "ReportsCoreTests", dependencies: ["ReportsCore"])
    ]
)
