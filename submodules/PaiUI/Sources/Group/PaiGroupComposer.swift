import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The group chat's composer: the message he answers, the pictures and files he attaches, his words, and a mic that
/// turns into Send once there is something to send. A voice message's transcript goes out as his words.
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
        .photosPicker(isPresented: $picksPhotos, selection: $photos, maxSelectionCount: 6, matching: .images)
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case let .success(urls) = result else { return }
            for url in urls { attach(file: url) }
        }
        .onChange(of: photos) { items in
            photos = []
            for item in items { attach(photo: item) }
        }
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
            Circle().fill(Color.paiRecording).frame(width: 10, height: 10)
                .scaleEffect(1 + CGFloat(voice.level) * 0.6)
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
            send(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            Task { if await !voice.start() { error = "The microphone is off for Paigram in Settings." } }
        }
    }

    private func send(_ words: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        chat.send(text: words, uploads: uploads, replyTo: replyTo?.id)
        text = ""
        uploads = []
        replyTo = nil
    }

    private func sendVoice() {
        guard let audio = voice.finish() else { return }
        transcribing = true
        Task { @MainActor in
            defer { transcribing = false }
            do {
                let words = try await PaiClient().transcribe(audio: audio, mediaType: PaiVoiceRecorder.mediaType)
                guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                send(words)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func attach(photo item: PhotosPickerItem) {
        Task { @MainActor in
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
            uploads.append(PaiUpload(name: "photo-\(uploads.count + 1).jpg", mediaType: "image/jpeg", data: jpeg))
        }
    }

    private func attach(file url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        uploads.append(PaiUpload(name: url.lastPathComponent, mediaType: type, data: data))
    }
}
