import CryptoKit
import Foundation
import Security

extension Data {
    fileprivate var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    fileprivate init(urlBase64 string: String) throws {
        let string = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let decoded = Data(base64Encoded: string + String(repeating: "=", count: (4 - string.count % 4) % 4))
        else { throw ChatGPTAuth.invalid }
        self = decoded
    }

    // Security expects the two unsigned RSA components encoded as a PKCS #1 sequence.
    fileprivate func der(_ tag: UInt8) -> Data {
        let bytes = tag == 2 && first ?? 0 >= 128 ? Data([0]) + self : self
        let n = bytes.count
        var prefix = Data([tag])
        if n < 128 {
            prefix.append(UInt8(n))
        } else if n < 256 {
            prefix.append(contentsOf: [0x81, UInt8(n)])
        } else {
            prefix.append(contentsOf: [0x82, UInt8(n >> 8), UInt8(n & 255)])
        }
        return prefix + bytes
    }
}

struct ChatGPTRegistration: Codable {
    let hostID: String
    var clientID: String?
    var subject: String?
    var session: ChatGPTSession?

    init() {
        hostID = "urn:uuid:" + UUID().uuidString.lowercased()
    }
}

struct ChatGPTSession: Codable {
    let accessToken: String
    let refreshToken: String?
    let expires: Date
    let scopes: [String]
    let idToken: String

    var canInfer: Bool { scopes.contains("chatgpt.tokens.use.direct") }
}

struct ChatGPTAuth {
    static let invalid = AppError(localized("无法验证 ChatGPT 登录信息，请重新登录。"))
    static let issuer = "https://auth.openai.com"
    static let dynamicClient = "dynamic_agent_client"
    static let identityKeys = URL(string: issuer + "/.well-known/jwks.json")!

    struct Grant {
        let clientID: String
        let code: String
    }

    let registration: ChatGPTRegistration
    let callback: String
    let verifier = random()
    let nonce = random()
    let state = random()

    init(registration: ChatGPTRegistration, port: UInt16) {
        self.registration = registration
        callback = "http://127.0.0.1:\(port)/auth/callback"
    }

    private static func random() -> String {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64URL
    }

    var url: URL {
        var parts = URLComponents(string: Self.issuer + "/api/accounts/authorize")!
        var query = [
            "client_id": registration.clientID ?? Self.dynamicClient,
            "ext_agent_host_id": registration.hostID,
            "response_type": "code", "resource": ServiceClient.api.absoluteString,
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "redirect_uri": callback, "state": state, "nonce": nonce, "code_challenge_method": "S256",
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL,
        ]
        if registration.clientID == nil {
            query["agent_name_hint"] = "Longterm"
        } else {
            query["id_token_hint"] = registration.session?.idToken
        }
        parts.queryItems = query.map(URLQueryItem.init(name:value:))
        return parts.url!
    }

    func grant(_ result: URL) throws -> Grant {
        guard let parts = URLComponents(url: result, resolvingAgainstBaseURL: false),
            result.absoluteString.hasPrefix(callback + "?"), parts.fragment == nil
        else { throw Self.invalid }
        func field(_ name: String) throws -> String? {
            let matches = parts.queryItems?.filter { $0.name == name } ?? []
            guard matches.count <= 1 else { throw Self.invalid }
            return matches.first?.value
        }
        guard try field("state") == state else { throw Self.invalid }
        if try field("error") != nil { throw AppError(localized("ChatGPT 授权未完成。")) }
        let issued = try field("client_id")
        guard let code = try field("code"), !code.isBlank,
            let clientID = registration.clientID ?? issued, !clientID.isBlank, clientID != Self.dynamicClient,
            issued == nil || issued == clientID
        else { throw Self.invalid }
        return Grant(clientID: clientID, code: code)
    }

    struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String?
        let idToken: String?
        let scope: String?
        let expiresIn: TimeInterval

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case idToken = "id_token"
            case scope
            case expiresIn = "expires_in"
        }

        func session(id: String, previous: ChatGPTSession? = nil) -> ChatGPTSession {
            ChatGPTSession(
                accessToken: accessToken, refreshToken: refreshToken ?? previous?.refreshToken,
                expires: Date().addingTimeInterval(expiresIn),
                scopes: scope?.split(separator: " ").map(String.init) ?? previous?.scopes ?? [],
                idToken: id)
        }
    }

    static func post(_ endpoint: String, fields: [String: String]) async throws -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = fields.map { key, value in
            key + "=" + value.addingPercentEncoding(withAllowedCharacters: allowed)!
        }
        var request = URLRequest(url: URL(string: issuer + "/api/accounts/oauth/" + endpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(encoded.joined(separator: "&").utf8)
        let (data, response) = try await ServiceClient.session.data(for: request)
        try ServiceClient.check(response)
        return data
    }

    func exchange(_ grant: Grant) async throws -> ChatGPTRegistration {
        let data = try await Self.post(
            "token",
            fields: [
                "grant_type": "authorization_code", "client_id": grant.clientID, "code": grant.code,
                "code_verifier": verifier, "redirect_uri": callback, "resource": ServiceClient.api.absoluteString,
            ])
        let tokens = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let idToken = tokens.idToken else { throw Self.invalid }
        let (keys, response) = try await ServiceClient.session.data(from: Self.identityKeys)
        try ServiceClient.check(response)
        let subject = try Self.validateID(idToken, keys: keys, audience: grant.clientID, nonce: nonce)
        guard registration.subject == nil || registration.subject == subject else { throw Self.invalid }
        var result = registration
        result.clientID = grant.clientID
        result.subject = subject
        result.session = tokens.session(id: idToken)
        return result
    }

    static func refresh(_ registration: ChatGPTRegistration) async throws -> ChatGPTRegistration {
        guard let session = registration.session, let refresh = session.refreshToken,
            let client = registration.clientID
        else { throw invalid }
        let data = try await post(
            "token",
            fields: [
                "grant_type": "refresh_token", "client_id": client, "refresh_token": refresh,
                "resource": ServiceClient.api.absoluteString,
            ])
        let tokens = try JSONDecoder().decode(TokenResponse.self, from: data)
        var renewed = registration
        renewed.session = tokens.session(id: session.idToken, previous: session)
        return renewed
    }

    static func revoke(_ registration: ChatGPTRegistration) async throws {
        guard let token = registration.session?.refreshToken, let client = registration.clientID else { return }
        _ = try await post(
            "revoke",
            fields: [
                "token_type_hint": "refresh_token", "client_id": client, "token": token,
            ])
    }

    static func validateID(_ token: String, keys: Data, audience: String, nonce: String) throws -> String {
        struct Header: Decodable { let alg, kid: String }
        struct Key: Decodable {
            let kty, kid: String
            let n, e, alg, use: String?
        }
        struct KeySet: Decodable { let keys: [Key] }
        struct Claims: Decodable {
            let iss, sub, nonce: String
            let exp: TimeInterval
            let azp: String?
        }
        let pieces = token.components(separatedBy: ".")
        guard pieces.count == 3 else { throw invalid }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: Data(urlBase64: pieces[0]))
        let jwks = try decoder.decode(KeySet.self, from: keys)
        guard header.alg == "RS256", let key = jwks.keys.first(where: { $0.kid == header.kid }),
            key.kty == "RSA", key.use == nil || key.use == "sig", key.alg == nil || key.alg == "RS256",
            let n = key.n, let e = key.e, (256...1024).contains(try Data(urlBase64: n).count),
            (1...8).contains(try Data(urlBase64: e).count)
        else { throw invalid }
        let encoded = try (Data(urlBase64: n).der(2) + Data(urlBase64: e).der(2)).der(0x30)
        let settings =
            [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        let signed = Data((pieces[0] + "." + pieces[1]).utf8)
        guard let publicKey = SecKeyCreateWithData(encoded as CFData, settings, nil),
            SecKeyVerifySignature(
                publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                signed as CFData, try Data(urlBase64: pieces[2]) as CFData, nil)
        else { throw invalid }

        let payload = try Data(urlBase64: pieces[1])
        let claims = try decoder.decode(Claims.self, from: payload)
        let aud = (try JSONSerialization.jsonObject(with: payload) as? [String: Any])?["aud"]
        let matches = (aud as? String) == audience || (aud as? [String])?.contains(audience) == true
        guard claims.iss == issuer, claims.exp > Date().timeIntervalSince1970,
            claims.nonce == nonce, !claims.sub.isBlank, matches, claims.azp == nil || claims.azp == audience
        else { throw invalid }
        return claims.sub
    }
}
