import SwiftUI
import Combine
#if os(macOS)
import AppKit
#endif

// MARK: - Somnius Command Palette (⌘K Cinema Spotlight)
struct CommandPaletteView: View {
    @ObservedObject var viewModel: ContentViewModel
    @ObservedObject private var watchlistManager = WatchlistManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var paletteEngine = AmbientPaletteEngine.shared
    @ObservedObject private var geminiService = GeminiCatalogService.shared

    var onSelectMedia: (MediaItem) -> Void
    var onPlayMedia: (MediaItem, Int?, Int?) -> Void
    var onNavigateTab: (ContentView.MainNavigationTab) -> Void
    var onDismiss: () -> Void

    @State private var query: String = ""
    @State private var results: [MediaItem] = []
    @State private var isSearching: Bool = false
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var curatedResult: LiveCatalog? = nil
    @State private var curatedError: String? = nil
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    #if os(macOS)
    @State private var keyMonitor: Any? = nil
    #endif

    private struct QuickCommand: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let shortcut: String?
        let tone: SoftTone
        let action: () -> Void
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isVibePrompt: Bool {
        trimmedQuery.lowercased().hasPrefix("/vibe ") || trimmedQuery.lowercased().hasPrefix("vibe:")
    }

    private var quickCommands: [QuickCommand] {
        let base: [QuickCommand] = [
            QuickCommand(
                id: "tonight",
                title: "Tonight's Screening",
                subtitle: "Open the Projectionist Mood Oracle & 35mm Roulette",
                icon: "wand.and.stars",
                shortcut: "2",
                tone: .lavender,
                action: {
                    onNavigateTab(.discover)
                    onDismiss()
                }
            ),
            QuickCommand(
                id: "roulette",
                title: "Surprise Me from Watchlist",
                subtitle: watchlistManager.watchlist.isEmpty
                    ? "Pick a random acclaimed title from live catalogs"
                    : "Deal a random title from your \(watchlistManager.watchlist.count) saved films",
                icon: "dice.fill",
                shortcut: "⌘⇧R",
                tone: .sand,
                action: {
                    let pool = !watchlistManager.watchlist.isEmpty
                        ? watchlistManager.watchlist
                        : (viewModel.topRatedMovies + viewModel.trendingMovies)
                    if let pick = pool.randomElement() {
                        onDismiss()
                        onSelectMedia(pick)
                    }
                }
            ),
            QuickCommand(
                id: "aura",
                title: themeManager.enableAmbientAura ? "Disable Ambient Cinema Aura" : "Enable Ambient Cinema Aura",
                subtitle: "Adaptive atmospheric backdrop color extraction",
                icon: "sparkles",
                shortcut: nil,
                tone: .mist,
                action: {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        themeManager.enableAmbientAura.toggle()
                    }
                }
            ),
            QuickCommand(
                id: "oled",
                title: themeManager.currentTheme == .oled ? "Switch to Somnius Zinc" : "Switch to OLED Obsidian Black",
                subtitle: "Pure #000000 theater contrast mode",
                icon: "moon.fill",
                shortcut: nil,
                tone: .neutral,
                action: {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        themeManager.currentTheme = (themeManager.currentTheme == .oled) ? .current : .oled
                    }
                }
            ),
            QuickCommand(
                id: "refresh",
                title: "Refresh Live Catalogs",
                subtitle: "Sync all Stremio, TMDB & Letterboxd shelves",
                icon: "arrow.clockwise",
                shortcut: nil,
                tone: .sage,
                action: {
                    viewModel.fetchContent()
                    onDismiss()
                }
            ),
            QuickCommand(
                id: "updates",
                title: "Check for Somnius Updates",
                subtitle: "Query GitHub releases & Sparkle feed",
                icon: "arrow.down.circle",
                shortcut: nil,
                tone: .rose,
                action: {
                    onDismiss()
                    AppUpdater.shared.checkForUpdates()
                    Task { await RemoteGatekeeper.shared.checkStatus() }
                }
            )
        ]

        if trimmedQuery.isEmpty || isVibePrompt {
            return base
        }
        let lower = trimmedQuery.lowercased()
        return base.filter {
            $0.title.lowercased().contains(lower) || $0.subtitle.lowercased().contains(lower)
        }
    }

    private let sampleVibes: [(label: String, prompt: String)] = [
        ("Rainy Neo-Noir", "rainy neon-drenched neo-noir thrillers"),
        ("90s Mind-Benders", "cerebral 1990s psychological mystery thrillers"),
        ("Midnight A24", "dreamlike nocturnal A24 arthouse cinema"),
        ("Cozy Autumn Mystery", "warm atmospheric whodunit mysteries")
    ]

    var body: some View {
        ZStack(alignment: .top) {
            // Dim frosted theater backdrop
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            // Floating Obsidian Command Surface
            VStack(spacing: 0) {
                // Search / Command Input Bar
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(paletteEngine.currentPalette.luminousAccent.opacity(0.18))
                            .frame(width: 28, height: 28)
                        Image(systemName: isVibePrompt ? "sparkles" : "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(isVibePrompt ? SoftTone.lavender.color : .white)
                    }

                    TextField("Search films, series, commands, or type /vibe <mood>…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                        .focused($isSearchFocused)
                        .onSubmit {
                            handleSubmit(playImmediately: false)
                        }

                    if isSearching || geminiService.isGenerating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white.opacity(0.75))
                    } else if !query.isEmpty {
                        Button(action: {
                            query = ""
                            results = []
                            curatedResult = nil
                            curatedError = nil
                            selectedIndex = 0
                        }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundColor(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }

                    Text("ESC")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.45))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)

                Divider().background(Color.white.opacity(0.08))

                // Body Content
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // 1. Vibe AI Curation Banner / Result
                        if isVibePrompt {
                            vibePromptBanner
                        }

                        if let curated = curatedResult, !curated.items.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(SoftTone.lavender.color)
                                    Text("CURATED: \(curated.name.uppercased())")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .tracking(1.1)
                                        .foregroundColor(SoftTone.lavender.color)
                                    Spacer()
                                    Text("\(curated.items.count) picks")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(.white.opacity(0.45))
                                }
                                .padding(.horizontal, 16)

                                ForEach(Array(curated.items.prefix(8).enumerated()), id: \.element.id) { idx, item in
                                    mediaResultRow(item: item, isSelected: idx == selectedIndex)
                                }
                            }
                        }

                        // 2. Live Media Search Results
                        if !results.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                sectionLabel("TITLES (\(results.count))")
                                ForEach(Array(results.prefix(10).enumerated()), id: \.element.id) { idx, item in
                                    mediaResultRow(item: item, isSelected: idx == selectedIndex)
                                }
                            }
                        } else if !trimmedQuery.isEmpty && !isSearching && !isVibePrompt && curatedResult == nil {
                            VStack(spacing: 8) {
                                Text("No exact title match for \"\(trimmedQuery)\"")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white.opacity(0.65))
                                Button(action: {
                                    runVibeCuration(prompt: trimmedQuery)
                                }) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "sparkles")
                                        Text("Curate \"\(trimmedQuery)\" with Somnius Cinema Mind")
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(SoftTone.lavender.color)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(SoftTone.lavender.color.opacity(0.14))
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(SoftTone.lavender.color.opacity(0.32), lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                        }

                        // 3. Continue Watching Quick Resume (when query is empty)
                        if trimmedQuery.isEmpty && !watchlistManager.history.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                sectionLabel("RESUME SCREENING")
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(watchlistManager.history.prefix(5)) { hist in
                                            Button(action: {
                                                onDismiss()
                                                onPlayMedia(hist.mediaItem, hist.season, hist.episode)
                                            }) {
                                                HStack(spacing: 10) {
                                                    CachedImage(url: hist.mediaItem.backdropUrl ?? hist.mediaItem.posterUrl, maxPixel: 240)
                                                        .frame(width: 66, height: 38)
                                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(hist.mediaItem.title)
                                                            .font(.system(size: 12, weight: .semibold))
                                                            .foregroundColor(.white)
                                                            .lineLimit(1)
                                                        HStack(spacing: 4) {
                                                            Image(systemName: "play.fill")
                                                                .font(.system(size: 8))
                                                            Text(hist.season != nil && hist.episode != nil ? "S\(hist.season!):E\(hist.episode!)" : "\(Int(hist.progressFraction * 100))%")
                                                                .font(.system(size: 10.5, weight: .medium))
                                                        }
                                                        .foregroundColor(SoftTone.sage.color)
                                                    }
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 7)
                                                .frame(width: 215, alignment: .leading)
                                                .background(Color.white.opacity(0.05))
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }

                        // 4. Instant Mood Vibe Chips (when query is empty)
                        if trimmedQuery.isEmpty && curatedResult == nil {
                            VStack(alignment: .leading, spacing: 8) {
                                sectionLabel("INSTANT VIBE CURATION")
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(sampleVibes, id: \.label) { vibe in
                                            Button(action: {
                                                query = "/vibe \(vibe.prompt)"
                                                runVibeCuration(prompt: vibe.prompt)
                                            }) {
                                                HStack(spacing: 5) {
                                                    Image(systemName: "sparkles")
                                                        .font(.system(size: 10))
                                                        .foregroundColor(SoftTone.lavender.color)
                                                    Text(vibe.label)
                                                        .font(.system(size: 11.5, weight: .medium))
                                                        .foregroundColor(.white.opacity(0.88))
                                                }
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(SoftTone.lavender.color.opacity(0.10))
                                                .clipShape(Capsule())
                                                .overlay(Capsule().stroke(SoftTone.lavender.color.opacity(0.24), lineWidth: 0.8))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }

                        // 5. Quick Actions
                        if !quickCommands.isEmpty && results.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                sectionLabel("CINEMA COMMANDS")
                                ForEach(Array(quickCommands.enumerated()), id: \.element.id) { idx, cmd in
                                    let isRowSelected = curatedResult == nil && idx == selectedIndex
                                    Button(action: cmd.action) {
                                        HStack(spacing: 12) {
                                            Image(systemName: cmd.icon)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(cmd.tone.color)
                                                .frame(width: 30, height: 30)
                                                .background(cmd.tone.color.opacity(0.14))
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(cmd.title)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundColor(.white)
                                                Text(cmd.subtitle)
                                                    .font(.system(size: 11))
                                                    .foregroundColor(.white.opacity(0.5))
                                                    .lineLimit(1)
                                            }

                                            Spacer()

                                            if let sc = cmd.shortcut {
                                                Text(sc)
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    .foregroundColor(.white.opacity(0.5))
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(Color.white.opacity(0.07))
                                                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(isRowSelected ? Color.white.opacity(0.09) : Color.clear)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 8)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 14)
                }
                .frame(maxHeight: 460)

                Divider().background(Color.white.opacity(0.08))

                // Footer Key Hints
                HStack(spacing: 16) {
                    keyHint(keys: "↑↓", label: "Navigate")
                    keyHint(keys: "⏎", label: results.isEmpty ? "Run" : "Open Details")
                    if !results.isEmpty || curatedResult != nil {
                        keyHint(keys: "⌘⏎", label: "Play Now")
                    }
                    Spacer()
                    Text("Somnius Spotlight")
                        .font(.custom("Baskerville", size: 12))
                        .foregroundColor(.white.opacity(0.45))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.02))
            }
            .frame(width: 660)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(red: 0.09, green: 0.09, blue: 0.11).opacity(0.96))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.24),
                                        paletteEngine.currentPalette.luminousAccent.opacity(0.20),
                                        Color.white.opacity(0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: Color.black.opacity(0.75), radius: 42, x: 0, y: 20)
            )
            .padding(.top, 92)
        }
        .onAppear {
            isSearchFocused = true
            installKeyMonitor()
        }
        .onDisappear {
            searchTask?.cancel()
            removeKeyMonitor()
        }
        .onChange(of: query) { newValue in
            selectedIndex = 0
            scheduleSearch(for: newValue)
        }
    }

    private var vibePromptBanner: some View {
        let promptBody = trimmedQuery
            .replacingOccurrences(of: "/vibe ", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "vibe:", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(SoftTone.lavender.color)

            VStack(alignment: .leading, spacing: 2) {
                Text(geminiService.isGenerating ? (geminiService.statusMessage ?? "Curating your vibe…") : "Somnius Vibe Curation")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                Text(curatedError ?? (promptBody.isEmpty ? "Describe any mood, era, or cinema feeling and press Return" : "Press Return to curate: \"\(promptBody)\""))
                    .font(.system(size: 11))
                    .foregroundColor(curatedError != nil ? SoftTone.rose.color : .white.opacity(0.55))
            }

            Spacer()

            if !promptBody.isEmpty && !geminiService.isGenerating {
                Button("Curate") {
                    runVibeCuration(prompt: promptBody)
                }
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(SoftTone.lavender.color)
                .clipShape(Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(SoftTone.lavender.color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SoftTone.lavender.color.opacity(0.28), lineWidth: 0.8))
        .padding(.horizontal, 16)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(1.2)
            .foregroundColor(.white.opacity(0.42))
            .padding(.horizontal, 16)
    }

    private func keyHint(keys: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.75))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.48))
        }
    }

    private func mediaResultRow(item: MediaItem, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            UniversalPosterImage(item: item, maxPixel: 180)
                .frame(width: 36, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(item.type == .series ? "Series" : "Film")
                        .foregroundColor(SoftTone.mist.color)
                    if let yr = item.releaseYear {
                        Text("·").foregroundColor(.white.opacity(0.3))
                        Text(String(yr))
                    }
                    if let r = item.rating, r > 0 {
                        Text("·").foregroundColor(.white.opacity(0.3))
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill").font(.system(size: 8))
                            Text(String(format: "%.1f", r))
                        }
                        .foregroundColor(SoftTone.sand.color)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.55))
            }

            Spacer()

            Button(action: {
                onDismiss()
                onPlayMedia(item, nil, nil)
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("Play")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(isSelected ? 0.96 : 0.80))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isSelected ? Color.white.opacity(0.10) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            onDismiss()
            onSelectMedia(item)
        }
        .padding(.horizontal, 8)
    }

    private func scheduleSearch(for raw: String) {
        searchTask?.cancel()
        curatedError = nil
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if q.isEmpty {
            results = []
            curatedResult = nil
            isSearching = false
            return
        }

        if isVibePrompt {
            results = []
            isSearching = false
            return
        }

        curatedResult = nil
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled else { return }
            do {
                let found = try await LiveCatalogService.shared.searchLive(query: q)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.results = found
                    self.isSearching = false
                    self.selectedIndex = 0
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.isSearching = false
                }
            }
        }
    }

    private func runVibeCuration(prompt: String) {
        curatedError = nil
        Task {
            do {
                let catalog = try await geminiService.curateCatalog(from: prompt)
                await MainActor.run {
                    self.curatedResult = catalog
                    self.selectedIndex = 0
                }
            } catch {
                await MainActor.run {
                    self.curatedError = error.localizedDescription
                }
            }
        }
    }

    private func handleSubmit(playImmediately: Bool) {
        if isVibePrompt {
            let promptBody = trimmedQuery
                .replacingOccurrences(of: "/vibe ", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "vibe:", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let curated = curatedResult, !curated.items.isEmpty, selectedIndex < min(8, curated.items.count) {
                let item = curated.items[selectedIndex]
                onDismiss()
                if playImmediately { onPlayMedia(item, nil, nil) } else { onSelectMedia(item) }
                return
            }
            if !promptBody.isEmpty {
                runVibeCuration(prompt: promptBody)
            }
            return
        }

        if !results.isEmpty {
            let clamped = min(selectedIndex, min(10, results.count) - 1)
            let item = results[max(0, clamped)]
            onDismiss()
            if playImmediately {
                onPlayMedia(item, nil, nil)
            } else {
                onSelectMedia(item)
            }
            return
        }

        if !quickCommands.isEmpty {
            let clamped = min(selectedIndex, quickCommands.count - 1)
            quickCommands[max(0, clamped)].action()
        }
    }

    private var activeRowCount: Int {
        if let curated = curatedResult, !curated.items.isEmpty {
            return min(8, curated.items.count)
        }
        if !results.isEmpty {
            return min(10, results.count)
        }
        return quickCommands.count
    }

    private func installKeyMonitor() {
        #if os(macOS)
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape
                onDismiss()
                return nil
            }
            if event.keyCode == 125 { // Down Arrow
                let count = activeRowCount
                if count > 0 {
                    selectedIndex = (selectedIndex + 1) % count
                }
                return nil
            }
            if event.keyCode == 126 { // Up Arrow
                let count = activeRowCount
                if count > 0 {
                    selectedIndex = (selectedIndex - 1 + count) % count
                }
                return nil
            }
            if event.keyCode == 36 && event.modifierFlags.contains(.command) { // Cmd+Return -> Instant Play
                handleSubmit(playImmediately: true)
                return nil
            }
            return event
        }
        #endif
    }

    private func removeKeyMonitor() {
        #if os(macOS)
        if let km = keyMonitor {
            NSEvent.removeMonitor(km)
            keyMonitor = nil
        }
        #endif
    }
}
