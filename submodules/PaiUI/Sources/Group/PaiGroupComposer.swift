import PhotosUI
import SwiftUI

/// The group chat's composer, Telegram's floating glass panel in his theme's input colours: the message he answers, the
/// pictures and files he attaches (`PaiGroupUploads`, behind the paperclip), his words (an `@` offers the agents to
/// name, `PaiMentions`), and a mic that turns into Send once there is something to send. A voice message's transcript goes out as
/// his words on its own, leaving what he typed or attached meanwhile in the composer; leaving the screen mid-recording
/// discards it.
@available(iOS 16.0, *)
struct PaiGroupComposer: View {
    @ObservedObject var chat: PaiGroupStore
    @Binding var replyTo: PaiLogMessage?
    @StateObject private var voice = PaiVoiceRecorder()
    @State private var text = ""
    @State private var uploads: [PaiUpload] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var picksPhotos = false
    @State private var picksFiles = false
    @State private var transcribing = false
    @State private var error: String?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.paiLook) private var look

    private static let control: CGFloat = 40
    private static let fieldShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !uploads.isEmpty }

    var body: some View {
        VStack(spacing: 6) {
            if let replyTo { replyStrip(replyTo) }
            if !uploads.isEmpty { attachments }
            if focused, let query = PaiMentions.query(in: text) {
                let found = PaiMentions.suggestions(for: query, among: PaiChat.agents)
                if !found.isEmpty { mentions(found) }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if voice.isRecording {
                    recording
                } else {
                    attachMenu
                    field
                }
                actionButton
            }
            .padding(.horizontal, 10)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
        .photosPicker(isPresented: $picksPhotos, selection: $photos, maxSelectionCount: max(1, PaiGroupUploads.maxCount - uploads.count), matching: .images)
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case let .success(urls) = result else { return }
            for url in urls { attach(file: url) }
        }
        .onChange(of: photos) { items in
            photos = []
            for item in items { attach(photo: item) }
        }
        .onDisappear { voice.cancel() }
    }

    private var attachMenu: some View {
        Menu {
            Button { picksPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            Button { picksFiles = true } label: { Label("Files", systemImage: "folder") }
        } label: {
            Image(systemName: "paperclip").font(.system(size: 19, weight: .medium))
                .foregroundStyle(look.panelControl)
                .frame(width: Self.control, height: Self.control)
                .paiGlass(in: Circle())
        }
        .accessibilityLabel("Attach")
    }

    private var field: some View {
        TextField("", text: $text, prompt: Text("Message").foregroundColor(look.placeholder), axis: .vertical)
            .lineLimit(1 ... 6)
            .focused($focused)
            .font(.body)
            .foregroundStyle(look.fieldText)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .paiGlass(in: Self.fieldShape)
    }

    private var recording: some View {
        HStack(spacing: 10) {
            Button { voice.cancel() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(look.panelControl)
                    .frame(width: Self.control, height: Self.control)
            }
            .accessibilityLabel("Discard voice message")
            // The voice's level: the dot swells with it, or with less motion only brightens.
            Circle().fill(Color.paiRecording).frame(width: 10, height: 10)
                .scaleEffect(reduceMotion ? 1 : 1 + CGFloat(voice.level) * 0.6)
                .opacity(reduceMotion ? 0.4 + Double(voice.level) * 0.6 : 1)
                .animation(.easeOut(duration: 0.08), value: voice.level)
            if let started = voice.startedAt {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(PaiGroupWorkingLine.elapsed(context.date.timeIntervalSince(started))).font(.body.monospacedDigit())
                }
            }
            Spacer()
        }
        .frame(height: Self.control)
        .padding(.horizontal, 4)
        .paiGlass(in: Self.fieldShape)
    }

    private var actionButton: some View {
        let sends = canSend || voice.isRecording
        return Button(action: act) {
            Group {
                if transcribing {
                    ProgressView().tint(look.sendForeground)
                } else {
                    Image(systemName: sends ? "arrow.up" : "mic").font(.system(size: sends ? 18 : 20, weight: sends ? .bold : .medium))
                }
            }
            .foregroundStyle(sends ? look.sendForeground : look.panelControl)
            .frame(width: Self.control, height: Self.control)
            .background(voice.isRecording ? Color.paiRecording : sends ? look.sendFill : .clear, in: Circle())
            .paiGlass(in: Circle())
            .contentTransition(.opacity)
        }
        .buttonStyle(PaiPressStyle())
        .disabled(transcribing)
        .accessibilityLabel(sends ? "Send" : "Record a voice message")
    }

    /// The agents the `@` word matches; a tap names one.
    private func mentions(_ agents: [PaiAgent]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(agents) { agent in
                Button { text = PaiMentions.complete(text, with: agent) } label: {
                    HStack(spacing: 10) {
                        AgentFace(who: .of(agent), size: 28)
                        Text(agent.name).font(.body.weight(.semibold)).foregroundStyle(look.fieldText)
                        if let role = agent.role {
                            Text(role).font(.subheadline).foregroundStyle(look.placeholder).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .paiGlass(in: Self.fieldShape)
        .padding(.horizontal, 10)
        .transition(.opacity)
    }

    private func replyStrip(_ row: PaiLogMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 15)).foregroundStyle(look.accent)
            PaiQuote(name: row.from == "user" ? "You" : PaiChat.agent(row.from)?.name ?? row.from, excerpt: row.firstLine, color: row.from == "user" ? look.accent : PaiAgentColor.name(row.from))
            Button { replyTo = nil } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(look.panelControl) }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .paiGlass(in: Self.fieldShape)
        .padding(.horizontal, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(uploads.enumerated()), id: \.offset) { index, upload in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let thumbnail = upload.thumbnail {
                                Image(uiImage: thumbnail).resizable().scaledToFill()
                            } else {
                                VStack(spacing: 4) {
                                    Image(systemName: "doc.fill").font(.title3)
                                    Text(upload.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .padding(6)
                            }
                        }
                        .frame(width: 64, height: 64)
                        .background(Color(.tertiarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button { uploads.remove(at: index) } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 5, y: -5)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4)
        }
    }

    private func act() {
        error = nil
        if voice.isRecording {
            sendVoice()
        } else if canSend {
            send()
        } else {
            Task { if await !voice.start() { error = "The microphone is off for Paigram in Settings." } }
        }
    }

    /// What he typed and attached, as one message.
    private func send() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        chat.send(text: text.trimmingCharacters(in: .whitespacesAndNewlines), uploads: uploads, replyTo: replyTo?.id)
        text = ""
        uploads = []
        replyTo = nil
    }

    /// The voice message's transcript as a message of its own; the field and attachments stay as they are.
    private func sendVoice() {
        guard let audio = voice.finish() else { return }
        transcribing = true
        Task { @MainActor in
            defer { transcribing = false }
            do {
                let words = try await PaiHost.store.client.transcribe(audio: audio, mediaType: PaiVoiceRecorder.mediaType)
                guard !words.isEmpty else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                chat.send(text: words, uploads: [], replyTo: replyTo?.id)
                replyTo = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func attach(photo item: PhotosPickerItem) {
        attach {
            guard let data = try await item.loadTransferable(type: Data.self) else { return nil }
            return try await PaiGroupUploads.photo(data)
        }
    }

    private func attach(file url: URL) {
        attach { try await PaiGroupUploads.read(file: url) }
    }

    /// One attachment read off the composer's turn: the limits are checked before the read and again after it, since
    /// several picks load at once and only the append counts.
    private func attach(_ load: @escaping @MainActor () async throws -> PaiUpload?) {
        Task { @MainActor in
            do {
                try PaiGroupUploads.admit(nil, to: uploads)
                guard let upload = try await load() else { return }
                try PaiGroupUploads.admit(upload, to: uploads)
                uploads.append(upload)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
