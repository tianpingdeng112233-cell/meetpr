// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "BarPath",
  platforms: [.iOS(.v17), .macOS(.v14)],
  products: [.library(name: "BarPath", targets: ["BarPath"])],
  targets: [
    .target(name: "BarPath"),
    .testTarget(name: "BarPathTests", dependencies: ["BarPath"], resources: [.copy("synthetic")]),
  ]
)
