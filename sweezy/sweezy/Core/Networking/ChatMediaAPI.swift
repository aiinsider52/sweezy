import Foundation

enum ChatMediaVariant: String, Sendable {
    case thumb, full, audio
}

enum ChatMediaError: Error, Equatable {
    /// Deleted, not for this person, or switched off at the server.
    case unavailable
    /// Not what the server promises: wrong type, too large, too many pixels, or no picture at all.
    case unusable
}

/// Photos and voice messages on the wire. Nothing that comes back is trusted: the answer has to have the promised type and
/// size before anybody looks inside.
enum ChatMediaAPI {
    static let maximumBytes = 2_000_000

    /// Keeps nothing on disk: no cookies, no cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration)
    }()

    // MARK: Sending

    /// Sending the file is sending the message. The same `item.id` twice gives the same message.
    static func send(_ item: ChatOutboxItem, file: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> ChatMessage {
        let boundary = "sweezy-\(UUID().uuidString)"
        var request = URLRequest(url: APIClient.url("chat/conversations/\(item.conversationID)/media"))
        request.httpMethod = "POST"
        // A server that was asleep needs about a minute to wake up.
        request.timeoutInterval = 90
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let body = form(item, file: file, boundary: boundary)
        // The queue decides about repeating, so this does not go through `timedData`.
        let (data, response) = try await APIClient.authorized(request) { request, _ in
            try await session.upload(for: request, from: body, delegate: UploadProgress(report: progress))
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw failure(data, response)
        }
        return try ChatAPI.decoder.decode(ChatMessage.self, from: data)
    }

    static func form(_ item: ChatOutboxItem, file: Data, boundary: String) -> Data {
        var body = Data()
        func add(_ text: String) { body.append(Data(text.utf8)) }
        var fields = [("client_message_id", item.id), ("kind", item.media.kind.rawValue)]
        if item.media.kind == .photo, let caption = item.media.caption { fields.append(("caption", caption)) }
        if item.media.kind == .voice, let waveform = item.media.waveform { fields.append(("waveform", waveform)) }
        for (name, value) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        let (name, type) = item.media.kind == .photo ? ("photo.jpg", "image/jpeg") : ("voice.aac", "audio/aac")
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n")
        body.append(file)
        add("\r\n--\(boundary)--\r\n")
        return body
    }

    // MARK: Reading

    static func load(messageID: String, variant: ChatMediaVariant) async throws -> Data {
        var request = URLRequest(url: APIClient.url("chat/messages/\(messageID)/media/\(variant.rawValue)"))
        request.timeoutInterval = 60
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (data, response) = try await APIClient.authorized(request) { request, _ in
            try await session.data(for: request, delegate: DownloadGuard())
        }
        guard let http = response as? HTTPURLResponse else { throw ChatMediaError.unusable }
        if [403, 404].contains(http.statusCode) { throw ChatMediaError.unavailable }
        guard http.statusCode == 200 else { throw failure(data, response) }
        try check(data, type: http.value(forHTTPHeaderField: "Content-Type"), variant: variant)
        return data
    }

    /// Size, type and the first bytes. The number of pixels is checked by `ChatMediaFiles` before a photo is decoded.
    static func check(_ data: Data, type: String?, variant: ChatMediaVariant) throws {
        guard !data.isEmpty, data.count <= maximumBytes else { throw ChatMediaError.unusable }
        switch variant {
        case .thumb, .full:
            guard type == "image/jpeg", data.starts(with: [0xFF, 0xD8, 0xFF]) else { throw ChatMediaError.unusable }
        case .audio:
            guard type == "audio/mp4", data.count > 12, data.dropFirst(4).starts(with: Data("ftyp".utf8)) else { throw ChatMediaError.unusable }
        }
    }

    // MARK: Listened, deleted

    static func played(messageID: String) async throws {
        try await perform("chat/messages/\(messageID)/played", method: "POST")
    }

    /// For both people.
    static func remove(messageID: String) async throws {
        try await perform("chat/messages/\(messageID)/media", method: "DELETE")
    }

    /// Takes back a message whose answer never came. False if the server does not know it.
    static func takeBack(clientMessageID: String, conversationID: String) async throws -> Bool {
        do {
            try await perform("chat/conversations/\(conversationID)/media?client_message_id=\(clientMessageID)", method: "DELETE")
            return true
        } catch let error as NSError where error.domain == "ChatAPI" && error.code == 404 {
            return false
        }
    }

    private static func perform(_ path: String, method: String) async throws {
        var request = URLRequest(url: APIClient.url(path))
        request.httpMethod = method
        request.timeoutInterval = 20
        let (data, response) = try await APIClient.authorizedData(for: request, context: "chat_media_\(method.lowercased())")
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw failure(data, response) }
    }

    private static func failure(_ data: Data, _ response: URLResponse) -> NSError {
        APIErrorText.error(domain: "ChatAPI", status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    }
}

/// How much of the body is on its way, from 0 to 1.
private final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void

    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(min(Double(totalBytesSent) / Double(totalBytesExpectedToSend), 1))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// Stops an answer that turns out larger than any photo or voice message can be, and does not follow it anywhere else.
private final class DownloadGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private var observation: NSKeyValueObservation?

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.observe(\.countOfBytesReceived) { task, _ in
            if task.countOfBytesReceived > Int64(ChatMediaAPI.maximumBytes) { task.cancel() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}
