import SwiftUI
import AVFoundation
import UIKit

@MainActor
struct FoundationView: View {
    let name: String
    var recoverableError: String? = nil
    var retryAction: (() -> Void)? = nil
    let connection: ConnectionService
    let discovery: BonjourServerDiscovery
    let deviceName: String
    @StateObject private var model: ConnectionFlowModel

    init(name: String, recoverableError: String? = nil, retryAction: (() -> Void)? = nil,
         connection: ConnectionService, discovery: BonjourServerDiscovery,
         deviceName: String = "iPhone") {
        self.name = name
        self.recoverableError = recoverableError
        self.retryAction = retryAction
        self.connection = connection
        self.discovery = discovery
        self.deviceName = deviceName
        _model = StateObject(wrappedValue: ConnectionFlowModel(connection: connection, discovery: discovery, deviceName: deviceName))
    }

    @Environment(\.downtifyPalette) private var palette
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openURL) private var openURL
    @State private var showingScanner = false
    @State private var usesPairingCode = false
    @FocusState private var focusedField: Field?

    private var contentWidth: CGFloat {
        horizontalSizeClass == .regular ? 560 : 440
    }

    var body: some View {
        if palette.redesign("connection") { redesignBody } else { standardBody }
    }

    private var standardBody: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .center, spacing: DowntifyStyle.Space.section) {
                    brand
                    welcome
                    setupCard
                }
                .frame(maxWidth: contentWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, DowntifyStyle.Space.large)
                .padding(.vertical, DowntifyStyle.Space.section)
                .frame(minHeight: geometry.size.height, alignment: .center)
            }
            .background(palette.background.ignoresSafeArea())
        }
        .tint(palette.accent)
    }

    private var brand: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.onBrand)
                .frame(width: 48, height: 48)
                .background(palette.brand.gradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .accessibilityHidden(true)

            Text(name)
                .font(.headline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var welcome: some View {
        VStack(alignment: .center, spacing: DowntifyStyle.Space.small) {
            Text("Your music,\nyour server.")
                .font(.largeTitle.weight(.bold))
                .tracking(-0.6)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("Connect to your Downtify server to explore and play your library.")
                .downtifyFont(.body)
                .foregroundStyle(DowntifyStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }

    private var setupCard: some View {
        DowntifyCard {
            VStack(alignment: .center, spacing: DowntifyStyle.Space.regular) {
                Label("Server setup", systemImage: "server.rack")
                    .downtifyFont(.headline)

                if let recoverableError {
                    Text(recoverableError)
                        .downtifyFont(.body)
                        .foregroundStyle(DowntifyStyle.error)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") {
                        retryAction?()
                    }
                }

                HStack(spacing: DowntifyStyle.Space.regular) {
                    TextField("https://music.example.com", text: $model.address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("connect.serverField")
                        .accessibilityLabel("Server address")
                    PasteButton(payloadType: String.self) { strings in
                        guard let pasted = strings.first else { return }
                        Task { @MainActor in model.pasteAndConnect(pasted) }
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("connect.pasteButton")
                    .disabled(model.isWorking)
                }
                Button { model.probeAddress() } label: {
                    if model.isWorking { ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Connecting to server") }
                    else { Text("Connect to server").frame(maxWidth: .infinity) }
                }.buttonStyle(.downtifyProminent).foregroundStyle(palette.onBrand).tint(palette.brand).disabled(model.isWorking || model.address.isEmpty)

                Button { model.startDiscovery() } label: {
                    Label(model.isDiscovering ? String(localized: "Searching local network…") : String(localized: "Find servers on this network"), systemImage: "dot.radiowaves.left.and.right")
                }.disabled(model.isWorking)
                Button { showingScanner = true } label: {
                    Label("Scan pairing QR code", systemImage: "qrcode.viewfinder")
                }.disabled(model.isWorking)
                .sheet(isPresented: $showingScanner) {
                    PairingCodeScanner { value in
                        showingScanner = false
                        model.acceptPairingPayload(value)
                    }
                    .presentationDetents([.medium, .large])
                }
                ForEach(model.servers, id: \.address.baseURL.absoluteString) { server in
                    Button { model.probe(server) } label: {
                        VStack(alignment: .leading) { Text(server.name).fontWeight(.medium); Text(server.address.baseURL.absoluteString).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText) }
                    }
                }
                if let message = model.discoveryMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                        if model.needsPermissionRecovery {
                            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                                .buttonStyle(.downtifyBordered)
                        }
                    }
                }
                if let error = model.error {
                    Text(error).foregroundStyle(DowntifyStyle.error).fixedSize(horizontal: false, vertical: true)
                    if let details = model.errorDetails {
                        Button { UIPasteboard.general.string = details } label: {
                            Label("Copy details", systemImage: "doc.on.doc")
                        }
                        .downtifyFont(.footnote)
                        .accessibilityHint("Copies technical details without your server address, to include in a bug report")
                        .accessibilityIdentifier("connect.copyDetails")
                    }
                }

                if let target = model.target {
                    Divider()
                    Label(target.name, systemImage: "checkmark.circle.fill").downtifyFont(.headline).foregroundStyle(palette.accent)
                    Text(target.address).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                    if target.supportsPasswordSignIn {
                        Text("Sign in with password").font(.subheadline.weight(.semibold))
                        TextField("Username", text: $model.username).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                        SecureField("Password", text: $model.password).textFieldStyle(.roundedBorder)
                        Button(model.cooldownSeconds > 0 ? String(localized: "Wait \(model.cooldownSeconds)s") : String(localized: "Sign in")) { model.signIn() }.buttonStyle(.downtifyProminent).foregroundStyle(palette.onBrand).tint(palette.brand).disabled(model.isWorking || model.cooldownSeconds > 0 || model.username.isEmpty || model.password.isEmpty).accessibilityIdentifier("connect.signInButton")
                    }
                    Text("Pairing code").font(.subheadline.weight(.semibold))
                    TextField("Enter code", text: $model.pairingCode).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button(model.cooldownSeconds > 0 ? String(localized: "Wait \(model.cooldownSeconds)s") : String(localized: "Pair device")) { model.pair() }.buttonStyle(.downtifyProminent).foregroundStyle(palette.onBrand).tint(palette.brand).disabled(model.isWorking || model.cooldownSeconds > 0 || model.pairingCode.isEmpty)
                    if model.cooldownSeconds > 0 {
                        Text("Sign-in is paused for this server. Try again in \(model.cooldownSeconds) seconds.")
                            .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                    }
                    if target.usesInsecureHTTP {
                        Label("This server uses unencrypted HTTP", systemImage: "lock.slash.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(DowntifyStyle.error)
                        Text("Your password, pairing code, and access token could be read by others on the network.")
                            .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                        Toggle("I understand and want to continue", isOn: $model.consentToInsecureHTTP)
                            .downtifyFont(.caption)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Redesigned sign in

    private enum Field { case address, username, password, code }

    private var redesignContentWidth: CGFloat {
        horizontalSizeClass == .regular ? 480 : 440
    }

    /// Two steps on a green-tinted page: the server address, then password or pairing code.
    private var redesignBody: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .center, spacing: 28) {
                    redesignBrand
                    redesignWelcome
                    if let recoverableError { recoverableErrorCard(recoverableError) }
                    if let target = model.target {
                        signInStep(target)
                    } else {
                        serverStep
                    }
                }
                .frame(maxWidth: redesignContentWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, DowntifyStyle.Space.large)
                .padding(.vertical, DowntifyStyle.Space.section)
                .frame(minHeight: geometry.size.height, alignment: .center)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(alignment: .top) {
                LinearGradient(colors: [palette.color("signInBackdrop", default: palette.brand.opacity(0.4)), palette.background],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 420)
                    .ignoresSafeArea(edges: .top)
            }
            .background(palette.background.ignoresSafeArea())
        }
        .tint(palette.accent)
        .sheet(isPresented: $showingScanner) {
            PairingCodeScanner { value in
                showingScanner = false
                model.acceptPairingPayload(value)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var redesignBrand: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(palette.onBrand)
                .frame(width: 84, height: 84)
                .background(palette.brand, in: Circle())
                .shadow(color: palette.brand.opacity(0.35), radius: 24, y: 8)
                .accessibilityHidden(true)
            Text(name)
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var redesignWelcome: some View {
        VStack(alignment: .center, spacing: DowntifyStyle.Space.small) {
            Text("Your music,\nyour server.")
                .font(.system(.largeTitle, weight: .heavy))
                .tracking(-0.6)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("Connect to your Downtify server to explore and play your library.")
                .downtifyFont(.body)
                .foregroundStyle(DowntifyStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }

    private func recoverableErrorCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Label { Text(message).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .downtifyFont(.subheadline)
            .foregroundStyle(DowntifyStyle.error)
            Button("Try again") { retryAction?() }
                .buttonStyle(DowntifyPillButtonStyle(prominent: false))
        }
        .padding(DowntifyStyle.Space.regular)
        .background(DowntifyStyle.error.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Step 1: find the server

    private var serverStep: some View {
        VStack(spacing: 14) {
            inputField(icon: "server.rack") {
                TextField("", text: $model.address,
                          prompt: Text(verbatim: "https://music.example.com").foregroundStyle(DowntifyStyle.secondaryText))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($focusedField, equals: .address)
                    .onSubmit { if !model.address.isEmpty { model.probeAddress() } }
                    .accessibilityIdentifier("connect.serverField")
                    .accessibilityLabel("Server address")
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in model.pasteAndConnect(pasted) }
                }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("connect.pasteButton")
                .disabled(model.isWorking)
            }
            Button { focusedField = nil; model.probeAddress() } label: {
                if model.isWorking { ProgressView().tint(palette.onBrand).accessibilityLabel("Connecting to server") }
                else { Text("Connect to server") }
            }
            .buttonStyle(DowntifyPillButtonStyle(prominent: true))
            .disabled(model.isWorking || model.address.isEmpty)

            if let error = model.error { errorText(error) }

            HStack(spacing: 12) {
                Rectangle().fill(DowntifyStyle.secondaryText.opacity(0.3)).frame(height: 1)
                Text("or").font(.footnote.weight(.semibold)).foregroundStyle(DowntifyStyle.secondaryText)
                Rectangle().fill(DowntifyStyle.secondaryText.opacity(0.3)).frame(height: 1)
            }
            .padding(.vertical, 4)
            .accessibilityHidden(true)

            Button { model.startDiscovery() } label: {
                Label(model.isDiscovering ? String(localized: "Searching local network…") : String(localized: "Find servers on this network"),
                      systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(DowntifyPillButtonStyle(prominent: false))
            .disabled(model.isWorking)
            Button { showingScanner = true } label: {
                Label("Scan pairing QR code", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(DowntifyPillButtonStyle(prominent: false))
            .disabled(model.isWorking)

            if !model.servers.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.servers, id: \.address.baseURL.absoluteString) { server in
                        Button { model.probe(server) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "server.rack")
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 40, height: 40)
                                    .background(palette.brand.opacity(0.15), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.name).font(.body.weight(.semibold))
                                    Text(server.address.baseURL.absoluteString).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(DowntifyStyle.secondaryText)
                            }
                            .padding(12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .downtifySurface(palette, palette.surface, radius: 12, continuous: true)
            }
            if let message = model.discoveryMessage {
                VStack(spacing: 8) {
                    Text(message).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText).multilineTextAlignment(.center)
                    if model.needsPermissionRecovery {
                        Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                            .buttonStyle(DowntifyPillButtonStyle(prominent: false))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Step 2: sign in or pair

    private func signInStep(_ target: ConnectionFlowModel.ServerPresentation) -> some View {
        let pairing = usesPairingCode || !target.supportsPasswordSignIn
        return VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(palette.onBrand)
                    .frame(width: 40, height: 40)
                    .background(palette.brand, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.name).downtifyFont(.headline)
                    Text(target.address).downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("Change") { model.changeServer() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .disabled(model.isWorking)
                    .accessibilityLabel("Change server")
            }
            .padding(12)
            .downtifySurface(palette, palette.surface, radius: 12, continuous: true)
            .accessibilityElement(children: .contain)

            if target.supportsPasswordSignIn {
                HStack(spacing: 8) {
                    DowntifyChip(title: "Password", isSelected: !pairing) { usesPairingCode = false }
                    DowntifyChip(title: "Pairing code", isSelected: pairing) { usesPairingCode = true }
                    Spacer(minLength: 0)
                }
            }

            if pairing {
                inputField(icon: "key.fill") {
                    TextField("Enter code", text: $model.pairingCode)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focusedField, equals: .code)
                }
                Button(model.cooldownSeconds > 0 ? String(localized: "Wait \(model.cooldownSeconds)s") : String(localized: "Pair device")) {
                    focusedField = nil
                    model.pair()
                }
                .buttonStyle(DowntifyPillButtonStyle(prominent: true))
                .disabled(model.isWorking || model.cooldownSeconds > 0 || model.pairingCode.isEmpty || (target.usesInsecureHTTP && !model.consentToInsecureHTTP))
                Button { showingScanner = true } label: {
                    Label("Scan pairing QR code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(DowntifyPillButtonStyle(prominent: false))
                .disabled(model.isWorking)
            } else {
                inputField(icon: "person.fill") {
                    TextField("Username", text: $model.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textContentType(.username)
                        .submitLabel(.next)
                        .focused($focusedField, equals: .username)
                        .onSubmit { focusedField = .password }
                }
                inputField(icon: "lock.fill") {
                    SecureField("Password", text: $model.password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($focusedField, equals: .password)
                        .onSubmit { if !model.username.isEmpty && !model.password.isEmpty { model.signIn() } }
                }
                Button {
                    focusedField = nil
                    model.signIn()
                } label: {
                    if model.isWorking { ProgressView().tint(palette.onBrand) }
                    else { Text(model.cooldownSeconds > 0 ? String(localized: "Wait \(model.cooldownSeconds)s") : String(localized: "Sign in")) }
                }
                .buttonStyle(DowntifyPillButtonStyle(prominent: true))
                .disabled(model.isWorking || model.cooldownSeconds > 0 || model.username.isEmpty || model.password.isEmpty || (target.usesInsecureHTTP && !model.consentToInsecureHTTP))
                .accessibilityIdentifier("connect.signInButton")
            }

            if model.cooldownSeconds > 0 {
                Text("Sign-in is paused for this server. Try again in \(model.cooldownSeconds) seconds.")
                    .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText).multilineTextAlignment(.center)
            }
            if let error = model.error { errorText(error) }

            if target.usesInsecureHTTP {
                VStack(alignment: .leading, spacing: 8) {
                    Label("This server uses unencrypted HTTP", systemImage: "lock.slash.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DowntifyStyle.error)
                    Text("Your password, pairing code, and access token could be read by others on the network.")
                        .downtifyFont(.caption).foregroundStyle(DowntifyStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("I understand and want to continue", isOn: $model.consentToInsecureHTTP)
                        .downtifyFont(.caption)
                        .tint(palette.brand)
                }
                .padding(DowntifyStyle.Space.regular)
                .background(DowntifyStyle.error.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func inputField<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(DowntifyStyle.secondaryText)
                .frame(width: 22)
                .accessibilityHidden(true)
            content()
        }
        .downtifyFont(.body)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .downtifySurface(palette, palette.elevated, radius: 10, continuous: true)
    }

    private func errorText(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(message).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .downtifyFont(.subheadline)
            .foregroundStyle(DowntifyStyle.error)
            if let details = model.errorDetails {
                Button { UIPasteboard.general.string = details } label: {
                    Label("Copy details", systemImage: "doc.on.doc")
                }
                .downtifyFont(.footnote)
                .accessibilityHint("Copies technical details without your server address, to include in a bug report")
                .accessibilityIdentifier("connect.copyDetails")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private final class ConnectionFlowModel: ObservableObject {
    struct ServerPresentation {
        let name: String
        let address: String
        let supportsPasswordSignIn: Bool
        let usesInsecureHTTP: Bool
    }

    /// Back to the address step; keeps the typed address so it can be corrected.
    func changeServer() {
        target = nil; connectionTarget = nil; scannedPayload = nil; error = nil
        consentToInsecureHTTP = false; password = ""; pairingCode = ""
    }
    @Published var address = ""
    @Published var username = ""
    @Published var password = ""
    @Published var pairingCode = ""
    @Published var target: ServerPresentation?
    @Published var error: String?
    @Published var errorDetails: String?
    @Published var servers: [DiscoveredServer] = []
    @Published var isDiscovering = false
    @Published var isWorking = false
    @Published var consentToInsecureHTTP = false
    @Published var discoveryMessage: String?
    @Published var cooldownSeconds = 0
    @Published var needsPermissionRecovery = false
    private let connection: ConnectionService
    private let discovery: BonjourServerDiscovery
    private let deviceName: String
    private var connectionTarget: ConnectionTarget?
    private var scannedPayload: PairingPayload?
    private var lastAddress: ServerAddress?
    private var entrySource = "manual"
    private var discoveryTask: Task<Void, Never>?
    private var cooldownTask: Task<Void, Never>?

    init(connection: ConnectionService, discovery: BonjourServerDiscovery, deviceName: String) {
        self.connection = connection; self.discovery = discovery; self.deviceName = deviceName
    }
    func startDiscovery() {
        discoveryTask?.cancel(); isDiscovering = true; discoveryMessage = nil
        needsPermissionRecovery = false
        discoveryTask = Task {
            for await snapshot in discovery.snapshots() {
                servers = snapshot.servers
                switch snapshot.status {
                case .searching: break
                case .ready: discoveryMessage = servers.isEmpty ? "No Downtify servers found yet." : nil
                case .localNetworkUnavailable:
                    discoveryMessage = "Local network access is off. Enable it in Settings to find nearby servers."
                    needsPermissionRecovery = true
                case .waiting: discoveryMessage = "Waiting for the local network…"
                case .failed: discoveryMessage = "Server discovery failed. Enter an address above instead."
                }
            }
            isDiscovering = false
        }
    }
    func acceptPairingPayload(_ value: String) {
        entrySource = "QR code"
        do { accept(try PairingPayload(value)) } catch { self.error = message(error) }
    }
    private func accept(_ payload: PairingPayload) {
        scannedPayload = payload
        lastAddress = payload.address
        address = payload.address.baseURL.absoluteString
        pairingCode = payload.code
        consentToInsecureHTTP = false
        error = nil
        let connection = self.connection
        run { try await connection.probe(payload.address.baseURL.absoluteString) }
    }
    /// Fills the field from the pasteboard and connects, so a copied address or pairing link works in one tap.
    func pasteAndConnect(_ text: String) {
        address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        probeAddress()
    }
    func probeAddress() {
        let input: ServerInput
        do { input = try ServerInput(address) } catch { self.error = message(error); return }
        switch input {
        case .pairing(let payload): entrySource = "pairing link"; accept(payload)
        case .address(let resolved, let cleaned):
            scannedPayload = nil; lastAddress = resolved; entrySource = "address"; consentToInsecureHTTP = false
            if cleaned { address = resolved.baseURL.absoluteString }
            let connection = self.connection, text = resolved.baseURL.absoluteString
            run { try await connection.probe(text) }
        }
    }
    func probe(_ server: DiscoveredServer) { scannedPayload = nil; lastAddress = server.address; entrySource = "discovery"; consentToInsecureHTTP = false; let connection = self.connection; run { try await connection.probe(server) } }
    private func run(_ action: @escaping () async throws -> ConnectionTarget) {
        isWorking = true; error = nil; errorDetails = nil; target = nil; connectionTarget = nil; consentToInsecureHTTP = false
        Task { do {
            let probed = try await action()
            connectionTarget = probed
            target = ServerPresentation(name: probed.info.name ?? "Downtify server",
                                        address: probed.address.baseURL.absoluteString,
                                        supportsPasswordSignIn: probed.info.supportsPasswordSignIn,
                                        usesInsecureHTTP: probed.address.usesInsecureHTTP)
            address = probed.address.baseURL.absoluteString
        }
            catch { self.error = message(error) }
            isWorking = false }
    }
    func signIn() { guard let target = connectionTarget else { return }; let username = self.username, password = self.password, deviceName = self.deviceName, connection = self.connection, consent = consentToInsecureHTTP; authenticate { try await connection.signIn(username: username, password: password, at: target, deviceName: deviceName, consentingTo: consent ? target.address : nil) } }
    func pair() {
        guard let target = connectionTarget else { return }
        let code = pairingCode, deviceName = self.deviceName, connection = self.connection
        let consent = consentToInsecureHTTP, payload = scannedPayload
        authenticate {
            if let payload {
                return try await connection.pair(payload, deviceName: deviceName,
                    consentingTo: consent ? target.address : nil)
            }
            return try await connection.pair(code: code, at: target, deviceName: deviceName,
                consentingTo: consent ? target.address : nil)
        }
    }
    private func authenticate(_ action: @escaping () async throws -> DeviceSession) {
        guard cooldownSeconds == 0 else { return }
        isWorking = true; error = nil
        Task { do { _ = try await action(); password = ""; pairingCode = "" }
            catch {
                self.error = message(error)
                if case ConnectionError.rateLimited(let delay) = error { beginCooldown(seconds: delay) }
            }; isWorking = false }
    }
    private func beginCooldown(seconds: TimeInterval) {
        cooldownTask?.cancel()
        let cooldown = AuthenticationCooldown(seconds: seconds)
        func update() {
            cooldownSeconds = cooldown.remainingSeconds(at: Date())
        }
        update()
        cooldownTask = Task {
            while !Task.isCancelled && cooldown.remainingSeconds(at: Date()) > 0 {
                try? await Task.sleep(for: .seconds(1))
                update()
            }
            cooldownSeconds = 0
        }
    }
    private func message(_ error: Error) -> String {
        errorDetails = SetupDiagnostics.text(for: error, address: scannedPayload?.address ?? lastAddress, source: entrySource)
        if let payload = scannedPayload, SetupErrorMessage.isUnreachable(error),
           let host = payload.address.baseURL.host() {
            return SetupErrorMessage.unreachableQRCode(host: host)
        }
        return SetupErrorMessage.text(for: error)
    }
}

/// Support details for a failed setup attempt. Deliberately contains no host, path, URL, token or code.
enum SetupDiagnostics {
    static func text(for error: Error, address: ServerAddress?, source: String,
                     appVersion: String = Self.appVersion, systemVersion: String = UIDevice.current.systemVersion) -> String {
        var lines = ["Downtify setup details", "error: \(category(error))"]
        if case APIError.httpStatus(let status, _) = error { lines.append("http status: \(status)") }
        if let address {
            lines.append("scheme: \(address.baseURL.scheme ?? "unknown")")
            lines.append("custom port: \(address.baseURL.port != nil ? "yes" : "no")")
            lines.append("path prefix: \(address.baseURL.path.isEmpty ? "no" : "yes")")
        }
        lines.append("entered via: \(source)")
        lines.append("app: \(appVersion)")
        lines.append("iOS: \(systemVersion)")
        return lines.joined(separator: "\n")
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    static func category(_ error: Error) -> String {
        switch error {
        case let error as APIError: return "api." + String(String(describing: error).prefix { $0 != "(" })
        case let error as ConnectionError: return "connection." + String(String(describing: error).prefix { $0 != "(" })
        case let error as URLError: return "urlError.\(error.code.rawValue)"
        default: return String(describing: type(of: error))
        }
    }
}

/// Maps setup failures to specific, localized, user-actionable text. Never includes URLs, hosts or secrets.
enum SetupErrorMessage {
    /// Transport-level failures where a scanned QR's address is the likely culprit.
    static func isUnreachable(_ error: Error) -> Bool {
        switch error {
        case APIError.transportFailure, APIError.secureConnectionFailed, APIError.insecureConnectionBlocked: return true
        default: return false
        }
    }

    static func unreachableQRCode(host: String) -> String {
        String(localized: "The QR code points to \(host), which this phone can't reach. Check that the phone can connect to that address.")
    }

    static func text(for error: Error) -> String {
        switch error {
        case ConnectionError.invalidPairingPayload: return String(localized: "That pairing code is invalid. Check it and try again.")
        case ConnectionError.differentServer: return String(localized: "The server identity changed. Verify the address and try again.")
        case ConnectionError.wrongCode: return String(localized: "That pairing code was not accepted. Check it and try again.")
        case ConnectionError.wrongCredentials: return String(localized: "The username or password is incorrect.")
        case ConnectionError.passwordSignInUnavailable: return String(localized: "This server does not support password sign-in. Use a pairing code instead.")
        case ConnectionError.rateLimited(let delay): return String(localized: "Too many attempts. Wait about \(Int(delay.rounded(.up))) seconds and try again.")
        case APIError.invalidAddress: return String(localized: "Enter a valid server address, such as https://music.example.com.")
        case APIError.insecureTransportConsentRequired: return String(localized: "Confirm the unencrypted HTTP connection before signing in.")
        case APIError.transportFailure: return String(localized: "Could not reach this server. Check the address and network connection.")
        case APIError.insecureConnectionBlocked: return String(localized: "This connection was blocked because it isn't encrypted. Use an https:// address if your server supports it.")
        case APIError.untrustedCertificate: return String(localized: "This server's HTTPS certificate isn't trusted on this device. For a self-signed or private certificate, install its certificate authority's profile, then turn on full trust in Settings > General > About > Certificate Trust Settings.")
        case APIError.secureConnectionFailed: return String(localized: "Could not make a secure connection. Check that this address and port serve HTTPS, or use http:// if your server doesn't have a certificate.")
        case APIError.httpStatus(let status, _) where (300..<400).contains(status):
            return String(localized: "The server redirected the request somewhere else, such as a login page. Check the address, and whether an access gateway in front of the server is blocking the app.")
        case APIError.httpStatus(let status, _) where status == 401 || status == 403:
            return String(localized: "Access was refused. A proxy or access gateway in front of the server may be blocking the app.")
        case APIError.httpStatus(404, _), APIError.incompatibleProduct:
            return String(localized: "This address doesn't look like a Downtify server. Check the address and any path.")
        case APIError.httpStatus(let status, _) where status >= 500:
            return String(localized: "The server reported an internal problem. Try again in a moment.")
        case APIError.unsupportedAPIVersion:
            return String(localized: "This server is newer than this version of the app supports. Update the app.")
        case APIError.decodingFailure, APIError.invalidResponse:
            return String(localized: "The server gave an unexpected response. Check the address and that no proxy is altering it.")
        default: return String(localized: "Could not connect. Check the server address and try again.")
        }
    }
}

@MainActor
private struct PairingCodeScanner: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cameraDenied = false
    @State private var scanError: String?

    var body: some View {
        NavigationStack {
            Group {
                if cameraDenied {
                    DowntifyUnavailableView("Camera access is off", systemImage: "camera.fill",
                        description: Text("Allow camera access in Settings to scan a pairing code."))
                    Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                        .buttonStyle(.downtifyProminent)
                } else {
                    CameraQRReader(onCode: onCode, onDenied: { cameraDenied = true }, onError: { scanError = $0 })
                        .overlay(alignment: .bottom) {
                            Text(scanError ?? "Point your camera at the server’s pairing QR code.")
                                .downtifyFont(.callout).padding().frame(maxWidth: .infinity)
                                .background(.ultraThinMaterial)
                        }
                }
            }
            .navigationTitle("Scan pairing code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

private struct CameraQRReader: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onDenied: () -> Void
    let onError: (String) -> Void
    func makeUIViewController(context: Context) -> QRReaderController {
        let controller = QRReaderController()
        controller.onCode = onCode; controller.onDenied = onDenied; controller.onError = onError
        return controller
    }
    func updateUIViewController(_ controller: QRReaderController, context: Context) {}
    static func dismantleUIViewController(_ controller: QRReaderController, coordinator: ()) {
        controller.stop()
    }
}

private final class QRReaderController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onDenied: (() -> Void)?
    var onError: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "app.downtify.qr-camera-session")
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async { granted ? self?.configure() : self?.onDenied?() }
            }
        default: onDenied?()
        }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            onError?("Camera is unavailable on this device."); return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { onError?("Could not start the camera scanner."); return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill; view.layer.addSublayer(layer); preview = layer
        sessionQueue.async { [session] in session.startRunning() }
    }
    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !delivered, let value = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        delivered = true
        guard (try? PairingPayload(value)) != nil else {
            onError?("This QR code is not a Downtify pairing code."); delivered = false; return
        }
        session.stopRunning(); onCode?(value)
    }
}

struct AuthenticationCooldown {
    private let deadline: Date

    init(seconds: TimeInterval, now: Date = Date()) {
        deadline = now.addingTimeInterval(max(0, seconds))
    }

    func remainingSeconds(at now: Date) -> Int {
        max(0, Int(ceil(deadline.timeIntervalSince(now))))
    }
}

struct FoundationView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            FoundationView(name: "Downtify", connection: ConnectionService(), discovery: BonjourServerDiscovery())
                .preferredColorScheme(.light)
                .previewDisplayName("Light")
            FoundationView(name: "Downtify", connection: ConnectionService(), discovery: BonjourServerDiscovery())
                .preferredColorScheme(.dark)
                .previewDisplayName("Dark")
        }
    }
}
