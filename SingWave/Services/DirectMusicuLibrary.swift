import Foundation

/// Pure parsers for `musicu` RPC responses fetched directly with a ptlogin credential.
enum DirectMusicuParser {
    static func normalizePlaylistItem(_ raw: [String: Any]) -> [String: Any] {
        var out = raw
        if jStr(out["dissid"]).isEmpty {
            let tid = jStr(out["tid"])
            if !tid.isEmpty { out["dissid"] = tid }
        }
        if jStr(out["dissname"]).isEmpty {
            let name = jStr(out["name"]).isEmpty ? jStr(out["title"]) : jStr(out["name"])
            if !name.isEmpty { out["dissname"] = name }
        }
        if jStr(out["imgurl"]).isEmpty {
            for key in ["picUrl", "picurl", "bigpicUrl", "logo", "albumPicUrl"] {
                let v = jStr(out[key])
                if !v.isEmpty {
                    out["imgurl"] = v
                    break
                }
            }
        }
        return out
    }

    static func playlists(from array: [Any]) -> [SongPlaylist] {
        var seen = Set<String>()
        var result: [SongPlaylist] = []
        for item in array {
            let normalized = normalizePlaylistItem(jDict(item))
            if let p = SongPlaylist.from(normalized), !seen.contains(p.pid) {
                seen.insert(p.pid)
                result.append(p)
            }
        }
        return result
    }

    static func songlistData(from data: [String: Any]) -> (songs: [Song], title: String, encryptUin: String, hasMore: Bool) {
        let songs = Song.parseList(jArray(data["songlist"]))
        let dirinfo = jDict(data["dirinfo"])
        let titleRaw = jStr(dirinfo["title"])
        let title = titleRaw.isEmpty ? jStr(dirinfo["dissname"]) : titleRaw
        let enc1 = jStr(dirinfo["encrypt_uin"])
        let encryptUin = enc1.isEmpty ? jStr(dirinfo["encryptUin"]) : enc1
        let hasMore = jInt(data["hasmore"]) == 1
        return (songs, title, encryptUin, hasMore)
    }

    static func likedPlaylistId(fromPlaylistsArray array: [Any]) -> Int {
        for item in array {
            let d = jDict(item)
            if jInt(d["dirid"]) == 201 || jInt(d["dirId"]) == 201 {
                let tid = jStr(d["tid"]).isEmpty ? jStr(d["dissid"]) : jStr(d["tid"])
                if let v = Int(tid), v > 0 { return v }
            }
        }
        for item in array {
            let d = jDict(item)
            let name = jStr(d["name"]).isEmpty ? jStr(d["dissname"]) : jStr(d["name"])
            if name.contains("我喜欢") {
                let tid = jStr(d["tid"]).isEmpty ? jStr(d["dissid"]) : jStr(d["tid"])
                if let v = Int(tid), v > 0 { return v }
            }
        }
        return 0
    }

    static func profile(from data: [String: Any]) -> (nickname: String, avatar: String) {
        let info = jDict(data["info"]).isEmpty ? data : jDict(data["info"])
        let nick1 = jStr(info["nick"])
        let nickname = nick1.isEmpty ? jStr(info["nickname"]) : nick1
        let av1 = jStr(info["headpic"])
        let avatar = av1.isEmpty ? jStr(info["headimgurl"]) : av1
        return (nickname, avatar)
    }
}
