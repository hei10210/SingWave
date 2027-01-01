import Foundation

struct ResolvedAudio {
    let url: URL
    let qualityTag: String
}

enum QQServiceError: LocalizedError {
    case invalidURL
    case badResponse(String)
    case notLoggedIn
    case noPlayableURL

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "链接格式无效"
        case .badResponse(let msg): return msg
        case .notLoggedIn: return "需要先登录 QQ 音乐"
        case .noPlayableURL: return "暂无可用播放链接，VIP 歌曲可扫码登录后重试"
        }
    }
}

struct LoginStatus {
    let loggedIn: Bool
    let nickname: String
    let avatar: String
    let uin: String
}

struct QRLoginSession {
    let channel: String
    let key: String
    let imageData: Data
}

enum QRCheckResult {
    case waiting
    case scanned
    case confirmed(cookie: String)
    case expired
    case failed(String)
}

actor QQNetworkClient {
    static let shared = QQNetworkClient()

    private let musicuURL = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!
    private let anonymousSign = "zzannc1o6o9b4i971602f3554385022046ab796512b7012"

    private let liteComm: [String: Any] = [
        "ct": 11, "cv": "1003006", "v": "1003006", "os_ver": "15",
        "phonetype": "24122RKC7C",
        "rom": "Redmi/miro/miro:15/AE3A.240806.005/OS2.0.102.0.VOMCNXM:user/release-keys",
        "tmeAppID": "qqmusiclight", "nettype": "NETWORK_WIFI", "udid": "0", "uid": "0"
    ]

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    private func jsonGet(url: URL, cookie: String? = nil, timeout: TimeInterval = 12) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        applyAuth(&req, cookie: cookie)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw QQServiceError.badResponse("服务器响应异常")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw QQServiceError.badResponse("响应不是有效 JSON")
        }
        return obj
    }

    private func jsonPost(url: URL, body: [String: Any]) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Dalvik/2.1.0 (Linux; U; Android 15; 24122RKC7C Build/AE3A.240806.005)", forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw QQServiceError.badResponse("QQ 音乐网络请求失败")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw QQServiceError.badResponse("QQ 音乐返回格式异常")
        }
        return obj
    }

    private func applyAuth(_ req: inout URLRequest, cookie: String?) {
        guard let cookie = cookie, !cookie.isEmpty else { return }
        let token = cookie.contains("=") ? String(cookie.split(separator: "=", maxSplits: 1).last!) : cookie
        req.setValue(token, forHTTPHeaderField: "X-QQ-Session")
    }

    private func backendURL(base: URL, path: String, queryItems: [URLQueryItem], cookie: String?) -> URL? {
        var baseStr = base.absoluteString
        while baseStr.hasSuffix("/") { baseStr.removeLast() }
        let cleanPath = path.hasPrefix("/") ? path : "/" + path
        guard let joined = URL(string: baseStr + cleanPath) else { return nil }
        var comps = URLComponents(url: joined, resolvingAgainstBaseURL: false)
        var items = queryItems
        if let cookie = cookie, !cookie.isEmpty {
            items.append(URLQueryItem(name: "cookie", value: cookie))
        }
        if !items.isEmpty { comps?.queryItems = items }
        return comps?.url
    }

    // MARK: - Anonymous musicu (Folia direct transport)

    private func postMusicuDirect(payload: [String: Any]) async throws -> [String: Any] {
        return try await jsonPost(url: musicuURL, body: payload)
    }

    // MARK: - Search

    func searchSongs(query: String, page: Int = 1, backend: URL?, cookie: String?) async throws -> [Song] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // If logged in with reachable backend, Folia's backend search unlocks full results;
        // otherwise Folia's lite anonymous musicu search (search_type = 7).
        let litePayload: [String: Any] = [
            "comm": liteComm,
            "request": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicLite",
                "param": [
                    "search_id": String(Int.random(in: 100_000_000_000_000...9_999_999_999_999_999)),
                    "remoteplace": "search.android.keyboard",
                    "query": trimmed,
                    "search_type": 7,
                    "num_per_page": 20,
                    "page_num": page,
                    "highlight": 0,
                    "nqc_flag": 0,
                    "page_id": 1,
                    "grp": 1
                ]
            ]
        ]

        do {
            let resp = try await postMusicuDirect(payload: litePayload)
            let req = jDict(resp["request"])
            let data = jDict(req["data"])
            let body = jDict(data["body"])
            let songs = Song.parseList(jArray(body["item_song"]))
            if !songs.isEmpty || page > 1 { return songs }
        } catch {
            // Fall through to backend search below.
        }

        if let backend = backend {
            if let url = backendURL(base: backend, path: "/search", queryItems: [
                URLQueryItem(name: "keyword", value: trimmed),
                URLQueryItem(name: "type", value: "0"),
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "limit", value: "20")
            ], cookie: cookie) {
                let body = try await jsonGet(url: url, cookie: cookie)
                let data = jDict(body["data"])
                let list = jArray(data["list"])
                let fallbackList = list.isEmpty ? jArray(jDict(jDict(body["data"])["body"])["item_song"]) : list
                let songs = Song.parseList(fallbackList)
                if !songs.isEmpty { return songs }
            }
        }
        return []
    }

    func fetchHotSearches(backend: URL?, cookie: String?) async -> [String] {
        let defaults = ["周杰伦", "晴天", "稻香", "夜曲", "林俊杰", "薛之谦", "起风了", "孤勇者"]
        guard let backend = backend,
              let url = backendURL(base: backend, path: "/search/hot", queryItems: [], cookie: cookie) else { return defaults }
        guard let body = try? await jsonGet(url: url, cookie: cookie, timeout: 6) else { return defaults }
        var out: [String] = []
        func walk(_ v: Any) {
            if let arr = v as? [Any] {
                for item in arr { walk(item) }
            } else if let d = v as? [String: Any] {
                let k = jStr(d["k"]).isEmpty ? (jStr(d["keyword"]).isEmpty ? jStr(d["query"]) : jStr(d["query"])) : jStr(d["k"])
                let kw = k.isEmpty ? jStr(d["name"]) : k
                if !kw.isEmpty, out.count < 16 { out.append(kw) }
                if out.count >= 16 { return }
            }
        }
        walk(body["data"])
        return out.isEmpty ? defaults : Array(out.prefix(12))
    }

    // MARK: - Lyrics (QRC word-by-word -> LRC fallback)

    func fetchLyrics(for song: Song) async -> [LyricLine] {
        let singerName = song.artists.first ?? ""
        var param: [String: Any] = [
            "albumName": song.albumName,
            "crypt": 1, "ct": 19, "cv": 2111,
            "interval": Int(song.duration),
            "lrc_t": 0, "qrc": 1, "qrc_t": 0, "roma": 1, "roma_t": 0,
            "songID": song.songId != 0 ? song.songId : Int(song.mid) ?? 0,
            "type": 0, "trans": 1, "trans_t": 0
        ]
        if let data = song.albumName.data(using: .utf8) { param["albumName"] = data.base64EncodedString() }
        if let data = singerName.data(using: .utf8) { param["singerName"] = data.base64EncodedString() }
        if let data = song.title.data(using: .utf8) { param["songName"] = data.base64EncodedString() }

        let payload: [String: Any] = [
            "comm": liteComm,
            "request": [
                "module": "music.musichallSong.PlayLyricInfo",
                "method": "GetPlayLyricInfo",
                "param": param
            ]
        ]

        guard let resp = try? await postMusicuDirect(payload: payload) else { return [] }
        let data = jDict(jDict(resp["request"])["data"])
        let rawLyric = jStr(data["lyric"])
        guard !rawLyric.isEmpty else { return [] }

        if rawLyric.contains("<") || rawLyric.hasPrefix("[") || rawLyric.contains("\n") {
            return LyricParser.parse(raw: rawLyric)
        }
        if let decrypted = QRCDecrypt.decryptHex(rawLyric) {
            return LyricParser.parse(raw: decrypted)
        }
        return []
    }

    // MARK: - Play URL resolution (backend session/VIP first, then anonymous musicu batch)

    func resolvePlayURL(for song: Song, quality: String, backend: URL?, cookie: String?) async throws -> ResolvedAudio {
        let backendTiers: [String]
        switch quality {
        case "flac": backendTiers = ["flac", "320", "m4a", "128"]
        case "m4a": backendTiers = ["m4a", "128"]
        case "128": backendTiers = ["128", "m4a"]
        default: backendTiers = ["320", "m4a", "128"]
        }

        if let backend = backend {
            for tier in backendTiers {
                var items: [URLQueryItem] = [
                    URLQueryItem(name: "quality", value: tier),
                    URLQueryItem(name: "mediaId", value: song.mediaMid),
                    URLQueryItem(name: "timestamp", value: String(Int(Date().timeIntervalSince1970 * 1000)))
                ]
                if let cookie = cookie, !cookie.isEmpty {
                    items.append(URLQueryItem(name: "cookie", value: cookie))
                }
                let path = "/getMusicPlay/\(song.mid)"
                if let url = backendURL(base: backend, path: path, queryItems: items, cookie: cookie) {
                    if let body = try? await jsonGet(url: url, cookie: cookie, timeout: 5),
                       let found = Self.extractPlayURL(from: body, mid: song.mid) {
                        return ResolvedAudio(url: found, qualityTag: tier)
                    }
                }
            }
        }

        // Direct logged-in credential (phone-direct ptlogin QR): official web player comm + qm_keyst cookie, no backend needed.
        if let cred = directCredential {
            if let directResolved = try? await resolvePlayURLWithDirectCredential(for: song, quality: quality, credential: cred) {
                return directResolved
            }
        }

        // Direct anonymous musicu batch fallback (vkey.GetVkeyServer/CgiGetVkey with two-part filenames).
        let specs: [(tag: String, ext: String, prefix: String)]
        switch quality {
        case "m4a": specs = [("m4a", "m4a", "C400"), ("128", "mp3", "M500")]
        case "128": specs = [("128", "mp3", "M500"), ("m4a", "m4a", "C400")]
        case "flac": specs = [("flac", "flac", "F000"), ("320", "mp3", "M800"), ("128", "mp3", "M500")]
        default: specs = [("320", "mp3", "M800"), ("m4a", "m4a", "C400"), ("128", "mp3", "M500")]
        }

        let media = song.mediaMid.isEmpty ? song.mid : song.mediaMid
        let filenames = specs.map { "\($0.prefix)\(song.mid)\(media).\($0.ext)" }
        let data: [String: Any] = [
            "req_0": [
                "module": "vkey.GetVkeyServer",
                "method": "CgiGetVkey",
                "param": [
                    "filename": filenames,
                    "guid": "1429839143",
                    "songmid": specs.map { _ in song.mid },
                    "songtype": specs.map { _ in 0 },
                    "uin": "0", "loginflag": 1, "platform": "20"
                ]
            ],
            "loginUin": "0",
            "comm": ["uin": "0", "format": "json", "ct": 24, "cv": 0]
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: data, options: [])
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? "{}"

        var comps = URLComponents(url: musicuURL, resolvingAgainstBaseURL: false)
        comps?.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "sign", value: anonymousSign),
            URLQueryItem(name: "data", value: jsonStr)
        ]
        guard let url = comps?.url else { throw QQServiceError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        let (bytes, _) = try await session.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw QQServiceError.noPlayableURL
        }
        let r0 = jDict(obj["req_0"])
        let rData = jDict(r0["data"])
        let infoList = jArray(rData["midurlinfo"])
        let sipList = jArray(rData["sip"]).map { jStr($0) }.filter { !$0.isEmpty }

        for (i, item) in infoList.enumerated() {
            let d = jDict(item)
            let purl = jStr(d["purl"])
            guard !purl.isEmpty else { continue }
            let full: String
            if purl.hasPrefix("http://") || purl.hasPrefix("https://") {
                full = purl
            } else {
                let domain = (sipList.first ?? "http://aqqmusic.tc.qq.com/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let path = purl.hasPrefix("/") ? String(purl.dropFirst()) : purl
                full = "\(domain)/\(path)"
            }
            var upgraded = full
            if upgraded.hasPrefix("http://") { upgraded = "https://" + String(upgraded.dropFirst(7)) }
            if let u = URL(string: upgraded) {
                let tag = i < specs.count ? specs[i].tag : "128"
                return ResolvedAudio(url: u, qualityTag: tag)
            }
        }
        throw QQServiceError.noPlayableURL
    }

    private func resolvePlayURLWithDirectCredential(for song: Song, quality: String, credential: DirectQMCredential) async throws -> ResolvedAudio {
        let specs: [(tag: String, ext: String, prefix: String)]
        switch quality {
        case "m4a": specs = [("m4a", "m4a", "C400"), ("128", "mp3", "M500")]
        case "128": specs = [("128", "mp3", "M500"), ("m4a", "m4a", "C400")]
        case "flac": specs = [("flac", "flac", "F000"), ("320", "mp3", "M800"), ("m4a", "m4a", "C400"), ("128", "mp3", "M500")]
        default: specs = [("320", "mp3", "M800"), ("m4a", "m4a", "C400"), ("128", "mp3", "M500")]
        }
        let media = song.mediaMid.isEmpty ? song.mid : song.mediaMid
        let filenames = specs.map { "\($0.prefix)\(song.mid)\(media).\($0.ext)" }
        let gTk = PtloginQRService.hash33(credential.musickey, initial: 5381)
        let comm: [String: Any] = [
            "ct": 24, "cv": 4747474, "platform": "yqq.json",
            "format": "json", "inCharset": "utf-8", "outCharset": "utf-8",
            "notice": 0, "needNewCode": 1, "uin": credential.uin, "g_tk": gTk, "g_tk_new_20200303": gTk
        ]
        let body: [String: Any] = [
            "comm": comm,
            "req_0": [
                "module": "vkey.GetVkeyServer",
                "method": "CgiGetVkey",
                "param": [
                    "filename": filenames,
                    "guid": "1429839143",
                    "songmid": specs.map { _ in song.mid },
                    "songtype": specs.map { _ in 0 },
                    "uin": credential.uin, "loginflag": 1, "platform": "20"
                ]
            ]
        ]
        var req = URLRequest(url: musicuURL, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue(credential.cookieHeader, forHTTPHeaderField: "Cookie")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw QQServiceError.noPlayableURL
        }
        let rData = jDict(jDict(obj["req_0"])["data"])
        let infoList = jArray(rData["midurlinfo"])
        let sipList = jArray(rData["sip"]).map { jStr($0) }.filter { !$0.isEmpty }
        for (i, item) in infoList.enumerated() {
            let purl = jStr(jDict(item)["purl"])
            guard !purl.isEmpty else { continue }
            let full: String
            if purl.hasPrefix("http://") || purl.hasPrefix("https://") {
                full = purl
            } else {
                let domain = (sipList.first ?? "https://ws.stream.qqmusic.qq.com/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let path = purl.hasPrefix("/") ? String(purl.dropFirst()) : purl
                full = "\(domain)/\(path)"
            }
            let upgraded = full.hasPrefix("http://") ? "https://" + String(full.dropFirst(7)) : full
            if let u = URL(string: upgraded) {
                return ResolvedAudio(url: u, qualityTag: i < specs.count ? specs[i].tag : "320")
            }
        }
        throw QQServiceError.noPlayableURL
    }

    private static func extractPlayURL(from body: [String: Any], mid: String) -> URL? {
        let data = jDict(body["data"])
        let playMap = jDict(data["playUrl"])
        let entry = playMap[mid]
        var urlStr = ""
        if let s = entry as? String { urlStr = s }
        else {
            let d = jDict(entry)
            urlStr = jStr(d["url"]).isEmpty ? jStr(d["purl"]) : jStr(d["url"])
        }
        guard !urlStr.isEmpty, urlStr != "0" else { return nil }
        if urlStr.hasPrefix("http://") { urlStr = "https://" + String(urlStr.dropFirst(7)) }
        return URL(string: urlStr)
    }

    // MARK: - Home feed: toplists & recommended playlists

    func fetchHomePlaylists(backend: URL?, cookie: String?) async -> (toplists: [SongPlaylist], recommended: [SongPlaylist]) {
        guard let backend = backend else { return ([], []) }
        async let topsTask = fetchToplistsList(backend: backend, cookie: cookie)
        async let recsTask = fetchRecommendedList(backend: backend, cookie: cookie)
        return await (topsTask, recsTask)
    }

    private func fetchToplistsList(backend: URL, cookie: String?) async -> [SongPlaylist] {
        guard let url = backendURL(base: backend, path: "/recommend/toplists", queryItems: [], cookie: cookie),
              let body = try? await jsonGet(url: url, cookie: cookie, timeout: 10) else { return [] }
        var found: [SongPlaylist] = []
        if let groups = jDict(body["data"])["group"] as? [Any] {
            for g in groups {
                for item in jArray(jDict(g)["list"]) {
                    if let p = SongPlaylist.from(jDict(item)) { found.append(p) }
                }
            }
        }
        if found.isEmpty, let list = jDict(body["data"])["toplist"] as? [Any] {
            for item in list {
                if let p = SongPlaylist.from(jDict(item)) { found.append(p) }
            }
        }
        return found
    }

    private func fetchRecommendedList(backend: URL, cookie: String?) async -> [SongPlaylist] {
        guard let url = backendURL(base: backend, path: "/recommend/playlists", queryItems: [URLQueryItem(name: "limit", value: "12")], cookie: cookie),
              let body = try? await jsonGet(url: url, cookie: cookie, timeout: 10) else { return [] }
        let data = jDict(body["data"])
        let listArr = (data["list"] as? [Any]) ?? []
        let arr = jArray(listArr.isEmpty ? data["playlists"] : data["list"])
        var items: [SongPlaylist] = []
        for item in arr {
            if let p = SongPlaylist.from(jDict(item)) { items.append(p) }
        }
        return items
    }

    func fetchPlaylistSongs(pid: String, isToplist: Bool, backend: URL?) async throws -> (title: String, songs: [Song]) {
        // Toplists via anonymous musicu (`musicToplist`) works without backend.
        if isToplist {
            let payload: [String: Any] = [
                "comm": liteComm,
                "request": [
                    "module": "musicToplist",
                    "method": "CgiGetToplistDetail",
                    "param": [
                        "topid": Int(pid) ?? 0,
                        "offset": 0, "num": 60, "period": "", "inCharset": "utf8", "outCharset": "utf-8"
                    ]
                ]
            ]
            if let resp = try? await postMusicuDirect(payload: payload) {
                let data = jDict(jDict(resp["request"])["data"])
                let arr = jArray(data["songInfoList"])
                let songs = Song.parseList(arr)
                if !songs.isEmpty {
                    return (jStr(jDict(data["topInfo"])["title"]), songs)
                }
            }
        }

        if let backend = backend {
            let path = isToplist ? "/recommend/toplist" : "/getSongListDetail/\(pid)"
            let items = isToplist ? [URLQueryItem(name: "id", value: pid)] : [URLQueryItem(name: "disstid", value: pid)]
            if let url = backendURL(base: backend, path: path, queryItems: items, cookie: nil),
               let body = try? await jsonGet(url: url) {
                let data = jDict(body["data"])
                let title = jStr(data["dissname"]).isEmpty ? jStr(data["title"]) : jStr(data["dissname"])
                let songs = Song.parseList(Self.findSongArray(in: body))
                if !songs.isEmpty { return (title.isEmpty ? "歌单" : title, songs) }
            }
        }

        // Direct credential fallback (works for private playlists and when backend is offline).
        if !isToplist, let cred = directCredential {
            let result = await fetchPlaylistSongsDirect(pid: pid, credential: cred)
            if !result.songs.isEmpty { return result }
        }

        // Anonymous uniform_get_Dissinfo fallback for public playlists without backend.
        if !isToplist, let pidInt = Int(pid), pidInt > 0 {
            let payload: [String: Any] = [
                "comm": liteComm,
                "request": [
                    "module": "music.srfDissInfo.aiDissInfo",
                    "method": "uniform_get_Dissinfo",
                    "param": [
                        "disstid": pidInt, "userinfo": 1, "tag": 1, "orderlist": 1,
                        "song_begin": 0, "song_num": 100, "onlysonglist": 0, "enc_host_uin": ""
                    ]
                ]
            ]
            if let resp = try? await postMusicuDirect(payload: payload) {
                let data = jDict(jDict(resp["request"])["data"])
                let parsed = DirectMusicuParser.songlistData(from: data)
                if !parsed.songs.isEmpty {
                    return (parsed.title.isEmpty ? "歌单" : parsed.title, parsed.songs)
                }
            }
        }
        return ("歌单", [])
    }

    private static func findSongArray(in node: Any) -> [Any] {
        if let arr = node as? [Any] {
            // Check if this array directly holds song dictionaries.
            let sample = arr.prefix(3).compactMap { $0 as? [String: Any] }
            if !sample.isEmpty, sample.allSatisfy({ $0["mid"] != nil || $0["songmid"] != nil }), sample.contains(where: { $0["title"] != nil || $0["songname"] != nil }) {
                return arr
            }
            for item in arr {
                let found = findSongArray(in: item)
                if !found.isEmpty { return found }
            }
        } else if let d = node as? [String: Any] {
            // Prefer well-known keys first
            for key in ["songlist", "songList", "list", "tracks", "items"] {
                if let v = d[key] {
                    let found = findSongArray(in: v)
                    if !found.isEmpty { return found }
                }
            }
            for (_, v) in d {
                let found = findSongArray(in: v)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    // MARK: - Auth & User data via qq-music-api backend

    func checkBackendReachable(backend: URL) async -> Bool {
        guard let url = backendURL(base: backend, path: "/login/status", queryItems: [], cookie: nil) else { return false }
        return (try? await jsonGet(url: url, timeout: 4)) != nil
    }

    func fetchLoginChannels(backend: URL) async -> [String] {
        guard let url = backendURL(base: backend, path: "/login/channels", queryItems: [], cookie: nil),
              let body = try? await jsonGet(url: url, timeout: 8) else { return [] }
        return jArray(body["data"]).map { jStr($0) }.filter { !$0.isEmpty }
    }

    private var directCredential: DirectQMCredential?

    func setDirectCredential(_ credential: DirectQMCredential?) {
        self.directCredential = credential
    }

    // MARK: - Direct user library via ptlogin credential (no backend required)

    private func callMusicuRPC(module: String, method: String, param: [String: Any], credential: DirectQMCredential) async throws -> [String: Any] {
        let gTk = PtloginQRService.hash33(credential.musickey, initial: 5381)
        let webComm: [String: Any] = [
            "ct": 24, "cv": 4747474, "platform": "yqq.json",
            "format": "json", "inCharset": "utf-8", "outCharset": "utf-8",
            "notice": 0, "needNewCode": 1, "uin": credential.uin,
            "g_tk": gTk, "g_tk_new_20200303": gTk, "tmeLoginType": 2
        ]
        var androidComm = liteComm
        androidComm["uin"] = credential.uin
        androidComm["qq"] = credential.uin
        androidComm["uid"] = credential.uin
        androidComm["g_tk"] = gTk
        androidComm["g_tk_new_20200303"] = gTk
        androidComm["tmeLoginType"] = 2

        let cookie = credential.cookieHeader + "; tmeLoginType=2"
        var lastError: Error = QQServiceError.badResponse("\(module) 请求失败")

        for (index, comm) in [webComm, androidComm].enumerated() {
            let body: [String: Any] = [
                "comm": comm,
                "req_0": ["module": module, "method": method, "param": param]
            ]
            var req = URLRequest(url: musicuURL, timeoutInterval: 15)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
            if index == 0 {
                req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            } else {
                req.setValue("Dalvik/2.1.0 (Linux; U; Android 15; 24122RKC7C Build/AE3A.240806.005)", forHTTPHeaderField: "User-Agent")
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            do {
                let (bytes, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let obj = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                    throw QQServiceError.badResponse("网络响应异常")
                }
                let globalCode = jInt(obj["code"])
                let r0 = jDict(obj["req_0"])
                let subCode = jInt(r0["code"])
                if globalCode == 0 && subCode == 0 {
                    return jDict(r0["data"])
                }
                lastError = QQServiceError.badResponse("\(module) 返回错误码 \(subCode != 0 ? subCode : globalCode)")
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func cgiGetDissPage(credential: DirectQMCredential, disstid: Int, dirid: Int, begin: Int, encUin: String) async -> [String: Any]? {
        let param: [String: Any] = [
            "disstid": disstid, "dirid": dirid,
            "tag": true, "song_begin": begin, "song_num": 100,
            "userinfo": true, "orderlist": true, "enc_host_uin": encUin
        ]
        return try? await callMusicuRPC(module: "music.srfDissInfo.DissInfo", method: "CgiGetDiss", param: param, credential: credential)
    }

    private func collectPages(credential: DirectQMCredential, disstid: Int, dirid: Int, encUin: String, first: [String: Any]) async -> [Song] {
        let initial = DirectMusicuParser.songlistData(from: first)
        var songs = initial.songs
        guard initial.hasMore else { return songs }
        for offset in [100, 200, 300] {
            guard let page = await cgiGetDissPage(credential: credential, disstid: disstid, dirid: dirid, begin: offset, encUin: encUin) else { break }
            let parsed = DirectMusicuParser.songlistData(from: page)
            if parsed.songs.isEmpty { break }
            let existing = Set(songs.map { $0.id })
            let fresh = parsed.songs.filter { !existing.contains($0.id) }
            songs.append(contentsOf: fresh)
            if !parsed.hasMore || fresh.isEmpty { break }
        }
        return songs
    }

    func fetchDirectLikedSongs(credential: DirectQMCredential) async -> [Song] {
        var encUin = credential.encryptUin ?? ""

        // 1) Standard owned liked-songs call: dirid 201 + disstid 0
        if let first = await cgiGetDissPage(credential: credential, disstid: 0, dirid: 201, begin: 0, encUin: encUin) {
            let parsed = DirectMusicuParser.songlistData(from: first)
            if !parsed.encryptUin.isEmpty { encUin = parsed.encryptUin }
            if !parsed.songs.isEmpty {
                return await collectPages(credential: credential, disstid: 0, dirid: 201, encUin: encUin, first: first)
            }
        }

        // 2) Uniform dissinfo fallback (also discovers dirinfo.encrypt_uin)
        if let data = try? await callMusicuRPC(
            module: "music.srfDissInfo.aiDissInfo", method: "uniform_get_Dissinfo",
            param: [
                "disstid": 0, "dirid": 201, "userinfo": 1, "tag": 1, "orderlist": 1,
                "song_begin": 0, "song_num": 100, "onlysonglist": 0, "enc_host_uin": encUin
            ],
            credential: credential
        ) {
            let parsed = DirectMusicuParser.songlistData(from: data)
            if !parsed.encryptUin.isEmpty, parsed.encryptUin != encUin {
                encUin = parsed.encryptUin
                if let retry = await cgiGetDissPage(credential: credential, disstid: 0, dirid: 201, begin: 0, encUin: encUin) {
                    let retryParsed = DirectMusicuParser.songlistData(from: retry)
                    if !retryParsed.songs.isEmpty {
                        return await collectPages(credential: credential, disstid: 0, dirid: 201, encUin: encUin, first: retry)
                    }
                }
            }
            if !parsed.songs.isEmpty { return parsed.songs }
        }

        // 3) Discover liked playlist tid (dirid == 201) from GetPlaylistByUin, then query by disstid
        if let created = try? await callMusicuRPC(
            module: "music.musicasset.PlaylistBaseRead", method: "GetPlaylistByUin",
            param: ["uin": credential.uin], credential: credential
        ) {
            let vlist = jArray(created["v_playlist"])
            let likedTid = DirectMusicuParser.likedPlaylistId(fromPlaylistsArray: vlist)
            if likedTid > 0 {
                if let data = await cgiGetDissPage(credential: credential, disstid: likedTid, dirid: 201, begin: 0, encUin: encUin) {
                    let parsed = DirectMusicuParser.songlistData(from: data)
                    if !parsed.songs.isEmpty { return parsed.songs }
                }
                if let data = await cgiGetDissPage(credential: credential, disstid: likedTid, dirid: 0, begin: 0, encUin: encUin) {
                    let parsed = DirectMusicuParser.songlistData(from: data)
                    if !parsed.songs.isEmpty { return parsed.songs }
                }
                if let data = try? await callMusicuRPC(
                    module: "music.srfDissInfo.aiDissInfo", method: "uniform_get_Dissinfo",
                    param: [
                        "disstid": likedTid, "dirid": 201, "userinfo": 1, "tag": 1, "orderlist": 1,
                        "song_begin": 0, "song_num": 100, "onlysonglist": 0, "enc_host_uin": encUin
                    ],
                    credential: credential
                ) {
                    let parsed = DirectMusicuParser.songlistData(from: data)
                    if !parsed.songs.isEmpty { return parsed.songs }
                }
            }
        }
        return []
    }

    func fetchDirectUserPlaylists(credential: DirectQMCredential) async -> [SongPlaylist] {
        var all: [SongPlaylist] = []
        var seen = Set<String>()
        if let created = try? await callMusicuRPC(
            module: "music.musicasset.PlaylistBaseRead", method: "GetPlaylistByUin",
            param: ["uin": credential.uin], credential: credential
        ) {
            for p in DirectMusicuParser.playlists(from: jArray(created["v_playlist"])) where !seen.contains(p.pid) {
                seen.insert(p.pid)
                all.append(p)
            }
        }
        if let encUin = credential.encryptUin, !encUin.isEmpty,
           let fav = try? await callMusicuRPC(
            module: "music.musicasset.PlaylistFavRead", method: "CgiGetPlaylistFavInfo",
            param: ["uin": encUin, "offset": 0, "size": 100], credential: credential
           ) {
            for p in DirectMusicuParser.playlists(from: jArray(fav["v_list"])) where !seen.contains(p.pid) {
                seen.insert(p.pid)
                all.append(p)
            }
        }
        return all
    }

    func fetchPlaylistSongsDirect(pid: String, credential: DirectQMCredential) async -> (title: String, songs: [Song]) {
        let pidInt = Int(pid) ?? 0
        if let data = try? await callMusicuRPC(
            module: "music.srfDissInfo.aiDissInfo", method: "uniform_get_Dissinfo",
            param: [
                "disstid": pidInt, "userinfo": 1, "tag": 1, "orderlist": 1,
                "song_begin": 0, "song_num": 100, "onlysonglist": 0,
                "enc_host_uin": credential.encryptUin ?? ""
            ],
            credential: credential
        ) {
            let parsed = DirectMusicuParser.songlistData(from: data)
            if !parsed.songs.isEmpty {
                return (parsed.title.isEmpty ? "歌单" : parsed.title, parsed.songs)
            }
        }
        if pidInt > 0, let data = await cgiGetDissPage(credential: credential, disstid: pidInt, dirid: 0, begin: 0, encUin: credential.encryptUin ?? "") {
            let parsed = DirectMusicuParser.songlistData(from: data)
            if !parsed.songs.isEmpty {
                return (parsed.title.isEmpty ? "歌单" : parsed.title, parsed.songs)
            }
        }
        return ("歌单", [])
    }

    func fetchDirectProfile(credential: DirectQMCredential) async -> (nickname: String, avatar: String) {
        if let data = try? await callMusicuRPC(
            module: "music.UserInfo.userInfoServer", method: "GetLoginUserInfo",
            param: [:], credential: credential
        ) {
            return DirectMusicuParser.profile(from: data)
        }
        return ("", "")
    }

    func startQRLogin(channel: String, backend: URL) async throws -> QRLoginSession {
        guard let keyURL = backendURL(base: backend, path: "/login/qr/key", queryItems: [URLQueryItem(name: "channel", value: channel)], cookie: nil) else {
            throw QQServiceError.invalidURL
        }
        let keyBody = try await jsonGet(url: keyURL, timeout: 8)
        let keyData = jDict(keyBody["data"])
        let unikey = jStr(keyData["unikey"]).isEmpty ? jStr(keyData["key"]) : jStr(keyData["unikey"])
        guard !unikey.isEmpty else { throw QQServiceError.badResponse("获取二维码 key 失败，请确认电脑后端已连接") }

        guard let createURL = backendURL(base: backend, path: "/login/qr/create", queryItems: [
            URLQueryItem(name: "key", value: unikey),
            URLQueryItem(name: "channel", value: channel)
        ], cookie: nil) else {
            throw QQServiceError.invalidURL
        }
        let createBody = try await jsonGet(url: createURL, timeout: 8)
        let createData = jDict(createBody["data"])
        let qrimg = jStr(createData["qrimg"])
        var imageData: Data?
        if qrimg.hasPrefix("data:image") {
            if let comma = qrimg.firstIndex(of: ",") {
                let b64 = String(qrimg[qrimg.index(after: comma)...])
                imageData = Data(base64Encoded: b64)
            }
        } else if !qrimg.isEmpty {
            imageData = Data(base64Encoded: qrimg)
        }
        guard let imageData = imageData, !imageData.isEmpty else {
            throw QQServiceError.badResponse("二维码图片生成失败")
        }
        return QRLoginSession(channel: channel, key: unikey, imageData: imageData)
    }

    func checkQRLogin(session: QRLoginSession, backend: URL) async -> QRCheckResult {
        guard let url = backendURL(base: backend, path: "/login/qr/check", queryItems: [
            URLQueryItem(name: "key", value: session.key),
            URLQueryItem(name: "channel", value: session.channel)
        ], cookie: nil) else { return .failed("链接错误") }
        guard let body = try? await jsonGet(url: url, timeout: 8) else { return .failed("网络异常") }

        if let b = body["body"] as? [String: Any] {
            let code = jInt(b["code"])
            switch code {
            case 801: return .waiting
            case 802: return .scanned
            case 803:
                let cookie = jStr(b["cookie"])
                if !cookie.isEmpty { return .confirmed(cookie: cookie) }
                return .failed("登录成功但未返回会话令牌")
            case 800: return .expired
            default:
                return .failed(jStr(b["message"]).isEmpty ? "登录未完成（\(code)）" : jStr(b["message"]))
            }
        }

        // Some adapters wrap code in data.
        let data = jDict(body["data"])
        let code = jInt(data["code"])
        if code == 800 { return .expired }
        if code == 802 { return .scanned }
        return .waiting
    }

    func fetchLoginStatus(backend: URL, cookie: String) async -> LoginStatus {
        guard let url = backendURL(base: backend, path: "/login/status", queryItems: [], cookie: cookie) else {
            return LoginStatus(loggedIn: false, nickname: "", avatar: "", uin: "")
        }
        guard let body = try? await jsonGet(url: url, cookie: cookie, timeout: 8) else {
            return LoginStatus(loggedIn: false, nickname: "", avatar: "", uin: "")
        }
        let data = jDict(body["data"])
        let profile = jDict(data["profile"]).keys.isEmpty ? data : jDict(data["profile"])
        let uin = jStr(profile["uin"].isNilOrNull ? data["uin"] : profile["uin"])
        let nick = jStr(profile["nickname"]).isEmpty ? jStr(profile["nick"]) : jStr(profile["nickname"])
        let avatar = jStr(profile["avatar"]).isEmpty ? jStr(profile["headimgurl"]) : jStr(profile["avatar"])
        let logged = !uin.isEmpty && uin != "0" || jInt(data["login_status"]) == 1 || !nick.isEmpty
        return LoginStatus(loggedIn: logged, nickname: nick, avatar: avatar, uin: uin)
    }

    func fetchUserPlaylists(backend: URL, cookie: String, uin: String) async -> [SongPlaylist] {
        var items: [URLQueryItem] = []
        if !uin.isEmpty { items.append(URLQueryItem(name: "uid", value: uin)) }
        guard let url = backendURL(base: backend, path: "/user/playlist", queryItems: items, cookie: cookie) else { return [] }
        guard let body = try? await jsonGet(url: url, cookie: cookie, timeout: 12) else { return [] }
        var result: [SongPlaylist] = []
        var seen = Set<String>()
        func walk(_ node: Any) {
            if let arr = node as? [Any] {
                for item in arr { walk(item) }
            } else if let d = node as? [String: Any] {
                if let p = SongPlaylist.from(d), !seen.contains(p.pid) {
                    seen.insert(p.pid)
                    result.append(p)
                } else {
                    for (_, v) in d { walk(v) }
                }
            }
        }
        walk(body["data"])
        return result
    }

    func fetchLikedSongs(backend: URL, cookie: String) async -> [Song] {
        guard let url = backendURL(base: backend, path: "/user/liked-songs", queryItems: [
            URLQueryItem(name: "offset", value: "0"), URLQueryItem(name: "limit", value: "100")
        ], cookie: cookie) else { return [] }
        guard let body = try? await jsonGet(url: url, cookie: cookie, timeout: 15) else { return [] }
        let data = jDict(body["data"])
        let arr = jArray(data["songlist"])
        return Song.parseList(arr)
    }

    func fetchDailySongs(backend: URL, cookie: String) async -> [Song] {
        guard let url = backendURL(base: backend, path: "/user/daily-songs", queryItems: [], cookie: cookie) else { return [] }
        guard let body = try? await jsonGet(url: url, cookie: cookie, timeout: 15) else { return [] }
        return Song.parseList(Self.findSongArray(in: body["data"]))
    }

    func logout(backend: URL, cookie: String?) async {
        guard let url = backendURL(base: backend, path: "/logout", queryItems: [], cookie: cookie) else { return }
        _ = try? await jsonGet(url: url, cookie: cookie, timeout: 4)
    }
}

private extension Optional where Wrapped == Any {
    var isNilOrNull: Bool {
        guard let self = self else { return true }
        return self is NSNull
    }
}
