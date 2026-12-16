import Foundation
import SwiftUI

/// The daemon's context, usage and health, loaded together: Settings › pai's status and usage, and the profile's lists
/// of what the sessions are given.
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
