import Foundation

struct DirectQMCredential: Codable, Equatable {
    let uin: String
    let musicid: String
    let musickey: String
    let encryptUin: String?

    init(uin: String, musicid: String, musickey: String, encryptUin: String? = nil) {
        self.uin = uin
        self.musicid = musicid
        self.musickey = musickey
        self.encryptUin = encryptUin
    }

    var cookieHeader: String {
        "uin=\(uin); qqmusic_uin=\(uin); qm_keyst=\(musickey); qqmusic_key=\(musickey)"
    }

    var avatarURL: URL? {
        URL(string: "https://q1.qlogo.cn/g?b=qq&nk=\(uin)&s=140")
    }
}

struct PtloginQRResult {
    let qrsig: String
    let imageData: Data
}

enum PtloginPollState {
    case waiting
    case scanned
    case expired
    case authorized(DirectQMCredential)
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor PtloginQRService {
    static let shared = PtloginQRService()

    private let musicuURL = "https://u.y.qq.com/cgi-bin/musicu.fcg"
    private let loginJump = "https://graph.qq.com/oauth2.0/login_jump"
    private let authorizeURL = "https://graph.qq.com/oauth2.0/authorize"
    private let redirectPage = "https://y.qq.com/portal/wx_redirect.html"
    private let appId = "716027609"
    private let clientId = "100497308"
    private let scope = "get_user_info,get_app_friends"
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    private let delegate = NoRedirectDelegate()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self.delegate, delegateQueue: nil)
    }()

    // MARK: - Pure helpers (unit-testable)

    static func hash33(_ value: String, initial: UInt32 = 5381) -> UInt32 {
        var result = initial
        for scalar in value.unicodeScalars {
            result = result &+ ((result &<< 5) &+ scalar.value)
        }
        return result & 0x7fffffff
    }

    private static let formAllowed: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._*")
        return cs
    }()

    static func formEncodeComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? value
    }

    static func formEncoded(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(formEncodeComponent($0.0))=\(formEncodeComponent($0.1))" }.joined(separator: "&")
    }

    static func parsePtuiArguments(_ body: String) -> [String]? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let openRange = trimmed.range(of: "ptuiCB("), trimmed.hasSuffix(")") || trimmed.hasSuffix(");") else {
            return nil
        }
        let afterOpen = trimmed[openRange.upperBound...]
        let dropCount = trimmed.hasSuffix(");") ? 2 : 1
        let inner = String(afterOpen.dropLast(dropCount))

        var values: [String] = []
        var i = inner.startIndex
        while i < inner.endIndex {
            while i < inner.endIndex, inner[i] == " " || inner[i] == "\t" || inner[i] == "\n" || inner[i] == "\r" {
                i = inner.index(after: i)
            }
            if i >= inner.endIndex { break }
            guard inner[i] == "'" else { return nil }
            i = inner.index(after: i)
            var current = ""
            var closed = false
            while i < inner.endIndex {
                let ch = inner[i]
                if ch == "\\" {
                    let nextIdx = inner.index(after: i)
                    guard nextIdx < inner.endIndex else { return nil }
                    let esc = inner[nextIdx]
                    if esc == "x" || esc == "u" {
                        let len = esc == "x" ? 2 : 4
                        var codeHex = ""
                        var cursor = inner.index(after: nextIdx)
                        var count = 0
                        while cursor < inner.endIndex && count < len {
                            codeHex.append(inner[cursor])
                            cursor = inner.index(after: cursor)
                            count += 1
                        }
                        guard let code = UInt32(codeHex, radix: 16), let unicodeScalar = UnicodeScalar(code) else { return nil }
                        current.append(Character(unicodeScalar))
                        i = cursor
                        continue
                    } else {
                        switch esc {
                        case "n": current.append("\n")
                        case "r": current.append("\r")
                        case "t": current.append("\t")
                        case "'", "\\": current.append(esc)
                        default: return nil
                        }
                        i = inner.index(after: nextIdx)
                        continue
                    }
                } else if ch == "'" {
                    closed = true
                    i = inner.index(after: i)
                    break
                } else {
                    current.append(ch)
                    i = inner.index(after: i)
                }
            }
            guard closed else { return nil }
            values.append(current)
            while i < inner.endIndex, inner[i] == " " || inner[i] == "\t" || inner[i] == "\n" || inner[i] == "\r" {
                i = inner.index(after: i)
            }
            if i == inner.endIndex { break }
            guard inner[i] == "," else { return nil }
            i = inner.index(after: i)
            if i == inner.endIndex { return nil }
            if values.count >= 8 { return nil }
        }
        guard (6...7).contains(values.count),
              !values[0].isEmpty,
              values[0].allSatisfy({ $0.isNumber && $0.isASCII }) else {
            return nil
        }
        return values
    }

    static func cookieValue(setCookieHeader: String?, name: String, domain: String) -> String? {
        guard let raw = setCookieHeader, !raw.isEmpty else { return nil }
        let entries = raw.replacingOccurrences(of: "\n", with: ",").components(separatedBy: ",").filter { entry in
            let trimmed = entry.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty
        }
        // Handle multiple Set-Cookie headers that may have been comma-joined inside Expires (e.g. "..., 01-Jan-...").
        var reconstructed: [String] = []
        for part in entries {
            if part.contains("="), let eq = part.firstIndex(of: "=") {
                let keyPart = part[part.startIndex..<eq].trimmingCharacters(in: .whitespaces)
                if keyPart.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                    reconstructed.append(part)
                    continue
                }
            }
            if let last = reconstructed.popLast() {
                reconstructed.append(last + "," + part)
            }
        }

        var found: String?
        for entry in reconstructed {
            let parts = entry.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = parts.first, let sep = first.firstIndex(of: "=") else { continue }
            let cookieName = String(first[first.startIndex..<sep])
            guard cookieName == name else { continue }
            var declaredDomain = ""
            var maxAgeZero = false
            for attr in parts.dropFirst() {
                let lower = attr.lowercased()
                if lower.hasPrefix("domain=") {
                    var d = String(attr.dropFirst(7)).lowercased()
                    while d.hasPrefix(".") { d.removeFirst() }
                    declaredDomain = d
                } else if lower == "max-age=0" {
                    maxAgeZero = true
                }
            }
            guard declaredDomain == domain.lowercased() else { continue }
            let value = String(first[first.index(after: sep)...])
            if maxAgeZero || value.isEmpty {
                found = nil
            } else if value.range(of: "^[\\x21\\x23-\\x2b\\x2d-\\x3a\\x3c-\\x5b\\x5d-\\x7e]{1,512}$", options: .regularExpression) != nil {
                found = value
            } else {
                found = nil
            }
        }
        return found
    }

    private func cookieHeaderValue(_ headers: [String: Any], name: String, domain: String) -> String? {
        if let single = headers["Set-Cookie"] as? String {
            return Self.cookieValue(setCookieHeader: single, name: name, domain: domain)
        }
        if let arr = headers["Set-Cookie"] as? [String] {
            for entry in arr {
                if let v = Self.cookieValue(setCookieHeader: entry, name: name, domain: domain) { return v }
            }
        }
        for (k, v) in headers where k.lowercased() == "set-cookie" {
            if let s = v as? String, let result = Self.cookieValue(setCookieHeader: s, name: name, domain: domain) { return result }
        }
        return nil
    }

    private func send(_ method: String, urlString: String, cookie: String? = nil, contentType: String? = nil, bodyString: String? = nil, timeout: TimeInterval = 10) async throws -> (Int, [String: Any], Data) {
        guard let url = URL(string: urlString) else { throw QQServiceError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let cookie = cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let contentType = contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let bodyString = bodyString { req.httpBody = bodyString.data(using: .utf8) }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw QQServiceError.badResponse("登录服务响应异常") }
        let headers = (http.allHeaderFields as? [String: Any]) ?? [:]
        return (http.statusCode, headers, data)
    }

    private func locationURL(from headers: [String: Any], expectedHost: String, expectedPath: String) throws -> URL {
        var rawLocation: String?
        for (k, v) in headers where k.lowercased() == "location" { rawLocation = v as? String }
        guard let loc = rawLocation, let url = URL(string: loc),
              url.scheme == "https", url.host?.lowercased() == expectedHost.lowercased(),
              url.path == expectedPath, url.user == nil, url.password == nil, url.fragment == nil else {
            throw QQServiceError.badResponse("登录回跳地址校验失败")
        }
        return url
    }

    // MARK: - 1. Create QR

    func createQR() async throws -> PtloginQRResult {
        let query = Self.formEncoded([
            ("appid", appId), ("e", "2"), ("l", "M"), ("s", "3"), ("d", "72"), ("v", "4"),
            ("t", String(Double.random(in: 0...1))), ("daid", "383"),
            ("pt_3rd_aid", clientId), ("u1", loginJump)
        ])
        let (status, headers, data) = try await send("GET", urlString: "https://xui.ptlogin2.qq.com/ssl/ptqrshow?" + query)
        guard status == 200, data.count >= 32, data.count < 64 * 1024 else {
            throw QQServiceError.badResponse("二维码生成失败（HTTP \(status)）")
        }
        let pngHeader: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard Array(data.prefix(8)) == pngHeader else {
            throw QQServiceError.badResponse("二维码图片格式异常")
        }
        guard let qrsig = cookieHeaderValue(headers, name: "qrsig", domain: "ptlogin2.qq.com") else {
            throw QQServiceError.badResponse("未获取到二维码凭据，请重试")
        }
        return PtloginQRResult(qrsig: qrsig, imageData: data)
    }

    // MARK: - 2. Poll once

    func poll(qrsig: String) async throws -> PtloginPollState {
        guard qrsig.range(of: "^[\\x21-\\x7e]{1,512}$", options: .regularExpression) != nil else {
            throw QQServiceError.badResponse("二维码凭据无效")
        }
        let query = Self.formEncoded([
            ("u1", loginJump), ("from_ui", "1"), ("aid", appId), ("daid", "383"),
            ("pt_3rd_aid", clientId), ("ptqrtoken", String(Self.hash33(qrsig, initial: 0)))
        ])
        let (status, _, data) = try await send("GET", urlString: "https://xui.ptlogin2.qq.com/ssl/ptqrlogin?" + query, cookie: "qrsig=\(qrsig)", timeout: 10)
        guard status == 200, let text = String(data: data, encoding: .utf8), let args = Self.parsePtuiArguments(text) else {
            throw QQServiceError.badResponse("扫码状态返回异常")
        }
        let code = Int(args[0]) ?? -1
        switch code {
        case 66: return .waiting
        case 67: return .scanned
        case 65: return .expired
        case 0:
            let checkSigURL = try validatedTrustedURL(args[2], host: "ssl.ptlogin2.graph.qq.com", path: "/check_sig")
            let credential = try await exchangeCredential(checkSigURL: checkSigURL)
            return .authorized(credential)
        default:
            throw QQServiceError.badResponse("扫码返回未知状态 \(code)")
        }
    }

    private func validatedTrustedURL(_ raw: String, host: String, path: String) throws -> URL {
        guard let url = URL(string: raw), url.scheme == "https",
              url.host?.lowercased() == host.lowercased(), url.path == path,
              url.port == nil, url.user == nil, url.password == nil, url.fragment == nil else {
            throw QQServiceError.badResponse("登录跳转地址不受信任")
        }
        return url
    }

    // MARK: - 3. Exchange to QQ Music credential

    private func exchangeCredential(checkSigURL: URL) async throws -> DirectQMCredential {
        let (s1, h1, _) = try await send("GET", urlString: checkSigURL.absoluteString)
        guard s1 == 302 else { throw QQServiceError.badResponse("登录跳转失败（\(s1)）") }
        let jumpURL = try locationURL(from: h1, expectedHost: "graph.qq.com", expectedPath: "/oauth2.0/login_jump")
        guard let pUin = cookieHeaderValue(h1, name: "p_uin", domain: "graph.qq.com"),
              let pSkey = cookieHeaderValue(h1, name: "p_skey", domain: "graph.qq.com"),
              let ptOAuth = cookieHeaderValue(h1, name: "pt_oauth_token", domain: "graph.qq.com") else {
            throw QQServiceError.badResponse("登录凭证 Cookie 缺失")
        }
        let graphCookie = "p_uin=\(pUin); p_skey=\(pSkey); pt_oauth_token=\(ptOAuth)"

        let (s2, _, _) = try await send("GET", urlString: jumpURL.absoluteString, cookie: graphCookie)
        guard s2 == 200 else { throw QQServiceError.badResponse("登录跳转确认失败（\(s2)）") }

        let state = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let redirectURI = "https://y.qq.com/portal/wx_redirect.html?" + Self.formEncoded([("login_type", "1"), ("surl", "https://y.qq.com/")])
        let form: [(String, String)] = [
            ("response_type", "code"), ("client_id", clientId), ("redirect_uri", redirectURI),
            ("scope", scope), ("state", state), ("switch", ""), ("from_ptlogin", "1"), ("src", "1"),
            ("update_auth", "1"), ("openapi", "1010_1030"), ("g_tk", String(Self.hash33(pSkey, initial: 5381))),
            ("auth_time", String(Int(Date().timeIntervalSince1970 * 1000))), ("ui", UUID().uuidString.lowercased())
        ]
        let (s3, h3, _) = try await send("POST", urlString: authorizeURL, cookie: graphCookie, contentType: "application/x-www-form-urlencoded", bodyString: Self.formEncoded(form))
        guard s3 == 302 else { throw QQServiceError.badResponse("QQ 互联授权失败（\(s3)）") }
        let backURL = try locationURL(from: h3, expectedHost: "y.qq.com", expectedPath: "/portal/wx_redirect.html")

        var code = ""
        var returnedState = ""
        var codeCount = 0
        var stateCount = 0
        if let items = URLComponents(url: backURL, resolvingAgainstBaseURL: false)?.queryItems {
            for item in items {
                if item.name == "code", let v = item.value { code = v; codeCount += 1 }
                if item.name == "state", let v = item.value { returnedState = v; stateCount += 1 }
            }
        }
        guard codeCount == 1, code.range(of: "^[A-F0-9]{32}$", options: .regularExpression) != nil,
              stateCount == 1, returnedState == state else {
            throw QQServiceError.badResponse("QQ 音乐授权码校验失败")
        }

        let payload: [String: Any] = [
            "comm": ["g_tk": 5381, "platform": "yqq", "ct": 24, "cv": 0],
            "req": ["module": "QQConnectLogin.LoginServer", "method": "QQLogin", "param": ["code": code]]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        guard let bodyString = String(data: bodyData, encoding: .utf8) else { throw QQServiceError.invalidURL }
        let (s4, _, respData) = try await send("POST", urlString: musicuURL, contentType: "application/x-www-form-urlencoded", bodyString: bodyString)
        guard s4 == 200, let json = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
            throw QQServiceError.badResponse("QQ 音乐登录接口响应异常")
        }
        let reqObj = jDict(json["req"])
        guard jInt(json["code"]) == 0, jInt(reqObj["code"]) == 0 else {
            throw QQServiceError.badResponse("QQ 音乐拒绝登录（code=\(jInt(reqObj["code"]))）")
        }
        let cred = jDict(reqObj["data"])
        let musickey = jStr(cred["musickey"])
        let musicid = jStr(cred["musicid"])
        let uin = jStr(cred["str_musicid"]).isEmpty ? musicid : jStr(cred["str_musicid"])
        guard !musickey.isEmpty, !uin.isEmpty, uin.allSatisfy({ $0.isNumber && $0.isASCII }) else {
            throw QQServiceError.badResponse("未拿到有效的音乐会员凭证")
        }
        let enc1 = jStr(cred["encryptUin"])
        let enc2 = enc1.isEmpty ? jStr(cred["encrypt_uin"]) : enc1
        let encryptUin = enc2.isEmpty ? jStr(cred["str_encrypt_uin"]) : enc2
        return DirectQMCredential(
            uin: uin,
            musicid: musicid.isEmpty ? uin : musicid,
            musickey: musickey,
            encryptUin: encryptUin.isEmpty ? nil : encryptUin
        )
    }
}
