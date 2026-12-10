// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Retriever",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Retriever", targets: ["Retriever"])],
    targets: [.executableTarget(name: "Retriever"), .testTarget(name: "RetrieverTests", dependencies: ["Retriever"])]
)
