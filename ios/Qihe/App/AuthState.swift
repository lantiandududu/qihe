import Foundation
import Security

@MainActor
final class AuthStore: ObservableObject {
    @Published var mode: AuthMode = .login
    @Published private(set) var status: AuthStatus = .signedOut
    @Published var isSubmitting = false
    @Published var message: String?

    private let apiClient: APIClient
    private let sessionStorage: AuthSessionStorage

    init(apiClient: APIClient = .local, sessionStorage: AuthSessionStorage = .shared) {
        self.apiClient = apiClient
        self.sessionStorage = sessionStorage
        if let session = sessionStorage.load() {
            status = .signedIn(session.user)
        }
    }

    func switchMode(_ mode: AuthMode) {
        self.mode = mode
        message = nil
    }

    func submit(emailOrPhone: String, password: String, displayName: String?) async {
        guard !isSubmitting else {
            return
        }

        let account = emailOrPhone.trimmedForInput.lowercased()
        let password = password.trimmedForInput
        let displayName = displayName?.nilIfBlank

        guard !account.isEmpty, !password.isEmpty else {
            message = "请先填写账号和密码。"
            return
        }

        guard account.contains("@") else {
            message = "当前后端账号使用邮箱登录。"
            return
        }

        if mode == .register, password.count < 8 {
            message = "密码至少 8 位。"
            return
        }

        isSubmitting = true
        message = nil
        defer { isSubmitting = false }

        do {
            let session: AuthSession
            switch mode {
            case .login:
                session = try await apiClient.login(email: account, password: password)
            case .register:
                session = try await apiClient.register(email: account, password: password, displayName: displayName)
            }
            guard sessionStorage.save(session) else {
                message = "登录成功，但系统无法安全保存登录状态，请稍后重试。"
                return
            }
            status = .signedIn(session.user)
            message = mode == .register ? "注册成功，已登录。" : "登录成功。"
        } catch {
            message = error.qiheDisplayMessage
        }
    }

    func signOut() {
        sessionStorage.clear()
        status = .signedOut
        message = "已退出登录。"
    }

    func requestSignIn() {
        mode = .login
        message = "请登录后使用"
    }
}

enum AuthMode: String, CaseIterable, Identifiable {
    case login
    case register

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .login:
            return "登录"
        case .register:
            return "注册"
        }
    }
}

enum AuthStatus: Equatable {
    case signedOut
    case signedIn(AuthUser)

    var isSignedIn: Bool {
        if case .signedIn = self {
            return true
        }
        return false
    }
}

struct AuthUser: Equatable, Hashable {
    let id: String
    let displayName: String
    let account: String
}

struct AuthSession: Codable, Equatable {
    let accessToken: String
    let tokenType: String
    let expiresIn: Int
    let user: AuthUser
}

extension AuthUser: Codable {}

final class AuthSessionStorage: @unchecked Sendable {
    static let shared = AuthSessionStorage()

    private let defaults: UserDefaults
    private let service: String
    private let account = "lanqi.auth.session.v1"
    // Previous builds stored the session in UserDefaults. It is read once only for
    // migration, then removed so bearer tokens live in the iOS Keychain.
    private let legacyDefaultsKeys = [
        "qihe.auth.session",
        "lantian-law.auth.session.v1",
    ]

    init(
        defaults: UserDefaults = .standard,
        service: String = Bundle.main.bundleIdentifier ?? "top.lantian.law"
    ) {
        self.defaults = defaults
        self.service = service
    }

    var accessToken: String? {
        load()?.accessToken.nilIfBlank
    }

    func load() -> AuthSession? {
        if let data = keychainData() {
            return try? JSONDecoder().decode(AuthSession.self, from: data)
        }

        guard let legacyData = legacyDefaultsKeys.lazy.compactMap({ self.defaults.data(forKey: $0) }).first,
              let session = try? JSONDecoder().decode(AuthSession.self, from: legacyData) else {
            return nil
        }

        let migrated = save(session)
        clearLegacyDefaults()
        return migrated ? session : nil
    }

    @discardableResult
    func save(_ session: AuthSession) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else {
            return false
        }

        let query = baseQuery()
        let attributes: [CFString: Any] = [kSecValueData: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            clearLegacyDefaults()
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            return false
        }

        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        if addStatus == errSecSuccess {
            clearLegacyDefaults()
            return true
        }
        return false
    }

    func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
        clearLegacyDefaults()
    }

    private func keychainData() -> Data? {
        var query = baseQuery()
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }

    private func baseQuery() -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    private func clearLegacyDefaults() {
        for key in legacyDefaultsKeys {
            defaults.removeObject(forKey: key)
        }
    }
}
