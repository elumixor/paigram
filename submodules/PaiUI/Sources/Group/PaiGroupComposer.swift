import PhotosUI
import SwiftUI

/// The group chat's composer: the message he answers, the pictures and files he attaches (`PaiGroupUploads`), his
/// words, and a mic that turns into Send once there is something to send. A voice message's transcript goes out as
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

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !uploads.isEmpty }

    var body: some View {
        VStack(spacing: 6) {
            if let replyTo { replyStrip(replyTo) }
            if !uploads.isEmpty { attachments }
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
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.bar)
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
            Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Color(.tertiarySystemFill), in: Circle())
        }
        .accessibilityLabel("Attach")
    }

    private var field: some View {
        TextField("Message", text: $text, axis: .vertical)
            .lineLimit(1 ... 6)
            .focused($focused)
            .font(.body)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(.separator).opacity(0.5), lineWidth: 0.5))
    }

    private var recording: some View {
        HStack(spacing: 10) {
            Button { voice.cancel() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38)
                    .background(Color(.tertiarySystemFill), in: Circle())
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
        .frame(height: 40)
        .padding(.horizontal, 4)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var actionButton: some View {
        Button(action: act) {
            Group {
                if transcribing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: canSend || voice.isRecording ? "arrow.up" : "mic.fill").font(.system(size: 17, weight: .bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(voice.isRecording ? Color.paiRecording : Color.accentColor, in: Circle())
            .contentTransition(.opacity)
        }
        .buttonStyle(PaiPressStyle())
        .disabled(transcribing)
        .accessibilityLabel(canSend || voice.isRecording ? "Send" : "Record a voice message")
    }

    private func replyStrip(_ row: PaiLogMessage) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color.accentColor).frame(width: 3).clipShape(Capsule())
            VStack(alignment: .leading, spacing: 1) {
                Text(row.from == "user" ? "You" : PaiChat.agent(row.from)?.name ?? row.from).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                Text(row.firstLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { replyTo = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
        }
        .frame(height: 34)
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(uploads.enumerated()), id: \.offset) { index, upload in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if upload.isImage, let image = UIImage(data: upload.data) {
                                Image(uiImage: image).resizable().scaledToFill()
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
            let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
            guard jpeg.count <= PaiGroupUploads.maxBytes else { throw PaiGroupUploads.Refusal.tooLarge(name: "A photo") }
            return PaiUpload(name: "photo-\(UUID().uuidString.prefix(8)).jpg", mediaType: "image/jpeg", data: jpeg)
        }
    }

    private func attach(file url: URL) {
        attach { try await PaiGroupUploads.read(file: url) }
    }

    /// One attachment read off the composer's turn: the count is checked before the read and again after it, since
    /// several picks load at once and only the append counts.
    private func attach(_ load: @escaping @MainActor () async throws -> PaiUpload?) {
        Task { @MainActor in
            do {
                guard uploads.count < PaiGroupUploads.maxCount else { throw PaiGroupUploads.Refusal.tooMany }
                guard let upload = try await load() else { return }
                guard uploads.count < PaiGroupUploads.maxCount else { throw PaiGroupUploads.Refusal.tooMany }
                uploads.append(upload)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
