import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    let player = PlayerController()
    let network = QQNetworkClient.shared

    // Backend & login
    @Published var backendURLString: String { didSet { UserDefaults.standard.set(backendURLString, forKey: "singwave_backend_url"); scheduleBackendCheck() } }
    @Published var backendEnabled: Bool { didSet { UserDefaults.standard.set(backendEnabled, forKey: "singwave_backend_enabled"); scheduleBackendCheck() } }
    @Published var backendConnected: Bool = false
    @Published var checkingBackend: Bool = false
    @Published var sessionCookie: String { didSet { if sessionCookie.isEmpty { KeychainStore.delete(key: "qq_session_cookie") } else { KeychainStore.save(key: "qq_session_cookie", value: sessionCookie) } } }
    @Published var directCredential: DirectQMCredential?

    @Published var isLoggedIn: Bool = false
    @Published var nickname: String = ""
    @Published var avatarURL: String = ""
    @Published var uin: String = ""

    // Discover & search
    @Published var searchText: String = ""
    @Published var searchResults: [Song] = []
    @Published var isSearching: Bool = false
    @Published var hasMoreSearch: Bool = false
    @Published var hotSearches: [String] = []
    @Published var topLists: [SongPlaylist] = []
    @Published var recommendedPlaylists: [SongPlaylist] = []
    @Published var myPlaylists: [SongPlaylist] = []
    @Published var likedSongs: [Song] = []
    @Published var dailySongs: [Song] = []
    @Published var recentSearches: [String] = []
    @Published var playlistSongsCache: [String: [Song]] = [:]

    private var searchPage: Int = 1
    private var searchTask: Task<Void, Never>?
    private var backendCheckTask: Task<Void, Never>?
    private var periodicTimer: Timer?
    private var isBackendSessionLoggedIn = false
    private var isLoadingCollections = false
    private let directNickKey = "singwave_direct_nick"

    var backendURL: URL? {
        guard backendEnabled else { return nil }
        let trimmed = backendURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme != nil, url.host != nil else { return nil }
        return url
    }

    var activeBackendForPlayback: URL? {
        guard backendConnected else { return nil }
        return backendURL
    }

    init() {
        let defaults = UserDefaults.standard
        let savedBackend = defaults.string(forKey: "singwave_backend_url")
        backendURLString = (savedBackend?.isEmpty == false ? savedBackend! : "http://192.168.0.111:3200")
        backendEnabled = defaults.object(forKey: "singwave_backend_enabled") == nil ? true : defaults.bool(forKey: "singwave_backend_enabled")
        sessionCookie = KeychainStore.read(key: "qq_session_cookie") ?? ""
        var savedDirect: DirectQMCredential? = nil
        if let raw = KeychainStore.read(key: "qq_direct_credential"), let data = raw.data(using: .utf8) {
            savedDirect = try? JSONDecoder().decode(DirectQMCredential.self, from: data)
        }
        directCredential = savedDirect
        if let cred = savedDirect {
            isLoggedIn = true
            uin = cred.uin
            nickname = "QQ \(cred.uin)"
            avatarURL = cred.avatarURL?.absoluteString ?? ""
        }
        recentSearches = defaults.stringArray(forKey: "singwave_recent_searches") ?? []

        player.backendURLProvider = { [weak self] in self?.activeBackendForPlayback }
        player.sessionCookieProvider = { [weak self] in self?.sessionCookie }

        Task { [weak self] in
            await self?.network.setDirectCredential(savedDirect)
            await self?.bootstrap()
        }

        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshBackendStatus() }
        }

        periodicTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, !self.backendConnected else { return }
                await self.refreshBackendStatus()
            }
        }
    }

    func bootstrap() async {
        // Fire-and-forget anonymous hot keywords + backend status concurrently.
        Task { [weak self] in
            guard let self = self else { return }
            let hot = await self.network.fetchHotSearches(backend: self.backendURL, cookie: self.sessionCookie.isEmpty ? nil : self.sessionCookie)
            self.hotSearches = hot
        }
        await refreshBackendStatus()
        if hotSearches.isEmpty {
            hotSearches = ["周杰伦", "晴天", "稻香", "夜曲", "林俊杰", "薛之谦", "起风了", "孤勇者"]
        }
    }

    private func scheduleBackendCheck() {
        backendCheckTask?.cancel()
        backendCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
            await self?.refreshBackendStatus()
        }
    }

    func refreshBackendStatus() async {
        await network.setDirectCredential(directCredential)
        guard let url = backendURL else {
            backendConnected = false
            isBackendSessionLoggedIn = false
            applyDirectProfileIfPresent()
            if isLoggedIn { await loadUserCollections() }
            return
        }
        checkingBackend = true
        let ok = await network.checkBackendReachable(backend: url)
        backendConnected = ok
        checkingBackend = false

        var backendSessionLoggedIn = false
        if ok {
            let cookie = sessionCookie
            let status = cookie.isEmpty
                ? LoginStatus(loggedIn: false, nickname: "", avatar: "", uin: "")
                : await network.fetchLoginStatus(backend: url, cookie: cookie)
            backendSessionLoggedIn = status.loggedIn
            isBackendSessionLoggedIn = backendSessionLoggedIn
            if backendSessionLoggedIn {
                isLoggedIn = true
                nickname = status.nickname
                avatarURL = status.avatar
                uin = status.uin
            } else {
                applyDirectProfileIfPresent()
            }

            async let home = network.fetchHomePlaylists(backend: url, cookie: cookie.isEmpty ? nil : cookie)
            async let hot = network.fetchHotSearches(backend: url, cookie: cookie.isEmpty ? nil : cookie)
            let (lists, keywords) = await (home, hot)
            if !lists.toplists.isEmpty { topLists = lists.toplists }
            if !lists.recommended.isEmpty { recommendedPlaylists = lists.recommended }
            if !keywords.isEmpty { hotSearches = keywords }

            if isLoggedIn {
                await loadUserCollections()
            }
        } else {
            isBackendSessionLoggedIn = false
            applyDirectProfileIfPresent()
            if isLoggedIn { await loadUserCollections() }
        }
    }

    private func applyDirectProfileIfPresent() {
        if let cred = directCredential {
            isLoggedIn = true
            uin = cred.uin
            let savedNick = UserDefaults.standard.string(forKey: directNickKey) ?? ""
            nickname = savedNick.isEmpty ? "QQ \(cred.uin)" : savedNick
            avatarURL = cred.avatarURL?.absoluteString ?? ""
        } else if !isBackendSessionLoggedIn {
            isLoggedIn = false
        }
    }

    func loadUserCollections() async {
        guard !isLoadingCollections else { return }
        guard directCredential != nil || (backendURL != nil && !sessionCookie.isEmpty) else { return }
        isLoadingCollections = true
        defer { isLoadingCollections = false }

        let net = network
        let directCred = directCredential
        let doBackend = isBackendSessionLoggedIn && backendURL != nil && !sessionCookie.isEmpty
        let baseURL = backendURL
        let cookie = sessionCookie
        let userUin = uin

        async let directPlaylistsTask: [SongPlaylist] = Task {
            guard let cred = directCred else { return [] }
            return await net.fetchDirectUserPlaylists(credential: cred)
        }.value
        async let directLikedTask: [Song] = Task {
            guard let cred = directCred else { return [] }
            return await net.fetchDirectLikedSongs(credential: cred)
        }.value
        async let backendPlaylistsTask: [SongPlaylist] = Task {
            guard doBackend, let url = baseURL else { return [] }
            return await net.fetchUserPlaylists(backend: url, cookie: cookie, uin: userUin)
        }.value
        async let backendLikedTask: [Song] = Task {
            guard doBackend, let url = baseURL else { return [] }
            return await net.fetchLikedSongs(backend: url, cookie: cookie)
        }.value
        async let dailyTask: [Song] = Task {
            guard doBackend, let url = baseURL else { return [] }
            return await net.fetchDailySongs(backend: url, cookie: cookie)
        }.value

        let (directPlaylists, directLiked, backendPlaylists, backendLiked, daily) = await (
            directPlaylistsTask, directLikedTask, backendPlaylistsTask, backendLikedTask, dailyTask
        )

        var mergedPlaylists: [SongPlaylist] = []
        var seen = Set<String>()
        for p in directPlaylists + backendPlaylists where !seen.contains(p.pid) {
            seen.insert(p.pid)
            mergedPlaylists.append(p)
        }
        if !mergedPlaylists.isEmpty { myPlaylists = mergedPlaylists }
        if !directLiked.isEmpty {
            likedSongs = directLiked
        } else if !backendLiked.isEmpty {
            likedSongs = backendLiked
        }
        if !daily.isEmpty { dailySongs = daily }
        // Persist encryptUin learned from liked playlist if credential lacked it — handled on next fetch via dirinfo.
        _ = isLoggedIn
    }

    func applyConfirmedLogin(cookie: String) async {
        sessionCookie = cookie
        await refreshBackendStatus()
    }

    func applyDirectLogin(credential: DirectQMCredential) async {
        if let data = try? JSONEncoder().encode(credential), let raw = String(data: data, encoding: .utf8) {
            KeychainStore.save(key: "qq_direct_credential", value: raw)
        }
        directCredential = credential
        await network.setDirectCredential(credential)
        applyDirectProfileIfPresent()
        let profile = await network.fetchDirectProfile(credential: credential)
        if !profile.nickname.isEmpty {
            UserDefaults.standard.set(profile.nickname, forKey: directNickKey)
        }
        applyDirectProfileIfPresent()
        await refreshBackendStatus()
    }

    func logout() async {
        if let url = backendURL, !sessionCookie.isEmpty {
            await network.logout(backend: url, cookie: sessionCookie)
        }
        KeychainStore.delete(key: "qq_direct_credential")
        UserDefaults.standard.removeObject(forKey: directNickKey)
        isBackendSessionLoggedIn = false
        directCredential = nil
        await network.setDirectCredential(nil)
        sessionCookie = ""
        isLoggedIn = false
        nickname = ""
        avatarURL = ""
        uin = ""
        myPlaylists = []
        likedSongs = []
        dailySongs = []
    }

    // MARK: - Search

    func search(query: String, page: Int = 1, append: Bool = false) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchTask?.cancel()
            searchResults = []
            isSearching = false
            hasMoreSearch = false
            return
        }
        if !append {
            searchTask?.cancel()
            searchPage = 1
        }
        let targetPage = append ? page : 1
        isSearching = true

        let work = Task { [weak self] in
            guard let self = self else { return }
            do {
                let list = try await self.network.searchSongs(
                    query: q, page: targetPage,
                    backend: self.activeBackendForPlayback,
                    cookie: self.isLoggedIn ? self.sessionCookie : nil
                )
                if Task.isCancelled { return }
                if append {
                    let existing = Set(self.searchResults.map { $0.id })
                    self.searchResults.append(contentsOf: list.filter { !existing.contains($0.id) })
                } else {
                    self.searchResults = list
                }
                self.searchPage = targetPage
                self.hasMoreSearch = list.count >= 15
                self.isSearching = false
            } catch {
                if Task.isCancelled { return }
                if !append { self.searchResults = [] }
                self.hasMoreSearch = false
                self.isSearching = false
            }
        }
        if !append { searchTask = work }
    }

    func loadMoreSearch() {
        guard hasMoreSearch, !isSearching, !searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let nextPage = searchPage + 1
        Task { [weak self] in
            guard let self = self else { return }
            let q = self.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            isSearching = true
            let list = (try? await self.network.searchSongs(query: q, page: nextPage, backend: self.activeBackendForPlayback, cookie: self.isLoggedIn ? self.sessionCookie : nil)) ?? []
            let existing = Set(self.searchResults.map { $0.id })
            self.searchResults.append(contentsOf: list.filter { !existing.contains($0.id) })
            self.searchPage = nextPage
            self.hasMoreSearch = list.count >= 15
            self.isSearching = false
        }
    }

    func recordRecentSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        recentSearches.removeAll { $0 == q }
        recentSearches.insert(q, at: 0)
        if recentSearches.count > 12 { recentSearches = Array(recentSearches.prefix(12)) }
        UserDefaults.standard.set(recentSearches, forKey: "singwave_recent_searches")
    }

    func clearRecentSearches() {
        recentSearches = []
        UserDefaults.standard.removeObject(forKey: "singwave_recent_searches")
    }

    func fetchPlaylistDetail(pid: String, isToplist: Bool = false, fallbackTitle: String) async -> (String, [Song]) {
        if !isToplist, let cached = playlistSongsCache[pid] {
            return (fallbackTitle, cached)
        }
        guard let result = try? await network.fetchPlaylistSongs(pid: pid, isToplist: isToplist, backend: activeBackendForPlayback) else {
            return (fallbackTitle, [])
        }
        if !result.songs.isEmpty, !isToplist {
            playlistSongsCache[pid] = result.songs
        }
        let title = result.title.isEmpty ? fallbackTitle : result.title
        return (title, result.songs)
    }
}
