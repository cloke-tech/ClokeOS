// swift-tools-version: 6.0
// Beispiel für xtool auf ClokeOS: wie die Vorlage von `xtool new`, aber mit UIKit statt SwiftUI (docs/ios-apps.md, "xtool")
import PackageDescription

let package = Package(
    name: "XDemo",
    platforms: [.iOS(.v17)],
    products: [.library(name: "XDemo", targets: ["XDemo"])],
    targets: [.target(name: "XDemo", swiftSettings: [.swiftLanguageMode(.v5)])]
)
