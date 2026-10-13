// swift-tools-version: 5.9
import PackageDescription
import Foundation

// The supplied vendor static framework contains only iOS-device code. Swift
// imports it only for device targets; Simulator reports SDK unavailable.
// Search paths, rather than an unconditional binary dependency, avoid linking
// a device binary into a simulator. Replace this with a binaryTarget when the
// vendor supplies an XCFramework with genuine device and simulator variants.
let vendor = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .appendingPathComponent("Vendor").resolvingSymlinksInPath().path
let package = Package(
  name: "flutter_cyanbridge",
  platforms: [.iOS("15.0")],
  products: [.library(name: "flutter-cyanbridge", targets: ["flutter_cyanbridge"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "flutter_cyanbridge",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")],
      resources: [.process("PrivacyInfo.xcprivacy")],
      swiftSettings: [.unsafeFlags(["-F", vendor])],
      linkerSettings: [.unsafeFlags(["-F", vendor])]
    )
  ]
)
