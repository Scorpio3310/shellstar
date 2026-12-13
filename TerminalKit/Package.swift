// swift-tools-version:6.2
import PackageDescription
let package = Package(
    name: "OCLTerminalKit",
    platforms: [.macOS("27.0")],
    products: [.library(name: "OCLTerminalKit", type: .static, targets: ["OCLTerminalKit"])],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.6")],
    targets: [.target(name: "OCLTerminalKit", dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")])]
)
