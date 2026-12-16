// swift-tools-version:6.2
import PackageDescription
let package = Package(
    name: "ShellstarTerminalKit",
    platforms: [.macOS("26.0")],
    products: [.library(name: "ShellstarTerminalKit", type: .static, targets: ["ShellstarTerminalKit"])],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.6")],
    targets: [.target(name: "ShellstarTerminalKit", dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")])]
)
