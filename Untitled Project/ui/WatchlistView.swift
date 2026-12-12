import SwiftUI

struct WatchlistView: View {
    @ObservedObject private var watchlistManager = WatchlistManager.shared
    @ObservedObject private var letterboxdEngine = LetterboxdImportEngine.shared
    var onMediaSelected: (MediaItem) -> Void
    var onPlayContinueWatching: ((WatchHistoryItem) -> Void)? = nil

    @State private var selectedTab: WatchlistSubTab = .all
    @State private var showClearConfirm: Bool = false

    enum WatchlistSubTab: String, CaseIterable {
        case all = "All Saved"
        case movies = "Movies"
        case series = "TV Shows"
        case watched = "Watched"
        case history = "Continue Watching"
    }

    private var filteredWatchlist: [MediaItem] {
        switch selectedTab {
        case .all:
            return watchlistManager.watchlist
        case .movies:
            return watchlistManager.watchlist.filter { $0.type == .movie }
        case .series:
            return watchlistManager.watchlist.filter { $0.type == .series }
        case .watched, .history:
            return []
        }
    }

    private var totalWatchedDisplayCount: Int {
        max(watchlistManager.watchedMovieItems.count, letterboxdEngine.profile?.totalLogged ?? 0)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 32) {
                // Top Header & Sub-Tabs
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("My List & Watched Journal")
                                .font(.custom("Baskerville", size: 30))
                                .foregroundColor(.white)

                            HStack(spacing: 8) {
                                Text("\(watchlistManager.watchlist.count) saved · \(totalWatchedDisplayCount) watched · \(watchlistManager.history.count) in progress")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.55))

                                if let lbUser = letterboxdEngine.profile?.username, !lbUser.isEmpty {
                                    HStack(spacing: 4) {
                                        Circle().fill(SoftTone.sage.color).frame(width: 5, height: 5)
                                        Text("Letterboxd @\(lbUser)")
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundColor(SoftTone.sage.color)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(SoftTone.sage.color.opacity(0.12))
                                    .clipShape(Capsule())
                                }
                            }
                        }

                        Spacer()

                        // Action Buttons: Letterboxd Sync + Clear
                        HStack(spacing: 10) {
                            if letterboxdEngine.isConnected {
                                Button(action: {
                                    Task {
                                        await letterboxdEngine.syncLibraryToSomnius(maxWatchlistBatch: 65, maxWatchedBatch: 65)
                                    }
                                }) {
                                    HStack(spacing: 6) {
                                        if letterboxdEngine.isSyncingLibrary {
                                            ProgressView().controlSize(.mini).scaleEffect(0.75)
                                        } else {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                        }
                                        Text(letterboxdEngine.isSyncingLibrary ? "Syncing…" : "Sync Letterboxd")
                                    }
                                    .font(.caption.bold())
                                    .foregroundColor(SoftTone.sage.color)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(SoftTone.sage.color.opacity(0.14))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(SoftTone.sage.color.opacity(0.32), lineWidth: 0.8))
                                }
                                .buttonStyle(PlainButtonStyle())
                                .disabled(letterboxdEngine.isSyncingLibrary)
                            }

                            if !watchlistManager.history.isEmpty {
                                Button(action: {
                                    withAnimation {
                                        watchlistManager.clearHistory()
                                    }
                                }) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "clock.arrow.circlepath")
                                        Text("Clear History")
                                    }
                                    .font(.caption.bold())
                                    .foregroundColor(.white.opacity(0.8))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Color.white.opacity(0.08))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                                }
                                .buttonStyle(PlainButtonStyle())
                            }

                            if !watchlistManager.watchlist.isEmpty {
                                Button(action: {
                                    showClearConfirm = true
                                }) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "trash")
                                        Text("Clear List")
                                    }
                                    .font(.caption.bold())
                                    .foregroundColor(.red.opacity(0.85))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Color.red.opacity(0.12))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(Color.red.opacity(0.25), lineWidth: 0.8))
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                    }

                    if let syncMsg = letterboxdEngine.librarySyncStatus {
                        Text(syncMsg)
                            .font(.caption)
                            .foregroundColor(SoftTone.sage.color)
                    }

                    // Filter Tabs
                    HStack(spacing: 10) {
                        ForEach(WatchlistSubTab.allCases, id: \.self) { tab in
                            let badgeCount: Int? = {
                                switch tab {
                                case .all: return watchlistManager.watchlist.count
                                case .watched: return totalWatchedDisplayCount > 0 ? totalWatchedDisplayCount : nil
                                case .history: return watchlistManager.history.isEmpty ? nil : watchlistManager.history.count
                                default: return nil
                                }
                            }()

                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedTab = tab
                                }
                            }) {
                                HStack(spacing: 6) {
                                    Text(tab.rawValue)
                                    if let c = badgeCount, c > 0 {
                                        Text("\(c)")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(selectedTab == tab ? .white : .white.opacity(0.5))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.white.opacity(selectedTab == tab ? 0.16 : 0.06))
                                            .clipShape(Capsule())
                                    }
                                }
                                .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .medium))
                                .foregroundColor(selectedTab == tab ? .white : .white.opacity(0.6))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(selectedTab == tab ? Color.white.opacity(0.16) : Color.white.opacity(0.04))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 28)

                // Continue Watching Section (if on All or History)
                if (selectedTab == .all || selectedTab == .history) && !watchlistManager.history.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Continue Watching")
                                .font(.title3.weight(.bold))
                                .foregroundColor(.white)
                            Spacer()
                        }
                        .padding(.horizontal, 36)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 18) {
                                ForEach(watchlistManager.history) { historyItem in
                                    ContinueWatchingCard(item: historyItem) {
                                        if let playHandler = onPlayContinueWatching {
                                            playHandler(historyItem)
                                        } else {
                                            onMediaSelected(historyItem.mediaItem)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 36)
                        }
                    }
                }

                // Watched Tab Content (Letterboxd + Somnius Watched Films!)
                if selectedTab == .watched {
                    VStack(alignment: .leading, spacing: 18) {
                        if let lb = letterboxdEngine.profile, lb.totalLogged > watchlistManager.watchedMovieItems.count {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(SoftTone.sage.color)
                                Text("All \(lb.totalLogged) Letterboxd films are marked Watched everywhere in Somnius (\(watchlistManager.watchedMovieItems.count) poster cards loaded here).")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.72))
                                Spacer()
                                Button(action: {
                                    Task {
                                        await letterboxdEngine.syncLibraryToSomnius(maxWatchlistBatch: 40, maxWatchedBatch: 80)
                                    }
                                }) {
                                    Text(letterboxdEngine.isSyncingLibrary ? "Loading…" : "Load Next 80 Posters")
                                        .font(.caption.bold())
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(SoftTone.sage.color)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(letterboxdEngine.isSyncingLibrary)
                            }
                            .padding(14)
                            .background(SoftTone.sage.color.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SoftTone.sage.color.opacity(0.25), lineWidth: 0.8))
                            .padding(.horizontal, 36)
                        }

                        if watchlistManager.watchedMovieItems.isEmpty {
                            VStack(spacing: 14) {
                                Image(systemName: "film.stack")
                                    .font(.system(size: 42))
                                    .foregroundColor(.white.opacity(0.3))
                                Text("No Watched Posters Synced Yet")
                                    .font(.headline)
                                    .foregroundColor(.white.opacity(0.8))
                                Text(letterboxdEngine.isConnected ? "Click 'Sync Letterboxd' above to populate your watched films and star ratings here." : "Connect Letterboxd in Settings → Catalogs or finish watching a title to build your journal.")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.5))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 420)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 56)
                        } else {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 180, maximum: 215), spacing: 22)],
                                spacing: 26
                            ) {
                                ForEach(watchlistManager.watchedMovieItems) { item in
                                    MoviePosterCard(item: item, posterWidth: 185, posterHeight: 278) {
                                        onMediaSelected(item)
                                    }
                                }
                            }
                            .padding(.horizontal, 36)
                        }
                    }
                }

                // Saved Titles Grid
                if selectedTab != .history && selectedTab != .watched {
                    VStack(alignment: .leading, spacing: 16) {
                        if selectedTab == .all && !watchlistManager.history.isEmpty {
                            Text("Saved to Watchlist")
                                .font(.title3.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 36)
                        }

                        if filteredWatchlist.isEmpty {
                            emptyStateView
                        } else {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 180, maximum: 215), spacing: 22)],
                                spacing: 26
                            ) {
                                ForEach(filteredWatchlist) { item in
                                    MoviePosterCard(item: item, posterWidth: 185, posterHeight: 278) {
                                        onMediaSelected(item)
                                    }
                                }
                            }
                            .padding(.horizontal, 36)
                        }
                    }
                }

                Spacer(minLength: 40)
            }
        }
        .confirmationDialog("Clear Watchlist", isPresented: $showClearConfirm, actions: {
            Button("Clear All Saved Titles", role: .destructive) {
                withAnimation {
                    watchlistManager.clearWatchlist()
                }
            }
            Button("Cancel", role: .cancel) {}
        }, message: {
            Text("Are you sure you want to remove all saved items from your watchlist?")
        })
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "bookmark.slash")
                .font(.system(size: 46))
                .foregroundColor(.white.opacity(0.3))

            Text("Your List is Empty")
                .font(.headline)
                .foregroundColor(.white.opacity(0.8))

            Text("Browse Movies and Series on Home, or click 'Sync Letterboxd' to import your watchlist here.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
}
