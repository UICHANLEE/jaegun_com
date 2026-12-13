import Foundation
import Combine
import Security
import CryptoKit
import AuthenticationServices
import UIKit

private enum NativeKeychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.uichanlee.jaegun.native.auth", kSecAttrAccount as String: "session"]
    static func read() throws -> NativeTokens? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NativeAPIError.security("기기의 안전한 로그인 저장소에 접근하지 못했습니다.") }
        return try JSONDecoder().decode(NativeTokens.self, from: data)
    }
    static func save(_ tokens: NativeTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        let fields: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if result == errSecItemNotFound {
            var item = query
            fields.forEach { item[$0.key] = $0.value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw NativeAPIError.security("로그인 정보를 안전하게 저장하지 못했습니다.") }
        } else if result != errSecSuccess { throw NativeAPIError.security("로그인 정보를 안전하게 저장하지 못했습니다.") }
    }
    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw NativeAPIError.security("기기 로그인 정보를 지우지 못했습니다. 잠금을 해제하고 다시 시도해 주세요.") }
    }
}

@MainActor final class NativeSession: NSObject, ObservableObject {
    @Published var signedIn = false
    @Published var loading = false
    @Published private(set) var resolvingEntry = false
    @Published private(set) var entryCheckFailed = false
    @Published var error: String?
    @Published var consentRequired = true
    @Published var context: [String: Any] = [:]
    @Published var requiredDocuments: [[String: Any]] = []
    @Published var mfaChallengeRequired = false
    @Published var enrolledLoginFactors: [[String: Any]] = []
    @Published private(set) var appleLoginAvailable = false
    @Published private(set) var verifiedAppleIdentity = false
    @Published private(set) var verifiedGoogleIdentity = false
    private var appleChallenge: (nonce: String, state: String, epoch: UUID, actor: String?)?
    private var verifiedActorID: String?
    let api = NativeAPI()
    private var authSession: ASWebAuthenticationSession?
    private var authPresentationContext: NativeAuthPresentationContext?
    private var epoch = UUID()
    var sessionGeneration: UUID { epoch }
    private var privacy: [String: Any] = [:]

    override init() {
        super.init()
        api.didRefresh = { try NativeKeychain.save($0) }
    }

    func restore() async {
        // The system Apple sheet can reactivate the scene before its callback.
        // A concurrent restore would set loading and discard that callback.
        guard !loading, appleChallenge == nil else { return }
        loading = true; error = nil
        defer { loading = false }
        defer { resolvingEntry = false }
        do {
            api.tokens = try NativeKeychain.read()
            if api.tokens != nil {
                if !signedIn { resolvingEntry = true; signedIn = true }
                // A foreground transition still verifies identity and consent on the
                // server, but must not rotate an otherwise valid token every time.
                if let token = api.tokens, token.expiresAt.timeIntervalSinceNow < 60 {
                    try await api.refresh()
                }
                try await loadState()
            } else {
                appleLoginAvailable = await checkAppleLoginAvailability()
            }
        } catch {
            self.error = error.localizedDescription
            // A network failure is not logout. Never erase refresh credentials on timeout.
            if signedIn { failEntryCheck() }
        }
    }

    func signIn(email: String, password: String) async {
        guard !loading else { return }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard email.contains("@"), !password.isEmpty else { error = "이메일과 비밀번호를 입력해 주세요."; return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let tokens = try await api.authenticate(grant: "password", body: ["email": email, "password": password])
            try NativeKeychain.save(tokens)
            epoch = UUID(); context = [:]; privacy = [:]; consentRequired = true; api.tokens = tokens; signedIn = true
            try await loadState()
        } catch { self.error = error.localizedDescription }
    }

    func googleSignIn() async {
        _ = await googleAuthentication(reauthenticate: false)
    }

    // Explicit step-up only: return to the same native screen without retrying a mutation.
    func reauthenticateGoogle() async -> Bool {
        await googleAuthentication(reauthenticate: true)
    }

    func reauthenticateForAccountDeletion() async -> Bool {
        await googleAuthentication(reauthenticate: true, accountDeletion: true)
    }

    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest, reauthenticate: Bool) {
        let actor = reauthenticate ? verifiedActorID : nil
        appleChallenge = nil
        guard !loading,
              reauthenticate ? (signedIn && verifiedAppleIdentity && actor != nil) : (!signedIn && appleLoginAvailable) else { return }
        do {
            let nonce = try randomString()
            let state = try randomString()
            request.requestedScopes = [.email]
            request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
            request.state = state
            appleChallenge = (nonce, state, epoch, actor)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func completeAppleRequest(_ result: Result<ASAuthorization, Error>, reauthenticate: Bool) async {
        guard let challenge = appleChallenge, challenge.epoch == epoch, !loading,
              reauthenticate == (challenge.actor != nil) else { return }
        appleChallenge = nil
        loading = true
        defer { loading = false }
        let candidate = NativeAPI()
        var adopted = false
        do {
            let authorization = try result.get()
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  credential.state == challenge.state,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8), !token.isEmpty,
                  let codeData = credential.authorizationCode, let code = String(data: codeData, encoding: .utf8), !code.isEmpty else {
                throw NativeAPIError.invalidData
            }
            let tokens = try await candidate.authenticate(grant: "id_token", body: ["provider": "apple", "id_token": token, "nonce": challenge.nonce])
            candidate.tokens = tokens
            let identity = try await candidate.authenticatedIdentity()
            guard challenge.epoch == epoch, challenge.actor == nil || identity.id == challenge.actor,
                  Self.hasIdentity("apple", subject: credential.user, in: identity.user) else {
                throw NativeAPIError.security("Apple 계정이 현재 계정과 일치하지 않습니다. 기존 계정은 유지됩니다.")
            }
            _ = try await candidate.invokeFunction("capture-apple-authorization", body: ["authorization_code": code])
            guard challenge.epoch == epoch else { throw NativeAPIError.sessionExpired }
            try NativeKeychain.save(tokens)
            adopted = true
            epoch = UUID()
            if !reauthenticate { context = [:]; privacy = [:]; consentRequired = true }
            api.tokens = tokens
            signedIn = true
            try await loadState(verifiedUser: identity.user)
        } catch {
            if adopted { context = [:]; privacy = [:]; consentRequired = true }
            else if candidate.tokens != nil { try? await candidate.logout() }
            guard (error as? ASAuthorizationError)?.code != .canceled else { return }
            self.error = (error as? NativeAPIError)?.localizedDescription
                ?? "Apple 인증을 완료하지 못했습니다. 잠시 후 다시 시도해 주세요."
        }
    }

    private static func hasIdentity(_ provider: String, subject: String? = nil, in user: [String: Any]) -> Bool {
        (user["identities"] as? [[String: Any]])?.contains { identity in
            guard identity["provider"] as? String == provider else { return false }
            guard let subject else { return true }
            return identity["id"] as? String == subject
                || (identity["identity_data"] as? [String: Any])?["sub"] as? String == subject
        } == true
    }

    private func checkAppleLoginAvailability() async -> Bool {
        do {
            let value = try await api.request(path: "/auth/v1/settings", authenticated: false)
            guard let settings = value as? [String: Any],
                  let providers = settings["external"] as? [String: Any], providers["apple"] as? Bool == true,
                  try await validatedDocuments().allSatisfy({ ["2026-11-23", NativeConsentContract.appleVersion].contains($0["version"] as? String ?? "") }) else { return false }
            let status = try await api.request(path: "/functions/v1/capture-apple-authorization", authenticated: false)
            return (status as? [String: Any])?["ready"] as? Bool == true
        } catch { return false }
    }

    private func googleAuthentication(reauthenticate: Bool, accountDeletion: Bool = false) async -> Bool {
        guard !loading, !reauthenticate || (signedIn && (!consentRequired || accountDeletion)) else { return false }
        let generation = epoch
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive })
            .flatMap(\.windows).first(where: { $0.isKeyWindow && !$0.isHidden }) else {
            error = "로그인 창을 표시할 앱 화면을 찾지 못했습니다. 앱을 다시 열어 주세요. (AUTH-WINDOW)"
            return false
        }
        loading = true; error = nil
        let presentation = NativeAuthPresentationContext(window: window)
        let startedAt = ProcessInfo.processInfo.systemUptime
        var adoptedSession = false
        authPresentationContext = presentation
        defer { loading = false; authSession = nil; authPresentationContext = nil }
        do {
            var expectedActor: String?
            if reauthenticate {
                try await api.refresh()
                let identity = try await api.authenticatedIdentity()
                guard identity.google else { throw NativeAPIError.security("현재 계정에 연결된 Google 계정으로 인증해야 합니다. 계정 연결은 웹의 보안 설정에서 진행해 주세요.") }
                expectedActor = identity.id
            }
            let verifier = try randomString()
            let intent = UUID().uuidString.lowercased()
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded()
            let callbackHost = "jaegun-com.vercel.app"
            let callbackPath = "/auth/callback/social"
            var callback = URLComponents()
            callback.scheme = "https"; callback.host = callbackHost; callback.path = callbackPath
            callback.queryItems = [URLQueryItem(name: "social_intent", value: intent)]
            var authorize = URLComponents(url: NativeConfig.url.appendingPathComponent("auth/v1/authorize"), resolvingAgainstBaseURL: false)!
            authorize.queryItems = [
                URLQueryItem(name: "provider", value: "google"),
                URLQueryItem(name: "redirect_to", value: callback.url!.absoluteString),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "s256"),
                URLQueryItem(name: "scopes", value: "openid email profile"),
                URLQueryItem(name: "prompt", value: "select_account")
            ]
            let result: URL = try await withCheckedThrowingContinuation { continuation in
                var completed = false
                let complete: (Result<URL, Error>) -> Void = { result in
                    guard !completed else { return }
                    completed = true
                    continuation.resume(with: result)
                }
                let session = ASWebAuthenticationSession(url: authorize.url!, callback: .https(host: callbackHost, path: callbackPath)) { url, failure in
                    Task { @MainActor in
                        if let failure {
                            NativeOAuthDiagnostics.failure(failure as NSError)
                            complete(.failure(failure))
                        }
                        else if let url { complete(.success(url)) }
                        else { complete(.failure(NativeAPIError.invalidData)) }
                    }
                }
                session.presentationContextProvider = presentation
                // Keep authentication separate from the user's shared Safari cookies.
                // This does not change PKCE, callback validation, or application consent.
                session.prefersEphemeralWebBrowserSession = true
                self.authSession = session
                NativeOAuthDiagnostics.write("canStart=\(session.canStart)")
                let didStart = session.start()
                NativeOAuthDiagnostics.write("started=\(didStart)")
                if !didStart { complete(.failure(NativeAPIError.security("Google 인증 창을 시작하지 못했습니다. (AUTH-START)"))) }
            }
            let code = try NativeOAuthCallback.authorizationCode(result, expectedIntent: intent)
            let candidate = NativeAPI()
            let tokens = try await candidate.authenticate(grant: "pkce", body: ["auth_code": code, "code_verifier": verifier])
            candidate.tokens = tokens
            let identity = try await candidate.authenticatedIdentity()
            guard generation == epoch, identity.google, expectedActor == nil || identity.id == expectedActor else {
                try? await candidate.logout()
                throw NativeAPIError.security("Google 계정이 현재 로그인한 계정과 일치하지 않습니다. 기존 계정은 유지됩니다.")
            }
            if reauthenticate && !accountDeletion {
                let status = try await candidate.rpc("get_sensitive_action_auth_status")
                guard NativeSensitiveAuthStatus.isVerified(status) else {
                    try? await candidate.logout()
                    throw NativeAPIError.security("서버가 최근 Google 인증을 확인하지 못했습니다. 기존 계정은 유지됩니다.")
                }
            }
            try NativeKeychain.save(tokens)
            adoptedSession = true
            epoch = UUID()
            if !reauthenticate { context = [:]; privacy = [:]; consentRequired = true }
            api.tokens = tokens; signedIn = true
            // This user response was just verified by the server with the exact
            // candidate tokens adopted above. Do not repeat /auth/v1/user.
            try await loadState(verifiedUser: identity.user)
            return !reauthenticate || (signedIn && (!consentRequired || accountDeletion))
        } catch {
            if adoptedSession { context = [:]; privacy = [:]; consentRequired = true }
            let failure = error as NSError
            if failure.domain == ASWebAuthenticationSessionErrorDomain {
                self.error = failure.code == 1
                    ? "Google 로그인이 취소되었습니다. 가입 동의나 관리 작업은 실행되지 않았습니다. 직접 취소하지 않았다면 아래 진단 코드를 알려주세요. (AUTH-CANCEL-\(Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000))ms)"
                    : "iOS에서 Google 인증 창을 열지 못했습니다. (AUTH-\(failure.code))"
            } else { self.error = error.localizedDescription }
            return false
        }
    }

    func signOut() async {
        guard !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        var serverFailed = false
        do { if api.tokens != nil { try await api.logout() } } catch { serverFailed = true }
        do {
            try NativeKeychain.delete()
            epoch = UUID(); api.tokens = nil; signedIn = false; context = [:]; privacy = [:]; consentRequired = true
            mfaChallengeRequired = false; enrolledLoginFactors = []; verifiedActorID = nil
            verifiedAppleIdentity = false; verifiedGoogleIdentity = false; appleChallenge = nil
            entryCheckFailed = false; requiredDocuments = []
            appleLoginAvailable = await checkAppleLoginAvailability()
            if serverFailed { error = "이 기기에서는 로그아웃했습니다. 네트워크 문제로 서버 세션 종료는 확인하지 못했습니다." }
        } catch { self.error = error.localizedDescription }
    }

    /// Called only after the native UI explicitly confirms all five documents and 14+ attestation.
    func acceptConsents(acceptedDocumentIDs: Set<String>, ageConfirmed: Bool) async {
        guard signedIn, !loading else { return }
        guard NativeConsentContract.confirmationMatches(documents: requiredDocuments, acceptedIDs: acceptedDocumentIDs, ageConfirmed: ageConfirmed) else {
            error = "현재 필수 문서 다섯 가지와 만 14세 이상 여부를 직접 확인해 주세요."
            return
        }
        loading = true; error = nil
        defer { loading = false }
        do {
            let previous = requiredDocuments
            let current = try await validatedDocuments()
            guard fingerprint(previous) == fingerprint(current) else {
                requiredDocuments = current
                throw NativeAPIError.security("동의 문서가 변경되었습니다. 다시 읽고 확인해 주세요.")
            }
            var versions: [String: String] = [:]
            current.forEach { versions[$0["document_key"] as! String] = $0["version"] as? String }
            let visibility = privacy["directory_visibility"] as? [String: Any] ?? [:]
            _ = try await api.rpc("save_my_privacy_preferences_v2", body: [
                "p_required_consents": versions,
                "p_avatar_visible": visibility["avatar"] as? Bool ?? false,
                "p_church_title_visible": visibility["church_title"] as? Bool ?? false,
                "p_email_visible": visibility["email"] as? Bool ?? false,
                "p_bio_visible": visibility["bio"] as? Bool ?? false
            ])
            try await loadState()
        } catch { self.error = error.localizedDescription }
    }

    func verifyLoginFactor(id: String, code: String) async {
        guard !loading, signedIn, mfaChallengeRequired, NativeLoginAssurance.validCode(code),
              enrolledLoginFactors.contains(where: { nativeText($0, "id") == id && nativeText($0, "factor_type") == "totp" }),
              let actor = verifiedActorID else { return }
        let generation = epoch
        var resultGeneration = generation
        loading = true; error = nil
        defer { loading = false }
        do {
            let tokens = try await api.verifyEnrolledFactor(id: id, code: code)
            let candidate = NativeAPI(); candidate.tokens = tokens
            let identity = try await candidate.authenticatedIdentity()
            guard generation == epoch, identity.id == actor, NativeLoginAssurance.hasAAL2(tokens.accessToken) else {
                throw NativeAPIError.sessionExpired
            }
            try NativeKeychain.save(tokens)
            api.tokens = tokens; epoch = UUID(); context = [:]; privacy = [:]
            resultGeneration = epoch
            mfaChallengeRequired = false
            try await loadState()
        } catch {
            if resultGeneration == epoch {
                context = [:]; consentRequired = true
                self.error = "MFA 인증 또는 이후 계정 상태를 확인하지 못했습니다. 인증번호와 연결을 확인하고 다시 불러와 주세요."
            }
        }
    }

    private func loadState(verifiedUser: [String: Any]? = nil) async throws {
        let generation = epoch
        guard signedIn else {
            let documents = try await validatedDocuments()
            guard generation == epoch else { return }
            requiredDocuments = documents
            return
        }
        resolvingEntry = context.isEmpty
        var entryVerified = false
        defer {
            if generation == epoch {
                if entryVerified { entryCheckFailed = false }
                else { failEntryCheck() }
            }
            resolvingEntry = false
        }
        // Only minimal self-service/legal reads run concurrently. Protected
        // context still waits for verified identity, MFA and exact consent checks.
        async let documentsRequest = validatedDocuments()
        async let privacyRequest = api.rpc("get_my_safety_privacy_state")
        let value = try await verifiedUserResponse(verifiedUser)
        guard let user = value as? [String: Any],
              let actor = user["id"] as? String, UUID(uuidString: actor) != nil, user["is_anonymous"] as? Bool != true else { throw NativeAPIError.sessionExpired }
        guard generation == epoch else { return }
        verifiedActorID = actor
        verifiedAppleIdentity = Self.hasIdentity("apple", in: user)
        verifiedGoogleIdentity = Self.hasIdentity("google", in: user)
        enrolledLoginFactors = NativeLoginAssurance.verifiedFactors(user)
        mfaChallengeRequired = !enrolledLoginFactors.isEmpty && !NativeLoginAssurance.hasAAL2(api.tokens?.accessToken ?? "")
        if mfaChallengeRequired {
            context = [:]; privacy = [:]; entryVerified = true; return
        }
        // Both endpoints are deliberately minimal self-service reads, available
        // before consent. Protected context remains strictly after both checks.
        let (documents, state) = try await (documentsRequest, privacyRequest)
        guard generation == epoch else { return }
        requiredDocuments = documents
        guard generation == epoch, let state = state as? [String: Any] else { throw NativeAPIError.invalidData }
        privacy = state
        guard state["consent_gate_open"] as? Bool == true else {
            context = [:]; consentRequired = true; entryVerified = true; return
        }
        let contextValue = try await api.rpc("get_my_native_context")
        guard generation == epoch else { return }
        guard let row = contextValue as? [String: Any] ?? (contextValue as? [[String: Any]])?.first,
              nativeText(row["profile"] as? [String: Any] ?? [:], "id").lowercased() == actor.lowercased() else { throw NativeAPIError.invalidData }
        // Publish the destination atomically: no transient onboarding screen
        // between an open consent gate and the protected context response.
        context = row
        consentRequired = false
        entryVerified = true
    }

    private func failEntryCheck() {
        context = [:]; privacy = [:]; requiredDocuments = []
        consentRequired = true; entryCheckFailed = true
    }

    private func verifiedUserResponse(_ user: [String: Any]?) async throws -> Any {
        if let user { return user }
        return try await api.request(path: "/auth/v1/user")
    }

    private func validatedDocuments() async throws -> [[String: Any]] {
        let remote = try await api.rows("consent_documents", query: "select=document_key,version,locale,title,document_url,content_sha256,required,effective_at,retired_at&locale=eq.ko-KR&required=eq.true&retired_at=is.null&order=document_key")
        guard let source = Bundle.main.url(forResource: "LegalDocuments", withExtension: "json"),
              let local = try JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [[String: Any]] else { throw NativeAPIError.security("필수 동의 문서 구성을 확인하지 못했습니다.") }
        return try NativeConsentContract.validate(remote: remote, bundled: local)
    }

    private func fingerprint(_ documents: [[String: Any]]) -> [String] {
        documents.map { "\($0["document_key"] ?? "")@\($0["version"] ?? ""):\($0["content_sha256"] ?? "")" }.sorted()
    }
    private func randomString() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw NativeAPIError.security("안전한 로그인 요청을 생성하지 못했습니다.") }
        return Data(bytes).base64URLEncoded()
    }
}

enum NativeSensitiveAuthStatus {
    static func isVerified(_ value: Any) -> Bool {
        struct Status: Decodable {
            let verified: Bool
            let expires_at: String?
            let server_now: String
        }
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value),
              let status = try? JSONDecoder().decode(Status.self, from: data), status.verified,
              let expiry = status.expires_at else { return false }
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func parse(_ value: String) -> Date? { format.date(from: value) ?? ISO8601DateFormatter().date(from: value) }
        guard let end = parse(expiry), let now = parse(status.server_now) else { return false }
        return end > now
    }
}

private enum NativeOAuthDiagnostics {
    // Never log URLs, OAuth codes, cookies, tokens, accounts, or raw userInfo.
    static func write(_ message: String) {
        fputs("JAEGUN_AUTH_DIAGNOSTIC \(message)\n", stderr)
        fflush(stderr)
    }
    static func failure(_ error: NSError) {
        var current: NSError? = error
        for depth in 0..<4 {
            guard let item = current else { break }
            let domain = String(item.domain.filter { $0.isLetter || $0.isNumber || ".-_".contains($0) }.prefix(120))
            write("error[\(depth)]=\(domain):\(item.code)")
            current = item.userInfo[NSUnderlyingErrorKey] as? NSError
        }
    }
}

@MainActor private final class NativeAuthPresentationContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: UIWindow
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
}

enum NativeConsentContract {
    static let appleVersion = "2026-12-05"

    static func confirmationMatches(documents: [[String: Any]], acceptedIDs: Set<String>, ageConfirmed: Bool) -> Bool {
        let parsed = documents.compactMap(NativeLegalDocument.init)
        let expected: Set<String> = ["privacy_policy", "sensitive_information", "overseas_transfer", "terms_of_service", "community_guidelines"]
        return ageConfirmed && parsed.count == 5 && Set(parsed.map(\.type)) == expected
            && Set(parsed.map(\.id)).count == 5 && acceptedIDs == Set(parsed.map(\.id))
    }
    static func validate(remote: [[String: Any]], bundled local: [[String: Any]], now: Date = Date()) throws -> [[String: Any]] {
        let expectedKeys: Set<String> = ["privacy_policy", "sensitive_information", "overseas_transfer", "terms_of_service", "community_guidelines"]
        guard remote.count == 5, Set(remote.compactMap { $0["document_key"] as? String }) == expectedKeys,
              let version = remote.first?["version"] as? String, version == "2026-10-14" || version == "2026-11-23" || version == appleVersion,
              remote.allSatisfy({ $0["version"] as? String == version }) else {
            throw NativeAPIError.security("필수 동의 문서 구성이 변경되었습니다.")
        }
        let bundledVersion = local.filter { $0["version"] as? String == version }
        guard bundledVersion.count == 5, Set(bundledVersion.compactMap { $0["key"] as? String }) == expectedKeys else {
            throw NativeAPIError.security("필수 동의 문서 구성을 확인하지 못했습니다.")
        }
        let routes = ["privacy_policy": "privacy", "sensitive_information": "sensitive", "overseas_transfer": "overseas", "terms_of_service": "terms", "community_guidelines": "community"]
        for row in remote {
            guard let key = row["document_key"] as? String,
                  let own = bundledVersion.first(where: { $0["key"] as? String == key }),
                  row["version"] as? String == version,
                  row["title"] as? String == own["title"] as? String,
                  row["content_sha256"] as? String == own["sha256"] as? String,
                  let hash = row["content_sha256"] as? String,
                  hash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                  row["document_url"] as? String == "/legal/\(routes[key]!)/\(version)",
                  let required = row["required"] as? NSNumber,
                  CFGetTypeID(required) == CFBooleanGetTypeID(), required.boolValue,
                  row["locale"] as? String == "ko-KR",
                  let effective = row["effective_at"] as? String,
                  Self.parseDate(effective).map({ $0 <= now }) == true,
                  row["retired_at"] == nil || row["retired_at"] is NSNull else {
                throw NativeAPIError.security("동의 문서의 버전 또는 무결성을 확인하지 못했습니다. 앱 업데이트를 확인해 주세요.")
            }
        }
        return remote
    }

    private static func parseDate(_ value: String) -> Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

enum NativeOAuthCallback {
    static func authorizationCode(_ result: URL, expectedIntent: String) throws -> String {
        guard let returned = URLComponents(url: result, resolvingAgainstBaseURL: false) else {
            throw NativeAPIError.security("Google 로그인 반환 주소를 읽지 못했습니다. (CALLBACK-PARSE)")
        }
        let items = returned.queryItems ?? []
        let codes = items.filter { $0.name == "code" }
        let intents = items.filter { $0.name == "social_intent" }
        let checks: [(String, Bool)] = [
            ("ORIGIN", returned.scheme == "https" && returned.host == "jaegun-com.vercel.app" && returned.port == nil),
            ("CREDENTIALS", returned.user == nil && returned.password == nil),
            ("PATH", returned.path == "/auth/callback/social"),
            // A trailing '#' is an empty delimiter, not an implicit token response.
            // Never accept any non-empty fragment, including tokens or whitespace.
            ("FRAGMENT", returned.fragment == nil || returned.fragment == ""),
            ("PROVIDER-ERROR", !items.contains { ["error", "error_description", "error_code"].contains($0.name) }),
            ("INTENT", !expectedIntent.isEmpty && intents.count == 1 && intents.first?.value == expectedIntent),
            ("CODE", codes.count == 1 && !(codes.first?.value ?? "").isEmpty)
        ]
        let failures = checks.filter { !$0.1 }.map { $0.0 }
        guard failures.isEmpty else {
            let diagnostic = "CALLBACK-" + failures.joined(separator: ",")
            NativeOAuthDiagnostics.write(diagnostic)
            throw NativeAPIError.security("Google 로그인 반환 정보를 확인하지 못했습니다. 다시 시작해 주세요. (\(diagnostic))")
        }
        NativeOAuthDiagnostics.write("callbackValidated=true")
        return codes[0].value!
    }
}

private extension Data {
    func base64URLEncoded() -> String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
