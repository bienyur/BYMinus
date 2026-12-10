import Foundation
import Combine

/// 远程配置里的多语言文案。兼容旧版单字符串，也支持按语言代码下发字典。
struct LocalizedRemoteText: Equatable, Decodable {
    static let empty = LocalizedRemoteText(sharedText: "", translations: [:])

    private let sharedText: String
    private let translations: [String: String]

    var text: String {
        if !sharedText.isEmpty { return sharedText }

        let language = AppLanguage.selected.resolvedIdentifier
        if let exact = translations[language], !exact.isEmpty {
            return exact
        }
        let base = language.split(separator: "-").first.map(String.init) ?? language
        if let baseText = translations[base], !baseText.isEmpty {
            return baseText
        }
        if let english = translations["en"], !english.isEmpty {
            return english
        }
        if let chinese = translations["zh-Hans"], !chinese.isEmpty {
            return chinese
        }
        return translations.sorted { $0.key < $1.key }.first?.value ?? ""
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let shared = try? container.decode(String.self) {
            self.init(sharedText: shared, translations: [:])
            return
        }
        if let localized = try? container.decode([String: String].self) {
            self.init(
                sharedText: "",
                translations: localized.filter { !$0.value.isEmpty }
            )
            return
        }
        self = .empty
    }

    private init(sharedText: String, translations: [String: String]) {
        self.sharedText = sharedText
        self.translations = translations
    }
}

/// 远程配置仅提供版本更新信息；功能、免费额度和购买入口由客户端及购买权益决定。
struct AppRemoteConfig: Equatable {
    struct Update: Equatable {
        /// 商店上的最新版本，高于本机版本时提示更新。
        let latestVersion: String
        /// 是否强制升级。为 true 时提示不可关闭，用户只能去更新。
        let forceUpdate: Bool
        let localizedReleaseNotes: LocalizedRemoteText

        var releaseNotes: String { localizedReleaseNotes.text }
    }

    let update: Update

    /// 缺少版本信息时不提示更新。
    static let fallback = AppRemoteConfig(
        update: Update(
            latestVersion: "",
            forceUpdate: false,
            localizedReleaseNotes: .empty
        )
    )
}

extension AppRemoteConfig: Decodable {
    private enum RootKey: String, CodingKey {
        case update
    }

    private enum UpdateKey: String, CodingKey {
        case latestVersion = "latest_version"
        case forceUpdate = "force_update"
        case releaseNotes = "release_notes"
        case releaseNotesI18n = "release_notes_i18n"
    }

    /// 逐字段容错：任何一个键缺失都退回 fallback 的对应值，不让整份配置作废。
    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: RootKey.self)
        let fallback = AppRemoteConfig.fallback

        if let updateBox = try? root.nestedContainer(keyedBy: UpdateKey.self, forKey: .update) {
            let localizedReleaseNotes: LocalizedRemoteText
            if let value = try updateBox.decodeIfPresent(
                LocalizedRemoteText.self,
                forKey: .releaseNotesI18n
            ) {
                localizedReleaseNotes = value
            } else {
                localizedReleaseNotes = try updateBox.decodeIfPresent(
                    LocalizedRemoteText.self,
                    forKey: .releaseNotes
                ) ?? .empty
            }

            update = Update(
                latestVersion: try updateBox.decodeIfPresent(String.self, forKey: .latestVersion) ?? "",
                forceUpdate: try updateBox.decodeIfPresent(Bool.self, forKey: .forceUpdate) ?? false,
                localizedReleaseNotes: localizedReleaseNotes
            )
        } else {
            update = fallback.update
        }
    }
}

/// 升级提示的三种状态。
enum AppUpdateState: Equatable {
    case none
    /// 可忽略，同一个版本只提示一次。
    case optional
    /// 低于最低可用版本，必须更新。
    case forced
}

enum AppVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// 用 .numeric 逐段比较，"1.10" 会正确地大于 "1.9"。
    static func isOlder(_ version: String, than other: String) -> Bool {
        guard !version.isEmpty, !other.isEmpty else { return false }
        return version.compare(other, options: .numeric) == .orderedAscending
    }
}

/// 配置成功后放行；等待网络授权和自动重试期间保持加载状态。
enum RemoteConfigLoadState: Equatable {
    case loading
    case loaded
    case failed(String)

    var isLoaded: Bool { self == .loaded }
}

@MainActor
final class RemoteConfigStore: ObservableObject {
    @Published private(set) var config: AppRemoteConfig = .fallback
    @Published private(set) var updateState: AppUpdateState = .none
    @Published private(set) var loadState: RemoteConfigLoadState = .loading

    private static let configURL = URL(string: "https://text2image.site/app-config-minus.json")!
    private let skippedVersionKey = "tidyAlbum.skippedUpdateVersion"
    private let defaults = UserDefaults.standard
    private let session: URLSession
    private let retryDelay: Duration
    private var isRefreshing = false

    init(session: URLSession? = nil, retryDelay: Duration = .milliseconds(500)) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            // 首次联网授权尚未放行时等待连接恢复，不把弹窗期间的无网络当成失败。
            configuration.waitsForConnectivity = true
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: configuration)
        }
        self.retryDelay = retryDelay
    }

    /// 系统网络授权结束或从设置返回后，未加载成功的配置自动继续，已加载的不重复请求。
    func refreshIfNeeded() async {
        guard !loadState.isLoaded else { return }
        await refresh()
    }

    func refresh() async {
        // 启动、授权返回和手动重试可能同时到达，只保留一份配置请求。
        guard !isRefreshing, !Task.isCancelled else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        loadState = .loading

        var request = URLRequest(url: Self.configURL)
        // 配置要尽量新，绕开本地 HTTP 缓存。
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15

        for attempt in 0..<3 {
            do {
                let (data, response) = try await session.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse else {
                    throw ConfigLoadError.invalidResponse
                }
                guard http.statusCode == 200 else {
                    throw ConfigLoadError.httpStatus(http.statusCode)
                }
                let decoded = try JSONDecoder().decode(AppRemoteConfig.self, from: data)
                config = decoded
                updateState = Self.resolveUpdateState(for: decoded, skippedVersion: defaults.string(forKey: skippedVersionKey))
                loadState = .loaded
                return
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      (error as? URLError)?.code != .cancelled else { return }
                if attempt < 2, Self.shouldRetry(error) {
                    do {
                        try await Task.sleep(for: retryDelay)
                    } catch {
                        return
                    }
                    continue
                }
                loadState = .failed(Self.failureMessage(for: error))
                return
            }
        }
    }

    private enum ConfigLoadError: Error {
        case invalidResponse
        case httpStatus(Int)
    }

    private static func shouldRetry(_ error: Error) -> Bool {
        if case ConfigLoadError.httpStatus(let status) = error {
            return status == 408 || (500...599).contains(status)
        }
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut,
             .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    private static func failureMessage(for error: Error) -> String {
        if error is DecodingError {
            return L10n.text("配置数据异常，请稍后重试。")
        }
        if case ConfigLoadError.httpStatus(let status) = error {
            return L10n.format("服务暂时不可用（%lld），请稍后重试。", status)
        }
        if let error = error as? URLError,
           error.code == .notConnectedToInternet || error.code == .dataNotAllowed {
            return L10n.text("未检测到可用网络，请检查系统网络权限后重试。")
        }
        return L10n.text("网络连接失败，请检查网络后重试。")
    }

    /// 用户选择「稍后再说」后，这个版本不再打扰；出新版本时会重新提示。
    func skipCurrentUpdate() {
        guard updateState == .optional else { return }
        defaults.set(config.update.latestVersion, forKey: skippedVersionKey)
        updateState = .none
    }

    private static func resolveUpdateState(for config: AppRemoteConfig, skippedVersion: String?) -> AppUpdateState {
        // 本机已经不低于线上版本就没什么可提示的，强制开关也不该把用户卡死。
        guard AppVersion.isOlder(AppVersion.current, than: config.update.latestVersion) else { return .none }

        if config.update.forceUpdate { return .forced }
        // 已经被用户忽略过的版本不再弹窗。
        return skippedVersion == config.update.latestVersion ? .none : .optional
    }
}
