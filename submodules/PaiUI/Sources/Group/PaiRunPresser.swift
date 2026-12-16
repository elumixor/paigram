import SwiftUI

/// One run card's answers to the box: a press on a step's button (with the code or words typed), an approve step's
/// approve (the card's screen, `PaiApprove`) or deny, and his Cancel; and a step's Watch live (`PaiLiveView`). Each
/// answer leaves every indicator at once (`PaiAnswer`, the step's need id) and reads "Starting…" until the run's redraw
/// takes it off `needs_you`; a refusal comes back on the step in red and the need returns.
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

    /// Opens the step's card on its screen, approved there with this iPhone's key (or denied there).
    func approve(_ step: PaiRun.Step, hash: String) {
        answer(step) {
            guard await PaiApprove.approve(hash) != .closed else { throw CancellationError() }
        }
    }

    func deny(_ step: PaiRun.Step, hash: String) {
        answer(step) { try await PaiApprove.deny(hash) }
    }

    /// The step's page live in the app's own web view; why it would not open, on the step in red.
    func watch(_ step: PaiRun.Step) {
        guard let live = step.live else { return }
        errors[step.id] = nil
        Task {
            do {
                try await PaiLiveView.open(live)
            } catch {
                errors[step.id] = PaiApprove.words(error)
            }
        }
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
        busy = step.id
        errors[step.id] = nil
        Task {
            switch await PaiAnswer.send(need: key, send) {
            case .sent:
                break
            case .closed:
                busy = nil
            case let .refused(reason):
                busy = nil
                errors[step.id] = reason
            }
        }
    }
}
