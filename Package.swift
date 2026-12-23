// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Raymarch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "raymarch", targets: ["Raymarch"]),
        .executable(name: "raymarch-fan", targets: ["RaymarchFan"]),
    ],
    targets: [
        // Release builds optimize across the two modules, so the app's calls into the core are inlined
        // and its generics specialized as if they were one.
        .target(name: "RayLua"),
        .target(name: "SMC"),
        // Installed setuid root by the fans extension, so it links nothing but the SMC.
        .executableTarget(name: "RaymarchFan", dependencies: ["SMC"]),
        .target(name: "RaymarchCore", dependencies: ["RayLua"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .executableTarget(name: "Raymarch", dependencies: ["RaymarchCore", "SMC"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .testTarget(name: "RaymarchCoreTests", dependencies: ["RaymarchCore", "SMC"]),
        .testTarget(name: "RaymarchSecurityTests", dependencies: ["Raymarch", "RaymarchCore"]),
    ]
)
