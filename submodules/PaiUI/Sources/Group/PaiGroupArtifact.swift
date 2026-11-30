import SwiftUI

/// An HTML page an agent attached, drawn live in a sandboxed frame themed like the chat, clamped at 560 pt with
/// Expand; a UI mock's page carries its version and Approve & build under it.
@available(iOS 16.0, *)
struct PaiGroupArtifact: View {
    let artifact: PaiArtifact
    @Environment(\.colorScheme) private var scheme
    @State private var height = PaiArtifacts.placeholderHeight
    @State private var clamped = false
    @State private var mocks = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(artifact.heading).font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            PaiArtifactFrame(file: artifact.file, theme: theme) { measure() }
                .frame(height: height)
            if clamped {
                Button(PaiArtifacts.isExpanded(artifact.file) ? "Collapse" : "Expand") {
                    PaiArtifacts.toggleExpanded(artifact.file)
                    withAnimation(.easeInOut(duration: 0.25)) { measure() }
                }
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            if let mock = artifact.mock {
                Divider()
                mockFoot(mock).padding(10)
            }
        }
        .frame(maxWidth: 340)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear(perform: measure)
        .onReceive(NotificationCenter.default.publisher(for: PaiMocks.changed)) { _ in mocks += 1 }
    }

    private func measure() {
        let frame = PaiArtifacts.frameHeight(artifact.file)
        height = frame.height
        clamped = frame.clamped
    }

    private var theme: PaiArtifacts.Theme {
        let dark = scheme == .dark
        return PaiArtifacts.Theme(dark: dark, ink: .label, muted: .secondaryLabel, surface: .secondarySystemBackground, line: .separator, accent: .tintColor)
    }

    @ViewBuilder private func mockFoot(_ mock: PaiMockRef) -> some View {
        let _ = mocks
        HStack {
            Text("Mock v\(mock.version)").font(.caption.weight(.semibold))
            Spacer()
            switch PaiMockFoot.of(mock, state: PaiMocks.state(mock.id)) {
            case .approved:
                Label("Approved · building", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
            case let .approvable(ready):
                Button(PaiMocks.isApproving(mock.id) ? "Approving…" : "Approve & build") {
                    Task { await PaiMocks.approve(mock.id, version: mock.version) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .disabled(!ready || PaiMocks.isApproving(mock.id))
            case let .replaced(by):
                Text("Replaced by v\(by)").font(.caption).foregroundStyle(.secondary)
            }
        }
        if let error = PaiMocks.error(mock.id) {
            Text(error).font(.caption).foregroundStyle(.red)
        }
    }
}

/// The page's web view; it says when the page's height changed.
@available(iOS 16.0, *)
private struct PaiArtifactFrame: UIViewRepresentable {
    let file: String
    let theme: PaiArtifacts.Theme
    let resized: () -> Void

    func makeUIView(context: Context) -> PaiArtifactView {
        let view = PaiArtifactView(frame: .zero)
        view.onHeight = { _, _ in DispatchQueue.main.async { resized() } }
        return view
    }

    func updateUIView(_ view: PaiArtifactView, context: Context) {
        view.load(file: file, theme: theme)
    }
}
