import Foundation

enum AudioCache {
    private static var audioDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SingWaveAudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func localAudioURL(for song: Song, qualityTag: String) -> URL {
        let ext: String
        if qualityTag == "flac" || qualityTag == "ape" { ext = "flac" }
        else if qualityTag == "m4a" { ext = "m4a" }
        else { ext = "mp3" }
        return audioDir.appendingPathComponent("\(song.mid)_\(qualityTag).\(ext)")
    }

    static func cachedAudio(for song: Song, qualityTag: String) -> URL? {
        let url = localAudioURL(for: song, qualityTag: qualityTag)
        return validFile(at: url)
    }

    static func findCachedAudio(song: Song, qualityTag: String) -> URL? {
        let prefix = "\(song.mid)_\(qualityTag)."
        if let items = try? FileManager.default.contentsOfDirectory(at: audioDir, includingPropertiesForKeys: [.fileSizeKey]) {
            for url in items where url.lastPathComponent.hasPrefix(prefix) {
                if let valid = validFile(at: url) { return valid }
            }
        }
        return nil
    }

    private static func validFile(at url: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber, size.intValue > 4096 else {
            return nil
        }
        return url
    }

    @MainActor
    static func download(url: URL, destination: URL, qualityTag: String, progress: @escaping (Double) -> Void) async throws -> URL {
        if let cached = validFile(at: destination) { return cached }
        try? FileManager.default.removeItem(at: destination)

        var request = URLRequest(url: url, timeoutInterval: 90)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        let session = URLSession.shared
        let (data, response) = try await session.data(for: request, delegate: nil)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "SingWave.Download", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "音频下载失败 (\(http.statusCode))"])
        }
        guard data.count > 4096 else {
            throw NSError(domain: "SingWave.Download", code: -1, userInfo: [NSLocalizedDescriptionKey: "音频内容为空"])
        }
        // If server returned an MP3 body for an m4a tag or vice versa, detect header for extension.
        let ext = sniffExtension(data: data, fallback: destination.pathExtension)
        let finalDest = destination.deletingPathExtension().appendingPathExtension(ext)
        try? FileManager.default.removeItem(at: finalDest)
        try data.write(to: finalDest, options: .atomic)
        progress(1.0)
        return finalDest
    }

    private static func sniffExtension(data: Data, fallback: String) -> String {
        guard data.count >= 4 else { return fallback }
        let b = [data[0], data[1], data[2], data[3]]
        // fLaC
        if b == [0x66, 0x4C, 0x61, 0x43] { return "flac" }
        // ID3 or MP3 frame sync
        if b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33 { return "mp3" }
        if b[0] == 0xFF && (b[1] & 0xE0) == 0xE0 { return "mp3" }
        // MP4 ftyp at offset 4
        if data.count >= 12 && data[4] == 0x66 && data[5] == 0x74 && data[6] == 0x79 && data[7] == 0x70 { return "m4a" }
        return fallback.isEmpty ? "m4a" : fallback
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: audioDir)
    }
}
