// Standalone: compile with AppLanguage.swift and RemoteConfigStore.swift.
// All requests use URLProtocol stubs; this suite never contacts the configuration server.
import Combine
import Foundation

@main
enum RemoteConfigLoadingTests {
    private static let validConfig = """
    {"purchase":{"paywall_enabled":false,"restore_enabled":false},"versionRouting":{"reviewVersion":"2.2.0"}}
    """

    @MainActor
    static func main() async throws {
        try await checkAuthorizationRecovery()
        try await checkConcurrentRefreshes()
        await checkForegroundRecovery()
        await checkPermanentFailures()
        await checkServerRecovery()
        try await checkCancellation()
        try await checkForcedUpdateRules()
        print("PASS: delayed network authorization, GET-only loading, request coalescing, foreground recovery, permanent failures, transient server retry, cancellation and restart")
    }

    @MainActor
    private static func checkAuthorizationRecovery() async throws {
        ConfigURLProtocol.configure([.networkError(.notConnectedToInternet), .networkError(.dataNotAllowed), .held])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let store = RemoteConfigStore(session: session, retryDelay: .zero)
        var states: [RemoteConfigLoadState] = []
        let observation = store.$loadState.sink { states.append($0) }
        defer { observation.cancel() }

        let load = Task { await store.refresh() }
        try await waitForHeldRequest()
        precondition(store.loadState == .loading)
        precondition(states.allSatisfy { $0 == .loading })
        precondition(ConfigURLProtocol.requests.count == 3)
        precondition(ConfigURLProtocol.requests.allSatisfy { $0.httpMethod == "GET" })

        ConfigURLProtocol.completeHeld(with: validConfig)
        await load.value
        precondition(store.loadState == .loaded)
        precondition(store.config == .fallback, "Legacy functional switches must be ignored")
        precondition(states.allSatisfy { $0 == .loading || $0 == .loaded })
    }

    @MainActor
    private static func checkConcurrentRefreshes() async throws {
        ConfigURLProtocol.configure([.held])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let store = RemoteConfigStore(session: session, retryDelay: .zero)
        let load = Task { await store.refresh() }
        try await waitForHeldRequest()
        await store.refresh()
        await store.refreshIfNeeded()
        precondition(ConfigURLProtocol.requests.count == 1)
        ConfigURLProtocol.completeHeld(with: validConfig)
        await load.value
        precondition(store.loadState == .loaded)
    }

    @MainActor
    private static func checkForegroundRecovery() async {
        ConfigURLProtocol.configure([
            .networkError(.notConnectedToInternet), .networkError(.notConnectedToInternet),
            .networkError(.notConnectedToInternet), .http(200, validConfig)
        ])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let store = RemoteConfigStore(session: session, retryDelay: .zero)
        await store.refresh()
        guard case .failed = store.loadState else { preconditionFailure("Offline requests must eventually finish") }
        precondition(ConfigURLProtocol.requests.count == 3)
        await store.refreshIfNeeded()
        precondition(store.loadState == .loaded)
        precondition(ConfigURLProtocol.requests.count == 4)
        await store.refreshIfNeeded()
        precondition(ConfigURLProtocol.requests.count == 4)
    }

    @MainActor
    private static func checkPermanentFailures() async {
        for response in [ConfigURLProtocol.Response.http(403, "{}"), .http(200, "invalid JSON")] {
            ConfigURLProtocol.configure([response])
            let session = makeSession()
            defer { session.invalidateAndCancel() }
            let store = RemoteConfigStore(session: session, retryDelay: .zero)
            await store.refresh()
            guard case .failed = store.loadState else { preconditionFailure("Invalid configurations must not pass the gate") }
            precondition(ConfigURLProtocol.requests.count == 1)
            precondition(store.config == .fallback)
        }
    }

    @MainActor
    private static func checkServerRecovery() async {
        ConfigURLProtocol.configure([.http(503, ""), .http(200, validConfig)])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let store = RemoteConfigStore(session: session, retryDelay: .zero)
        await store.refresh()
        precondition(store.loadState == .loaded)
        precondition(ConfigURLProtocol.requests.count == 2)
    }

    @MainActor
    private static func checkCancellation() async throws {
        ConfigURLProtocol.configure([.held, .http(200, validConfig)])
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let store = RemoteConfigStore(session: session, retryDelay: .zero)
        let load = Task { await store.refresh() }
        try await waitForHeldRequest()
        load.cancel()
        await load.value
        precondition(store.loadState == .loading)
        await store.refreshIfNeeded()
        precondition(store.loadState == .loaded)
        precondition(ConfigURLProtocol.requests.count == 2)
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConfigURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    @MainActor
    private static func checkForcedUpdateRules() async throws {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.setVolatileDomain(original, forName: domain) }
        let latest = "9999.0.0"
        for (force, skipped, version, expected) in [
            (true, latest, latest, AppUpdateState.forced),
            (false, latest, latest, AppUpdateState.none),
            (false, "9998.0.0", latest, AppUpdateState.optional),
            (true, latest, AppVersion.current, AppUpdateState.none)
        ] {
            var arguments = original
            arguments["tidyAlbum.skippedUpdateVersion"] = skipped
            defaults.setVolatileDomain(arguments, forName: domain)
            let data = try JSONSerialization.data(withJSONObject: [
                "update": ["latest_version": version, "force_update": force]
            ])
            ConfigURLProtocol.configure([.http(200, String(decoding: data, as: UTF8.self))])
            let session = makeSession()
            defer { session.invalidateAndCancel() }
            let store = RemoteConfigStore(session: session, retryDelay: .zero)
            precondition(store.loadState == .loading)
            await store.refresh()
            precondition(store.loadState == .loaded && store.updateState == expected)
            if expected == .forced {
                store.skipCurrentUpdate()
                precondition(store.updateState == .forced, "Forced updates must never be skipped")
            }
        }
        print("PASS: forced updates ignore skipped versions and cannot be dismissed, optional update skips preserved, current versions stay usable")
    }

    private static func waitForHeldRequest() async throws {
        for _ in 0..<1_000 {
            if ConfigURLProtocol.hasHeldRequest { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        preconditionFailure("Expected the request to wait for authorization")
    }
}

private final class ConfigURLProtocol: URLProtocol, @unchecked Sendable {
    enum Response {
        case networkError(URLError.Code)
        case http(Int, String)
        case held
    }

    private static let lock = NSLock()
    private static var responses: [Response] = []
    private static var recordedRequests: [URLRequest] = []
    private static var heldRequest: ConfigURLProtocol?

    static var requests: [URLRequest] { lock.withLock { recordedRequests } }
    static var hasHeldRequest: Bool { lock.withLock { heldRequest != nil } }

    static func configure(_ responses: [Response]) {
        lock.withLock {
            self.responses = responses
            recordedRequests = []
            heldRequest = nil
        }
    }

    static func completeHeld(with body: String) {
        let pending = lock.withLock {
            let pending = heldRequest
            heldRequest = nil
            return pending
        }
        precondition(pending != nil)
        pending?.respond(status: 200, body: body)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = Self.lock.withLock {
            Self.recordedRequests.append(request)
            precondition(!Self.responses.isEmpty, "Unexpected configuration request")
            let response = Self.responses.removeFirst()
            if case .held = response { Self.heldRequest = self }
            return response
        }
        switch response {
        case .networkError(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let status, let body):
            respond(status: status, body: body)
        case .held:
            break
        }
    }

    override func stopLoading() {
        Self.lock.withLock {
            if Self.heldRequest === self { Self.heldRequest = nil }
        }
    }

    private func respond(status: Int, body: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
