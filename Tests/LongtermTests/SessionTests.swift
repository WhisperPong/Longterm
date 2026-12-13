import CryptoKit
import Foundation
import Security
import Testing

@testable import Longterm

func mustThrow(_ label: String, _ operation: () throws -> Void) throws {
    do { try operation() } catch { return }
    throw TestFailure(reason: label)
}

private func b64(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

extension CoreTests {
    @Test static func oauth() throws {
        let registration = ChatGPTRegistration()
        let auth = ChatGPTAuth(registration: registration, port: 61234)
        let params = URLComponents(url: auth.url, resolvingAgainstBaseURL: false)!.queryItems!
        func field(_ name: String) -> String? { params.first { $0.name == name }?.value }
        try expect(
            auth.url.host == "auth.openai.com" && auth.url.path == "/api/accounts/authorize",
            "Authorization endpoint")
        try expect(field("redirect_uri") == "http://127.0.0.1:61234/auth/callback", "Loopback redirect")
        try expect(
            field("client_id") == "dynamic_agent_client" && field("agent_name_hint") == "Longterm", "Registration")
        try expect(field("ext_agent_host_id") == registration.hostID, "Host identity")
        try expect(
            field("code_challenge") == b64(Data(SHA256.hash(data: Data(auth.verifier.utf8)))), "PKCE challenge")
        try expect(field("code_challenge_method") == "S256" && auth.verifier.count == 43, "PKCE method")
        let valid = auth.callback + "?code=sample&state=" + auth.state
        let callback = valid + "&client_id=test-client"
        let grant = try auth.grant(URL(string: callback)!)
        try expect(grant.clientID == "test-client" && grant.code == "sample", "Dynamic client exchange")
        for invalid in [
            valid, callback + "&state=second", valid + "&client_id=dynamic_agent_client",
            callback.replacingOccurrences(of: auth.state, with: "wrong"),
            callback.replacingOccurrences(of: "127.0.0.1", with: "localhost"),
            callback.replacingOccurrences(of: "61234", with: "1234"),
            callback.replacingOccurrences(of: "/auth/callback", with: "/callback"),
            callback + "&error=access_denied",
        ] {
            try mustThrow("Invalid callback accepted") { _ = try auth.grant(URL(string: invalid)!) }
        }
        var saved = registration
        saved.clientID = grant.clientID
        let again = ChatGPTAuth(registration: saved, port: 12345)
        try expect(
            !again.url.absoluteString.contains("agent_name_hint") && again.state != auth.state, "Reauthorization")
        let url = again.callback + "?code=next&state=" + again.state
        try expect(try again.grant(URL(string: url)!).clientID == grant.clientID, "Lost returning identity")
        try mustThrow("Changed client accepted") {
            _ = try again.grant(URL(string: url + "&client_id=another")!)
        }
        let headers =
            "GET /auth/callback?state=\(auth.state)&code=sample HTTP/1.1\r\nHost: 127.0.0.1:61234\r\n\r\n"
        try expect(LoginListener.callback(headers, for: auth) != nil, "Valid loopback request")
        try expect(
            LoginListener.callback(headers.replacingOccurrences(of: "127.0.0.1", with: "other"), for: auth) == nil,
            "Accepted a different Host")
        try expect(
            LoginListener.callback(headers.replacingOccurrences(of: "GET ", with: "POST "), for: auth) == nil,
            "Accepted a different method")
        let limited = ChatGPTAuth.TokenResponse(
            accessToken: "test", refreshToken: "test", idToken: "test",
            scope: "openid email", expiresIn: 900
        ).session(id: "test")
        try expect(!limited.canInfer, "Identity-only grant can use the model")
        let first = ChatGPTAuth.TokenResponse(
            accessToken: "test", refreshToken: "before", idToken: "test",
            scope: "openid resource.invoke chatgpt.tokens.use.direct", expiresIn: 900
        ).session(id: "test")
        let next = ChatGPTAuth.TokenResponse(
            accessToken: "next", refreshToken: "after", idToken: nil,
            scope: nil, expiresIn: 900
        ).session(id: "test", previous: first)
        try expect(next.canInfer && next.refreshToken == "after", "Refresh lost scope or rotated token")
    }

    @Test static func signedIdentity() throws {
        // Generate an ephemeral test key. No user identity, real tokens or network requests.
        let options: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048,
        ]
        let signing = SecKeyCreateRandomKey(options as CFDictionary, nil)!
        let publicKey = SecKeyCopyPublicKey(signing)!
        let rsa = SecKeyCopyExternalRepresentation(publicKey, nil)! as Data
        let modulus = b64(rsa.dropFirst(9).prefix(256))
        let jwks = try json(["keys": [["kid": "sample", "kty": "RSA", "n": modulus, "e": "AQAB"]]])
        func signed(_ expires: Double, issuer: String = ChatGPTAuth.issuer) throws -> String {
            let header = try json(["alg": "RS256", "kid": "sample"])
            let data = try json([
                "sub": "person", "aud": "sample-client", "exp": expires, "iss": issuer, "nonce": "nonce",
            ])
            let base = b64(Data(header.utf8)) + "." + b64(Data(data.utf8))
            let signature =
                SecKeyCreateSignature(
                    signing, .rsaSignatureMessagePKCS1v15SHA256,
                    Data(base.utf8) as CFData, nil)! as Data
            return base + "." + b64(signature)
        }
        func validate(_ token: String, audience: String = "sample-client", nonce: String = "nonce") throws
            -> String
        {
            try ChatGPTAuth.validateID(token, keys: Data(jwks.utf8), audience: audience, nonce: nonce)
        }
        let future = Date().timeIntervalSince1970 + 300
        let token = try signed(future)
        try expect(try validate(token) == "person", "Valid signed ID rejected")
        try mustThrow("Wrong audience") { _ = try validate(token, audience: "other") }
        try mustThrow("Wrong nonce") { _ = try validate(token, nonce: "other") }
        try mustThrow("Expired") { _ = try validate(signed(1)) }
        try mustThrow("Wrong issuer") { _ = try validate(signed(future, issuer: "https://example.invalid")) }
        try mustThrow("Invalid signature") { _ = try validate(token + "AA") }
    }

    @Test static func loopback() async throws {
        let registration = ChatGPTRegistration()
        let listener = try LoginListener()
        var response: Task<Int?, Error>?
        let task = Task {
            try await listener.authorize(registration: registration) { url in
                let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
                let redirect = fields.first { $0.name == "redirect_uri" }!.value!
                let state = fields.first { $0.name == "state" }!.value!
                let callback = URL(string: redirect + "?state=" + state + "&code=sample&client_id=demo")!
                response = Task {
                    let (_, result) = try await URLSession.shared.data(from: callback)
                    return (result as? HTTPURLResponse)?.statusCode
                }
            }
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(6))
            task.cancel()
        }
        defer { timeout.cancel() }
        let (_, grant) = try await task.value
        let status = try await response?.value
        try expect(status == 200 && grant.clientID == "demo" && grant.code == "sample", "Loopback exchange")
    }
}
