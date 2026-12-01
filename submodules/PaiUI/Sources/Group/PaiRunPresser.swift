import SwiftUI

/// One run card's answers to the box: a press on a step's button (with the code or words typed), a passkey step's
/// approve (the system passkey sheet, the challenge minted at the tap) or deny, and his Cancel. Each answer leaves every
/// indicator at once (`PaiSettled`, the step's need id) and reads "Starting…" until the run's redraw takes it off
/// `needs_you`; a refusal comes back on the step in red and the need returns.
@available(iOS 16.0, *)
@MainActor
final class PaiRunPresser: ObservableObject {
    /// The key of an error about the run itself, not one step (a refused Cancel).
    static let runError = ""
    /// How long Cancel waits for its confirming second tap.
    private static let confirmWindow: Duration = .seconds(4)

    /// The step whose answer is on its way.
    @Published private(set) var busy: String?
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var confirmingCancel = false

    private let run: Int

    init(run: Int) {
        self.run = run
    }

    func press(_ step: PaiRun.Step, _ button: PaiRun.Button, text: String?) {
        let run = run
        answer(step) { try await PaiHost.store.client.press(run: run, step: step.id, button: button.id, text: text) }
    }

    /// Approves a passkey step's change: the box mints the challenge now, this phone's passkey signs it.
    func approve(_ step: PaiRun.Step, hash: String) {
        answer(step) { try await PaiPasskeys.approve(hash) }
    }

    func deny(_ step: PaiRun.Step, hash: String) {
        answer(step) { try await PaiPasskeys.deny(hash) }
    }

    /// The first tap arms it, a second within the window cancels the run.
    func cancel() {
        guard confirmingCancel else {
            confirmingCancel = true
            Task { [weak self] in
                try? await Task.sleep(for: Self.confirmWindow)
                self?.confirmingCancel = false
            }
            return
        }
        confirmingCancel = false
        errors[Self.runError] = nil
        let run = run
        Task {
            do {
                try await PaiHost.store.client.cancel(run: run)
            } catch {
                errors[Self.runError] = error.localizedDescription
            }
        }
    }

    /// The run as the box redrew it: an answered step left `needs_you`, so its "Starting…" ends.
    func redrawn(_ run: PaiRun) {
        guard let busy, run.steps.first(where: { $0.id == busy })?.state != .needsYou else { return }
        self.busy = nil
    }

    private func answer(_ step: PaiRun.Step, _ send: @escaping () async throws -> Void) {
        let key = PaiRun.needId(run: run, step: step.id)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        busy = step.id
        errors[step.id] = nil
        PaiSettled.add(key)
        Task {
            do {
                try await send()
            } catch {
                busy = nil
                PaiHost.store.unsettle(key)
                // A passkey sheet he closed is no failure: the step just waits again.
                if !(error is CancellationError) { errors[step.id] = error.localizedDescription }
            }
        }
    }
}
