import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Full-Window Somnius Profile & Setup Page (Matches Global Editorial Cinema GUI)
struct AccountSetupView: View {
    var onComplete: () -> Void
    var onDismiss: (() -> Void)? = nil

    @ObservedObject private var accountManager = AccountManager.shared
    @ObservedObject private var addonManager = StremioAddonManager.shared
    @ObservedObject private var bandwidthEngine = BandwidthEngine.shared
    @ObservedObject private var adManager = AdPlacementManager.shared
    @ObservedObject private var letterboxdEngine = LetterboxdImportEngine.shared

    @State private var isCreatingNewProfile: Bool = false
    @State private var isManagingProfiles: Bool = false
    @State private var step: Int = 1 // 1: Identity, 2: Engine & Speed, 3: External Add-ons

    // Step 1: Identity & Taste
    @State private var profileName: String = ""
    @State private var selectedIcon: String = "moon.stars.fill"
    @State private var selectedColor: String = "purple"
    @State private var preferredQuality: String = "4k"
    @State private var preferredLanguage: String = "en"
    @State private var letterboxdUsernameInput: String = LetterboxdImportEngine.shared.profile?.username ?? ""

    // Step 2: Engine & Bandwidth
    @State private var isDebridMode: Bool = false
    @State private var debridApiKeyInput: String = ""
    @State private var isVerifyingDebrid: Bool = false
    @State private var debridStatusMessage: String? = nil
    @State private var autoPlayPreferHDR: Bool = Config.autoPlayPreferHDR
    @State private var autoPlayPreferDolbyVision: Bool = Config.autoPlayPreferDolbyVision
    @State private var autoPlayPreferSurround: Bool = Config.autoPlayPreferSurround
    @State private var autoPlayCachedOnly: Bool = Config.autoPlayCachedOnly

    // Step 3: External Add-ons
    @State private var batchAddonInput: String = ""
    @State private var addonStatusMessage: String? = nil
    @State private var addonStatusIsError: Bool = false
    @State private var isInstallingPack: Bool = false
    @State private var installingTemplateID: String? = nil
    @State private var showCustomManifestInput: Bool = false

    private var hasActiveInstalledAddon: Bool {
        addonManager.installedAddons.contains(where: { $0.isEnabled })
    }

    private var isShowingCreationFlow: Bool {
        isCreatingNewProfile || accountManager.accounts.isEmpty
    }

    private func matchingInstalledAddon(for template: CommunityAddonTemplate) -> InstalledAddon? {
        let templateHost = URL(string: template.manifestUrl)?.host?.lowercased()
        return addonManager.installedAddons.first { addon in
            if addon.id == template.id || addon.manifestUrl == template.manifestUrl {
                return true
            }
            if let tHost = templateHost,
               let aHost = URL(string: addon.manifestUrl)?.host?.lowercased(),
               !tHost.isEmpty, aHost == tHost {
                return true
            }
            return addon.name.lowercased() == template.name.lowercased()
        }
    }

    #if os(macOS)
    @State private var escMonitor: Any? = nil
    #endif

    private var effectiveProfileName: String {
        let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let macFirst = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return macFirst.isEmpty ? "Somnius" : macFirst
    }

    var body: some View {
        ZStack {
            // Exact Global Somnius Atmosphere Backdrop (seamless with main app)
            AmbientCinemaBackdrop()

            // Subtle dark scrim so the full-window page sits clearly above everything
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Bar matching Somnius Global Header
                topCinemaBar

                if !isCreatingNewProfile && !accountManager.accounts.isEmpty {
                    profileSelectionPage
                        .transition(.opacity)
                } else {
                    profileCreationPage
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .onAppear {
            if profileName.isEmpty {
                let macFirst = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
                if !macFirst.isEmpty { profileName = macFirst }
            }
            installEscMonitor()
            Task {
                await adManager.maybeShowAd(for: .setupScreen)
            }
        }
        .onDisappear {
            removeEscMonitor()
        }
    }

    // MARK: - Top Header Bar (Mirrors Main Somnius Shell)
    private var topCinemaBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 11) {
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [Color.white, Color(white: 0.84)]),
                            center: .center,
                            startRadius: 2,
                            endRadius: 10
                        )
                    )
                    .frame(width: 19, height: 19)
                    .shadow(color: Color.white.opacity(0.5), radius: 6)

                Text("Somnius")
                    .font(.custom("Baskerville", size: 24))
                    .foregroundColor(.white)
                    .tracking(0.6)
            }

            if isCreatingNewProfile && !accountManager.accounts.isEmpty {
                Text("·")
                    .foregroundColor(.white.opacity(0.3))
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isCreatingNewProfile = false
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("All Profiles")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if isShowingCreationFlow {
                // Minimalist 3-Step Hairline Indicator
                HStack(spacing: 14) {
                    stepIndicator(num: 1, title: "Identity")
                    Rectangle().fill(Color.white.opacity(0.14)).frame(width: 16, height: 1)
                    stepIndicator(num: 2, title: "Engine")
                    Rectangle().fill(Color.white.opacity(0.14)).frame(width: 16, height: 1)
                    stepIndicator(num: 3, title: "Add-ons")
                }
                Spacer()
            }

            if let onDismiss = onDismiss, accountManager.activeAccount != nil {
                Button(action: onDismiss) {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("Close")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.75))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            } else if isShowingCreationFlow && hasActiveInstalledAddon {
                Button("Skip") {
                    finalizeAccountCreation()
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(0.5))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 34)
        .padding(.top, 30)
        .padding(.bottom, 16)
    }

    // MARK: - Full-Page Profile Selector ("Who's Watching?")
    private var profileSelectionPage: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 38) {
                VStack(spacing: 10) {
                    Text("PROFILES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(2.2)
                        .foregroundColor(.white.opacity(0.45))

                    Text("Who's Watching?")
                        .font(.custom("Baskerville", size: 42))
                        .foregroundColor(.white)

                    Text("Select a profile to load its personal watchlist, cinema DNA, and cloud engine.")
                        .font(.system(size: 13.5))
                        .foregroundColor(.white.opacity(0.5))
                }

                // Centered Glass Monolith Profile Cards
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(accountManager.accounts) { account in
                            SomniusProfileCard(
                                account: account,
                                isActive: accountManager.activeAccount?.id == account.id,
                                isManaging: isManagingProfiles,
                                canDelete: accountManager.accounts.count > 1,
                                onSelect: {
                                    onComplete()
                                    accountManager.switchAccountWithTransition(account)
                                },
                                onDelete: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        accountManager.deleteAccount(id: account.id)
                                    }
                                }
                            )
                        }

                        // Matching Glass "New Profile" Card
                        NewProfileGlassCard {
                            resetForm()
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isCreatingNewProfile = true
                            }
                        }
                    }
                    .padding(.horizontal, 48)
                    .padding(.vertical, 14)
                }
                .frame(maxWidth: 980, maxHeight: 230)

                // Quiet Footer Actions
                HStack(spacing: 20) {
                    if accountManager.accounts.count > 1 {
                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isManagingProfiles.toggle()
                            }
                        }) {
                            Text(isManagingProfiles ? "Done" : "Manage Profiles")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(isManagingProfiles ? .white : .white.opacity(0.55))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(isManagingProfiles ? 0.14 : 0.05))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    }

                    Button(action: {
                        _ = accountManager.createAccount(
                            username: "Guest",
                            avatarIcon: "person.fill",
                            avatarColor: "slate",
                            setupMode: "classic",
                            debridApiKey: nil,
                            isGuest: true
                        )
                        onComplete()
                    }) {
                        Text("Continue as Guest")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.5))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.04))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()
            Spacer()
        }
    }

    // MARK: - Editorial Minimalist 3-Step Creation Page
    private var profileCreationPage: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 28) {
                    if step == 1 {
                        step1EditorialIdentity
                    } else if step == 2 {
                        step2EditorialEngine
                    } else {
                        step3EditorialAddons
                    }
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 28)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }

            // Clean Bottom Navigation Dock
            HStack {
                if step > 1 {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.22)) { step -= 1 }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                            Text("Back")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if step < 3 {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.22)) { step += 1 }
                    }) {
                        HStack(spacing: 7) {
                            Text("Continue")
                            Image(systemName: "arrow.right").font(.system(size: 11.5, weight: .bold))
                        }
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 11)
                        .background(Color.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .shiningRise(tint: .white, isWhitePlay: true)
                } else {
                    if !hasActiveInstalledAddon {
                        Text("Install at least one add-on to continue")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(SoftTone.sand.color.opacity(0.85))
                            .padding(.trailing, 8)
                    }

                    Button(action: finalizeAccountCreation) {
                        HStack(spacing: 7) {
                            Text("Enter Somnius")
                            Image(systemName: "arrow.right").font(.system(size: 11.5, weight: .bold))
                        }
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(hasActiveInstalledAddon ? .black : .white.opacity(0.4))
                        .padding(.horizontal, 30)
                        .padding(.vertical, 11)
                        .background(hasActiveInstalledAddon ? Color.white : Color.white.opacity(0.10))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasActiveInstalledAddon)
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 28)
            .padding(.vertical, 18)

            if let ad = adManager.activeSetupAd, adManager.isAdsEnabled {
                AdBannerCardView(ad: ad, placement: .setupScreen) {
                    adManager.dismissAd(for: .setupScreen)
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 28)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: - Step 1: Identity & Viewing Taste
    private var step1EditorialIdentity: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                Text("STEP 01 · IDENTITY")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.8)
                    .foregroundColor(SoftTone.sand.color)
                Text("Create Your Profile")
                    .font(.custom("Baskerville", size: 34))
                    .foregroundColor(.white)
                Text("Your watchlist, watch history, and display preferences stay private to this profile.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))
            }

            // Minimalist Medallion + Name Input Row
            HStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(AccountManager.colorForName(selectedColor).opacity(0.16))
                        .frame(width: 72, height: 72)
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        .frame(width: 72, height: 72)
                    Image(systemName: selectedIcon)
                        .font(.system(size: 28, weight: .medium))
                        .foregroundColor(.white.opacity(0.92))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("NAME")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.42))

                    TextField("Your name", text: $profileName)
                        .textFieldStyle(.plain)
                        .font(.custom("Baskerville", size: 22))
                        .foregroundColor(.white)
                        .padding(.bottom, 6)
                        .overlay(
                            VStack {
                                Spacer()
                                Rectangle().fill(Color.white.opacity(0.16)).frame(height: 1)
                            }
                        )
                        .onSubmit {
                            withAnimation { step = 2 }
                        }
                }
            }
            .padding(22)
            .background(Color.white.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))

            // Icon & Muted Tone Selection
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("EMBLEM")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.42))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AccountManager.availableAvatarIcons, id: \.self) { icon in
                                Button(action: { selectedIcon = icon }) {
                                    Image(systemName: icon)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundColor(selectedIcon == icon ? .black : .white.opacity(0.65))
                                        .frame(width: 36, height: 36)
                                        .background(selectedIcon == icon ? Color.white : Color.white.opacity(0.05))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Divider().background(Color.white.opacity(0.07))

                HStack {
                    Text("SUBTLE TINT")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.42))
                    Spacer()
                    HStack(spacing: 10) {
                        ForEach(AccountManager.availableAvatarColors, id: \.self) { colorName in
                            Button(action: { selectedColor = colorName }) {
                                Circle()
                                    .fill(AccountManager.colorForName(colorName).opacity(0.75))
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Circle().stroke(Color.white, lineWidth: selectedColor == colorName ? 2 : 0)
                                            .padding(-3)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
            .background(Color.white.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))

            // Quality & Subtitles (Clean Single Card)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("TARGET QUALITY")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.42))
                    Spacer()
                    HStack(spacing: 6) {
                        editorialPill("4K UHD", isSelected: preferredQuality == "4k") { preferredQuality = "4k" }
                        editorialPill("1080p", isSelected: preferredQuality == "1080p") { preferredQuality = "1080p" }
                        editorialPill("720p", isSelected: preferredQuality == "720p") { preferredQuality = "720p" }
                    }
                }

                Divider().background(Color.white.opacity(0.07))

                HStack {
                    Text("SUBTITLES")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.42))
                    Spacer()
                    HStack(spacing: 6) {
                        editorialPill("English", isSelected: preferredLanguage == "en") { preferredLanguage = "en" }
                        editorialPill("Turkish", isSelected: preferredLanguage == "tr") { preferredLanguage = "tr" }
                        editorialPill("French", isSelected: preferredLanguage == "fr") { preferredLanguage = "fr" }
                        editorialPill("German", isSelected: preferredLanguage == "de") { preferredLanguage = "de" }
                        editorialPill("Spanish", isSelected: preferredLanguage == "es") { preferredLanguage = "es" }
                    }
                }
            }
            .padding(20)
            .background(Color.white.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))

            // Letterboxd Personalization Card (Optional — Auto-Updates Every Launch!)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HStack(spacing: 3.5) {
                        Circle().fill(Color(red: 1.0, green: 0.50, blue: 0.0)).frame(width: 7, height: 7)
                        Circle().fill(Color(red: 0.0, green: 0.88, blue: 0.33)).frame(width: 7, height: 7)
                        Circle().fill(Color(red: 0.25, green: 0.74, blue: 0.96)).frame(width: 7, height: 7)
                    }
                    Text("PERSONALIZE WITH LETTERBOXD")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.55))
                    Text("OPTIONAL")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.35))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Capsule())
                    Spacer()
                    if let lb = letterboxdEngine.profile {
                        Text(lb.username != nil ? "✓ @\(lb.username!) (\(lb.totalLogged))" : "✓ \(lb.totalLogged) films")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(SoftTone.sage.color)
                    }
                }

                Text("Enter your Letterboxd username to calibrate your Cinema DNA and top 3 live personalized lists automatically on every launch.")
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.48))

                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Text("letterboxd.com/")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.white.opacity(0.38))
                        TextField("username", text: $letterboxdUsernameInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.white)
                            .onSubmit {
                                Task { await letterboxdEngine.syncUsername(letterboxdUsernameInput) }
                            }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8.5)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.8))

                    Button(action: {
                        Task { await letterboxdEngine.syncUsername(letterboxdUsernameInput) }
                    }) {
                        HStack(spacing: 5) {
                            if letterboxdEngine.isImporting { ProgressView().controlSize(.mini).tint(.black) }
                            Text(letterboxdEngine.profile?.username != nil ? "Synced" : "Connect")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8.5)
                        .background(letterboxdUsernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.white.opacity(0.25) : Color.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(letterboxdEngine.isImporting || letterboxdUsernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button(action: {
                        letterboxdEngine.presentFileImporterAndImport()
                    }) {
                        Text(".zip / .csv")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8.5)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .disabled(letterboxdEngine.isImporting)
                    .help("Optional: import full Letterboxd export .zip or .csv")
                }

                if let lb = letterboxdEngine.profile, lb.needsOneTimeFullArchiveBackfill, let total = lb.remoteReportedTotalFilms {
                    HStack(spacing: 8) {
                        Text("Detected \(total) films — export your 1-time .zip to load all \(total) stars & logs:")
                            .font(.system(size: 10.5))
                            .foregroundColor(SoftTone.sand.color)
                        Spacer()
                        Button("Export ↗") {
                            NSWorkspace.shared.open(LetterboxdImportEngine.officialExportURL)
                        }
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(SoftTone.sand.color)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(9)
                    .background(SoftTone.sand.color.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }

                if let msg = letterboxdEngine.statusMessage {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundColor(letterboxdEngine.statusIsError ? SoftTone.rose.color : SoftTone.sage.color)
                }
            }
            .padding(20)
            .background(Color.white.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(letterboxdEngine.isConnected ? SoftTone.sage.color.opacity(0.32) : Color.white.opacity(0.09), lineWidth: 1))
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                LetterboxdImportEngine.extractDroppedFileURLs(from: providers) { urls in
                    guard !urls.isEmpty else { return }
                    Task {
                        await letterboxdEngine.importFromFileURLs(urls)
                        if let syncedUser = letterboxdEngine.profile?.username, !syncedUser.isEmpty {
                            letterboxdUsernameInput = syncedUser
                        }
                    }
                }
                return true
            }
        }
    }

    // MARK: - Step 2: Delivery Engine & Rust Bandwidth Profile
    private var step2EditorialEngine: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("STEP 02 · ENGINE & SPEED")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.8)
                    .foregroundColor(SoftTone.mist.color)
                Text("Delivery & Connection")
                    .font(.custom("Baskerville", size: 34))
                    .foregroundColor(.white)
                Text("Somnius's native Rust engine adapts stream ranking and buffering to your real internet speed.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))
            }

            // Minimal Monochrome Engine Cards
            HStack(spacing: 14) {
                editorialEngineCard(
                    title: "Classic",
                    subtitle: "Direct & P2P swarm playback with zero accounts",
                    isSelected: !isDebridMode
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) { isDebridMode = false }
                }

                editorialEngineCard(
                    title: "Real-Debrid Cloud",
                    subtitle: "Cached HTTP CDN delivery for instant 4K HDR",
                    isSelected: isDebridMode
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) { isDebridMode = true }
                }
            }

            if isDebridMode {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("API TOKEN")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.4)
                            .foregroundColor(.white.opacity(0.45))
                        Spacer()
                        Button("Find Token ↗") {
                            NSWorkspace.shared.open(Config.realDebridApiTokenUrl)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(SoftTone.mist.color)
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        SecureField("Paste Real-Debrid API key…", text: $debridApiKeyInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.8))

                        Button(action: verifyAndApplyDebridKey) {
                            HStack(spacing: 5) {
                                if isVerifyingDebrid { ProgressView().controlSize(.mini).tint(.black) }
                                Text("Verify")
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(debridApiKeyInput.isEmpty ? Color.white.opacity(0.25) : Color.white)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(debridApiKeyInput.isEmpty || isVerifyingDebrid)
                    }

                    if let msg = debridStatusMessage {
                        Text(msg)
                            .font(.system(size: 11.5))
                            .foregroundColor(msg.contains("✓") ? SoftTone.sage.color : SoftTone.sand.color)
                    }
                }
                .padding(18)
                .background(Color.white.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 1))
            }

            // Rust Bandwidth Orientation Bar
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CONNECTION SPEED")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.4)
                            .foregroundColor(.white.opacity(0.45))
                        Text("Orients stream bitrates and libmpv buffer size automatically")
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.48))
                    }
                    Spacer()
                    Button(action: {
                        Task { await bandwidthEngine.measureBandwidth() }
                    }) {
                        HStack(spacing: 5) {
                            if bandwidthEngine.isMeasuring {
                                ProgressView().controlSize(.mini)
                            }
                            Text(bandwidthEngine.isMeasuring ? "Testing…" : "Auto-Detect")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    ForEach([15.0, 24.0, 50.0, 100.0, 250.0], id: \.self) { mbps in
                        let sel = Int(bandwidthEngine.configuredBandwidthMbps.rounded()) == Int(mbps)
                        editorialPill(mbps >= 250 ? "250+" : "\(Int(mbps)) Mbps", isSelected: sel) {
                            bandwidthEngine.autoDetectBandwidth = false
                            bandwidthEngine.configuredBandwidthMbps = mbps
                        }
                    }
                    Spacer()
                    Text("\(Int(bandwidthEngine.effectiveBandwidthMbps)) Mbps")
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                        .foregroundColor(SoftTone.sage.color)
                }

                Divider().background(Color.white.opacity(0.07))

                HStack(spacing: 18) {
                    Toggle("Dolby Vision", isOn: $autoPlayPreferDolbyVision).toggleStyle(.switch)
                    Toggle("HDR10+", isOn: $autoPlayPreferHDR).toggleStyle(.switch)
                    Toggle("Surround", isOn: $autoPlayPreferSurround).toggleStyle(.switch)
                }
                .font(.system(size: 12))
            }
            .padding(20)
            .background(Color.white.opacity(0.035))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
        }
    }

    // MARK: - Step 3: External Add-ons Hub (Required before entering Somnius; none shown active until installed)
    private var step3EditorialAddons: some View {
        let installedCount = addonManager.installedAddons.filter { $0.isEnabled }.count
        let matchedTemplateAddonIDs = Set(addonManager.communityTemplates.compactMap { matchingInstalledAddon(for: $0)?.id })
        let customAddons = addonManager.installedAddons.filter { !matchedTemplateAddonIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("STEP 03 · ADD-ONS (REQUIRED)")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.8)
                    .foregroundColor(SoftTone.lavender.color)
                Text("Install Add-ons")
                    .font(.custom("Baskerville", size: 34))
                    .foregroundColor(.white)
                Text("Somnius bundles no media providers. Install the community add-ons below — or paste your own Stremio v3 manifest URL — before continuing.")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))
            }

            // Primary 1-Click Community Add-ons Bar
            HStack(spacing: 12) {
                Button(action: {
                    Task {
                        isInstallingPack = true
                        addonStatusMessage = nil
                        await addonManager.installCommunityStreamingPack(debridKey: isDebridMode ? debridApiKeyInput : nil)
                        await addonManager.checkAllAddonHealth()
                        isInstallingPack = false
                        addonStatusIsError = false
                        addonStatusMessage = "Installed \(addonManager.installedAddons.count) community add-ons."
                    }
                }) {
                    HStack(spacing: 8) {
                        if isInstallingPack {
                            ProgressView().controlSize(.small).tint(.black)
                            Text("Installing Community Add-ons…")
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(installedCount == 0 ? "Install Community Add-ons" : "Reinstall All Community Add-ons")
                        }
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.white)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isInstallingPack || addonManager.isInstalling)

                Spacer()

                if installedCount > 0 {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(SoftTone.sage.color)
                            .frame(width: 6, height: 6)
                        Text("\(installedCount) Active")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(SoftTone.sage.color)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(SoftTone.sage.color.opacity(0.12))
                    .clipShape(Capsule())

                    Button("Ping Health") {
                        Task { await addonManager.checkAllAddonHealth() }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.65))
                    .buttonStyle(.plain)
                } else {
                    Text("None Installed Yet")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.4))
                }
            }

            if let msg = addonStatusMessage {
                Text(msg)
                    .font(.system(size: 11.5))
                    .foregroundColor(addonStatusIsError ? SoftTone.rose.color : SoftTone.sage.color)
            }

            // Individual Community Add-ons List (Clearly Inactive until actually installed!)
            VStack(alignment: .leading, spacing: 8) {
                Text("COMMUNITY ADD-ONS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.4)
                    .foregroundColor(.white.opacity(0.42))

                ForEach(addonManager.communityTemplates) { template in
                    let installedAddon = matchingInstalledAddon(for: template)
                    let isInstalled = installedAddon != nil
                    let isEnabled = installedAddon?.isEnabled ?? false
                    let isInstallingThis = installingTemplateID == template.id

                    HStack(spacing: 14) {
                        Circle()
                            .fill(isEnabled ? SoftTone.sage.color : Color.white.opacity(0.16))
                            .frame(width: 7, height: 7)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(template.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(isInstalled ? .white : .white.opacity(0.75))

                                if let addon = installedAddon, let h = addonManager.addonHealth[addon.id] {
                                    healthBadge(h)
                                } else if !isInstalled {
                                    Text("Not Installed")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundColor(.white.opacity(0.35))
                                }
                            }
                            Text(template.description)
                                .font(.system(size: 11.5))
                                .foregroundColor(.white.opacity(0.45))
                                .lineLimit(1)
                        }

                        Spacer()

                        if let addon = installedAddon {
                            Toggle("", isOn: Binding(
                                get: { addon.isEnabled },
                                set: { _ in addonManager.toggleAddon(id: addon.id) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .scaleEffect(0.8)

                            Button(action: { addonManager.removeAddon(id: addon.id) }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundColor(.white.opacity(0.5))
                                    .frame(width: 24, height: 24)
                                    .background(Color.white.opacity(0.06))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button(action: {
                                installSingleTemplate(template)
                            }) {
                                HStack(spacing: 5) {
                                    if isInstallingThis {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text(isInstallingThis ? "Installing…" : "Install")
                                }
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.9))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .disabled(isInstallingThis || isInstallingPack)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(isEnabled ? 0.055 : 0.025))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isEnabled ? SoftTone.sage.color.opacity(0.28) : Color.white.opacity(0.07), lineWidth: 1)
                    )
                }
            }

            // Custom Installed Add-ons (if user pasted custom manifest URLs)
            if !customAddons.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("CUSTOM ADD-ONS (\(customAddons.count))")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.42))

                    ForEach(customAddons) { addon in
                        HStack(spacing: 12) {
                            Circle()
                                .fill(addon.isEnabled ? SoftTone.sage.color : Color.white.opacity(0.16))
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(addon.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(.white)
                                    if let h = addonManager.addonHealth[addon.id] {
                                        healthBadge(h)
                                    }
                                }
                                Text(addon.manifestUrl)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.35))
                                    .lineLimit(1)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { addon.isEnabled },
                                set: { _ in addonManager.toggleAddon(id: addon.id) }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .scaleEffect(0.8)

                            Button(action: { addonManager.removeAddon(id: addon.id) }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundColor(.white.opacity(0.5))
                                    .frame(width: 24, height: 24)
                                    .background(Color.white.opacity(0.06))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }

            // Collapsible Custom Manifest URL / Batch Paste
            VStack(alignment: .leading, spacing: 10) {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showCustomManifestInput.toggle()
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: showCustomManifestInput ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white.opacity(0.5))
                        Text("Add Custom Manifest URL or JSON Bundle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                    }
                }
                .buttonStyle(.plain)

                if showCustomManifestInput {
                    VStack(alignment: .leading, spacing: 10) {
                        TextEditor(text: $batchAddonInput)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.white)
                            .frame(height: 68)
                            .padding(8)
                            .background(Color.black.opacity(0.35))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.8))

                        HStack(spacing: 10) {
                            Button(action: runBatchAddonInstall) {
                                HStack(spacing: 6) {
                                    if addonManager.isInstalling { ProgressView().controlSize(.mini).tint(.black) }
                                    Text(addonManager.isInstalling ? "Installing…" : "Install URL(s)")
                                }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(batchAddonInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.white.opacity(0.25) : Color.white)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(addonManager.isInstalling || batchAddonInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button("Paste Clipboard") {
                                if let clip = NSPasteboard.general.string(forType: .string) {
                                    batchAddonInput = clip
                                }
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
            .background(Color.white.opacity(0.025))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.07), lineWidth: 1))
        }
    }

    private func installSingleTemplate(_ template: CommunityAddonTemplate) {
        installingTemplateID = template.id
        addonStatusMessage = nil
        Task {
            var targetURL = template.manifestUrl
            let cleanDebrid = isDebridMode ? debridApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if !cleanDebrid.isEmpty && template.isDebridConfigurable && template.id == "torrentio" {
                targetURL = "https://torrentio.strem.fun/realdebrid=\(cleanDebrid)|sort=qualitysize/manifest.json"
            }
            do {
                _ = try await addonManager.installAddon(rawUrl: targetURL)
                addonStatusIsError = false
                addonStatusMessage = "Installed \(template.name)."
            } catch {
                addonStatusIsError = true
                addonStatusMessage = "Could not install \(template.name): \(error.localizedDescription)"
            }
            installingTemplateID = nil
        }
    }

    // MARK: - Editorial Helper Views
    private func stepIndicator(num: Int, title: String) -> some View {
        Button(action: {
            if num <= step {
                withAnimation(.easeInOut(duration: 0.2)) { step = num }
            }
        }) {
            HStack(spacing: 6) {
                Text("0\(num)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(step == num ? .white : .white.opacity(0.35))
                Text(title)
                    .font(.system(size: 12, weight: step == num ? .semibold : .regular))
                    .foregroundColor(step >= num ? .white : .white.opacity(0.38))
            }
        }
        .buttonStyle(.plain)
    }

    private func editorialPill(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                .foregroundColor(isSelected ? .black : .white.opacity(0.7))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.white : Color.white.opacity(0.06))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func editorialEngineCard(title: String, subtitle: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Circle()
                        .fill(isSelected ? Color.white : Color.clear)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(.white.opacity(0.5))
                    .multilineTextAlignment(.leading)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.white.opacity(0.09) : Color.white.opacity(0.03))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? Color.white.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func healthBadge(_ health: AddonHealthStatus) -> some View {
        switch health {
        case .checking:
            ProgressView().controlSize(.mini).scaleEffect(0.6)
        case .online(let ms):
            Text("\(ms)ms")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(SoftTone.sage.color)
        case .offline(let reason):
            Text(reason)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(SoftTone.rose.color)
        }
    }

    // MARK: - Actions & Esc Key Handling
    private func installEscMonitor() {
        #if os(macOS)
        removeEscMonitor()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, let dismiss = onDismiss, accountManager.activeAccount != nil {
                dismiss()
                return nil
            }
            return event
        }
        #endif
    }

    private func removeEscMonitor() {
        #if os(macOS)
        if let m = escMonitor {
            NSEvent.removeMonitor(m)
            escMonitor = nil
        }
        #endif
    }

    private func runBatchAddonInstall() {
        let raw = batchAddonInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        addonStatusMessage = nil
        Task {
            let result = await addonManager.importAddonsBundle(rawInput: raw)
            if !result.installed.isEmpty {
                batchAddonInput = ""
                addonStatusIsError = !result.failed.isEmpty
                addonStatusMessage = "Installed \(result.installed.count) add-on(s)."
            } else if let firstFail = result.failed.first {
                addonStatusIsError = true
                addonStatusMessage = firstFail.reason
            }
        }
    }

    private func verifyAndApplyDebridKey() {
        let clean = debridApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isVerifyingDebrid = true
        debridStatusMessage = nil

        Task {
            Config.realDebridApiKey = clean
            do {
                let user = try await RealDebridService().fetchUser()
                isVerifyingDebrid = false
                debridStatusMessage = "✓ Connected as \(user.username) (\(user.type.capitalized))"
                if !addonManager.installedAddons.isEmpty {
                    await addonManager.updateDebridForInstalledAddons(debridKey: clean)
                }
            } catch {
                isVerifyingDebrid = false
                debridStatusMessage = "Could not verify: \(error.localizedDescription)"
            }
        }
    }

    private func finalizeAccountCreation() {
        let cleanDebrid = isDebridMode ? debridApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        Config.autoPlayPreferredQuality = preferredQuality
        Config.autoPlayPreferHDR = autoPlayPreferHDR
        Config.autoPlayPreferDolbyVision = autoPlayPreferDolbyVision
        Config.autoPlayPreferSurround = autoPlayPreferSurround
        Config.autoPlayCachedOnly = autoPlayCachedOnly

        let mode = (!cleanDebrid.isEmpty && isDebridMode) ? "debrid" : "classic"

        _ = accountManager.createAccount(
            username: effectiveProfileName,
            avatarIcon: selectedIcon,
            avatarColor: selectedColor,
            setupMode: mode,
            debridApiKey: !cleanDebrid.isEmpty ? cleanDebrid : nil,
            preferredQuality: preferredQuality,
            preferredLanguage: preferredLanguage,
            isGuest: false
        )
        let lbInput = letterboxdUsernameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if !lbInput.isEmpty && letterboxdEngine.profile?.username?.lowercased() != LetterboxdImportEngine.extractUsername(from: lbInput).lowercased() {
                await letterboxdEngine.syncUsername(lbInput, silent: true)
            } else {
                await LivingCatalogEngine.shared.refreshLivingCatalogs(force: true)
            }
        }
        onComplete()
    }

    private func resetForm() {
        step = 1
        let macFirst = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        profileName = macFirst
        selectedIcon = "moon.stars.fill"
        selectedColor = "purple"
        preferredQuality = "4k"
        preferredLanguage = "en"
        isDebridMode = false
        debridApiKeyInput = ""
        debridStatusMessage = nil
        batchAddonInput = ""
        addonStatusMessage = nil
    }
}

// MARK: - Editorial Glass Monolith Profile Card
private struct SomniusProfileCard: View {
    let account: UserAccount
    let isActive: Bool
    let isManaging: Bool
    let canDelete: Bool
    var onSelect: () -> Void
    var onDelete: () -> Void
    @State private var isHovered: Bool = false

    private var subtleTint: Color {
        AccountManager.colorForName(account.avatarColor)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: {
                if !isManaging { onSelect() }
            }) {
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(subtleTint.opacity(isHovered || isActive ? 0.22 : 0.10))
                            .frame(width: 68, height: 68)
                        Circle()
                            .stroke(
                                isHovered || isActive ? Color.white.opacity(0.45) : Color.white.opacity(0.14),
                                lineWidth: 1
                            )
                            .frame(width: 68, height: 68)
                        Image(systemName: account.avatarIcon)
                            .font(.system(size: 26, weight: .medium))
                            .foregroundColor(.white.opacity(isHovered || isActive ? 0.98 : 0.78))
                    }

                    VStack(spacing: 4) {
                        Text(account.username)
                            .font(.custom("Baskerville-Bold", size: 17))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            if isActive {
                                Circle()
                                    .fill(SoftTone.sage.color)
                                    .frame(width: 5, height: 5)
                            }
                            Text(isActive ? "Active" : (account.setupMode == "debrid" ? "Cloud" : "Classic"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(isActive ? SoftTone.sage.color : .white.opacity(0.45))
                        }
                    }
                }
                .frame(width: 152, height: 186)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.08 : (isActive ? 0.06 : 0.035)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(
                            isHovered ? Color.white.opacity(0.42) : (isActive ? Color.white.opacity(0.24) : Color.white.opacity(0.09)),
                            lineWidth: 1
                        )
                )
                .shadow(color: isHovered ? subtleTint.opacity(0.22) : Color.black.opacity(0.35), radius: isHovered ? 20 : 12, x: 0, y: 8)
                .offset(y: isHovered ? -4 : 0)
            }
            .buttonStyle(.plain)

            if isManaging && canDelete {
                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 24, height: 24)
                        .background(Color(red: 0.85, green: 0.22, blue: 0.26))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(10)
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.8), value: isHovered)
        .onHover { hovering in isHovered = hovering }
    }
}

private struct NewProfileGlassCard: View {
    var action: () -> Void
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(isHovered ? 0.12 : 0.05))
                        .frame(width: 68, height: 68)
                    Circle()
                        .stroke(Color.white.opacity(isHovered ? 0.35 : 0.12), lineWidth: 1)
                        .frame(width: 68, height: 68)
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .light))
                        .foregroundColor(.white.opacity(isHovered ? 0.95 : 0.6))
                }

                VStack(spacing: 4) {
                    Text("New Profile")
                        .font(.custom("Baskerville", size: 16))
                        .foregroundColor(.white.opacity(isHovered ? 0.95 : 0.72))
                    Text("Add Member")
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.38))
                }
            }
            .frame(width: 152, height: 186)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.06 : 0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(isHovered ? 0.28 : 0.08), lineWidth: 1)
            )
            .offset(y: isHovered ? -4 : 0)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.26, dampingFraction: 0.8), value: isHovered)
        .onHover { hovering in isHovered = hovering }
    }
}
