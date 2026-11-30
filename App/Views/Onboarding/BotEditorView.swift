import HermesKit
import SwiftUI

/// Add or edit a Hermes connection, checking the backend before saving.
struct BotEditorView: View {
    enum Mode: Equatable {
        case add
        case edit(BotConfiguration)
    }

    struct Prefill: Equatable {
        var name: String?
        var backendURL: URL?
        var signIn: BackendLink.SignIn?
    }

    let mode: Mode
    /// Optional initial values when opened from a detected local backend requiring sign-in.
    var prefill: Prefill? = nil
    /// Called instead of `onDone` once a new connection is saved, so the window can show what's next.
    var onAdded: ((BotConfiguration) -> Void)?
    let onDone: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @State private var name = ""
    @State private var accent = BotAccent.gold
    @State private var backendAddress = ""
    @State private var signIn = BackendLink.SignIn.automatic
    @State private var backendToken = ""
    @State private var backendUsername = ""
    @State private var backendPassword = ""
    @State private var revealsBackendSecret = false
    /// What the backend address answered (`docs/setup.md` §4.1), nil until it has.
    @State private var backendCheck: BackendCheck?
    /// The address being checked right now, for the Checking row.
    @State private var checkingBackend: URL?
    /// Bumped by every check, so one that wakes to a newer address or a toggle gives up.
    @State private var backendCheckGeneration = 0
    /// Access settings on screen (`docs/connecting-and-voice.md` §11.1), and what checking them found.
    @State private var access = GatewayAccessDraft()
    @State private var importsCertificate = false
    @State private var accessCheck: AccessCheck?
    /// The access gateway's sign-in page is open (`docs/connecting-and-voice.md` §11.10).
    @State private var signsIn = false
    /// The address the browser sign-in on screen belongs to. Its cookies never go anywhere else,
    /// so a new address drops it.
    @State private var sessionAddress: URL?
    @State private var profile = ""
    @State private var userPickedSignIn = false
    @State private var isPopulating = false

    // Advanced · Compatibility fallback (default collapsed).
    @State private var showsCompatibility = false
    @State private var address = ""
    @State private var apiKey = ""
    @State private var revealsKey = false
    @State private var hasSavedLegacyKey = false
    @State private var legacyKeyRemoved = false

    @State private var phase = Phase.idle
    @State private var confirmingDelete = false
    @State private var showsSetupHelp = false
    /// The connection check in flight; Cancel stops it before anything is saved.
    @State private var submitTask: Task<Void, Never>?
    /// The fields hold the saved gateway already. Coming back from the Access page appears the
    /// form again, and filling it again would drop what was changed there, a new sign-in included.
    @State private var populated = false
    @FocusState private var focusedField: Field?

    enum Field { case name, backend, backendUsername, backendSecret, profile, address, key }

    enum Phase: Equatable {
        case idle
        case checking
        case failed(String, suggestion: String?)
        case connected(String)
    }

    private var editingBot: BotConfiguration? {
        if case .edit(let bot) = mode { bot } else { nil }
    }

    private var backendURL: URL? {
        BackendLink.normalizedURL(from: backendAddress)
    }

    private var normalizedLegacyURL: URL? {
        BotConfiguration.normalizedURL(from: address)
    }

    private var trimmedProfile: String? {
        let value = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Whether the saved backend sign-in can be kept as it is.
    private var keepsBackendCredential: Bool {
        guard let link = editingBot?.backend else { return false }
        guard link.url == backendURL && link.signIn == signIn else { return false }
        switch signIn {
        case .automatic:
            return true
        case .token:
            return backendToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .password:
            return (link.username ?? "") == backendUsername && backendPassword.isEmpty
        }
    }

    private var primaryURL: URL? {
        backendURL ?? normalizedLegacyURL
    }

    private var canSubmit: Bool {
        guard phase != .checking else { return false }
        let trimmedBackend = backendAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBackend.isEmpty, backendURL == nil { return false }

        let trimmedLegacyAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLegacyKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLegacyAddress.isEmpty, normalizedLegacyURL == nil { return false }
        if trimmedLegacyAddress.isEmpty, !trimmedLegacyKey.isEmpty { return false }

        if normalizedLegacyURL != nil {
            let needsKey = editingBot?.baseURL == nil || !hasSavedLegacyKey
            if needsKey, trimmedLegacyKey.isEmpty { return false }
        }

        if access.method == .serviceToken,
           access.clientID.trimmingCharacters(in: .whitespaces).isEmpty || (access.typedSecret == nil && !access.hasSavedSecret) {
            return false
        }

        return backendURL != nil || normalizedLegacyURL != nil
    }

    private var isBackendInsecure: Bool {
        guard let url = backendURL else { return false }
        return url.scheme == "http" && !BotConfiguration.looksLocal(url.host() ?? "")
    }

    /// The host an access gateway answers for, named on the status card.
    private var accessHost: String {
        primaryURL?.host() ?? ""
    }

    /// The gateway's name, as the status card says it.
    private var accessName: String {
        let typed = name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? editingBot?.name ?? "Hermes" : typed
    }

    private var isLegacyInsecure: Bool {
        guard let url = normalizedLegacyURL else { return false }
        return url.scheme == "http" && !BotConfiguration.looksLocal(url.host() ?? "")
    }

    private var legacyFallbackChanged: Bool {
        guard let bot = editingBot else { return normalizedLegacyURL != nil }
        let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedLegacyURL != bot.baseURL || !typedKey.isEmpty
    }

    var body: some View {
        Form {
            #if os(macOS)
            // The Mac shows Access inline, its status leading the sheet (`macAccess`).
            if let accessCheck {
                AccessStatusSection(
                    check: accessCheck, host: accessHost, name: accessName, checkAgain: checkAccess, settings: access,
                    importCertificate: { importsCertificate = true }, signIn: { signsIn = true }
                )
            }
            #endif

            Section {
                HStack(spacing: 14) {
                    BotAvatar(bot: BotConfiguration(name: name, accent: accent.rawValue), size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(editingBot == nil ? "Connect a Hermes backend" : "Edit gateway")
                            .font(.headline)
                        Text("Your Hermes backend, from `hermes serve` or Hermes Desktop.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }

            #if os(iOS)
            if editingBot == nil {
                Section {
                    Button {
                        router?.sheet = .scanner
                    } label: {
                        Label("Scan Pairing Code", systemImage: "qrcode.viewfinder")
                    }
                } footer: {
                    Text("On a Mac running Hermes, choose Pair a Device from the gateway menu.")
                }
            }
            #endif

            backendSection

            #if os(macOS)
            GatewayAccessSections(draft: $access, signIn: { signsIn = true }) { importsCertificate = true }
            #else
            GatewayAccessRow(
                draft: $access, check: accessCheck, host: accessHost, gateway: primaryURL, name: accessName,
                checkAgain: checkAccess
            )
            #endif

            statusSection

            Section("Appearance") {
                TextField("Name", text: $name, prompt: Text("Hermes"))
                    .focused($focusedField, equals: .name)
                HStack(spacing: 12) {
                    ForEach(BotAccent.allCases) { option in
                        Button {
                            accent = option
                        } label: {
                            Circle()
                                .fill(option.color.gradient)
                                .frame(width: 26, height: 26)
                                .overlay {
                                    if option == accent {
                                        Circle().strokeBorder(Theme.primaryText, lineWidth: 2).padding(-4)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.name)
                        .accessibilityAddTraits(option == accent ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            }

            compatibilitySection

            Section {
                DisclosureGroup("Setting up the Hermes backend", isExpanded: $showsSetupHelp) {
                    SetupInstructions()
                }
            }

            if let bot = editingBot {
                Section {
                    Button("Remove Gateway", role: .destructive) {
                        confirmingDelete = true
                    }
                } footer: {
                    Text("Removes it from this device. Conversations stay on the gateway.")
                }
                .confirmationDialog("Remove \(bot.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        try? app.removeBot(bot.id)
                        onDone()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .certificateImport(isPresented: $importsCertificate, draft: $access)
        .accessSignIn(isPresented: $signsIn, gateway: primaryURL, draft: $access, checkAgain: checkAccess)
        .onChange(of: access.session) { _, session in
            if session != nil, sessionAddress != primaryURL { sessionAddress = primaryURL }
        }
        .onChange(of: primaryURL) { _, url in
            // The sign-in belongs to the address it was made for: a new one signs in again.
            if access.session != nil, url != sessionAddress { access.session = nil }
        }
        .navigationTitle(editingBot == nil ? "Add Gateway" : "Edit Gateway")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    submitTask?.cancel()
                    onDone()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                if phase == .checking {
                    Spinner()
                } else {
                    Button(editingBot == nil ? "Connect" : "Save", action: submit)
                        .disabled(!canSubmit)
                }
            }
        }
        .onAppear(perform: populate)
        .onDisappear { submitTask?.cancel() }
        .onChange(of: backendAddress) {
            clearFailure()
            suggestSignInForBackendAddress()
        }
        .onChange(of: signIn) { oldValue, newValue in
            handleSignInChange(from: oldValue, to: newValue)
        }
        .onChange(of: backendToken) { clearFailure() }
        .onChange(of: backendUsername) { clearFailure() }
        .onChange(of: backendPassword) { clearFailure() }
        .onChange(of: profile) { clearFailure() }
        .onChange(of: address) { clearFailure() }
        .onChange(of: apiKey) { clearFailure() }
        .interactiveDismissDisabled(phase == .checking)
    }

    private var backendSection: some View {
        Section {
            if let problem = backendProblem {
                BotModeWarningCard(problem: problem, inset: true, check: { await checkBackend(debounce: false) })
                    .listRowSeparator(.hidden)
            }
            TextField("Backend URL", text: $backendAddress, prompt: Text("127.0.0.1:9119 or https://…"))
                .focused($focusedField, equals: .backend)
                .textContentType(.URL)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit {
                    switch signIn {
                    case .automatic: submit()
                    case .token: focusedField = .backendSecret
                    case .password: focusedField = .backendUsername
                    }
                }
            if let checking = checkingBackend {
                HStack(spacing: 10) {
                    Spinner()
                    Text("Checking \(BackendLink(url: checking, signIn: .automatic).displayAddress)…")
                        .foregroundStyle(Theme.secondaryText)
                }
            } else if showsSignIn {
                signInChoice
                signInFields
            }
            TextField("Profile", text: $profile, prompt: Text("Optional (primary)"))
                .focused($focusedField, equals: .profile)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit(submit)
        } header: {
            Text("Connection")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let url = backendURL, !backendAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Connects to \(url.absoluteString)")
                }
                if let footer = signInFooter {
                    Text(footer)
                }
                if isBackendInsecure {
                    Label("Plain HTTP over the internet sends your sign-in unencrypted. Use HTTPS or a private network such as Tailscale.", systemImage: "exclamationmark.shield")
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        // On every new address, a moment after typing stops.
        .task(id: backendURL) { await checkBackend(debounce: true) }
    }

    /// The sign-ins on offer: every one until the address answered, then only those it takes.
    private var offeredSignIns: [BackendLink.SignIn] {
        backendCheck?.offeredSignIns ?? BackendLink.SignIn.allCases
    }

    private var showsSignIn: Bool { !offeredSignIns.isEmpty }

    /// Why the backend can't use the address on screen (`botModeNotBackend`, `botModeUnsupported`).
    private var backendProblem: BotModeWarning? {
        guard checkingBackend == nil, let backendCheck, let url = backendURL else { return nil }
        return BotModeWarning.check(backendCheck, address: BackendLink(url: url, signIn: .automatic).displayAddress)
    }

    /// The backend answered, needs a sign-in and has no password one.
    private var hasNoPassword: Bool {
        if case .backend(let signIns, _)? = backendCheck {
            return !signIns.contains(.password) && !signIns.contains(.automatic)
        }
        return false
    }

    private func signInTitle(_ option: BackendLink.SignIn) -> String {
        switch option {
        #if os(macOS)
        case .automatic: String(localized: "Automatic (this Mac)")
        case .password: String(localized: "Username & password")
        #else
        case .automatic: String(localized: "Automatic")
        case .password: String(localized: "Password")
        #endif
        case .token: String(localized: "Session token")
        }
    }

    @ViewBuilder
    private var signInChoice: some View {
        let offered = offeredSignIns
        #if os(macOS)
        Picker("Sign in", selection: $signIn) {
            ForEach(offered, id: \.self) { Text(signInTitle($0)).tag($0) }
        }
        if hasNoPassword {
            Text("This backend has no password sign-in.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
        #else
        if offered.count == 1, let only = offered.first {
            VStack(alignment: .leading, spacing: 4) {
                Text(only == .token ? String(localized: "Signs in with a session token") : signInTitle(only))
                if hasNoPassword {
                    Text("This backend has no password sign-in.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .accessibilityElement(children: .combine)
        } else if offered.count == 2 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sign in")
                Picker("Sign in", selection: $signIn) {
                    ForEach(offered, id: \.self) { Text(signInTitle($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } else {
            Picker("Sign in", selection: $signIn) {
                ForEach(offered, id: \.self) { Text(signInTitle($0)).tag($0) }
            }
        }
        #endif
    }

    @ViewBuilder
    private var signInFields: some View {
        switch signIn {
        case .automatic:
            EmptyView()
        case .token:
            secretField(String(localized: "Session token"))
        case .password:
            TextField("Username", text: $backendUsername, prompt: Text("admin"))
                .focused($focusedField, equals: .backendUsername)
                .textContentType(.username)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit { focusedField = .backendSecret }
            secretField(String(localized: "Password"))
        }
    }

    /// The session token or password, with its eye.
    private func secretField(_ title: String) -> some View {
        let text = signIn == .token ? $backendToken : $backendPassword
        return HStack {
            Group {
                if revealsBackendSecret {
                    TextField(title, text: text, prompt: Text(keepsBackendCredentialPrompt))
                } else {
                    SecureField(title, text: text, prompt: Text(keepsBackendCredentialPrompt))
                }
            }
            .focused($focusedField, equals: .backendSecret)
            .textContentType(signIn == .password ? .password : nil)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .onSubmit(submit)
            Button {
                revealsBackendSecret.toggle()
            } label: {
                Image(systemName: revealsBackendSecret ? "eye.slash" : "eye")
                    .foregroundStyle(Theme.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealsBackendSecret ? String(localized: "Hide \(title)") : String(localized: "Show \(title)"))
        }
    }

    /// What the chosen sign-in needs, while the sign-in is on screen.
    private var signInFooter: LocalizedStringKey? {
        guard checkingBackend == nil, showsSignIn else { return nil }
        switch signIn {
        case .automatic:
            return "Reads the session token from a backend on the same machine, like Hermes Desktop does. For another computer, use a token or a password."
        case .token where hasNoPassword:
            return "Uses this backend's session token, the value of `HERMES_DASHBOARD_SESSION_TOKEN` on the computer running it."
        case .token:
            return "The token the backend was started with: `HERMES_DASHBOARD_SESSION_TOKEN=<token> hermes serve`. Without it, the token changes every time it starts."
        case .password:
            return "The dashboard login of a backend started with a password: `HERMES_DASHBOARD_BASIC_AUTH_USERNAME`, `…_PASSWORD` and `…_SECRET` in `~/.hermes/.env`."
        }
    }

    /// Reads what the backend address is (`GET /api/status`) and offers only the sign-ins it
    /// takes. Through the Access settings on screen, like the connection check.
    private func checkBackend(debounce: Bool) async {
        backendCheckGeneration += 1
        let generation = backendCheckGeneration
        guard let url = backendURL else {
            backendCheck = nil
            checkingBackend = nil
            return
        }
        // Says Checking at once, so the sign-ins of the last address never stand for this one.
        checkingBackend = url
        if debounce {
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
        }
        guard generation == backendCheckGeneration else { return }
        if let result = await readBackend(url) {
            guard generation == backendCheckGeneration else { return }
            apply(result)
        }
        if generation == backendCheckGeneration { checkingBackend = nil }
    }

    /// The check itself, nil when cancelled.
    private func readBackend(_ url: URL) async -> BackendCheck? {
        let trial = accessTrial(addresses: [url])
        do {
            return try await GatewayAccessRegistry.shared.trying(trial.credentials, at: trial.addresses) {
                try await BackendClient(baseURL: url, credential: nil).check()
            }
        } catch {
            return nil
        }
    }

    private func apply(_ result: BackendCheck) {
        withAnimation(Theme.spring) {
            backendCheck = result
            if let preferred = result.preferredSignIn(current: signIn) {
                isPopulating = true
                signIn = preferred
                isPopulating = false
            }
        }
    }

    private var compatibilitySection: some View {
        Section {
            DisclosureGroup("Advanced · Compatibility fallback", isExpanded: $showsCompatibility) {
                if editingBot?.baseURL != nil {
                    Label("Compatibility fallback active", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                TextField("API server URL", text: $address, prompt: Text("mac-mini.local:8642 or https://…"))
                    .focused($focusedField, equals: .address)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { focusedField = .key }
                HStack {
                    Group {
                        if revealsKey {
                            TextField("API key", text: $apiKey, prompt: Text(legacyKeyPrompt))
                        } else {
                            SecureField("API key", text: $apiKey, prompt: Text(legacyKeyPrompt))
                        }
                    }
                    .focused($focusedField, equals: .key)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit(submit)
                    Button {
                        revealsKey.toggle()
                    } label: {
                        Image(systemName: revealsKey ? "eye.slash" : "eye")
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealsKey ? "Hide key" : "Show key")
                }
                if let url = normalizedLegacyURL, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Fallback: \(url.absoluteString)")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                if isLegacyInsecure {
                    Label("Plain HTTP over the internet sends your API key unencrypted. Use HTTPS or a private network.", systemImage: "exclamationmark.shield")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
                if let bot = editingBot, bot.baseURL != nil {
                    Button("Remove Saved API Key", role: .destructive) {
                        removeSavedLegacyAPIKey(for: bot)
                    }
                    .disabled(!hasSavedLegacyKey)
                    if legacyKeyRemoved {
                        Text("Saved API key removed.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        } footer: {
            if editingBot?.baseURL != nil, !showsCompatibility {
                Text("Compatibility fallback active. Expand to view the legacy API server URL or remove the saved API key.")
            } else {
                Text("Optional fallback to the legacy API server (`hermes gateway`, port 8642) for older Hermes versions.")
            }
        }
    }

    private var keepsBackendCredentialPrompt: String {
        editingBot?.backend != nil && editingBot?.backend?.signIn == signIn ? String(localized: "Unchanged") : ""
    }

    private var legacyKeyPrompt: String {
        hasSavedLegacyKey ? String(localized: "Unchanged") : "API_SERVER_KEY"
    }

    /// `http://127.0.0.1:9119` → `127.0.0.1:9119`; HTTPS addresses stay as they are.
    static func shortAddress(_ url: URL) -> String {
        guard url.scheme == "http" else { return url.absoluteString }
        var text = url.host() ?? ""
        if let port = url.port { text += ":\(port)" }
        return text + url.path(percentEncoded: false)
    }

    @ViewBuilder
    private var statusSection: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .checking:
            Section {
                HStack(spacing: 10) {
                    Spinner()
                    Text("Checking the connection…")
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        case .failed where accessCheck != nil:
            // The access gateway's refusal shows as its status card: on the Mac at the top of the
            // sheet, here under the fields with the Access row above it.
            #if os(iOS)
            if let accessCheck {
                AccessStatusSection(
                    check: accessCheck, host: accessHost, name: accessName, checkAgain: checkAccess, settings: access,
                    importCertificate: { importsCertificate = true }, signIn: { signsIn = true }
                )
            }
            #endif
        case .failed(let message, let suggestion):
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label(message, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(Theme.danger)
                    if let suggestion {
                        Text(suggestion)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 2)
            }
        case .connected(let detail):
            Section {
                Label(detail, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
            }
        }
    }

    private func clearFailure() {
        if case .failed = phase { phase = .idle }
    }

    private func suggestSignInForBackendAddress() {
        guard !isPopulating, editingBot == nil, !userPickedSignIn, let url = backendURL else { return }
        let link = BackendLink(url: url, signIn: .automatic)
        let suggested: BackendLink.SignIn = link.isLoopback ? .automatic : .password
        if signIn != suggested {
            isPopulating = true
            signIn = suggested
            isPopulating = false
        }
    }

    /// Clears secret fields that belong to a mode we just left while keeping username convenience
    /// when toggling back to password sign-in (`P3A-DESIGN` §2.3).
    private func handleSignInChange(from oldValue: BackendLink.SignIn, to newValue: BackendLink.SignIn) {
        clearFailure()
        guard !isPopulating else { return }
        userPickedSignIn = true
        if oldValue == .token, newValue != .token {
            backendToken = ""
        }
        if oldValue == .password, newValue != .password {
            backendPassword = ""
        }
        if newValue == .automatic {
            backendToken = ""
            backendPassword = ""
        }
    }

    private func populate() {
        guard !populated else { return }
        populated = true
        isPopulating = true
        defer { isPopulating = false }
        guard let bot = editingBot else {
            if let prefill {
                if let prefillName = prefill.name, !prefillName.isEmpty { name = prefillName }
                if let url = prefill.backendURL { backendAddress = Self.shortAddress(url) }
                if let prefillSignIn = prefill.signIn {
                    signIn = prefillSignIn
                    userPickedSignIn = true
                }
                focusedField = signIn == .password ? .backendUsername : (signIn == .token ? .backendSecret : .backend)
                return
            }
            #if os(macOS)
            signIn = .automatic
            #else
            signIn = .password
            #endif
            focusedField = .backend
            return
        }
        name = bot.name
        accent = BotAccent(rawValue: bot.accent) ?? .gold
        profile = bot.profileName ?? ""
        if let link = bot.backend {
            backendAddress = Self.shortAddress(link.url)
            signIn = link.signIn
            backendUsername = link.username ?? ""
        }
        if let legacyURL = bot.baseURL {
            address = legacyURL.absoluteString
            hasSavedLegacyKey = app.apiKey(for: bot)?.isEmpty == false
        }
        access = GatewayAccessDraft(
            bot.access, hasSavedSecret: app.accessSecret(for: bot) != nil, identity: app.clientIdentity(for: bot),
            session: app.accessSession(for: bot)
        )
        sessionAddress = bot.primaryURL
    }

    private func removeSavedLegacyAPIKey(for bot: BotConfiguration) {
        clearFailure()
        do {
            try app.clearLegacyAPIKey(for: bot.id)
            apiKey = ""
            hasSavedLegacyKey = false
            legacyKeyRemoved = true
        } catch {
            phase = .failed(error.localizedDescription, suggestion: nil)
        }
    }

    /// What a check sends past the access gateway: the settings on screen, with the saved secret
    /// unless a new one was typed; and the addresses they go to.
    private func accessTrial(addresses: [URL]? = nil) -> (credentials: GatewayAccessRegistry.Credentials?, addresses: [URL]) {
        let targets = addresses ?? [backendURL, normalizedLegacyURL].compactMap(\.self)
        return (access.credentials(savedSecret: savedAccessSecret), targets)
    }

    /// The saved service token secret, when no new one was typed.
    private var savedAccessSecret: String? {
        access.typedSecret == nil ? editingBot.flatMap { app.accessSecret(for: $0) } : nil
    }

    /// What a refusal or a pass says about the Access settings.
    private func noteAccess(_ error: (any Error)?) {
        if let refusal = (error as? HermesError)?.accessRefusal {
            accessCheck = .refused(refusal, host: accessHost)
        } else {
            accessCheck = error == nil && access.method != .none ? .passed : nil
        }
    }

    /// Check Again on the Access status card: checks the settings on screen, saving nothing.
    private func checkAccess() async {
        let trial = accessTrial()
        guard !trial.addresses.isEmpty else { return }
        do {
            try await GatewayAccessRegistry.shared.trying(trial.credentials, at: trial.addresses) {
                if let url = backendURL {
                    let existing = keepsBackendCredential ? editingBot.flatMap { app.backendCredential(for: $0) } : nil
                    _ = try await AppModel.probeBackend(
                        url: url, signIn: signIn,
                        token: backendToken.trimmingCharacters(in: .whitespacesAndNewlines),
                        username: backendUsername, password: backendPassword, existing: existing
                    )
                } else if let url = normalizedLegacyURL {
                    let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = typedKey.isEmpty ? (editingBot.flatMap { app.apiKey(for: $0) } ?? "") : typedKey
                    _ = try await AppModel.probe(baseURL: url, apiKey: key)
                }
            }
            noteAccess(nil)
            if case .failed = phase { phase = .idle }
        } catch {
            noteAccess(error)
            if accessCheck == nil {
                if let error = error as? HermesError {
                    phase = .failed(error.errorDescription ?? "Couldn't connect.", suggestion: error.recoverySuggestion)
                } else if let error = error as? BackendProbeError {
                    phase = .failed(error.errorDescription ?? "Couldn't connect.", suggestion: error.recoverySuggestion)
                } else {
                    phase = .failed(error.localizedDescription, suggestion: nil)
                }
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        focusedField = nil // reveal the result, which sits under the fields
        let targetBackendURL = backendURL
        let targetLegacyURL = normalizedLegacyURL
        let targetSignIn = signIn
        let targetToken = backendToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetUsername = backendUsername
        let targetPassword = backendPassword
        let targetProfile = trimmedProfile
        let typedLegacyKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldKeepBackendCredential = keepsBackendCredential
        let shouldProbeLegacy = targetLegacyURL != nil && (targetBackendURL == nil || legacyFallbackChanged)
        let editing = editingBot
        let existingBackendCredential = shouldKeepBackendCredential ? editing.flatMap { app.backendCredential(for: $0) } : nil
        let effectiveLegacyKey = typedLegacyKey.isEmpty ? (editing.flatMap { app.apiKey(for: $0) } ?? "") : typedLegacyKey
        let trial = accessTrial(addresses: [targetBackendURL, targetLegacyURL].compactMap(\.self))
        if access.method == .serviceToken, trial.credentials == nil {
            let problem = access.problem(savedSecret: savedAccessSecret)
            phase = .failed(problem ?? String(localized: "Check the service token in Access."), suggestion: nil)
            return
        }

        phase = .checking
        submitTask = Task {
            do {
                let registry = GatewayAccessRegistry.shared
                var link: BackendLink?
                var credential: BackendCredential?
                var detailParts: [String] = []
                var detectedName: String?

                if let targetBackendURL {
                    let probe = try await registry.trying(trial.credentials, at: trial.addresses) {
                        try await AppModel.probeBackend(
                            url: targetBackendURL,
                            signIn: targetSignIn,
                            token: targetToken,
                            username: targetUsername,
                            password: targetPassword,
                            existing: existingBackendCredential
                        )
                    }
                    noteAccess(nil)
                    link = BackendLink(
                        url: targetBackendURL,
                        signIn: targetSignIn,
                        username: targetSignIn == .password ? targetUsername : nil
                    )
                    credential = shouldKeepBackendCredential ? nil : probe.credential
                    detailParts.append(probe.version.map { "Connected to Hermes \($0)" } ?? "Connected")
                    detailParts.append(probe.botCount == 1 ? "1 Bot" : "\(probe.botCount) Bots")
                }

                if shouldProbeLegacy, let targetLegacyURL {
                    let result = try await registry.trying(trial.credentials, at: trial.addresses) {
                        try await AppModel.probe(baseURL: targetLegacyURL, apiKey: effectiveLegacyKey)
                    }
                    noteAccess(nil)
                    detectedName = result.agentName
                    if detailParts.isEmpty {
                        detailParts.append(result.version.map { "Connected to Hermes \($0)" } ?? "Connected")
                    }
                }

                // Cancelled while checking: the person backed out, so nothing is saved.
                guard !Task.isCancelled else { return }

                let trimmedName = name.trimmingCharacters(in: .whitespaces)
                let finalName = trimmedName.isEmpty
                    ? (detectedName.map(Self.prettyName) ?? targetProfile.map(Self.prettyName) ?? "Hermes")
                    : trimmedName
                let detail = detailParts.joined(separator: " · ")
                phase = .connected(detail)

                var added: BotConfiguration?
                if var bot = editing {
                    bot.name = finalName
                    bot.accent = accent.rawValue
                    bot.backend = link
                    bot.access = access.access
                    bot.profile = targetProfile
                    bot.baseURL = targetLegacyURL
                    bot.legacy = targetLegacyURL != nil
                    let clearsLegacyKey = targetLegacyURL == nil
                    try app.updateBot(
                        bot,
                        apiKey: typedLegacyKey.isEmpty ? nil : typedLegacyKey,
                        clearLegacyAPIKey: clearsLegacyKey,
                        backendCredential: credential,
                        accessSecret: access.typedSecret,
                        certificate: access.identity,
                        accessSession: .set(access.savedSession),
                        editing: editing
                    )
                } else {
                    added = try app.addBot(
                        name: finalName,
                        baseURL: targetLegacyURL,
                        apiKey: targetLegacyURL == nil ? nil : effectiveLegacyKey,
                        accent: accent,
                        backend: link,
                        backendCredential: credential,
                        access: access.access,
                        accessSecret: access.typedSecret,
                        certificate: access.identity,
                        accessSession: access.savedSession,
                        profile: targetProfile,
                        legacy: targetLegacyURL != nil
                    )
                }
                try? await Task.sleep(for: .milliseconds(450))
                if let added, let onAdded {
                    onAdded(added)
                } else {
                    onDone()
                }
            } catch let error as BackendProbeError {
                guard !Task.isCancelled else { return }
                phase = .failed(error.errorDescription ?? "Couldn't connect.", suggestion: error.recoverySuggestion)
            } catch let error as HermesError {
                guard !Task.isCancelled else { return }
                noteAccess(error)
                phase = .failed(error.errorDescription ?? "Couldn't connect.", suggestion: error.recoverySuggestion)
            } catch {
                guard !Task.isCancelled else { return }
                noteAccess(error)
                phase = .failed(error.localizedDescription, suggestion: nil)
            }
        }
    }

    /// The backend turned down the sign-in itself, rather than failing to answer.
    private static func refusesSignIn(_ error: any Error) -> Bool {
        if let failure = error as? BackendClient.Failure { return failure == .signInRequired || failure == .invalidCredentials }
        if case GatewaySocket.Failure.closed(let reason)? = error as? GatewaySocket.Failure { return reason.contains("sign-in") }
        return false
    }

    /// `hermes-agent` → `Hermes`, `research` → `Research`.
    static func prettyName(_ agent: String) -> String {
        agent == "hermes-agent" ? "Hermes" : agent.replacingOccurrences(of: "-", with: " ").capitalized
    }
}

/// How to start the Hermes backend (`hermes serve`) on the machine running Hermes.
private struct SetupInstructions: View {
    @State private var copied = false

    private let command = "hermes serve"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("1. Start the Hermes backend on the computer running Hermes (or open Hermes Desktop):")
            HStack {
                Text(command)
                    .font(Theme.Typography.code)
                    .textSelection(.enabled)
                Spacer()
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    Pasteboard.copy(command)
                    copied = true
                }
                .glassButton()
                .controlSize(.small)
            }
            .padding(10)
            .surface(radius: 10)
            Text("2. Enter its address with port 9119 (such as `127.0.0.1:9119` on this Mac, or your Tailscale / HTTPS address from another device).")
            Text("3. For remote access, set `HERMES_DASHBOARD_BASIC_AUTH_USERNAME`, `…_PASSWORD` and `…_SECRET` in `~/.hermes/.env` and choose Username & password.")
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .padding(.vertical, 6)
    }
}
