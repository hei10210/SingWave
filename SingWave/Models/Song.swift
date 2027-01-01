import Foundation

// Lightweight tolerant helpers for unofficial QQ Music JSON shapes.
func jDict(_ value: Any?) -> [String: Any] {
    return (value as? [String: Any]) ?? [:]
}

func jArray(_ value: Any?) -> [Any] {
    return (value as? [Any]) ?? []
}

func jStr(_ value: Any?) -> String {
    if let s = value as? String { return s }
    if let n = value as? NSNumber { return n.stringValue }
    if let i = value as? Int { return String(i) }
    return ""
}

func jInt(_ value: Any?) -> Int {
    if let i = value as? Int { return i }
    if let n = value as? NSNumber { return n.intValue }
    if let s = value as? String { return Int(s) ?? 0 }
    return 0
}

func jDouble(_ value: Any?) -> Double {
    if let d = value as? Double { return d }
    if let n = value as? NSNumber { return n.doubleValue }
    if let s = value as? String { return Double(s) ?? 0 }
    return 0
}

struct Song: Identifiable, Hashable {
    var id: String { mid.isEmpty ? "\(songId)" : mid }
    let mid: String
    let songId: Int
    let mediaMid: String
    let title: String
    let artists: [String]
    let albumName: String
    let albumMid: String
    let duration: Double
    let previewText: String
    let ksongId: String

    var artistText: String { artists.isEmpty ? "未知歌手" : artists.joined(separator: " / ") }

    func coverURL(size: Int = 300) -> URL? {
        let key = albumMid.isEmpty ? mid : albumMid
        guard !key.isEmpty else { return nil }
        return URL(string: "https://y.gtimg.cn/music/photo_new/T002R\(size)x\(size)M000\(key).jpg")
    }

    static func from(_ raw: [String: Any]) -> Song? {
        var mid = jStr(raw["mid"])
        let songId = jInt(raw["id"].isNilOrNull ? raw["songid"] : raw["id"])
        if mid.isEmpty { mid = jStr(raw["songmid"]) }
        guard !mid.isEmpty || songId != 0 else { return nil }

        let file = jDict(raw["file"])
        var mediaMid = jStr(raw["media_mid"])
        if mediaMid.isEmpty { mediaMid = jStr(file["media_mid"]) }
        if mediaMid.isEmpty { mediaMid = jStr(raw["mediaMid"]) }
        if mediaMid.isEmpty { mediaMid = mid }

        var artists: [String] = []
        let singerList = jArray(raw["singer"].isNilOrNull ? raw["artists"] : raw["singer"])
        for s in singerList {
            if let d = s as? [String: Any] {
                let name = jStr(d["name"]).isEmpty ? jStr(d["title"]) : jStr(d["name"])
                if !name.isEmpty { artists.append(name) }
            } else {
                let name = jStr(s)
                if !name.isEmpty { artists.append(name) }
            }
        }
        if artists.isEmpty {
            let fallback = jStr(raw["singername"])
            if !fallback.isEmpty { artists = fallback.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespaces) } }
        }

        let album = jDict(raw["album"])
        let albumName = jStr(album["name"]).isEmpty ? jStr(raw["albumname"]) : jStr(album["name"])
        var albumMid = jStr(album["mid"])
        if albumMid.isEmpty { albumMid = jStr(raw["albummid"]) }

        var duration = jDouble(raw["interval"])
        if duration == 0 { duration = jDouble(raw["duration"]) }
        if duration > 10000 { duration = duration / 1000.0 }

        let title = jStr(raw["title"]).isEmpty ? jStr(raw["songname"]).isEmpty ? jStr(raw["name"]) : jStr(raw["songname"]) : jStr(raw["title"])

        return Song(
            mid: mid,
            songId: songId,
            mediaMid: mediaMid,
            title: title.isEmpty ? "未知歌曲" : title,
            artists: artists,
            albumName: albumName,
            albumMid: albumMid,
            duration: duration,
            previewText: jStr(raw["content"]),
            ksongId: jStr(jDict(raw["ksong"])["mid"])
        )
    }

    static func parseList(_ array: [Any]) -> [Song] {
        var seen = Set<String>()
        var out: [Song] = []
        for item in array {
            var dict = jDict(item)
            // Toplist / songlist wrappers sometimes wrap songs inside `songinfo` or `inset`
            if let nested = jDict(dict["songinfo"]).keys.isEmpty ? nil : jDict(dict["songinfo"]) {
                if jDict(dict["album"]).isEmpty {
                    // Merge outer metadata like album or interval
                    var merged = dict
                    nested.forEach { merged[$0.key] = $0.value }
                    if jStr(merged["mid"]).isEmpty, !jStr(dict["songmid"]).isEmpty { merged["mid"] = dict["songmid"] }
                    dict = merged
                }
            }
            if let s = Song.from(dict), !seen.contains(s.id) {
                seen.insert(s.id)
                out.append(s)
            }
        }
        return out
    }
}

private extension Optional where Wrapped == Any {
    var isNilOrNull: Bool {
        guard let self = self else { return true }
        return self is NSNull
    }
}

struct SongPlaylist: Identifiable, Hashable {
    var id: String { pid }
    let pid: String
    let title: String
    let coverString: String
    let songCount: Int
    let subtitle: String
    let isToplist: Bool

    var coverURL: URL? {
        if coverString.hasPrefix("http") { return URL(string: coverString) }
        if !pid.isEmpty && pid.allSatisfy({ $0.isNumber || $0 == "-" }) {
            return URL(string: "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(pid).jpg")
        }
        return nil
    }

    static func from(_ raw: [String: Any]) -> SongPlaylist? {
        let dirinfo = jDict(raw["dirinfo"])
        let pid = jStr(raw["dissid"]).isEmpty
            ? (jStr(raw["disstid"]).isEmpty ? (jStr(raw["id"]).isEmpty ? (jStr(raw["tid"]).isEmpty ? jStr(raw["topId"]) : jStr(raw["tid"])) : jStr(raw["id"])) : jStr(raw["disstid"]))
            : jStr(raw["dissid"])
        guard !pid.isEmpty, pid != "0" else { return nil }
        let titleRaw = jStr(raw["dissname"]).isEmpty ? (jStr(raw["title"]).isEmpty ? (jStr(raw["name"]).isEmpty ? jStr(raw["dissname"]) : jStr(raw["name"])) : jStr(raw["title"])) : jStr(raw["dissname"])
        let title = titleRaw.isEmpty ? jStr(raw["topTitle"]) : titleRaw
        guard !title.isEmpty else { return nil }
        let directCover = jStr(raw["imgurl"]).isEmpty ? jStr(raw["cover"]) : jStr(raw["imgurl"])
        let cover = directCover.isEmpty
            ? (jStr(raw["picUrl"]).isEmpty ? (jStr(raw["picurl"]).isEmpty ? (jStr(raw["bigpicUrl"]).isEmpty ? (jStr(raw["logo"]).isEmpty ? jStr(raw["albumPicUrl"]) : jStr(raw["logo"])) : jStr(raw["bigpicUrl"])) : jStr(raw["picurl"])) : jStr(raw["picUrl"]))
            : directCover
        let creator = jDict(raw["creator"])
        let subtitle = jStr(raw["typename"]).isEmpty
            ? (jStr(creator["name"]).isEmpty ? (jStr(dirinfo["name"]).isEmpty ? "" : jStr(dirinfo["name"])) : jStr(creator["name"]))
            : jStr(raw["typename"])
        return SongPlaylist(
            pid: pid,
            title: title,
            coverString: cover,
            songCount: jInt(raw["songnum"].isNilOrNull ? raw["totalnum"] : raw["songnum"]),
            subtitle: subtitle,
            isToplist: raw["topId"] != nil || raw["topTitle"] != nil
        )
    }
}
