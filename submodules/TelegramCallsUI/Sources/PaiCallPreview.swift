#if targetEnvironment(simulator)
import UIKit
import CallScreen
import ComponentFlow
import TelegramPresentationData
import Metal

public enum PaiCallPreview {
    public static func show(in root: UIView, strings: PresentationStrings, video: Bool) {
        let screen = PrivateCallScreen()
        screen.frame = root.bounds
        root.addSubview(screen)
        let file = URL(fileURLWithPath: NSTemporaryDirectory() + "desk-camera.mp4")
        let camera = video ? MTLCreateSystemDefaultDevice().flatMap { FileVideoSource(device: $0, url: file) } : nil
        let state = PrivateCallScreen.State(strings: strings, lifecycleState: video ? .ringing : .active(.init(startTime: Date().timeIntervalSince1970 - 84, signalInfo: .init(quality: 0.9), emojiKey: ["🌻","🍉","🦊","🚲"])), name: "Alexandra Montgomery", shortName: "Alexandra", avatarImage: nil, audioOutput: .speaker, canSwitchAudioOutput: true, isLocalAudioMuted: false, isRemoteAudioMuted: false, localVideo: camera, remoteVideo: nil, isRemoteBatteryLow: false, isEnergySavingEnabled: false, isConferencePossible: false, enableVideoSharpening: false, isTranscriptRecording: !video)
        screen.update(size: root.bounds.size, insets: root.safeAreaInsets, interfaceOrientation: .portrait, screenCornerRadius: 55, state: state, transition: .immediate)
    }
}
#endif
