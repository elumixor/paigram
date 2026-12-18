import Foundation
import PaiPlaces
import UIKit

public struct PaiClientError: LocalizedError {
    public let message: String
    /// The box's refusal code on the key and card routes (`PaiSignCode`), nil elsewhere.
    public let code: String?

    public init(message: String, code: String? = nil) {
        self.message = message
        self.code = code
    }

    public var errorDescription: String? { message }
}

/// A refusal's body: `{error, code?}`.
private struct PaiRefusal: Decodable {
    let error: String?
    let code: String?
}

/// The daemon's HTTP API: JSON calls plus the SSE event stream.
@available(iOS 16.0, *)
public final class PaiClient {
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    /// The stream's silence that means it died: the box pings every 15 s.
    private static let streamIdleTimeout: TimeInterval = 45
    /// His group message is answered once the box has decided who acts and handed it on (a dev session may start first).
    private static let groupSendTimeout: TimeInterval = 120

    public init() {}

    private func url(_ path: String, query: [String: String] = [:]) throws -> URL {
        guard var components = URLComponents(string: PaiSecrets.baseURL) else {
            throw PaiClientError(message: "Server address is not a valid URL")
        }
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + path
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            // URLSearchParams treats a raw plus in an email address or thread key as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw PaiClientError(message: "Server address is not a valid URL") }
        return url
    }

    private func token() throws -> String {
        guard let token = PaiAuth.token else { throw PaiClientError(message: "Not signed in to pai: open Pai and sign in") }
        return token
    }

    private func request(_ path: String, method: String = "GET", body: Any? = nil, query: [String: String] = [:], timeout: TimeInterval? = nil) throws -> URLRequest {
        var request = URLRequest(url: try url(path, query: query))
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("Bearer \(try token())", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    /// `body` is anything `JSONSerialization` takes: an object, or an array for the box's batch routes.
    /// A refusal throws the box's `{error, code}`. `keepTokenOn401`: only a mock's Approve & build answers 401 for a press
    /// that was no person's (`PaiMocks`), so the token stays.
    /// `timeout`: for a call the box answers slower than the session's 30 s.
    public func call<T: Decodable>(_ type: T.Type, _ path: String, method: String = "GET", body: Any? = nil, query: [String: String] = [:], keepTokenOn401: Bool = false, timeout: TimeInterval? = nil) async throws -> T {
        let request = try request(path, method: method, body: body, query: query, timeout: timeout)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, !keepTokenOn401, let token = PaiAuth.token { PaiAuth.rejected(token) }
        guard (200..<300).contains(status) else {
            let refusal = try? JSONDecoder().decode(PaiRefusal.self, from: data)
            throw PaiClientError(message: refusal?.error ?? "\(path) failed with HTTP \(status)", code: refusal?.code)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// A call's raw answer, for callers that decode it themselves (`PaiPlaces`); a non-2xx answer throws `PaiPlacesHTTPError`.
    public func send(_ path: String, method: String, body: Any?) async throws -> Data {
        let request = try request(path, method: method, body: body)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, let token = PaiAuth.token { PaiAuth.rejected(token) }
        guard (200..<300).contains(status) else { throw PaiPlacesHTTPError(status: status) }
        return data
    }

    /// A file's bytes as the box keeps it (an attachment, an artifact), with the same auth as every call.
    public func data(_ path: String) async throws -> Data {
        let request = try request(path)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, let token = PaiAuth.token { PaiAuth.rejected(token) }
        guard (200..<300).contains(status) else { throw PaiClientError(message: "\(path) failed with HTTP \(status)") }
        return data
    }

    // MARK: Agents and the group chat

    public func tasks() async throws -> PaiTasks { try await call(PaiTasks.self, "/tasks") }
    public func agents() async throws -> [PaiAgent] { try await call([PaiAgent].self, "/agents") }

    /// The group chat, oldest id first: every row between him and the agents, narrowed to `agents` when any are given
    /// and to what waits on him when `pending`; the newest `limit`, or the ones before the row `before`.
    public func groupMessages(agents: [String], pending: Bool = false, before: Int? = nil, limit: Int = 60) async throws -> [PaiLogMessage] {
        var query = ["group": "1", "limit": String(limit)]
        if !agents.isEmpty { query["agents"] = agents.joined(separator: ",") }
        if pending { query["pending"] = "1" }
        if let before { query["before"] = String(before) }
        return try await call([PaiLogMessage].self, "/messages", query: query)
    }

    /// His message in the group chat (`POST /group/message`): every agent in `showing` acts on it and the box may add
    /// others; what it replies to is context. Pictures and files go as base64 (`Upload`). Answers his row.
    public func sendGroup(text: String, uploads: [PaiUpload], replyTo: Int?, showing: [String]) async throws -> PaiLogMessage {
        var body: [String: Any] = ["text": text, "showing": showing]
        let images = uploads.filter(\.isImage).map(\.json)
        let files = uploads.filter { !$0.isImage }.map(\.json)
        if !images.isEmpty { body["images"] = images }
        if !files.isEmpty { body["files"] = files }
        if let replyTo { body["replyTo"] = replyTo }
        return try await call(PaiLogMessage.self, "/group/message", method: "POST", body: body, timeout: Self.groupSendTimeout)
    }

    /// How far he has read, by place (`chat:<slug>`), in ms; the box holds it, so every client agrees.
    public func readMarks() async throws -> [String: Double] {
        struct Marks: Decodable { let marks: [String: Double] }
        return try await call(Marks.self, "/reads").marks
    }

    public func markRead(place: String, at: Double) async throws {
        _ = try await call(JSONValue.self, "/reads", method: "POST", body: ["place": place, "at": at])
    }

    /// A voice message's transcript (`POST /transcribe`), sent as his words.
    public func transcribe(audio: Data, mediaType: String) async throws -> String {
        struct Transcript: Decodable { let text: String }
        return try await call(Transcript.self, "/transcribe", method: "POST", body: ["media_type": mediaType, "data": audio.base64EncodedString()]).text
    }

    public func answer(ask id: Int, text: String) async throws {
        _ = try await call(JSONValue.self, "/asks/\(id)/answer", method: "POST", body: ["text": text])
    }

    /// Answers a run's step: a press on one of its buttons, with the code or words he typed (`POST /runs/:id/press`).
    public func press(run id: Int, step: String, button: String, text: String?) async throws {
        _ = try await call(JSONValue.self, "/runs/\(id)/press", method: "POST", body: PaiRun.pressBody(step: step, button: button, text: text))
    }

    /// His Cancel on a run: its open steps skipped, its buttons gone (`POST /runs/:id/cancel`).
    public func cancel(run id: Int) async throws {
        _ = try await call(JSONValue.self, "/runs/\(id)/cancel", method: "POST", body: [String: String]())
    }

    /// A browser task's grant card amended before his tap (`POST /browser-tasks/:id/grant`): its cap as he typed it, in
    /// the cap's own currency, or its time. The box withdraws the card and posts the new one into the same step.
    public func amendGrant(task id: Int, cap: (amount: String, currency: String)?, minutes: Int64?) async throws {
        var body: [String: Any] = [:]
        if let cap { body["cap"] = ["amount": cap.amount, "currency": cap.currency] }
        if let minutes { body["minutes"] = minutes }
        _ = try await call(JSONValue.self, "/browser-tasks/\(id)/grant", method: "POST", body: body)
    }

    /// The live view's pass (`POST /view-pass`, a person's only): the box's viewer cookie, for a web view's own store
    /// only, never the app's cookie jar.
    public func viewPass() async throws -> [HTTPCookie] {
        var pass = try request("/view-pass", method: "POST", body: [String: String]())
        pass.httpShouldHandleCookies = false
        let (_, response) = try await session.data(for: pass)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, let token = PaiAuth.token { PaiAuth.rejected(token) }
        guard let http = response as? HTTPURLResponse, status == 200, let url = http.url else { throw PaiClientError(message: "/view-pass failed with HTTP \(status)") }
        let fields = http.allHeaderFields.reduce(into: [String: String]()) { fields, field in
            if let name = field.key as? String, let value = field.value as? String { fields[name] = value }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard !cookies.isEmpty else { throw PaiClientError(message: "The box gave no view pass") }
        return cookies
    }

    // MARK: Decisions and drafts

    public func needs() async throws -> [PaiNeed] { try await call([PaiNeed].self, "/needs") }

    /// One tap on an option, or a typed answer: the daemon routes it — an ask to its agent, a question to its
    /// session, a task's Done or Drop to the list (anything else to whoever owns it).
    public func answer(need id: String, text: String) async throws {
        struct Answered: Decodable { let answered: Bool?; let error: String? }
        let result = try await call(Answered.self, "/needs/answer", method: "POST", body: ["id": id, "text": text])
        if result.answered == false { throw PaiClientError(message: result.error ?? "Nothing to answer") }
    }

    public func drafts() async throws -> [PaiDraft] {
        struct Drafts: Decodable { let drafts: [PaiDraft] }
        return try await call(Drafts.self, "/drafts").drafts
    }

    public func sendDraft(_ id: Int) async throws {
        _ = try await call(JSONValue.self, "/drafts/\(id)/send", method: "POST", body: [String: Any]())
    }

    public func discardDraft(_ id: Int) async throws {
        _ = try await call(JSONValue.self, "/drafts/\(id)/discard", method: "POST", body: [String: Any]())
    }

    // MARK: Profile and settings

    public func taskItems(includeClosed: Bool = false) async throws -> [PaiTaskItem] {
        try await call(PaiTasks.self, "/tasks", query: includeClosed ? ["all": "1"] : [:]).items ?? []
    }

    public func routines() async throws -> [PaiRoutine] { try await call([PaiRoutine].self, "/routines") }
    public func context() async throws -> PaiContext { try await call(PaiContext.self, "/context") }
    public func usage() async throws -> PaiUsage { try await call(PaiUsage.self, "/usage") }
    public func health() async throws -> PaiHealth { try await call(PaiHealth.self, "/health") }

    /// Saves an editable context item (a memory, an instruction file, a skill) under its listed name.
    public func saveContext(name: String, text: String) async throws -> PaiContextItem {
        try await call(PaiContextItem.self, "/context", method: "PUT", body: ["name": name, "text": text])
    }

    // MARK: Events

    /// `GET /events?follow=1`; yields one decoded event per `data:` line, until cancelled or the server hangs up.
    public func events() -> AsyncThrowingStream<PaiEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try request("/events", query: ["follow": "1", "replay": "0", "deltas": "0"])
                    request.timeoutInterval = Self.streamIdleTimeout
                    let (bytes, response) = try await session.bytes(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw PaiClientError(message: "Event stream refused: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                    }
                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let json = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = json.data(using: .utf8), let event = try? decoder.decode(PaiEvent.self, from: data) else { continue }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// A picture or file he attaches to a message, as the box takes it (`Upload`: base64 with his name for it); a picture
/// carries a small decoded copy for the composer and his bubble (`PaiGroupUploads.thumbnail`), made off the main thread.
public struct PaiUpload: Equatable {
    public let name: String
    public let mediaType: String
    public let data: Data
    public let thumbnail: UIImage?

    public init(name: String, mediaType: String, data: Data, thumbnail: UIImage?) {
        self.name = name
        self.mediaType = mediaType
        self.data = data
        self.thumbnail = thumbnail
    }

    public var isImage: Bool { mediaType.hasPrefix("image/") }
    var json: [String: String] { ["name": name, "media_type": mediaType, "data": data.base64EncodedString()] }
}
