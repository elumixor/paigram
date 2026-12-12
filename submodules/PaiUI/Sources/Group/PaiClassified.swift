import SwiftUI
import UIKit

/// How his message was classified (`GET /messages/:id/routing`, pai's `src/domain/routing-trace.ts`): the decider call's
/// state, its questions as sent, its answers as returned, and what came of them. A part over the box's size cap is its
/// first characters as text and is named in `cut`.
public struct PaiRoutingTrace: Decodable, Equatable {
    public let messageId: Int
    public let at: Double
    public let purpose: String
    public let model: String
    public let input: JSONValue
    public let prompt: JSONValue
    public let output: JSONValue
    public let decision: JSONValue
    public let cut: [String]

    /// One question as sent beside its answer as returned.
    public struct Question: Equatable {
        public struct Option: Equatable {
            public let option: String
            public let text: String
            /// The probability the decider returned; nil when it gave none for this option.
            public let p: Double?
        }

        public let key: String
        public let title: String
        public let instructions: String
        public let options: [Option]
        /// The option the decider picked (a choice question).
        public let picked: String?
        /// The pick in words: a numbered option (`p0`) by its own text.
        public let pickedName: String?
        /// The pick's confidence, or a yes/no question's yes.
        public let score: Double?
        /// It picked something but "none" (a yes/no question: yes).
        public let decisive: Bool
    }

    /// What the caller did with the answers.
    public struct Decision: Equatable {
        public let outcome: String?
        public let act: [String]
        public let know: [String]
        public let threads: [String]
        public let session: String?
    }

    public func isCut(_ part: String) -> Bool { cut.contains(part) }

    /// A question's name for a person: whose part, whose thread, else its key.
    static func title(of key: String, nameOf: (String) -> String) -> String {
        if key.hasPrefix("who:") { return "\(nameOf(String(key.dropFirst(4)))): act, know or none?" }
        if key.hasPrefix("project:") { return "Which of \(nameOf(String(key.dropFirst(8))))'s threads?" }
        return key
    }

    /// Each question beside its answer, those that picked something but "none" first; nil when the prompt was cut.
    public func questions(nameOf: (String) -> String) -> [Question]? {
        guard case .object(let asked) = prompt else { return nil }
        let all = asked.keys.sorted().map { key -> Question in
            let question = asked[key] ?? .null
            let answer = output[key]
            var criteria: [(String, String)] = []
            if case .object(let c)? = question["criteria"] {
                criteria = c.keys.sorted().map { ($0, c[$0]?.string ?? "") }
            }
            var probabilities: [String: Double] = [:]
            if case .object(let p)? = answer?["probabilities"] {
                for (option, value) in p { probabilities[option] = value.double }
            }
            var options = criteria.map { Question.Option(option: $0.0, text: $0.1, p: probabilities[$0.0]) }
            // An option the decider answered that the prompt did not list is shown too: the output is never trimmed.
            for option in probabilities.keys.sorted() where !options.contains(where: { $0.option == option }) {
                options.append(Question.Option(option: option, text: "", p: probabilities[option]))
            }
            let picked = answer?["type"]?.string == "choice" ? answer?["choice"]?.string : nil
            let yes = answer?["noul"]?.double
            let decisive = picked.map { $0 != "none" } ?? ((yes ?? 0) >= 0.5)
            let pickedName = picked.map { pick in
                pick.range(of: "^p\\d+$", options: .regularExpression) != nil ? (question["criteria"]?[pick]?.string ?? pick) : pick
            }
            return Question(key: key, title: Self.title(of: key, nameOf: nameOf), instructions: question["instructions"]?.string ?? "", options: options, picked: picked, pickedName: pickedName, score: picked != nil ? answer?["confidence"]?.double : yes, decisive: decisive)
        }
        return all.filter(\.decisive) + all.filter { !$0.decisive }
    }

    /// What the classifier saw, a line per field of its state; nil when the state was cut.
    public var saw: [(key: String, value: String)]? {
        guard case .object(let state) = input else { return nil }
        return state.keys.sorted().map { key in
            let value = state[key] ?? .null
            if let text = value.string { return (key.replacingOccurrences(of: "_", with: " "), text) }
            if let list = value.array, list.allSatisfy({ $0.string != nil }) { return (key.replacingOccurrences(of: "_", with: " "), list.compactMap(\.string).joined(separator: ", ")) }
            return (key.replacingOccurrences(of: "_", with: " "), Self.pretty(value))
        }
    }

    public var finalDecision: Decision? {
        guard case .object = decision else { return nil }
        let strings = { (key: String) in decision[key]?.array?.compactMap(\.string) ?? [] }
        return Decision(outcome: decision["outcome"]?.string, act: strings("act"), know: strings("know"), threads: strings("threads"), session: decision["session"]?.string)
    }

    /// A part as text: a string as it is, anything else as indented JSON.
    public static func pretty(_ value: JSONValue) -> String {
        if let text = value.string { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// "How was it classified" for one of his messages: loading, the trace, or why there is none.
@available(iOS 16.0, *)
@MainActor
final class PaiClassifiedModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded(PaiRoutingTrace)
        /// No trace kept: the box's reason (routed by code alone, or sent before traces were kept).
        case missing(String)
    }

    static let noTrace = "No classification was kept for this message."

    let messageId: Int
    private let load: (Int) async throws -> PaiRoutingTrace
    @Published private(set) var state: State = .loading

    init(messageId: Int, load: @escaping (Int) async throws -> PaiRoutingTrace) {
        self.messageId = messageId
        self.load = load
    }

    func fetch() async {
        do {
            state = .loaded(try await load(messageId))
        } catch {
            state = .missing(error.localizedDescription.paiNonEmpty ?? Self.noTrace)
        }
    }
}

/// The sheet: what the classifier saw, each question with its options' probabilities as returned, the raw output and
/// the final decision; a trace part cut at the size cap is shown as its text.
@available(iOS 16.0, *)
struct PaiClassifiedSheet: View {
    @ObservedObject var model: PaiClassifiedModel
    let nameOf: (String) -> String
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("How it was classified")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
        }
        .task { await model.fetch() }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        case .missing(let reason):
            VStack(spacing: 10) {
                Image(systemName: "questionmark.circle").font(.system(size: 34)).foregroundStyle(.secondary)
                Text("No trace").font(.headline)
                Text(reason).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.top, 40)
            .accessibilityIdentifier("classified.missing")
        case .loaded(let trace):
            loaded(trace)
        }
    }

    @ViewBuilder private func loaded(_ trace: PaiRoutingTrace) -> some View {
        Text("\(trace.model) · \(trace.purpose) · \(Date(timeIntervalSince1970: trace.at / 1000).formatted(date: .abbreviated, time: .shortened))")
            .font(.caption).foregroundStyle(.secondary)
        section("What the classifier saw") {
            if let saw = trace.saw {
                ForEach(saw, id: \.key) { field in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(field.key).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(field.value).font(.footnote).textSelection(.enabled).lineLimit(12)
                    }
                }
            } else {
                code(PaiRoutingTrace.pretty(trace.input))
            }
            if trace.isCut("input") { note("Cut at the size cap.") }
        }
        section("Prompt and output") {
            if let questions = trace.questions(nameOf: nameOf) {
                note("\(questions.count) questions in one call. Each option's number is the probability the model returned.")
                ForEach(questions, id: \.key) { question($0) }
            } else {
                code(PaiRoutingTrace.pretty(trace.prompt))
                if trace.isCut("prompt") { note("The prompt was cut at the size cap, so it is shown as text.") }
            }
            DisclosureGroup("Raw output") { code(PaiRoutingTrace.pretty(trace.output)) }.font(.subheadline)
            if trace.isCut("output") { note("The output was cut at the size cap.") }
        }
        section("Final decision") {
            if let decision = trace.finalDecision {
                if let outcome = decision.outcome { Text(outcome).font(.body.weight(.medium)) }
                field("Acts", decision.act.map(nameOf).joined(separator: ", "))
                field("Knows", decision.know.map(nameOf).joined(separator: ", "))
                field("Thread", decision.threads.joined(separator: ", "))
                field("Dev session", decision.session ?? "")
            } else {
                code(PaiRoutingTrace.pretty(trace.decision))
            }
        }
    }

    private func question(_ q: PaiRoutingTrace.Question) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(q.key).font(.caption2.monospaced()).foregroundStyle(.secondary)
                if !q.instructions.isEmpty { Text(q.instructions).font(.footnote).foregroundStyle(.secondary) }
                ForEach(q.options, id: \.option) { option in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(option.option).font(.caption.weight(.medium)).frame(width: 52, alignment: .leading).lineLimit(1)
                            ProgressView(value: min(1, max(0, option.p ?? 0))).tint(option.option == q.picked ? .accentColor : .secondary)
                            Text(option.p.map(Self.percent) ?? "–").font(.caption.monospacedDigit()).frame(width: 52, alignment: .trailing)
                        }
                        if !option.text.isEmpty { Text(option.text).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
            .padding(.top, 4)
        } label: {
            HStack {
                Text(q.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                Spacer(minLength: 6)
                Text(pick(q)).font(.caption.weight(.medium).monospacedDigit())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(q.decisive ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill), in: Capsule())
                    .foregroundStyle(q.decisive ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(.separator)))
    }

    private func pick(_ q: PaiRoutingTrace.Question) -> String {
        guard let score = q.score else { return "no answer" }
        return "\(q.pickedName ?? "yes") \(Self.percent(score))"
    }

    static func percent(_ p: Double) -> String { String(format: "%.1f%%", p * 100) }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder private func field(_ name: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.footnote).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                Text(value).font(.footnote)
            }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }

    private func code(_ text: String) -> some View {
        ScrollView {
            Text(text).font(.caption2.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
        .frame(maxHeight: 260)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

@available(iOS 16.0, *)
enum PaiClassified {
    /// The sheet for one of his messages, presented over the topmost controller (`PaiModal`).
    @MainActor static func open(messageId: Int) {
        let model = PaiClassifiedModel(messageId: messageId) { try await PaiHost.store.client.routing(message: $0) }
        weak var presented: UIViewController?
        let host = UIHostingController(rootView: PaiClassifiedSheet(model: model, nameOf: { PaiChat.agent($0)?.name ?? $0 }, close: { presented?.dismiss(animated: true) }))
        presented = host
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        PaiModal.present(host)
    }
}
