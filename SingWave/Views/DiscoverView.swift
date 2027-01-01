import SwiftUI

struct DiscoverView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @Binding var selectedTab: AppTab

    @FocusState private var searchFocused: Bool
    @State private var debounceTask: Task<Void, Never>?

    private let quickCharts: [(title: String, query: String, colors: [Color])] = [
        ("热歌精选", "热门流行歌曲", [Color(red: 0.95, green: 0.35, blue: 0.55), Color(red: 0.65, green: 0.25, blue: 0.85)]),
        ("KTV 必点", "KTV 必点经典", [Color(red: 0.25, green: 0.75, blue: 1.0), Color(red: 0.35, green: 0.35, blue: 0.95)]),
        ("经典华语", "华语经典老歌", [Color(red: 0.98, green: 0.65, blue: 0.25), Color(red: 0.85, green: 0.35, blue: 0.3)]),
        ("新晋流行", "2026 热门歌曲", [Color(red: 0.25, green: 0.85, blue: 0.65), Color(red: 0.15, green: 0.55, blue: 0.85)])
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    searchSection

                    if app.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        heroCard
                        myMusicSection
                        quickChartsSection
                        if !app.topLists.isEmpty { topListsSection }
                        if !app.recommendedPlaylists.isEmpty { recommendedSection }
                    } else {
                        searchResultsSection
                    }

                    Color.clear.frame(height: 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationBarHidden(true)
            .refreshable {
                await app.loadUserCollections()
            }
            .task {
                if app.hotSearches.isEmpty {
                    await app.bootstrap()
                }
                if app.isLoggedIn {
                    await app.loadUserCollections()
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("声浪 K 歌")
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(colors: [.white, Theme.cyan, Theme.accent], startPoint: .leading, endPoint: .trailing)
                    )
                Text("QQ 音乐音源 · 麦克风 + 伴奏实时混音")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 5) {
                    Circle().fill(app.backendConnected ? Color.green : Theme.cyan).frame(width: 6, height: 6)
                    Text(app.backendConnected ? "后端已连接" : "直连模式")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.07), in: Capsule())

                Text(app.isLoggedIn ? (app.nickname.isEmpty ? "QQ 已登录" : app.nickname) : "未登录")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .frame(maxWidth: 110)
            }
        }
    }

    private var searchSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.cyan)

                TextField("搜索歌曲、歌手（QQ 音乐）", text: $app.searchText)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit {
                        let q = app.searchText
                        app.recordRecentSearch(q)
                        searchFocused = false
                        app.search(query: q)
                    }
                    .onChange(of: app.searchText) { _, newValue in
                        debounceTask?.cancel()
                        if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                            app.search(query: "")
                            return
                        }
                        debounceTask = Task {
                            try? await Task.sleep(nanoseconds: 420_000_000)
                            if Task.isCancelled { return }
                            await MainActor.run { app.search(query: newValue) }
                        }
                    }

                if app.isSearching {
                    ProgressView().tint(Theme.cyan).scaleEffect(0.8)
                } else if !app.searchText.isEmpty {
                    Button {
                        app.searchText = ""
                        app.search(query: "")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(searchFocused ? Theme.cyan.opacity(0.45) : Color.white.opacity(0.1), lineWidth: 1))

            if searchFocused && app.searchText.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("最近搜索")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                        Spacer()
                        if !app.recentSearches.isEmpty {
                            Button("清空") { app.clearRecentSearches() }
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    if app.recentSearches.isEmpty {
                        Text("最近没有搜索")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.35))
                            .padding(.vertical, 4)
                    } else {
                        FlowLayout(spacing: 8, rowSpacing: 8) {
                            ForEach(app.recentSearches, id: \.self) { item in
                                Button {
                                    app.searchText = item
                                    app.recordRecentSearch(item)
                                    app.search(query: item)
                                    searchFocused = false
                                } label: {
                                    Text(item)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Color.white.opacity(0.07), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(14)
                .glassCard(cornerRadius: 18)
            }

            if app.searchText.isEmpty, !app.hotSearches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("大家都在搜")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    FlowLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(Array(app.hotSearches.prefix(10)), id: \.self) { hot in
                            Button {
                                app.searchText = hot
                                app.search(query: hot)
                            } label: {
                                Text(hot)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Theme.accent.opacity(0.12), in: Capsule())
                                    .overlay(Capsule().stroke(Theme.accent.opacity(0.2), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var heroCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.25, green: 0.15, blue: 0.55), Color(red: 0.10, green: 0.20, blue: 0.42), Color(red: 0.10, green: 0.12, blue: 0.26)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Circle()
                .fill(Theme.cyan.opacity(0.18))
                .frame(width: 180)
                .blur(radius: 30)
                .offset(x: 120, y: -40)

            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Theme.accentGradient.opacity(0.35))
                        .frame(width: 78, height: 78)
                        .blur(radius: 10)
                    Circle()
                        .stroke(Theme.cyan.opacity(0.5), lineWidth: 1.5)
                        .frame(width: 72, height: 72)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("手机秒变 KTV")
                        .font(.system(size: 21, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text(player.routeName)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                    Button {
                        selectedTab = .stage
                    } label: {
                        HStack(spacing: 5) {
                            Text("进入 K 歌舞台")
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Theme.cyan, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
        }
        .frame(height: 156)
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.15), lineWidth: 1))
    }

    @ViewBuilder
    private var myMusicSection: some View {
        if app.isLoggedIn {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("我的 QQ 音乐", subtitle: app.nickname)
                HStack(spacing: 12) {
                    NavigationLink {
                        SongCollectionView(title: "我喜欢", songs: app.likedSongs)
                    } label: {
                        userTile(title: "我喜欢", subtitle: "\(app.likedSongs.count) 首", icon: "heart.fill", color: Theme.pink)
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        SongCollectionView(title: "每日推荐", songs: app.dailySongs)
                    } label: {
                        userTile(title: "每日推荐", subtitle: "\(app.dailySongs.count) 首", icon: "sparkles", color: Theme.gold)
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        UserPlaylistsView()
                    } label: {
                        userTile(title: "我的歌单", subtitle: "\(app.myPlaylists.count) 个", icon: "music.note.list", color: Theme.cyan)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func userTile(title: String, subtitle: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var quickChartsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("精选歌单", subtitle: "点开即唱")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(0..<quickCharts.count, id: \.self) { qi in
                    let item = quickCharts[qi]
                    NavigationLink {
                        PlaylistDetailView(source: .keyword(item.query, item.title))
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            LinearGradient(colors: item.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                            Circle()
                                .fill(Color.white.opacity(0.16))
                                .frame(width: 80)
                                .offset(x: 55, y: -45)
                            Image(systemName: "music.quarternote.3")
                                .font(.system(size: 40))
                                .foregroundStyle(.white.opacity(0.22))
                                .offset(x: 10, y: -20)

                            Text(item.title)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(14)
                        }
                        .frame(height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var topListsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("QQ 音乐排行榜", subtitle: nil)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(app.topLists) { p in
                        NavigationLink {
                            PlaylistDetailView(source: .playlist(pid: p.pid, isToplist: p.isToplist, title: p.title))
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                CoverImage(url: p.coverURL, cornerRadius: 16)
                                    .frame(width: 136, height: 136)
                                Text(p.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(width: 136, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("推荐歌单", subtitle: nil)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(app.recommendedPlaylists) { p in
                        NavigationLink {
                            PlaylistDetailView(source: .playlist(pid: p.pid, isToplist: false, title: p.title))
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                CoverImage(url: p.coverURL, cornerRadius: 16)
                                    .frame(width: 136, height: 136)
                                Text(p.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(width: 136, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(app.searchResults.isEmpty && !app.isSearching ? "没有找到相关歌曲" : "搜索结果")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                if !app.searchResults.isEmpty {
                    Button {
                        if let first = app.searchResults.first { player.play(song: first, in: app.searchResults) }
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(Theme.cyan)
                    }
                }
            }

            if app.isSearching && app.searchResults.isEmpty {
                HStack { Spacer(); ProgressView("搜索中…").tint(Theme.cyan).foregroundStyle(.white.opacity(0.7)); Spacer() }
                    .padding(.vertical, 30)
            } else {
                VStack(spacing: 0) {
                    ForEach(app.searchResults) { song in
                        SongRowView(song: song, index: nil) {
                            player.play(song: song, in: app.searchResults)
                        }
                        .onAppear {
                            if song.id == app.searchResults.dropLast(4).last?.id || app.searchResults.last?.id == song.id {
                                app.loadMoreSearch()
                            }
                        }
                    }
                }
                .glassCard(cornerRadius: 22)
            }
        }
    }

    private func sectionTitle(_ text: String, subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Spacer()
            if let subtitle {
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
        }
    }
}

// MARK: - Playlist & song collection screens

struct PlaylistDetailView: View {
    enum Source {
        case playlist(pid: String, isToplist: Bool, title: String)
        case keyword(String, String)
    }

    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    let source: Source

    @State private var title: String = ""
    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(spacing: 16) {
                    if loading {
                        ProgressView("正在加载歌单…")
                            .tint(Theme.cyan)
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.top, 60)
                    } else if songs.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note.slash").font(.largeTitle).foregroundStyle(.white.opacity(0.4))
                            Text("暂无曲目（可尝试连接后端获取完整歌单）")
                                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                        }
                        .padding(.top, 50)
                    } else {
                        Button {
                            if let first = songs.first { player.play(song: first, in: songs) }
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("播放全部 · \(songs.count) 首")
                            }
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        VStack(spacing: 0) {
                            ForEach(songs) { song in
                                SongRowView(song: song, index: nil) {
                                    player.play(song: song, in: songs)
                                }
                            }
                        }
                        .glassCard(cornerRadius: 22)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
    }

    private func load() async {
        loading = true
        switch source {
        case .playlist(let pid, let isToplist, let t):
            title = t
            let result = await app.fetchPlaylistDetail(pid: pid, isToplist: isToplist, fallbackTitle: t)
            title = result.0
            songs = result.1
        case .keyword(let keyword, let t):
            title = t
            songs = (try? await app.network.searchSongs(query: keyword, page: 1, backend: app.activeBackendForPlayback, cookie: nil)) ?? []
        }
        loading = false
    }
}

struct SongCollectionView: View {
    @EnvironmentObject var player: PlayerController
    let title: String
    let songs: [Song]

    var body: some View {
        ZStack {
            AuroraBackground()
            if songs.isEmpty {
                Text("暂无歌曲").foregroundStyle(.white.opacity(0.5))
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        Button {
                            if let first = songs.first { player.play(song: first, in: songs) }
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.cyan)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        .buttonStyle(.plain)

                        VStack(spacing: 0) {
                            ForEach(songs) { s in
                                SongRowView(song: s, index: nil) { player.play(song: s, in: songs) }
                            }
                        }
                        .glassCard(cornerRadius: 22)
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

struct UserPlaylistsView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(app.myPlaylists) { p in
                        NavigationLink {
                            PlaylistDetailView(source: .playlist(pid: p.pid, isToplist: false, title: p.title))
                        } label: {
                            HStack(spacing: 12) {
                                CoverImage(url: p.coverURL, cornerRadius: 12).frame(width: 52, height: 52)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(p.title).font(.system(size: 15, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                                    Text("\(p.songCount > 0 ? "\(p.songCount) 首" : "QQ 歌单")").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.3))
                            }
                            .padding(12)
                        }
                        .buttonStyle(.plain)
                    }
                    if app.myPlaylists.isEmpty {
                        VStack(spacing: 12) {
                            Text("尚未同步到歌单").font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
                            Button {
                                Task { await app.loadUserCollections() }
                            } label: {
                                Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.cyan)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                                    .background(Theme.cyan.opacity(0.14), in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    }
                }
                .glassCard(cornerRadius: 22)
                .padding(16)
            }
            .refreshable { await app.loadUserCollections() }
        }
        .navigationTitle("我的歌单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await app.loadUserCollections() }
    }
}
