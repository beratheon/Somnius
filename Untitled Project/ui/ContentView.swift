import SwiftUI
import Combine
#if os(macOS)
import AppKit
#endif

struct ContentView: View {
    @StateObject private var viewModel = ContentViewModel()
    @ObservedObject private var playback = PlaybackCoordinator.shared
    @ObservedObject private var accountManager = AccountManager.shared
    @ObservedObject private var remoteGatekeeper = RemoteGatekeeper.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var paletteEngine = AmbientPaletteEngine.shared

    @State private var showProfileModal: Bool = false
    @State private var showCommandPalette: Bool = false
    @State private var hasCompletedOnboarding: Bool = Config.hasCompletedOnboarding

    @Namespace private var navPillNamespace

    enum MainNavigationTab: String, CaseIterable {
        case home = "Home"
        case discover = "Discover"
        case movies = "Movies"
        case series = "Series"
        case watchlist = "Watchlist"
        case downloads = "Downloads"
        case settings = "Settings"

        /// Primary browse tabs displayed in the center glass dock
        static var primaryTabs: [MainNavigationTab] {
            [.home, .discover, .movies, .series, .watchlist, .downloads]
        }
    }

    @State private var currentTab: MainNavigationTab = .home
    #if os(macOS)
    @State private var keyMonitor: Any? = nil
    #endif

    var body: some View {
        ZStack {
            if accountManager.activeAccount == nil || !hasCompletedOnboarding {
                AccountSetupView {
                    withAnimation(.easeInOut(duration: 0.5)) {
                        hasCompletedOnboarding = true
                    }
                    viewModel.fetchContent()
                }
                .transition(.opacity)
                .zIndex(300)
            } else {
                // Dynamic Living Cinema Atmosphere (Theme-aware + Adaptive Film Backdrop Aura)
                AmbientCinemaBackdrop()

                if !playback.showPlayer {
                    VStack(spacing: 0) {
                        // Refined Floating Glass Cinema Header
                        cinemaHeaderBar

                        // Active Tab Content
                        mainTabContent
                    }
                }
            }

            // Internal Player View Fullscreen Overlay
            if playback.showPlayer, let url = playback.selectedStreamURL {
                PlayerView(
                    streamURL: url,
                    mediaItem: playback.selectedMediaItem,
                    currentSeason: playback.playingSeason,
                    currentEpisode: playback.playingEpisode,
                    initialLinks: playback.scrapedLinks,
                    initialActiveLinkID: playback.selectedResolvedLinkID,
                    onDismiss: {
                        playback.dismissPlayerToDetails()
                    },
                    onReturnHome: {
                        playback.dismissPlayerToHome()
                        currentTab = .home
                    },
                    onSelectRecommendation: { recMovie in
                        playback.selectRecommendationFromPlayer(recMovie)
                    }
                )
                .id(url.absoluteString + "_\(playback.playingSeason ?? 0)_\(playback.playingEpisode ?? 0)")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(200)
            }

            // Full-Window Profile Selector & Setup Page (Sits on top of everything — zero macOS sheet box)
            if accountManager.showAccountModal && accountManager.activeAccount != nil && hasCompletedOnboarding {
                AccountSetupView(
                    onComplete: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            accountManager.showAccountModal = false
                        }
                        WatchlistManager.shared.reloadForCurrentProfile()
                        viewModel.fetchContent()
                    },
                    onDismiss: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            accountManager.showAccountModal = false
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(460)
            }

            // Full-Window Profile Switch Confirmation Curtain (Sits above everything so profile switch is unmistakable)
            if accountManager.isSwitchingProfile {
                profileSwitchOverlay
                    .zIndex(520)
            }

            // Somnius Spotlight Command Palette (⌘K)
            if showCommandPalette && !playback.showPlayer {
                CommandPaletteView(
                    viewModel: viewModel,
                    onSelectMedia: { item in
                        playback.openDetails(for: item)
                    },
                    onPlayMedia: { item, season, episode in
                        Task {
                            await playback.autoPlayMediaItem(item, season: season, episode: episode)
                        }
                    },
                    onNavigateTab: { tab in
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            currentTab = tab
                        }
                    },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showCommandPalette = false
                        }
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
                .zIndex(450)
            }

            // Remote Gatekeeper & Mandatory Auto-Update Notification Dialog Overlay
            if remoteGatekeeper.isLocked || remoteGatekeeper.showUpdateModal {
                RemoteGatekeeperLockView()
            }
        }
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
        .sheet(isPresented: $playback.showStreamPicker) {
            StreamSelectionSheet(
                mediaItem: playback.selectedMediaItem,
                links: $playback.scrapedLinks,
                isLoading: $playback.isFetchingStreams,
                hasFinished: $playback.hasFinishedScraping,
                onSelect: { link in
                    playback.showStreamPicker = false
                    Task {
                        await playback.playStream(link: link)
                    }
                },
                onAutoPlayBest: {
                    playback.showStreamPicker = false
                    Task {
                        await playback.autoPlayTopLink()
                    }
                }
            )
            .frame(minWidth: 750, idealWidth: 880, minHeight: 520, idealHeight: 640)
        }
        .sheet(isPresented: $showProfileModal) {
            UserProfileView(
                viewModel: viewModel,
                onSelectMediaItem: { media in
                    playback.openDetails(for: media)
                },
                onSelectTorrentLink: { linkString in
                    showProfileModal = false
                    Task {
                        await playback.playDirectLink(linkString)
                    }
                }
            )
        }
        .onChange(of: accountManager.activeAccount?.id) { newId in
            if newId != nil {
                WatchlistManager.shared.reloadForCurrentProfile()
                LetterboxdImportEngine.shared.reloadForCurrentProfile()
                LetterboxdImportEngine.shared.syncOnAppLaunch()
                viewModel.fetchContent()
                Task { await LivingCatalogEngine.shared.refreshLivingCatalogs(force: true) }
            }
        }
        .alert("Playback Notice", isPresented: Binding(
            get: { playback.errorMessage != nil },
            set: { if !$0 { playback.errorMessage = nil } }
        )) {
            Button("OK") { playback.errorMessage = nil }
            Button("Choose Alternative Source") {
                playback.errorMessage = nil
                playback.hasFinishedScraping = true
                playback.showStreamPicker = true
            }
        } message: {
            Text(playback.errorMessage ?? "Unable to start stream")
        }
        .overlay {
            // Global Floating Poster Preview Overlay
            if !playback.showPlayer && playback.detailMediaItem == nil && !playback.isPreparingStream && !showCommandPalette && !accountManager.showAccountModal && !accountManager.isSwitchingProfile {
                GlobalPosterHoverOverlay()
                    .zIndex(100)
            }

            // Mid-Screen Detail Modal Overlay
            if let item = playback.detailMediaItem, !playback.showPlayer {
                MediaDetailView(
                    item: item,
                    onPlay: { itemToPlay, season, episode in
                        Task {
                            await playback.autoPlayMediaItem(itemToPlay, season: season, episode: episode)
                        }
                    },
                    onDismiss: {
                        playback.dismissDetails()
                    }
                )
                .transition(.opacity)
                .zIndex(150)
            }

            // Theatrical Screening Curtain Loading Screen
            if playback.isPreparingStream && !playback.showPlayer {
                CinematicCurtainOverlay(
                    title: playback.preparingStreamTitle ?? playback.selectedMediaItem?.title ?? "Cinema",
                    subtitle: playback.preparingStreamSubtitle ?? "Connecting to stream…",
                    backdropURL: playback.preparingBackdropURL,
                    stage: playback.preparingStage,
                    qualityBadge: playback.preparingQualityBadge,
                    onCancel: {
                        playback.cancelPreparing()
                    }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                .zIndex(250)
            }
        }
        .onAppear {
            viewModel.fetchContent()
            BandwidthEngine.shared.probeIfNeededOnLaunch()
            AggregatorService.preBootLocalEngineIfNeeded()
            LetterboxdImportEngine.shared.syncOnAppLaunch()
            Task {
                await LivingCatalogEngine.shared.refreshLivingCatalogs(force: false)
            }
            Task {
                await remoteGatekeeper.checkStatus()
            }
            installGlobalKeyMonitor()
        }
        .onDisappear {
            #if os(macOS)
            if let km = keyMonitor {
                NSEvent.removeMonitor(km)
                keyMonitor = nil
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenProfileSettings"))) { _ in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                currentTab = .settings
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("SwitchToDownloadsTab"))) { _ in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                currentTab = .downloads
                playback.detailMediaItem = nil
            }
        }
    }

    // MARK: - Refined Floating Glass Cinema Header
    private var cinemaHeaderBar: some View {
        HStack(alignment: .center, spacing: 14) {
            // Somnius Luminous Moon Brand Mark
            Button(action: {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    currentTab = .home
                    viewModel.clearSearch()
                }
            }) {
                HStack(spacing: 11) {
                    ZStack {
                        Circle()
                            .fill(paletteEngine.currentPalette.luminousAccent.opacity(0.32))
                            .frame(width: 28, height: 28)
                            .blur(radius: 6)

                        Circle()
                            .fill(
                                RadialGradient(
                                    gradient: Gradient(colors: [Color.white, Color(white: 0.84)]),
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 11
                                )
                            )
                            .frame(width: 20, height: 20)
                            .shadow(color: Color.white.opacity(0.55), radius: 7, x: 0, y: 0)
                    }

                    Text("Somnius")
                        .font(.custom("Baskerville", size: 25))
                        .foregroundColor(.white)
                        .tracking(0.6)
                }
            }
            .buttonStyle(.plain)
            .frame(height: 36)

            // Sliding Glass Navigation Capsule
            HStack(alignment: .center, spacing: 3) {
                ForEach(MainNavigationTab.primaryTabs, id: \.self) { tab in
                    HeaderNavTabPill(
                        tab: tab,
                        isSelected: currentTab == tab,
                        namespace: navPillNamespace,
                        accentColor: paletteEngine.currentPalette.luminousAccent,
                        action: {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                currentTab = tab
                            }
                        }
                    )
                }
            }
            .padding(3)
            .background(Color.white.opacity(0.05))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.8))
            .padding(.leading, 8)

            Spacer(minLength: 12)

            // Unified Spotlight Search + ⌘K Trigger Pill
            headerSearchBar

            // Utility Cluster: Patreon Heart, Settings Gear, Profile Switcher
            HStack(spacing: 8) {
                HeaderPatreonPill()

                Button(action: {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        currentTab = (currentTab == .settings) ? .home : .settings
                    }
                }) {
                    Image(systemName: currentTab == .settings ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(currentTab == .settings ? .white : .white.opacity(0.7))
                        .frame(width: 34, height: 34)
                        .background(currentTab == .settings ? Color.white.opacity(0.16) : Color.white.opacity(0.06))
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(
                                currentTab == .settings ? Color.white.opacity(0.4) : Color.white.opacity(0.11),
                                lineWidth: 0.9
                            )
                        )
                }
                .buttonStyle(.plain)
                .help("Settings & Add-ons (7)")

                headerProfilePill
            }
        }
        .frame(height: 38)
        .padding(.leading, 28)
        .padding(.trailing, 28)
        .padding(.top, 26)
        .padding(.bottom, 13)
        .background(.ultraThinMaterial)
        .overlay(
            VStack {
                Spacer()
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.04),
                                paletteEngine.currentPalette.luminousAccent.opacity(0.18),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1)
            }
        )
    }

    // MARK: - Search Pill with Direct ⌘K Spotlight Button
    private var headerSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(0.48))

            TextField("Search films, series…", text: $viewModel.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundColor(.white)
                .onSubmit {
                    viewModel.performSearch()
                }

            if !viewModel.searchQuery.isEmpty {
                Button(action: { viewModel.clearSearch() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.48))
                }
                .buttonStyle(.plain)
            } else {
                Button(action: {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showCommandPalette = true
                    }
                }) {
                    Text("⌘K")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.62))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.white.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.6)
                        )
                }
                .buttonStyle(.plain)
                .help("Open Somnius Spotlight & Cinema Commands (⌘K)")
            }
        }
        .padding(.horizontal, 13)
        .frame(minWidth: 200, idealWidth: 255, maxWidth: 280, minHeight: 34, maxHeight: 34)
        .background(Color.white.opacity(0.07))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
    }

    private var headerProfilePill: some View {
        Button(action: {
            accountManager.showAccountModal = true
        }) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(AccountManager.colorForName(accountManager.activeAccount?.avatarColor ?? "purple").opacity(0.35))
                        .frame(width: 22, height: 22)
                    Image(systemName: accountManager.activeAccount?.avatarIcon ?? "person.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(AccountManager.colorForName(accountManager.activeAccount?.avatarColor ?? "purple"))
                }
                Text(accountManager.activeAccount?.username ?? "Profile")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(Color.white.opacity(0.07))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private var profileSwitchOverlay: some View {
        let target = accountManager.switchingProfileTarget ?? accountManager.activeAccount
        let tint = AccountManager.colorForName(target?.avatarColor ?? "purple")
        return ZStack {
            AmbientCinemaBackdrop()

            Color.black.opacity(0.84)
                .ignoresSafeArea()

            RadialGradient(
                colors: [tint.opacity(0.18), Color.clear],
                center: .center,
                startRadius: 10,
                endRadius: 420
            )
            .ignoresSafeArea()

            VStack(spacing: 26) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.16))
                        .frame(width: 92, height: 92)
                    Circle()
                        .stroke(Color.white.opacity(0.32), lineWidth: 1)
                        .frame(width: 92, height: 92)
                        .shadow(color: tint.opacity(0.45), radius: 22, x: 0, y: 0)

                    Image(systemName: target?.avatarIcon ?? "person.fill")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundColor(.white)
                }

                VStack(spacing: 8) {
                    Text("ACTIVE PROFILE")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(2.2)
                        .foregroundColor(SoftTone.sage.color)

                    Text(target?.username ?? "Profile")
                        .font(.custom("Baskerville", size: 36))
                        .foregroundColor(.white)

                    Text("Loading personal watchlist, watch history & cinema settings…")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.5))
                }

                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white.opacity(0.75)))
                    .scaleEffect(0.85)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    @ViewBuilder
    private var mainTabContent: some View {
        if currentTab == .discover {
            DiscoverTabView(
                viewModel: viewModel,
                onMediaSelected: { item in
                    playback.openDetails(for: item)
                },
                onPlayMedia: { item in
                    Task {
                        await playback.autoPlayMediaItem(item)
                    }
                }
            )
        } else if currentTab == .downloads {
            DownloadsView(onMediaSelected: { item in
                playback.openDetails(for: item)
            })
        } else if currentTab == .watchlist {
            WatchlistView(
                onMediaSelected: { item in
                    playback.openDetails(for: item)
                },
                onPlayContinueWatching: { hist in
                    Task {
                        await playback.autoPlayMediaItem(hist.mediaItem, season: hist.season, episode: hist.episode)
                    }
                }
            )
        } else if currentTab == .settings {
            UserProfileView(
                viewModel: viewModel,
                isEmbeddedPage: true,
                onSelectMediaItem: { item in
                    playback.openDetails(for: item)
                },
                onSelectTorrentLink: { linkString in
                    Task {
                        await playback.playDirectLink(linkString)
                    }
                }
            )
        } else {
            ContentDiscoveryView(
                viewModel: viewModel,
                filterCategory: currentTab == .movies ? "Movies" : (currentTab == .series ? "TV Shows" : "All"),
                onMediaSelected: { item in
                    playback.openDetails(for: item)
                },
                onOpenProfile: {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        currentTab = .settings
                    }
                },
                onOpenWatchlist: {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        currentTab = .watchlist
                    }
                },
                onPlayMedia: { item in
                    Task {
                        await playback.autoPlayMediaItem(item)
                    }
                },
                onPlayContinueWatching: { hist in
                    Task {
                        await playback.autoPlayMediaItem(hist.mediaItem, season: hist.season, episode: hist.episode)
                    }
                }
            )
        }
    }

    // MARK: - Global Keyboard Navigation & Shortcuts
    private func installGlobalKeyMonitor() {
        #if os(macOS)
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if playback.showPlayer { return event }

            // ⌘K -> Toggle Somnius Spotlight Command Palette (even while focused in a field)
            if event.modifierFlags.contains(.command),
               let chars = event.charactersIgnoringModifiers?.lowercased(),
               chars == "k" {
                withAnimation(.easeOut(duration: 0.16)) {
                    showCommandPalette.toggle()
                }
                return nil
            }

            // ⌘⇧R -> Instant Watchlist / Catalog Roulette
            if event.modifierFlags.contains([.command, .shift]),
               let chars = event.charactersIgnoringModifiers?.lowercased(),
               chars == "r" {
                let pool = !WatchlistManager.shared.watchlist.isEmpty
                    ? WatchlistManager.shared.watchlist
                    : (viewModel.topRatedMovies + viewModel.trendingMovies)
                if let pick = pool.randomElement() {
                    showCommandPalette = false
                    playback.openDetails(for: pick)
                }
                return nil
            }

            if showCommandPalette { return event }

            if let responder = NSApp.keyWindow?.firstResponder {
                if responder is NSText || responder is NSTextView || responder is NSTextField {
                    return event
                }
            }

            if event.keyCode == 53 { // Esc
                if playback.detailMediaItem != nil {
                    return event
                }
                if currentTab != .home {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        currentTab = .home
                    }
                    return nil
                }
                return event
            }

            if let chars = event.charactersIgnoringModifiers, !chars.isEmpty,
               !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.control) {
                switch chars {
                case "1":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .home }
                    return nil
                case "2":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .discover }
                    return nil
                case "3":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .movies }
                    return nil
                case "4":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .series }
                    return nil
                case "5":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .watchlist }
                    return nil
                case "6":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .downloads }
                    return nil
                case "7":
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { currentTab = .settings }
                    return nil
                default:
                    break
                }
            }

            return event
        }
        #endif
    }
}

// MARK: - Pro Cinema Source Inspector (Clean High-Volume Stream Picker)
struct StreamSelectionSheet: View {
    let mediaItem: MediaItem?
    @Binding var links: [AggregatedLink]
    @Binding var isLoading: Bool
    @Binding var hasFinished: Bool
    var onSelect: (AggregatedLink) -> Void
    var onAutoPlayBest: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var bandwidthEngine = BandwidthEngine.shared
    @State private var selectedFilter: SourceFilter = .all
    @State private var selectedSort: SourceSort = .smartRank
    @State private var searchText: String = ""
    @State private var didApplySmartSpeedFilter: Bool = false

    enum SourceFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case fitsSpeed = "Fits My Speed"
        case uhd = "4K UHD"
        case fhd = "1080p FHD"
        case hd = "720p HD"
        case instant = "Instant"
        case dv = "Dolby Vision"
        case hdr = "HDR"
        case surround = "Atmos / 5.1"

        var id: String { rawValue }
    }

    private var runtimeEstimate: Double {
        mediaItem?.estimatedRuntimeSeconds ?? 7080.0
    }

    private var evalMap: [String: StreamBandwidthEvaluation] {
        BandwidthEngine.evaluateBatch(
            links: baseLinks,
            bandwidthMbps: bandwidthEngine.effectiveBandwidthMbps,
            isDebridMode: Config.isDebridMode,
            runtimeSecs: runtimeEstimate,
            targetTitle: mediaItem?.title,
            targetYear: mediaItem?.releaseYear
        )
    }

    enum SourceSort: String, CaseIterable, Identifiable {
        case smartRank = "Smart Rank"
        case seeds = "Most Seeders"
        case sizeDesc = "Highest Bitrate"
        case sizeAsc = "Smallest / Fastest"

        var id: String { rawValue }
    }

    private var baseLinks: [AggregatedLink] {
        if Config.showOnlyCachedResults {
            let cached = links.filter { $0.isCached }
            return cached.isEmpty ? links : cached
        }
        return links
    }

    private func count(for filter: SourceFilter) -> Int {
        switch filter {
        case .all: return baseLinks.count
        case .fitsSpeed:
            let map = evalMap
            return baseLinks.filter { (map[$0.id]?.fit ?? .comfortable) <= .comfortable }.count
        case .uhd: return baseLinks.filter { $0.quality == "4K" }.count
        case .fhd: return baseLinks.filter { $0.quality == "FHD" }.count
        case .hd: return baseLinks.filter { $0.quality == "HD" }.count
        case .instant: return baseLinks.filter { $0.isCached }.count
        case .dv: return baseLinks.filter { ($0.hdrTag ?? "").uppercased().contains("DV") }.count
        case .hdr: return baseLinks.filter { $0.hdrTag != nil }.count
        case .surround: return baseLinks.filter { $0.audioTag != nil }.count
        }
    }

    var filteredLinks: [AggregatedLink] {
        let map = evalMap
        var list: [AggregatedLink]
        switch selectedFilter {
        case .all: list = baseLinks
        case .fitsSpeed: list = baseLinks.filter { (map[$0.id]?.fit ?? .comfortable) <= .comfortable }
        case .uhd: list = baseLinks.filter { $0.quality == "4K" }
        case .fhd: list = baseLinks.filter { $0.quality == "FHD" }
        case .hd: list = baseLinks.filter { $0.quality == "HD" }
        case .instant: list = baseLinks.filter { $0.isCached }
        case .dv: list = baseLinks.filter { ($0.hdrTag ?? "").uppercased().contains("DV") }
        case .hdr: list = baseLinks.filter { $0.hdrTag != nil }
        case .surround: list = baseLinks.filter { $0.audioTag != nil }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter { link in
                let hay = "\(link.cleanDisplayTitle) \(link.resolutionBadge) \(link.hdrTag ?? "") \(link.audioTag ?? "") \(link.codecTag ?? "") \(link.source) \(link.sizeString ?? "")".lowercased()
                return hay.contains(q)
            }
        }

        switch selectedSort {
        case .smartRank:
            return list
        case .seeds:
            return list.sorted { ($0.seeds ?? 0) > ($1.seeds ?? 0) }
        case .sizeDesc:
            return list.sorted { ($0.sizeInGigabytes ?? 0) > ($1.sizeInGigabytes ?? 0) }
        case .sizeAsc:
            return list.sorted { ($0.sizeInGigabytes ?? 9999) < ($1.sizeInGigabytes ?? 9999) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Single-column macOS Sheet Header (replaces 2-column NavigationView split!)
            HStack {
                Text(mediaItem != nil ? "\(mediaItem!.title) · Sources" : "Cinema Sources")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
                Spacer()
                Button("Close") { dismiss() }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.03))
            Divider().background(Color.white.opacity(0.08))

            VStack(spacing: 0) {
                if links.isEmpty && (isLoading || !hasFinished) {
                    VStack(spacing: 16) {
                        Spacer()
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(.white)
                        Text("Discovering Cinema Sources…")
                            .font(.custom("Baskerville", size: 22))
                            .foregroundColor(.white)
                        Text(mediaItem != nil ? "Querying active add-ons for \(mediaItem!.title)…" : "Querying active add-ons…")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if links.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.system(size: 46))
                            .foregroundColor(.white.opacity(0.4))
                        Text("No Sources Available")
                            .font(.custom("Baskerville", size: 24))
                            .foregroundColor(.white)
                        Text(StremioAddonManager.shared.installedAddons.isEmpty ? "No external stream add-ons installed yet. Add Stremio manifest URLs in Settings > Add-ons." : "None of your active add-ons returned playable sources for this title.")
                            .font(.system(size: 13))
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)

                        Button("Manage Add-ons in Settings") {
                            dismiss()
                            NotificationCenter.default.post(name: NSNotification.Name("OpenProfileSettings"), object: nil)
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(SoftTone.mist.color.opacity(0.18))
                        .foregroundColor(SoftTone.mist.color)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(SoftTone.mist.color.opacity(0.35), lineWidth: 0.8))
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                        Spacer()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        // Top Header + One-Click Best Pick Pills
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text("\(filteredLinks.count) Sources")
                                        .font(.custom("Baskerville-Bold", size: 20))
                                        .foregroundColor(.white)
                                    if isLoading || !hasFinished {
                                        HStack(spacing: 5) {
                                            ProgressView().controlSize(.mini).tint(.white.opacity(0.8))
                                            Text("Streaming more…")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundColor(.white.opacity(0.55))
                                        }
                                    } else {
                                        let tuning = bandwidthEngine.currentMpvTuning(runtimeSecs: runtimeEstimate)
                                        let capLabel = tuning.recommendedMaxGB > 0 ? String(format: " · ≤ %.1f GB ideal", tuning.recommendedMaxGB) : ""
                                        Text("of \(links.count) · Oriented for \(Int(bandwidthEngine.effectiveBandwidthMbps)) Mbps\(capLabel)")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(SoftTone.sage.color.opacity(0.85))
                                    }
                                }
                            }

                            Spacer()

                            let currentEval = evalMap
                            if let bestUHD = baseLinks.first(where: { $0.quality == "4K" && (currentEval[$0.id]?.fit ?? .comfortable) <= .comfortable })
                                ?? baseLinks.first(where: { $0.quality == "4K" }) {
                                Button(action: { onSelect(bestUHD) }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "sparkles")
                                        Text("Best 4K")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6.5)
                                    .background(SoftTone.sand.color.opacity(0.18))
                                    .foregroundColor(SoftTone.sand.color)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(SoftTone.sand.color.opacity(0.35), lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)
                            }

                            if let bestFHD = baseLinks.first(where: { $0.quality == "FHD" && (currentEval[$0.id]?.fit ?? .comfortable) <= .comfortable })
                                ?? baseLinks.first(where: { $0.quality == "FHD" }) {
                                Button(action: { onSelect(bestFHD) }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "play.circle.fill")
                                        Text("Best 1080p")
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6.5)
                                    .background(SoftTone.mist.color.opacity(0.18))
                                    .foregroundColor(SoftTone.mist.color)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(SoftTone.mist.color.opacity(0.35), lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)
                            }

                            Button(action: onAutoPlayBest) {
                                HStack(spacing: 5) {
                                    Image(systemName: "bolt.fill")
                                    Text("Auto Play")
                                }
                                .font(.system(size: 11.5, weight: .bold))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6.5)
                                .background(Color.white)
                                .foregroundColor(.black)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 14)

                        // Search & Sort Control Row
                        HStack(spacing: 10) {
                            HStack(spacing: 7) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.white.opacity(0.45))
                                TextField("Filter by codec, HDR, Atmos, remux, provider…", text: $searchText)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white)
                                if !searchText.isEmpty {
                                    Button(action: { searchText = "" }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(.white.opacity(0.45))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.8))

                            Menu {
                                ForEach(SourceSort.allCases) { sort in
                                    Button(action: { selectedSort = sort }) {
                                        HStack {
                                            Text(sort.rawValue)
                                            if selectedSort == sort {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.up.arrow.down")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(selectedSort.rawValue)
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.07))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        .padding(.horizontal, 18)

                        // Attribute Filter Chips
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(SourceFilter.allCases) { filter in
                                    let c = count(for: filter)
                                    if filter == .all || c > 0 {
                                        FilterChip(
                                            title: "\(filter.rawValue) (\(c))",
                                            isSelected: selectedFilter == filter
                                        ) {
                                            withAnimation(.easeInOut(duration: 0.16)) {
                                                selectedFilter = filter
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 18)
                        }

                        // Sleek Scannable Stream List
                        let evaluations = evalMap
                        ScrollView {
                            LazyVStack(spacing: 7) {
                                ForEach(Array(filteredLinks.enumerated()), id: \.element.id) { index, link in
                                    SourceStreamRow(index: index + 1, link: link, evaluation: evaluations[link.id]) {
                                        onSelect(link)
                                    }
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.bottom, 18)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.08, green: 0.08, blue: 0.11))
        .preferredColorScheme(.dark)
        .onAppear {
            applySmartSpeedDefaultIfNeeded()
            Task { await BandwidthEngine.shared.ensureFreshMeasurement(maxAgeSeconds: 240.0) }
        }
        .onChange(of: links.count) { _ in
            applySmartSpeedDefaultIfNeeded()
        }
    }

    private func applySmartSpeedDefaultIfNeeded() {
        guard !didApplySmartSpeedFilter, !links.isEmpty else { return }
        if bandwidthEngine.adaptiveOrientationEnabled && bandwidthEngine.effectiveBandwidthMbps <= 55.0 {
            if count(for: .fitsSpeed) > 0 {
                selectedFilter = .fitsSpeed
            }
        }
        didApplySmartSpeedFilter = true
    }
}

private struct SourceStreamRow: View {
    let index: Int
    let link: AggregatedLink
    var evaluation: StreamBandwidthEvaluation? = nil
    var onTap: () -> Void
    @State private var isHovered: Bool = false

    private var qualityAccent: Color {
        switch link.quality {
        case "4K": return SoftTone.sand.color
        case "FHD": return SoftTone.mist.color
        case "HD": return SoftTone.sage.color
        default: return Color.white.opacity(0.6)
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                // Crisp Resolution Column
                VStack(spacing: 2) {
                    Text(link.resolutionBadge)
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .foregroundColor(qualityAccent)
                    if let codec = link.codecTag {
                        Text(codec)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }
                .frame(width: 54)
                .padding(.vertical, 6)
                .background(qualityAccent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                // Clean Title + Structured Attribute Pills
                VStack(alignment: .leading, spacing: 5) {
                    Text(link.cleanDisplayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.94))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if link.isCached {
                            SoftBadge(text: "Instant", tone: .sage)
                        }
                        if let hdr = link.hdrTag {
                            SoftBadge(text: hdr, tone: .sand)
                        }
                        if let audio = link.audioTag {
                            SoftBadge(text: audio, tone: .lavender)
                        }
                        if let size = link.sizeString {
                            SoftBadge(text: size, tone: .neutral)
                        }
                        if let eval = evaluation {
                            SoftBadge(text: "\(eval.formattedMbps) · \(eval.fit.badgeLabel)", tone: eval.fit.tone)
                        }
                        if let seeds = link.seeds, seeds > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "person.2.fill")
                                    .font(.system(size: 8.5))
                                Text("\(seeds)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            }
                            .foregroundColor(seeds >= 30 ? SoftTone.sage.color : .white.opacity(0.55))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }

                        Text(link.source)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.42))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                // Play Indicator
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(isHovered ? .black : .white.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(isHovered ? Color.white : Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(isHovered ? Color.white.opacity(0.09) : Color.white.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isHovered ? Color.white.opacity(0.24) : Color.white.opacity(0.06), lineWidth: 0.9)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}

struct FilterChip: View {
    let title: String
    let isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.white.opacity(0.9) : Color.white.opacity(0.06))
                .foregroundColor(isSelected ? .black : .white.opacity(0.7))
                .clipShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Content View Model (Powered by Live Catalog Sync System)
@MainActor
class ContentViewModel: ObservableObject {
    @Published var liveCatalogs: [LiveCatalog] = []
    @Published var featuredHeroItems: [MediaItem] = []

    @Published var trendingMovies: [MediaItem] = []
    @Published var popularMovies: [MediaItem] = []
    @Published var popularSeries: [MediaItem] = []
    @Published var topRatedMovies: [MediaItem] = []
    @Published var actionMovies: [MediaItem] = []
    @Published var curatedCollections: [CuratedCollection] = []

    @Published var searchResults: [MediaItem] = []
    @Published var searchQuery: String = ""
    @Published var isLoading: Bool = false
    @Published var isSearching: Bool = false
    @Published var errorMessage: String? = nil
    @Published var realDebridUser: RealDebridUser? = nil
    @Published var realDebridTorrents: [RealDebridTorrentItem] = []

    var discoverHeroItems: [MediaItem] {
        var result: [MediaItem] = []
        var seenIDs: Set<String> = []

        for hist in WatchlistManager.shared.history {
            if !seenIDs.contains(hist.mediaItem.id) {
                seenIDs.insert(hist.mediaItem.id)
                result.append(hist.mediaItem)
            }
        }

        for saved in WatchlistManager.shared.watchlist {
            if !seenIDs.contains(saved.id) {
                seenIDs.insert(saved.id)
                result.append(saved)
            }
        }

        let pool = featuredHeroItems + trendingMovies + topRatedMovies + popularMovies + actionMovies
        for item in pool {
            if !seenIDs.contains(item.id) {
                seenIDs.insert(item.id)
                result.append(item)
            }
        }

        if result.count > 10 {
            return Array(result.prefix(10))
        }
        return result
    }

    private let realDebridService = RealDebridService()
    private var cancellables = Set<AnyCancellable>()
    private var searchTask: Task<Void, Never>? = nil

    init() {
        LiveCatalogService.shared.$catalogs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] cats in
                self?.syncFromLiveCatalogs(cats)
            }
            .store(in: &cancellables)

        LiveCatalogService.shared.$featuredHeroItems
            .receive(on: DispatchQueue.main)
            .assign(to: &$featuredHeroItems)

        $searchQuery
            .dropFirst()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] query in
                self?.performSearch(query: query)
            }
            .store(in: &cancellables)
    }

    private func syncFromLiveCatalogs(_ cats: [LiveCatalog]) {
        self.liveCatalogs = cats

        if let latest = cats.first(where: { $0.id.contains("tmdb_latest") && $0.type == "movie" && !$0.items.isEmpty }) {
            self.trendingMovies = latest.items
        } else if let firstNonEmpty = cats.first(where: { !$0.items.isEmpty && $0.type == "movie" }) {
            self.trendingMovies = firstNonEmpty.items
        }

        if let popular = cats.first(where: { $0.id.contains("trakt_popular") && $0.type == "movie" && !$0.items.isEmpty }) {
            self.popularMovies = popular.items
        }

        if let series = cats.first(where: { ($0.id.contains("tmdb_latest_shows") || $0.id.contains("trakt_trending")) && $0.type == "series" && !$0.items.isEmpty }) {
            self.popularSeries = series.items
        }

        if let top = cats.first(where: { ($0.id.contains("imdb_top_rated_movies") || $0.id.contains("tmdb_today")) && !$0.items.isEmpty }) {
            self.topRatedMovies = top.items
        }

        if let mindfuck = cats.first(where: { ($0.id.contains("best_mindfucks") || $0.id.contains("a24")) && !$0.items.isEmpty }) {
            self.actionMovies = mindfuck.items
        }
    }

    func fetchContent() {
        let hasCached = liveCatalogs.contains(where: { !$0.items.isEmpty })
        isLoading = !hasCached
        errorMessage = nil

        Task {
            async let userFetch: RealDebridUser? = {
                guard !Config.realDebridApiKey.isEmpty else { return nil }
                return try? await realDebridService.fetchUser()
            }()
            async let catalogSync: Void = LiveCatalogService.shared.syncAllCatalogs()

            let (user, _) = await (userFetch, catalogSync)
            self.realDebridUser = user
            self.isLoading = false
        }
    }

    func performSearch(query: String? = nil) {
        let trimmed = (query ?? searchQuery).trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()

        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }

        isSearching = true
        searchTask = Task {
            do {
                let results = try await LiveCatalogService.shared.searchLive(query: trimmed)
                guard !Task.isCancelled else { return }
                self.searchResults = results
                self.isSearching = false
            } catch {
                guard !Task.isCancelled else { return }
                self.errorMessage = "Search failed: \(error.localizedDescription)"
                self.isSearching = false
            }
        }
    }

    func clearSearch() {
        searchTask?.cancel()
        searchQuery = ""
        searchResults = []
        isSearching = false
    }

    func fetchRealDebridTorrents() {
        Task {
            if let torrents = try? await realDebridService.fetchTorrents() {
                self.realDebridTorrents = torrents
            }
        }
    }
}

// MARK: - Sliding Glass Header Navigation Tab Pill
private struct HeaderNavTabPill: View {
    let tab: ContentView.MainNavigationTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let accentColor: Color
    let action: () -> Void
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Text(tab.rawValue)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundColor(isSelected ? .white : (isHovered ? .white : .white.opacity(0.58)))
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(
                    ZStack {
                        if isSelected {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            LinearGradient(
                                                colors: [Color.white.opacity(0.38), accentColor.opacity(0.35)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            lineWidth: 0.9
                                        )
                                )
                                .matchedGeometryEffect(id: "activeNavPill", in: namespace)
                        } else if isHovered {
                            Capsule()
                                .fill(Color.white.opacity(0.06))
                        }
                    }
                )
                .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
        .animation(.easeInOut(duration: 0.16), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Compact Patreon Heart Pill (Zero Header Crowding, Warm Rose Glow)
private struct HeaderPatreonPill: View {
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: {
            if let url = URL(string: "https://www.patreon.com/cw/infage") {
                NSWorkspace.shared.open(url)
            }
        }) {
            HStack(spacing: 5) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(red: 0.92, green: 0.65, blue: 0.72))
                if isHovered {
                    Text("Support")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color(white: 0.92))
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, isHovered ? 11 : 0)
            .frame(minWidth: 34, minHeight: 34, maxHeight: 34)
            .background(Color(red: 0.88, green: 0.68, blue: 0.72).opacity(isHovered ? 0.22 : 0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(
                        Color(red: 0.92, green: 0.65, blue: 0.72).opacity(isHovered ? 0.55 : 0.25),
                        lineWidth: 0.9
                    )
                    .shadow(
                        color: Color(red: 0.92, green: 0.65, blue: 0.72).opacity(isHovered ? 0.35 : 0),
                        radius: isHovered ? 6 : 0
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .help("Support Somnius on Patreon (https://www.patreon.com/cw/infage)")
    }
}
