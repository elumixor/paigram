load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "PaiUI",
    module_name = "PaiUI",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/Postbox:Postbox",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/AlertUI:AlertUI",
        "//submodules/PromptUI:PromptUI",
        "//submodules/PaiGlance:PaiGlance",
        "//submodules/PaiPlaces:PaiPlaces",
        "//submodules/PaiSleep:PaiSleep",
        "//submodules/PaiCallRecording:PaiCallRecording",
        "//submodules/WallpaperBackgroundNode:WallpaperBackgroundNode",
        "//submodules/TelegramUI/Components/ChatTitleView",
        "//submodules/UIKitRuntimeUtils",
        "//submodules/TelegramUIPreferences",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "PaiUITestsLib",
    testonly = True,
    # LegacyComponents (under AccountContext) uses MediaPlayer; the app links it, a test bundle has to say so.
    linkopts = ["-framework", "MediaPlayer"],
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":PaiUI",
    ],
)

ios_test_runner(
    name = "PaiUITestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "PaiUITests",
    minimum_os_version = "16.0",
    runner = ":PaiUITestRunner",
    deps = [
        ":PaiUITestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
