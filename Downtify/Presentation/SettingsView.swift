import SwiftUI
import UniformTypeIdentifiers

/// Who is signed in and where, shown at the top of Settings when it opens from the profile drawer.
struct SettingsAccount {
    let name: String
    let server: String
    let role: String?
    let signOut: () -> Void
}

struct SettingsView: View {
    @Environment(\.downtifyPalette) private var palette
    @Binding var appearance: DowntifyAppearance
    @Binding var language: String
    @Binding var networkOperationLimit: Int
    @ObservedObject var playback: PlaybackController
    /// False when pushed onto a navigation stack rather than shown as a sheet.
    var showsDoneButton = true
    var account: SettingsAccount? = nil
    var storage: StorageSettingsModel? = nil
    @AppStorage("debug.networkOverlay.enabled") private var networkOverlayEnabled = false
    @State private var showingAbout = false
    @AppStorage(DowntifyTheme.storageKey) private var themeJSON = ""
    @AppStorage("downtify.theme.imported") private var importedThemeJSON = ""
    @State private var importingTheme = false
    @State private var exportingTheme = false
    @State private var themeError: String?
    @State private var exportDocument = ThemeDocument(data: Data())

    private let languages: [(String, String)] = [
        ("system", "System default"), ("bg", "Български"), ("en", "English"),
        ("fr", "Français"), ("el", "Ελληνικά"), ("hu", "Magyar"),
        ("pt-BR", "Português (Brasil)"), ("es", "Español"), ("tr", "Türkçe"),
        ("de", "Deutsch")
    ]

    var body: some View {
        Form {
          Group {
            if let account {
                Section {
                    HStack(spacing: 14) {
                        ProfileAvatar(name: account.name, size: 52)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: account.name).downtifyFont(.headline)
                            Label { Text(verbatim: account.server) } icon: { Image(systemName: "server.rack") }
                                .downtifyFont(.subheadline).foregroundStyle(.secondary)
                            if account.role?.lowercased() == "admin" {
                                Text("Administrator").font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    Button("Sign out", role: .destructive, action: account.signOut)
                } header: {
                    Text("Account")
                }
            }
            Section {
                Toggle("Autoplay", isOn: Binding(get: { playback.autoplay }, set: { playback.setAutoplay($0) }))
                    .tint(palette.brand)
                Text("When your music ends, keep playing similar songs.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Crossfade")
                        Spacer()
                        Group {
                            if playback.crossfade == 0 { Text("Off") } else { Text("\(Int(playback.crossfade)) s") }
                        }
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { playback.crossfade }, set: { playback.setCrossfade($0) }),
                           in: 0...PlaybackCrossfade.maximum, step: 1)
                        .tint(palette.brand)
                        .accessibilityLabel("Crossfade")
                        .accessibilityValue(playback.crossfade == 0 ? String(localized: "Off")
                                            : String(localized: "\(Int(playback.crossfade)) seconds"))
                }
                Text("Blends the end of each song into the next. Songs that follow each other on an album stay gapless.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Balance")
                        Spacer()
                        Text(PlaybackBalance.spokenDescription(playback.balance))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Text("L").downtifyFont(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                        Slider(value: Binding(get: { playback.balance },
                                              set: { playback.setBalance($0) }),
                               in: -1...1)
                            // No fill from the left: balance has no "amount", only a side.
                            .tint(Color.secondary.opacity(0.35))
                            .accessibilityLabel("Balance")
                            .accessibilityValue(PlaybackBalance.spokenDescription(playback.balance))
                        Text("R").downtifyFont(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    Button("Center") { playback.setBalance(0) }
                        .buttonStyle(.borderless)
                        .disabled(playback.balance == 0)
                        .accessibilityIdentifier("settings.balance.centre")
                }
                .accessibilityIdentifier("settings.balance")
                Toggle("Switch quality immediately", isOn: Binding(
                    get: { playback.immediateQualitySwitch },
                    set: { playback.setImmediateQualitySwitch($0) }
                ))
                Text("When off, the current song keeps its quality when possible. The next song uses the new network’s quality.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                NavigationLink {
                    EqualizerView(playback: playback)
                } label: {
                    LabeledContent("Equalizer") {
                        Text(LocalizedStringKey(!playback.equalizer.enabled ? "Off" : playback.equalizer.preset?.name ?? "Custom"))
                    }
                }
                .accessibilityIdentifier("settings.equalizer")
            } header: {
                Text("Playback")
            }
            Section("Diagnostics") {
                Toggle("Network debug overlay", isOn: $networkOverlayEnabled)
                Text("Shows active and waiting network work, playback queue depth, and offline transfer state.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Advanced") {
                Stepper("Concurrent network requests: \(networkOperationLimit)", value: $networkOperationLimit,
                        in: NetworkOperationCoordinator.allowedLimits)
                Text("Limits simultaneous network activity, including offline downloads. Changes apply immediately.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Appearance") {
                Picker("Color mode", selection: colorModeSelection) {
                    ForEach(colorModeOptions) { option in
                        Text(option.label).tag(option)
                    }
                }
                .accessibilityHint("Choose the app color appearance")
                if palette.isIAmp {
                    Text("iAmp is a dark theme.")
                        .downtifyFont(.footnote).foregroundStyle(.secondary)
                }
                Picker("Theme", selection: Binding(get: { selectedTheme }, set: selectTheme)) {
                    Text("Original").tag("original")
                    Text("Redesign").tag("redesign")
                    Text(verbatim: "iAmp").tag("iamp")
                    if let importedTheme {
                        Text(importedTheme.name).tag("imported")
                    } else if selectedTheme == "imported", let currentTheme {
                        Text(currentTheme.name).tag("imported")
                    }
                }
                Button("Import theme…") { importingTheme = true }
                Button("Export selected theme…") {
                    do {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        exportDocument = ThemeDocument(data: try encoder.encode(currentTheme ?? DowntifyTheme.bundled("original")))
                        exportingTheme = true
                    } catch { themeError = "Could not prepare the theme file." }
                }
                Text("Import a JSON theme from Files. Changes apply immediately; OLED appearance keeps its black background.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary)
            }
            Section("Language") {
                Picker("App language", selection: $language) {
                    ForEach(languages, id: \.0) { code, title in
                        Text(code == "system" ? String(localized: "System default") : title).tag(code)
                    }
                }
                .accessibilityHint("Choose the language used in the app")
                Text("Some server supplied content, including music titles and descriptions, stays in its original language.")
                    .downtifyFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let storage {
                StorageSection(model: storage)
            }
            Section("About") {
                Button("About Downtify") { showingAbout = true }
                LabeledContent("Version", value: versionText)
            }
          }
          .iAmpFormRows(palette)
        }
        .scrollContentBackground(palette.redesign("settings") || palette.isIAmp ? .hidden : .automatic)
        .background(palette.background.ignoresSafeArea())
        .fileImporter(isPresented: $importingTheme, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let data = try file.read(upToCount: 16_385) ?? Data()
                let theme = try DowntifyTheme.decode(data)
                let encoded = String(decoding: try JSONEncoder().encode(theme), as: UTF8.self)
                importedThemeJSON = encoded
                themeJSON = encoded
            } catch { themeError = "Could not import this theme. Check that it follows the documented theme format." }
        }
        .fileExporter(isPresented: $exportingTheme, document: exportDocument,
                      contentType: .json, defaultFilename: "Downtify Theme") { result in
            if case .failure = result { themeError = "Could not export the theme." }
        }
        .alert("Theme error", isPresented: Binding(get: { themeError != nil }, set: { if !$0 { themeError = nil } })) {
            Button("OK", role: .cancel) { themeError = nil }
        } message: { Text(themeError ?? "") }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(isPresented: $showingAbout) {
            NavigationStack { AboutView(version: versionText) }
        }
    }

    @Environment(\.dismiss) private var dismiss
    private var currentTheme: DowntifyTheme? { try? DowntifyTheme.decode(Data(themeJSON.utf8)) }
    private var importedTheme: DowntifyTheme? { try? DowntifyTheme.decode(Data(importedThemeJSON.utf8)) }
    private var selectedTheme: String {
        guard let currentTheme else { return "original" }
        if currentTheme == (try? DowntifyTheme.bundled("original")) { return "original" }
        if currentTheme == (try? DowntifyTheme.bundled("redesign")) { return "redesign" }
        if currentTheme == (try? DowntifyTheme.bundled("iamp")) { return "iamp" }
        return "imported"
    }
    /// iAmp is dark only, so it offers Dark and OLED black; a saved System or Light shows as Dark
    /// and is kept for the other themes.
    private var colorModeOptions: [DowntifyAppearance] {
        palette.isIAmp ? [.dark, .oled] : DowntifyAppearance.allCases
    }
    private var colorModeSelection: Binding<DowntifyAppearance> {
        Binding(get: { palette.isIAmp && appearance != .oled ? .dark : appearance },
                set: { appearance = $0 })
    }
    private func selectTheme(_ name: String) {
        do {
            if name == "imported" {
                guard importedTheme != nil else { throw DowntifyTheme.ThemeError.invalid }
                themeJSON = importedThemeJSON
            } else {
                // Keep a previously imported theme when switching from older app versions.
                if selectedTheme == "imported", importedTheme == nil { importedThemeJSON = themeJSON }
                let theme = try DowntifyTheme.bundled(name)
                themeJSON = String(decoding: try JSONEncoder().encode(theme), as: UTF8.self)
            }
        } catch { themeError = "Could not load the selected theme." }
    }
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }
}

struct AboutView: View {
    let version: String
    var showsDoneButton = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.downtifyPalette) private var palette

    var body: some View {
        Form {
          Group {
            Section {
                VStack(alignment: .center, spacing: 8) {
                    if palette.isIAmp { IAmpLogo(size: .large).accessibilityHidden(true) }
                    Text("Downtify").downtifyFont(.title, bold: true)
                    Text("Version \(version)").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 4)
            }
            Section {
                Text("Michael Moskie")
                    .frame(maxWidth: .infinity, alignment: .center)
            } header: {
                aboutSectionHeader("Author")
            }
            Section {
                ForEach(["Ahmet Yunus BAYRAM", "David “kinkshaming” Mann"], id: \.self) { name in
                    Text(verbatim: name)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            } header: {
                aboutSectionHeader("Contributors")
            }
            Section {
                Text("Version \(version)")
                    .downtifyFont(.headline)
                    .frame(maxWidth: .infinity, alignment: .center)
                ForEach(Array(releaseNotes.enumerated()), id: \.offset) { _, note in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        Text(LocalizedStringKey(note))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                aboutSectionHeader("What's new in this build")
            }
            Section {
                Link("iOS client repository", destination: URL(string: "https://github.com/michaelmoskie/Downtify-IOS-Client")!)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                Link("Server source code", destination: URL(string: "https://github.com/henriquesebastiao/downtify")!)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                Link("Report a bug", destination: URL(string: "https://github.com/michaelmoskie/Downtify-IOS-Client/issues")!)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
            } header: {
                aboutSectionHeader("Project")
            }
            Section {
                Text("Downtify for iOS is an independent client for the Downtify server. Artwork, names, and media are supplied by your server and their respective rights holders.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("The iOS and Android clients are licensed under GNU GPL v3. The Downtify server is licensed under GNU AGPL v3.")
                    .fixedSize(horizontal: false, vertical: true)
                Link("iOS client license (GPL-3.0)", destination: URL(string: "https://github.com/michaelmoskie/Downtify-IOS-Client/blob/main/LICENSE")!)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                Link("Server license (AGPL-3.0)", destination: URL(string: "https://github.com/henriquesebastiao/downtify/blob/main/LICENSE")!)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
                Link("Android reference app license (GPL-3.0)", destination: URL(string: "https://github.com/henriquesebastiao/downtify-android/blob/100be83e49c3250424e6326670a73bff69325b73/LICENSE")!)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
            } header: {
                aboutSectionHeader("Acknowledgments and licenses")
            }
            Section {
                Text("Downtify is provided as-is. Availability and playback depend on your server and its media sources.")
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                aboutSectionHeader("Disclaimer")
            }
          }
          .iAmpFormRows(palette)
        }
        .scrollContentBackground(palette.isIAmp ? .hidden : .automatic)
        .background(palette.isIAmp ? palette.background.ignoresSafeArea() : nil)
        .navigationTitle("About")
        .downtifyScrollEndClearance()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func aboutSectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var releaseNotes: [String] {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return notes
    }
}

private struct ThemeDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
