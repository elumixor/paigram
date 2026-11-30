import Foundation

/// What an ask option can carry besides its label (`OptionDetail` in `pai/src/protocol/rich.ts`): a line under it, a
/// picture, a page. Every field is optional; a picture or page that is not http(s) is left out.
public struct PaiOptionDetail: Codable, Equatable {
    public var subtitle: String?
    public var image: String?
    public var url: String?

    public init(subtitle: String? = nil, image: String? = nil, url: String? = nil) {
        self.subtitle = subtitle
        self.image = image
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subtitle = (try? c.decodeIfPresent(String.self, forKey: .subtitle))?.paiNonEmpty
        image = PaiOptionDetail.web(try? c.decodeIfPresent(String.self, forKey: .image))
        url = PaiOptionDetail.web(try? c.decodeIfPresent(String.self, forKey: .url))
    }

    private static func web(_ value: String??) -> String? {
        guard let value = value ?? nil, value.hasPrefix("https://") || value.hasPrefix("http://") else { return nil }
        return value
    }

    public var isEmpty: Bool { subtitle == nil && image == nil && url == nil }

    /// The page's host without `www.`, for the row's link.
    public var domain: String? {
        guard let url, let host = URL(string: url)?.host else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The details aligned with `options`, nil when none of them has any.
    public static func aligned(_ details: [PaiOptionDetail?]?, count: Int) -> [PaiOptionDetail?]? {
        guard let details else { return nil }
        let rows = (0 ..< count).map { i -> PaiOptionDetail? in
            guard i < details.count, let detail = details[i], !detail.isEmpty else { return nil }
            return detail
        }
        return rows.contains(where: { $0 != nil }) ? rows : nil
    }
}

/// One question of an ask that has several (`CardQuestion` in `pai/src/protocol/rich.ts`).
public struct PaiCardQuestion: Codable, Equatable {
    public var question: String
    public var header: String?
    public var options: [String]
    public var details: [PaiOptionDetail?]?
    public var multiSelect: Bool
    public var freeText: Bool

    public init(question: String, header: String?, options: [String], details: [PaiOptionDetail?]?, multiSelect: Bool, freeText: Bool) {
        self.question = question
        self.header = header
        self.options = options
        self.details = details
        self.multiSelect = multiSelect
        self.freeText = freeText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = (try? c.decodeIfPresent(String.self, forKey: .question)) ?? ""
        header = try? c.decodeIfPresent(String.self, forKey: .header)
        options = (try? c.decodeIfPresent([String].self, forKey: .options)) ?? []
        details = try? c.decodeIfPresent([PaiOptionDetail?].self, forKey: .details)
        multiSelect = (try? c.decodeIfPresent(Bool.self, forKey: .multiSelect)) ?? false
        freeText = (try? c.decodeIfPresent(Bool.self, forKey: .freeText)) ?? false
    }
}

/// An ask drawn as a card in the group chat: one question or several, each with its options (and their details), answered
/// together. The card is the row's own (`meta.askId`, `questions`, else `options` as one question); what he picked or
/// typed before sending is kept per ask (`Draft`).
public enum PaiAsk {
    public struct Card: Equatable {
        public let askId: Int
        public let questions: [PaiCardQuestion]
        /// Several questions answer as one JSON object; one answers in its own words.
        public var isMulti: Bool { questions.count > 1 }

        /// The card for an ask row; nil for any other row.
        public init?(_ row: PaiLogMessage) {
            guard row.kind == "ask", let askId = row.meta.askId else { return nil }
            self.askId = askId
            if let questions = row.meta.questions, questions.count > 1, questions.allSatisfy({ !$0.question.isEmpty }) {
                self.questions = questions
            } else {
                let options = row.meta.options ?? []
                self.questions = [PaiCardQuestion(question: "", header: nil, options: options, details: row.meta.optionDetails, multiSelect: row.meta.multiSelect ?? false, freeText: row.meta.freeText ?? options.isEmpty)]
            }
        }
    }

    /// What is picked and typed on a card not sent yet; kept by ask, so it survives the row being drawn again.
    public struct Draft {
        public var picked: [Int: Set<Int>] = [:]
        /// Questions answered in words, and the words; typed words win over picks.
        public var typed: [Int: String] = [:]
        public var sending = false
        public var sent = false
        public var error: String?

        /// The answer to question `index`, empty when it has none.
        public func answer(_ question: PaiCardQuestion, _ index: Int) -> String {
            if let words = typed[index]?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty, question.freeText || question.options.isEmpty {
                return words
            }
            let picks = picked[index] ?? []
            return question.options.indices.filter { picks.contains($0) }.map { question.options[$0] }.joined(separator: ", ")
        }

        public func answered(_ card: Card) -> Int {
            card.questions.indices.filter { !answer(card.questions[$0], $0).isEmpty }.count
        }

        /// The card's answer as pai takes it: one question's own words, or for several a JSON object, question →
        /// answer, where one left blank stays open.
        public func text(_ card: Card) -> String? {
            if !card.isMulti, let only = card.questions.first { return answer(only, 0).paiNonEmpty }
            var answers: [String: String] = [:]
            for (i, question) in card.questions.enumerated() {
                answers[question.question] = answer(question, i)
            }
            guard let data = try? JSONSerialization.data(withJSONObject: answers, options: [.sortedKeys]) else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }

    private static let draftLock = NSLock()
    private static var drafts: [Int: Draft] = [:]

    public static func draft(_ askId: Int) -> Draft {
        draftLock.lock()
        defer { draftLock.unlock() }
        return drafts[askId] ?? Draft()
    }

    public static func updateDraft(_ askId: Int, _ change: (inout Draft) -> Void) {
        draftLock.lock()
        defer { draftLock.unlock() }
        var draft = drafts[askId] ?? Draft()
        change(&draft)
        drafts[askId] = draft
    }
}
