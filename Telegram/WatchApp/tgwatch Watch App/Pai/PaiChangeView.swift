import SwiftUI
import UserNotifications
import WatchKit

/// A change card on the wrist (pai's docs/device-keys.md): its lines built from its record alone (`PaiChangeFormat`),
/// never from the box's words. A card this watch's key may sign (kind `card` or a browser task's grant: `watchSigns`)
/// is approved on this screen's Approve with the watch's device key (`PaiWatch.approve`), never from a notification's
/// button; any other card says "Approve on your iPhone" and hands it there. Deny needs no key.
struct PaiChangeView: View {
    /// Who asks, from the glance's need; nil when a notification opened it (the card's agent stands in).
    let from: String?
    let hash: String
    @State private var pai = PaiWatch.shared
    @State private var change: PaiGlance.Change?
    @State private var message: String?
    @State private var handed: String?
    @Environment(\.dismiss) private var dismiss

    private var busy: Bool { pai.answering.contains("change:\(hash)") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let who = from ?? change?.agent { Text(who).font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
                if let change {
                    card(change)
                } else if message == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if busy { ProgressView().frame(maxWidth: .infinity) }
                if let message { Text(message).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Approve")
        .task { load() }
    }

    @ViewBuilder private func card(_ change: PaiGlance.Change) -> some View {
        if let binding = change.binding {
            Text(binding.headline).font(.headline)
            if let quote = binding.quote { Text(quote).font(.footnote) }
            ForEach(Array(binding.lines.enumerated()), id: \.offset) { _, line in
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.label).font(.caption2).foregroundStyle(.secondary)
                    Text(line.value).font(.system(size: 12, design: .monospaced))
                }
            }
        } else {
            Text("This watch does not know what this card signs.").font(.footnote)
        }
        if !change.isPending {
            Text(change.status.capitalized).font(.footnote).foregroundStyle(.secondary)
        } else if change.watchSigns {
            Button { approve(change) } label: { Label("Approve", systemImage: "checkmark.seal.fill") }
                .tint(.green)
                .disabled(busy)
            deny
        } else {
            if let handed {
                Label(handed, systemImage: "iphone").font(.footnote).foregroundStyle(.blue)
            } else {
                Button { handOff() } label: { Label("Approve on your iPhone", systemImage: "iphone") }
                    .tint(.blue)
            }
            deny
        }
    }

    private var deny: some View {
        Button(role: .destructive) {
            message = nil
            pai.deny(hash: hash, done: settled)
        } label: { Label("Deny", systemImage: "xmark") }
            .disabled(busy)
    }

    private func load() {
        pai.change(hash) { result in
            switch result {
            case let .success(change): self.change = change
            case let .failure(error):
                change = nil
                message = (error as? PaiChangeCheck.Failure)?.localizedDescription ?? "Can't reach pai"
            }
        }
    }

    private func handOff() {
        message = nil
        pai.handOff(hash: hash) { error in
            if let error { message = error } else { handed = "Open on your iPhone: Paigram shows it now." }
        }
    }

    private func approve(_ change: PaiGlance.Change) {
        message = nil
        pai.approve(change, requested: hash, done: settled)
    }

    private func settled(_ error: String?) {
        if let error { message = error } else { dismiss() }
    }
}

/// The long look of a `pai.change` push on the wrist: the push's own words. Its category's Approve opens the card in
/// the watch app, where it is read from its record and signed; Deny goes to the box.
final class PaiChangeNotificationController: WKUserNotificationHostingController<PaiChangeNotificationView> {
    private var title = ""
    private var text = ""

    override var body: PaiChangeNotificationView {
        PaiChangeNotificationView(title: title, text: text)
    }

    override func didReceive(_ notification: UNNotification) {
        title = notification.request.content.title
        text = notification.request.content.body
    }
}

struct PaiChangeNotificationView: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).font(.footnote)
        }
    }
}
