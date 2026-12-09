// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "ReminderEventKitPrototype",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "eventkit-reminders-prototype", targets: ["EventKitAdapter"])],
    targets: [
        .target(name: "ReminderMapping"),
        .target(name: "MusicNative"),
        .target(name: "ReminderCore", dependencies: ["ReminderMapping"]),
        .executableTarget(name: "EventKitAdapter", dependencies: ["ReminderCore", "ReminderMapping", "MusicNative"]),
        .testTarget(name: "ReminderCoreTests", dependencies: ["ReminderCore"]),
        .testTarget(name: "ReminderMappingTests", dependencies: ["ReminderMapping"]) ,
        .testTarget(name: "EventKitAdapterTests", dependencies: ["EventKitAdapter", "ReminderMapping", "MusicNative"]),
        .testTarget(name: "MusicNativeTests", dependencies: ["MusicNative"])
    ]
)
