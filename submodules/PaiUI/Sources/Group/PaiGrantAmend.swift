import PaiGlance
import SwiftUI
import UIKit

/// "Change cap or time" on a grant card still waiting for his tap (docs/browser.md "The box", the web's
/// `GrantAmend.svelte`): the cap in its own currency (a grant with none has none to change) and how long it holds
/// after the tap, picked from steps between the task's limits, its own time among them. Save sends only what changed
/// (`POST /browser-tasks/<task>/grant`): the box withdraws the card as superseded and posts the new record into the same
/// step, which the run's redraw brings. A cap is read as pai reads one (`PaiAmount.cap`), so a malformed one is refused
/// here; a ',' from a comma region's decimal pad is read as '.'. The box's refusal shows under the fields.
@available(iOS 16.0, *)
enum PaiGrantAmend {
    /// Opens the form for the grant card `change`; false when it is no grant pai can amend.
    @MainActor
    @discardableResult
    static func open(_ change: PaiChange) -> Bool {
        guard let task = change.grant?.taskId, let args = change.record?["args"], let minutes = args["minutes"]?.int else { return false }
        let cap = args["cap"]?["amount"]?.int.flatMap { amount in args["cap"]?["currency"]?.string.map { (amount, $0) } }
        weak var presented: UIViewController?
        let controller = UIHostingController(rootView: PaiGrantAmendView(task: task, cap: cap, minutes: minutes) { presented?.dismiss(animated: true) })
        presented = controller
        return PaiModal.present(controller)
    }
}

@available(iOS 16.0, *)
private struct PaiGrantAmendView: View {
    let task: Int
    /// The cap in minor units and its currency.
    let cap: (amount: Int64, currency: String)?
    let minutes: Int64
    let close: () -> Void

    @State private var typed: String
    @State private var chosen: Int64
    @State private var busy = false
    @State private var error: String?

    private static let steps: [Int64] = [15, 30, 60, 120, 240, 480, 720]

    init(task: Int, cap: (amount: Int64, currency: String)?, minutes: Int64, close: @escaping () -> Void) {
        self.task = task
        self.cap = cap
        self.minutes = minutes
        self.close = close
        _typed = State(initialValue: cap.flatMap { try? PaiAmount.major($0.amount, currency: $0.currency) } ?? "")
        _chosen = State(initialValue: minutes)
    }

    private var times: [Int64] { Set(Self.steps + [minutes]).filter { PaiGrant.minutes.contains($0) }.sorted() }

    var body: some View {
        NavigationStack {
            Form {
                if let cap {
                    Section("Spending cap") {
                        HStack {
                            TextField("Amount", text: $typed).keyboardType(.decimalPad).monospacedDigit()
                            Text(cap.currency).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Holds after you approve") {
                    Picker("For", selection: $chosen) {
                        ForEach(times, id: \.self) { Text(PaiGrantFormat.minutes(.int($0))).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .disabled(busy)
            .navigationTitle(cap == nil ? "Change time" : "Change cap or time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("Save") { Task { await save() } }.fontWeight(.semibold) }
                }
            }
        }
    }

    @MainActor
    private func save() async {
        error = nil
        var newCap: (amount: String, currency: String)?
        if let cap {
            let entered = typed.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard let read = try? PaiAmount.cap(amount: entered, currency: cap.currency) else {
                error = "The cap is an amount in \(cap.currency), like \((try? PaiAmount.major(cap.amount, currency: cap.currency)) ?? "100")."
                return
            }
            if read.amount != cap.amount { newCap = (entered, cap.currency) }
        }
        let newMinutes = chosen == minutes ? nil : chosen
        guard newCap != nil || newMinutes != nil else { return close() }
        busy = true
        defer { busy = false }
        do {
            try await PaiHost.store.client.amendGrant(task: task, cap: newCap, minutes: newMinutes)
            close()
        } catch {
            self.error = PaiApprove.words(error)
        }
    }
}
