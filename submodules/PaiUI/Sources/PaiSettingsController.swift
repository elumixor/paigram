import AccountContext
import Combine
import CoreLocation
import Display
import Foundation
import ItemListUI
import PaiCallRecording
import PaiGlance
import PaiPlaces
import PaiSleep
import PresentationDataUtils
import SwiftSignalKit
import TelegramPresentationData
import UIKit

/// Settings › pai, on Telegram's item list: the box it talks to and what runs, the limits and what the sessions cost,
/// the device keys (`PaiDevices.swift`: each paired iPhone, Apple Watch and Mac and whether it approves, Pair this
/// iPhone, Add Apple Watch, a tap confirming a new device), Unlock and Lock now, the kill switch's Resume, the calls,
/// places and sleep switches, and signing out. Signed out, only the way to sign in. Kept current on every appear and by
/// what the stores it reads publish. What the sessions are given (tools, skills, instructions, memories) are rows of
/// pai's profile (`PaiProfile.swift`).
@available(iOS 16.0, *)
public func paiSettingsController(context: AccountContext) -> ViewController {
    MainActor.assumeIsolated { PaiSettingsScreen(context: context).makeController() }
}

@available(iOS 16.0, *)
@MainActor
private final class PaiSettingsScreen {
    private let context: AccountContext
    private let store = PaiHost.store
    private let settings = PaiSettingsStore()
    private let devices = PaiDeviceModel()
    private let places = PaiPlacesMonitor.shared
    private let sleep = PaiSleepMonitor.shared
    /// Bumped whenever something the rows read changed.
    private let changed = ValuePromise<Int>(0, ignoreRepeated: false)
    private var version = 0
    private var subscriptions: Set<AnyCancellable> = []
    private weak var controller: ItemListController?

    private static let unlockWindows: [(String, Int)] = [("15 minutes", 15), ("1 hour", 60), ("4 hours", 240)]

    init(context: AccountContext) {
        self.context = context
        let publishers: [AnyPublisher<Void, Never>] = [
            store.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            settings.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            devices.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            places.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            sleep.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: PaiAuth.didChange).map { _ in }.eraseToAnyPublisher(),
        ]
        // objectWillChange fires before the change: the rows are read on the next turn of the main queue.
        Publishers.MergeMany(publishers)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
            .store(in: &subscriptions)
    }

    func makeController() -> ItemListController {
        let arguments = PaiListArguments(tap: { [weak self] key in
            MainActor.assumeIsolated { self?.tap(key) }
        }, toggle: { [weak self] key, on in
            MainActor.assumeIsolated { self?.toggle(key, on) }
        })
        let signal = combineLatest(context.sharedContext.presentationData, changed.get())
        |> deliverOnMainQueue
        |> map { [self] presentationData, _ in
            MainActor.assumeIsolated { paiListState(presentationData, title: .text("pai"), rows: self.rows(), arguments: arguments) }
        }
        let controller = ItemListController(context: context, state: signal)
        controller.didAppear = { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.controller = controller
        return controller
    }

    private func update() {
        version += 1
        changed.set(version)
    }

    private func refresh() {
        guard PaiAuth.isSignedIn else { return }
        store.start()
        Task { await settings.load() }
        devices.reload()
    }

    // MARK: Rows

    private func rows() -> PaiListRows {
        var rows = PaiListRows()
        guard PaiAuth.isSignedIn else {
            rows.section()
            rows.row("pai", "Not signed in")
            rows.button("Sign In to pai", key: "signin")
            rows.footer("Links this phone to your Desk account. You can revoke it at any time.")
            return rows
        }
        status(&rows)
        usage(&rows)
        deviceRows(&rows)
        commands(&rows)
        switches(&rows)
        rows.section()
        rows.button("Sign Out of pai", .destructive, key: "signout")
        return rows
    }

    private func status(_ rows: inout PaiListRows) {
        rows.section("Status")
        let box = settings.health.map { "\($0.version) · up \(paiDuration($0.uptime))" } ?? (settings.error == nil ? "Connecting…" : "Out of reach")
        rows.row("Box", box)
        let running = store.running.count, waiting = store.waiting.count
        let threads = [running > 0 ? "\(running) running" : nil, waiting > 0 ? "\(waiting) waiting" : nil].compactMap { $0 }
        rows.row("Threads", threads.isEmpty ? "idle" : threads.joined(separator: " · "))
        rows.footer(settings.error ?? store.connectionError)
    }

    private func usage(_ rows: inout PaiListRows) {
        guard let usage = settings.usage else { return }
        rows.section("Usage")
        for window in usage.windows {
            let resets = window.resetDate.flatMap { $0.timeIntervalSinceNow > 0 ? " · resets in \(paiDuration($0.timeIntervalSinceNow))" : nil } ?? ""
            rows.row(window.name, "\(Int(window.percent))%\(resets)")
        }
        if let cost = usage.costUsd {
            rows.row("Sessions cost", String(format: "$%.2f", cost))
        }
        rows.footer([usage.holdLine, usage.error ?? usage.via.map { "Limits read through \($0)." }].compactMap { $0 }.joined(separator: "\n"))
    }

    private func deviceRows(_ rows: inout PaiListRows) {
        let state = devices.state
        rows.section("Devices")
        if state.phoneRow == nil {
            rows.button(state.busy ? "Pairing…" : "Pair This iPhone", state.busy ? .disabled : .generic, key: "pair")
        }
        for key in state.rows {
            let mine = key.id == state.phoneRow?.id
            let value = key.pinned.map { $0 ? "Approves" : "Not confirmed" } ?? "–"
            rows.row(mine ? "This iPhone" : Self.name(key), value, icon: Self.icon(key.kind), key: "key:\(key.id)")
        }
        if state.phoneRow != nil, !state.hasWatchKey, state.watch == .available {
            rows.button("Add Apple Watch", state.busy || !state.phoneApproves ? .disabled : .generic, key: "watch")
        }
        var notes: [String] = []
        if let error = state.error { notes.append(error) }
        if state.phoneRow == nil {
            notes.append("Pairing makes this iPhone's key. It approves pai's cards with Face ID and never leaves the iPhone.")
        } else if !state.phoneApproves {
            notes.append(state.waitingWhy ?? "Confirm this iPhone on your other iPhone: a card waits there.")
        } else if state.confirmable {
            notes.append("Tap a new device to confirm it.")
        }
        if state.phoneRow != nil, !state.hasWatchKey, state.watch == .notInstalled {
            notes.append("To add the Watch, install Paigram on it: Watch app › Available Apps.")
        }
        if let spki = state.spki, state.phoneRow != nil {
            notes.append("This iPhone: \(PaiDeviceKey.fingerprint(spki: spki))")
        }
        rows.footer(notes.joined(separator: "\n"))
    }

    private func commands(_ rows: inout PaiListRows) {
        let state = devices.state
        guard state.phoneRow != nil || state.frozen else { return }
        rows.section()
        if let until = state.unlock?.untilDate, state.unlock?.unlocked == true {
            rows.row("Unlocked", "until \(until.formatted(date: .omitted, time: .shortened))", icon: .unlock)
            rows.button("Lock Now", state.busy ? .disabled : .generic, key: "lock")
        } else if state.phoneRow != nil {
            rows.row("Unlock", icon: .lock, key: "unlock")
        }
        if state.frozen {
            rows.row("Kill switch", "Frozen", icon: .frozen)
            rows.button("Resume All Work", state.busy ? .disabled : .generic, key: "resume")
        }
    }

    private func switches(_ rows: inout PaiListRows) {
        rows.section()
        rows.toggle("Transcribe calls", on: CallRecordingSettings.isEnabled, icon: PaiListIcon(symbol: "waveform", color: 0xFF453A), key: "calls")
        rows.footer("Records each Telegram call and posts the transcript to General.")

        rows.section()
        rows.toggle("Tell pai where I am", on: places.isEnabled, icon: PaiListIcon(symbol: "mappin.and.ellipse", color: 0xFF9F0A), key: "places")
        if places.isEnabled, placesNeedSettings {
            rows.button("Allow Location Access", key: "location")
        }
        rows.footer(placesFooter)

        if sleep.isAvailable {
            rows.section()
            rows.toggle("Share sleep with Balance", on: sleep.isEnabled, icon: PaiListIcon(symbol: "bed.double.fill", color: 0x5E5CE6), key: "sleep")
            rows.footer(sleepFooter)
        }
    }

    private var placesNeedSettings: Bool {
        [.denied, .restricted, .authorizedWhenInUse].contains(places.authorization)
    }

    private var placesFooter: String {
        let base = "Tells pai when you arrive at or leave a saved place."
        guard places.isEnabled else { return base }
        switch places.authorization {
        case .denied, .restricted: return base + " Location access is off for Paigram."
        case .authorizedWhenInUse: return base + " Set location access to Always."
        default:
            if let error = places.lastError { return base + " " + error + "." }
            return base + " Watching \(places.monitoredCount) place\(places.monitoredCount == 1 ? "" : "s")."
        }
    }

    private var sleepFooter: String {
        let base = "Sends each night's sleep from Health to your Balance calendar."
        guard sleep.isEnabled else { return base }
        if let error = sleep.lastError { return base + " " + error + "." }
        guard let night = sleep.lastNight else { return base + " No nights yet? Allow Sleep for Paigram in Health › Sharing › Apps." }
        return base + " Last: " + night.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + "."
    }

    /// A Watch key is bound to its iPhone's device, so the device's name is the iPhone's: it reads as its kind.
    private static func name(_ key: PaiDeviceKeyRow) -> String {
        guard key.kind != "watch", let name = key.deviceName else { return kindName(key.kind) }
        return PaiChangeFormat.escaped(name)
    }

    private static func kindName(_ kind: String) -> String { (PaiKeyKind(rawValue: kind) ?? .iphone).name }

    private static func icon(_ kind: String) -> PaiListIcon {
        switch kind {
        case "watch": return .watch
        case "mac": return .mac
        default: return .iphone
        }
    }

    // MARK: Actions

    private func tap(_ key: String) {
        switch key {
        case "signin": signIn()
        case "pair": devices.pair()
        case "watch": devices.addWatch()
        case "lock": devices.lock()
        case "resume": devices.resume()
        case "unlock": unlockSheet()
        case "location":
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case "signout": signOut()
        default:
            if key.hasPrefix("key:") { keySheet(String(key.dropFirst("key:".count))) }
        }
    }

    private func toggle(_ key: String, _ on: Bool) {
        switch key {
        case "calls":
            CallRecordingSettings.isEnabled = on
            update()
        case "places": places.setEnabled(on)
        case "sleep": sleep.setEnabled(on)
        default: break
        }
    }

    private func signIn() {
        Task {
            do {
                try await PaiAuth.signIn()
                refresh()
            } catch is CancellationError {
            } catch {
                alert(error.localizedDescription)
            }
        }
    }

    private func signOut() {
        present(textAlertController(context: context, title: "Sign Out of pai", text: "This revokes this phone's key on the box.", actions: [
            TextAlertAction(type: .genericAction, title: "Cancel", action: {}),
            TextAlertAction(type: .destructiveAction, title: "Sign Out", action: { PaiAuth.signOut() }),
        ]))
    }

    private func unlockSheet() {
        let sheet = ActionSheetController(presentationData: context.sharedContext.currentPresentationData.with { $0 })
        let windows = Self.unlockWindows.map { title, minutes in
            ActionSheetButtonItem(title: title, action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.devices.unlock(minutes: minutes)
            })
        }
        sheet.setItemGroups([
            ActionSheetItemGroup(items: [ActionSheetTextItem(title: "Run commands without a card for")] + windows),
            cancelGroup(sheet),
        ])
        present(sheet)
    }

    /// A device's fingerprint to compare, and Confirm while it waits and this iPhone approves.
    private func keySheet(_ id: String) {
        let state = devices.state
        guard let key = state.keys.first(where: { $0.id == id }) else { return }
        let sheet = ActionSheetController(presentationData: context.sharedContext.currentPresentationData.with { $0 })
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: key.spki.map { PaiDeviceKey.fingerprint(spki: $0) } ?? "Not a P-256 key")]
        if key.pinned == false, state.phoneApproves, key.id != state.phoneRow?.id {
            items.append(ActionSheetButtonItem(title: "Confirm \(Self.kindName(key.kind))", action: { [weak self, weak sheet] in
                sheet?.dismissAnimated()
                self?.devices.confirm()
            }))
        }
        sheet.setItemGroups([ActionSheetItemGroup(items: items), cancelGroup(sheet)])
        present(sheet)
    }

    private func cancelGroup(_ sheet: ActionSheetController) -> ActionSheetItemGroup {
        ActionSheetItemGroup(items: [ActionSheetButtonItem(title: "Cancel", color: .accent, font: .bold, action: { [weak sheet] in sheet?.dismissAnimated() })])
    }

    private func alert(_ text: String) {
        present(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]))
    }

    private func present(_ controller: ViewController) {
        self.controller?.present(controller, in: .window(.root))
    }
}
