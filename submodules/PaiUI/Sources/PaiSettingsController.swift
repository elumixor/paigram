import AccountContext
import AsyncDisplayKit
import Display
import Foundation
import PaiCallRecording
import SwiftUI
import TelegramPresentationData
import UIKit

/// pai's settings, a row of pai's profile: the daemon it talks to, what runs, the limits and what the sessions cost,
/// and signing out. What the sessions are given (tools, skills, instructions, memories) are rows of the profile itself
/// (`PaiProfile.swift`), which open `ContextListView` below.
@available(iOS 16.0, *)
public final class PaiSettingsController: PaiHostedController {
    public override init(context: AccountContext) {
        super.init(context: context)
        let close: () -> Void = { [weak self] in self?.dismiss() }
        self.host(PaiSignInGate(close: close) {
            SettingsView(store: PaiHost.store, settings: PaiSettingsStore(), close: close)
        })
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// The daemon's context, usage and health, loaded together when the screen opens.
@available(iOS 16.0, *)
final class PaiSettingsStore: ObservableObject {
    @Published private(set) var context: PaiContext?
    @Published private(set) var usage: PaiUsage?
    @Published private(set) var health: PaiHealth?
    @Published private(set) var error: String?
    @Published private(set) var isLoading = false
    private let client = PaiClient()

    func items(_ kind: String) -> [PaiContextItem] { (context?.items ?? []).filter { $0.kind == kind } }
    func item(_ id: String) -> PaiContextItem? { context?.items.first { $0.id == id } }

    @MainActor func save(_ item: PaiContextItem, text: String) async throws {
        let saved = try await client.saveContext(name: item.name, text: text)
        guard var context else { return }
        context = PaiContext(items: context.items.map { $0.id == saved.id ? saved : $0 }, sessions: context.sessions)
        self.context = context
    }

    @MainActor func load() async {
        isLoading = context == nil
        defer { isLoading = false }
        // Each on its own: one call failing must not hide what the others brought back.
        let client = self.client
        async let health = attempt { try await client.health() }
        async let context = attempt { try await client.context() }
        async let usage = attempt { try await client.usage() }
        var failures: [Error] = []
        switch await health {
        case let .success(value): self.health = value
        case let .failure(error): failures.append(error)
        }
        switch await context {
        case let .success(value): self.context = value
        case let .failure(error): failures.append(error)
        }
        switch await usage {
        case let .success(value):
            self.usage = value
            PaiChat.usage = value
        case let .failure(error): failures.append(error)
        }
        error = failures.first { !($0 is CancellationError) }?.localizedDescription
    }
}

private func attempt<T>(_ body: () async throws -> T) async -> Result<T, Error> {
    do {
        return .success(try await body())
    } catch {
        return .failure(error)
    }
}

@available(iOS 16.0, *)
struct SettingsView: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var settings: PaiSettingsStore
    /// The device rows' model, here so pull to refresh reloads it too.
    @StateObject private var device = PaiDeviceModel()
    let close: () -> Void

    var body: some View {
        NavigationStack {
            List {
                header
                statusSection
                usageSection
                PaiCallsSection()
                PaiDeviceSection(model: device)
                PaiPlacesSection()
                PaiSleepSection()
                PaiSignOutSection()
            }
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(action: close) { Image(systemName: "chevron.left") } }
                ToolbarItem(placement: .topBarTrailing) {
                    if let error = settings.error ?? store.connectionError { Image(systemName: "bolt.slash").foregroundStyle(.red).help(error) }
                }
            }
            .refreshable {
                async let devices: Void = device.load()
                await settings.load()
                await devices
            }
        }
        .task {
            store.start()
            await settings.load()
        }
    }

    private var header: some View {
        Section {
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "sparkle").font(.system(size: 40, weight: .medium)).foregroundStyle(.white)
                }
                .frame(width: 96, height: 96)
                Text("pai").font(.title2.weight(.semibold))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
        }
    }

    private var subtitle: String {
        guard let health = settings.health else { return settings.error ?? (settings.isLoading ? "connecting…" : PaiSecrets.baseURL) }
        return "\(health.version) · \(health.host.hostname)"
    }

    private var statusSection: some View {
        Section {
            SettingsRow(symbol: "person.2.fill", color: .green, title: "Threads", value: threadsValue)
            if let health = settings.health {
                SettingsRow(symbol: "clock.fill", color: .gray, title: "Uptime", value: Self.duration(health.uptime))
            }
        } header: {
            Text("Status")
        }
    }

    private var threadsValue: String {
        let running = store.running.count, waiting = store.waiting.count
        var parts: [String] = []
        if running > 0 { parts.append("\(running) running") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        return parts.isEmpty ? "idle" : parts.joined(separator: " · ")
    }

    @ViewBuilder private var usageSection: some View {
        if let usage = settings.usage {
            Section {
                if usage.windows.isEmpty {
                    SettingsRow(symbol: "speedometer", color: .gray, title: "Limits", value: "—")
                }
                ForEach(usage.windows) { window in
                    UsageRow(window: window)
                }
                if let line = usage.holdLine {
                    Text(line).font(.footnote).foregroundStyle(.secondary)
                }
                if let cost = usage.costUsd {
                    SettingsRow(symbol: "dollarsign.circle.fill", color: .mint, title: "Sessions cost", value: String(format: "$%.2f", cost))
                }
            } header: {
                Text("Usage")
            } footer: {
                if let error = usage.error { Text(error) } else if let via = usage.via { Text("Limits read through \(via).") }
            }
        }
    }

    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(s / 86400)d \(s % 86400 / 3600)h"
    }
}

/// The "Transcribe calls" switch: on (the default), every 1:1 Telegram call is recorded from the moment it connects
/// and sent to pai, which posts its summary and transcript in the root agent's chat (the group chat).
@available(iOS 16.0, *)
struct PaiCallsSection: View {
    @State private var transcribe = CallRecordingSettings.isEnabled

    var body: some View {
        Section {
            Toggle(isOn: $transcribe) {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 29, height: 29)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("Transcribe calls")
                }
            }
            .onChange(of: transcribe) { CallRecordingSettings.isEnabled = $0 }
        } header: {
            Text("Calls")
        } footer: {
            Text("Records every Telegram call and posts its transcript to General. Stop it during a call with the transcript button.")
        }
    }
}

/// A row in Telegram's settings style: a coloured square icon, a title, a value on the right.
@available(iOS 16.0, *)
struct SettingsRow: View {
    let symbol: String
    let color: Color
    let title: String
    var value: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
            Spacer()
            if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
}

/// One limit window: a ring for how much of it is used (like the menu bar app's quota rings), the name,
/// and when it resets.
@available(iOS 16.0, *)
struct UsageRow: View {
    let window: PaiUsageWindow

    private var resetDate: Date? { window.resetDate }

    private var resets: String? {
        guard let date = resetDate, date.timeIntervalSinceNow > 0 else { return nil }
        return "resets in \(SettingsView.duration(date.timeIntervalSinceNow))"
    }

    /// How much of the window's own length is still left before it resets, for the ring's outer arc.
    private var timeRemainingFraction: Double? {
        guard let date = resetDate, window.length > 0 else { return nil }
        return min(max(date.timeIntervalSinceNow / window.length, 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            UsageRing(percent: window.percent, timeRemainingFraction: timeRemainingFraction)
            VStack(alignment: .leading, spacing: 2) {
                Text(window.name)
                if let resets { Text(resets).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

/// Two concentric arcs, the way the menu bar app draws a quota: the thin outer one counts down the
/// window's own time left, the thicker inner one is how much of it has been used.
@available(iOS 16.0, *)
private struct UsageRing: View {
    let percent: Double
    let timeRemainingFraction: Double?

    private var usedFraction: Double { min(max(percent, 0), 100) / 100 }
    private var color: Color { percent >= 90 ? .red : percent >= 70 ? .paiWaiting : .accentColor }

    var body: some View {
        ZStack {
            if let timeRemainingFraction {
                Circle().stroke(Color(.tertiarySystemFill), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: timeRemainingFraction)
                    .stroke(Color.secondary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Circle().stroke(Color(.tertiarySystemFill), lineWidth: 5).padding(5)
            Circle()
                .trim(from: 0, to: usedFraction)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(5)
            Text("\(Int(percent))%").font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary)
        }
        .frame(width: 40, height: 40)
    }
}

/// Everything of one kind: tools expanding in place with what each does, the rest opening on their text.
@available(iOS 16.0, *)
struct ContextListView: View {
    let kind: String
    let title: String
    @ObservedObject var settings: PaiSettingsStore
    @State private var expanded: Set<String> = []

    private var items: [PaiContextItem] { settings.items(kind) }

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableCompat(symbol: "tray", title: "Nothing here", detail: kind == "tool" ? "No session has started yet; tools are known once one has." : "")
            }
            ForEach(items) { item in
                if kind == "tool" {
                    toolServer(item)
                } else {
                    NavigationLink(value: ContextItemRoute(id: item.id)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.body)
                            if !item.description.isEmpty { Text(item.description).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                            Text(surfaces(item)).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func surfaces(_ item: PaiContextItem) -> String {
        item.surfaces.isEmpty ? "not loaded anywhere" : item.surfaces.joined(separator: ", ")
    }

    private func toolServer(_ item: PaiContextItem) -> some View {
        Section {
            Button {
                if expanded.contains(item.id) { expanded.remove(item.id) } else { expanded.insert(item.id) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.body).foregroundStyle(.primary)
                        Text(item.description).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded.contains(item.id) ? 90 : 0))
                }
            }
            if expanded.contains(item.id) {
                ForEach(item.tools ?? item.lines.map { PaiContextItem.Tool(name: $0, description: nil) }) { tool in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.name).font(.paiMono)
                        if let description = tool.description, !description.isEmpty {
                            Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }
}

@available(iOS 16.0, *)
struct ContextItemRoute: Hashable {
    let id: String
}

/// The text of one instruction, memory or skill, rendered; an editable one opens in an editor and saves back.
@available(iOS 16.0, *)
struct ContextDetailView: View {
    let id: String
    @ObservedObject var settings: PaiSettingsStore
    @State private var editing = false
    @State private var draft = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var item: PaiContextItem? { settings.item(id) }

    var body: some View {
        Group {
            if let item {
                if editing {
                    editor
                } else {
                    reader(item)
                }
            } else {
                ContentUnavailableCompat(symbol: "doc", title: "Gone", detail: "This item is no longer listed.")
            }
        }
        .navigationTitle(item?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let item, item.editable {
                ToolbarItem(placement: .topBarTrailing) {
                    if editing {
                        HStack(spacing: 14) {
                            Button("Cancel") { editing = false }
                            Button(saving ? "Saving…" : "Save") { save(item) }.fontWeight(.semibold).disabled(saving)
                        }
                    } else {
                        Button("Edit") {
                            draft = item.body ?? ""
                            editing = true
                            focused = true
                        }
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(editing)
    }

    private func reader(_ item: PaiContextItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !item.description.isEmpty { Text(item.description).font(.footnote).foregroundStyle(.secondary) }
                Text(item.source).font(.paiMonoSmall).foregroundStyle(.tertiary).textSelection(.enabled)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Divider()
                if (item.body ?? "").isEmpty {
                    Text("(empty)").foregroundStyle(.tertiary)
                } else {
                    MarkdownView(text: item.body!)
                }
            }
            .padding(16)
        }
    }

    private var editor: some View {
        TextEditor(text: $draft)
            .font(.paiMono)
            .focused($focused)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
            .background(Color(.systemBackground))
            .overlay(alignment: .bottom) {
                if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(8).frame(maxWidth: .infinity).background(.thinMaterial) }
            }
    }

    private func save(_ item: PaiContextItem) {
        saving = true
        error = nil
        Task { @MainActor in
            defer { saving = false }
            do {
                try await settings.save(item, text: draft)
                editing = false
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
