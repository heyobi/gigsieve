// swift-tools-version:5.9
// OfferKit: everything Gigsieve decides, as plain Swift with tests.
// It never touches the network: the cost rules in CloudGate.swift are enforced here, not in the UI.
import PackageDescription

let package = Package(
    name: "OfferKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "OfferKit", targets: ["OfferKit"])],
    targets: [
        .target(name: "OfferKit"),
        .testTarget(name: "OfferKitTests", dependencies: ["OfferKit"]),
    ]
)
