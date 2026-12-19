import SwiftUI
import AppKit
import AVFoundation
import Speech
import ServiceManagement

/// Kivi-owned settings, grouped by the task each preference affects.
struct SettingsPage: View {
    @EnvironmentObject var model: AppModel
    private let dictation = DictationViewModel.shared
    @StateObject private var signals = KiviSettingsSignals()
    private let devices = ServiceContainer.shared.audioDeviceService
    @AppStorage(IntentTextPipeline.cleanupKey) private var cleanup = true
    @AppStorage(IntentTextPipeline.structureKey) private var structure = true
    @AppStorage(KiviOpenAICleanup.modeKey) private var hybridMode: String?
    @AppStorage(KiviOpenAICleanup.fallbackKey) private var backupMode: String?
    private var cleanupName: String {
        if hybridMode == CleanupProvider.openAI.rawValue, let backup = KiviOpenAICleanup.fallback(backupMode) {
            return "OpenAI · " + backup.name + " fallback"
        }
        if let provider = CleanupProvider(rawValue: hybridMode ?? "") { return provider.name }
        return hybridMode == "none" ? "off" : "previous settings"
    }
    @AppStorage(UserDefaultsKeys.historyEnabled) private var keepHistory = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var search = ""
    @State private var showingLanguage = false
    @State private var focusRow = ""
    private struct Hit: Identifiable {
        var title: String
        var value: String
        var section: KiviSettingsSection
        var keywords: String
        var id: String { section.id + title }
    }
    private var hits: [Hit] {
        guard !search.isEmpty else { return [] }
        let device = devices.inputDevices.first { $0.uid == devices.selectedDeviceUID }?.name ?? devices.disconnectedDeviceName ?? "system default"
        let list: [Hit] = [
            Hit(title: "microphone", value: device, section: .recording, keywords: "mic input"),
            Hit(title: "test microphone", value: devices.isPreviewActive ? "listening" : "level test", section: .recording, keywords: "mic audio"),
            Hit(title: "microphone", value: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "allowed" : "review access", section: .permissions, keywords: "mic permission access"),
            Hit(title: "kivi key", value: KiviPractice.key ?? "unassigned", section: .keyboardShortcuts, keywords: "hotkey shortcut hold tap"),
            Hit(title: "incognito", value: model.incognito ? "on" : "off", section: .privacy, keywords: "private privacy"),
            Hit(title: "save takes", value: keepHistory ? "on" : "off", section: .privacy, keywords: "private history"),
            Hit(title: "dictation cleanup", value: cleanupName, section: .writing, keywords: "openai fallback backup free api groq gemini key stammer speech"),
            Hit(title: "literal mode", value: model.saved.literal ? "on" : "off", section: .writing, keywords: "cleanup"),
            Hit(title: "spoken language", value: spokenLanguage, section: .recording, keywords: "language"),
            Hit(title: "recovery", value: "missing words and recordings", section: .recording, keywords: "recover audio")
        ]
        return list.filter { hit in search.split(separator: " ").allSatisfy { (hit.title + " " + hit.keywords + " " + hit.value).localizedCaseInsensitiveContains(String($0)) } }
    }
    private func jump(_ hit: Hit) {
        model.settingsSection = hit.section.rawValue
        focusRow = hit.title
        if hit.title == "recovery" { KiviRecoveryWindow.shared.show() }
        if hit.title == "spoken language" { showingLanguage = true }
    }
    @State private var detailWidth: CGFloat = 800
    @State private var hoveredSettingsSection: KiviSettingsSection?
    @State private var showMoreShortcuts = false
    @State private var showCancellationOptions = false
    private var spokenLanguage: String {
        let settings = SettingsViewModel.shared
        let names = settings.languageSelection.selectedCodes.compactMap { code in
            settings.availableLanguages.first { $0.code == code }?.name ?? Locale.current.localizedString(forIdentifier: code)
        }
        return names.isEmpty ? "detect automatically" : names.joined(separator: " and ")
    }
    @State private var showMicrophones = false
    @FocusState private var focusedCancellation: CancellationBehavior?
    private let pillPreview = IndicatorPreviewSession.shared
    @State private var permissionRefresh = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { model.saved.reduceMotion || systemReduceMotion }
    /// The selected section's pill glides between rows, like the main sidebar.
    @Namespace private var sectionSpace
    private let mainSections: [KiviSettingsSection] = [.general, .writing, .keyboardShortcuts, .recording, .recordingIndicator]
    private let privacySections: [KiviSettingsSection] = [.permissions, .privacy]
    private let moreSections: [KiviSettingsSection] = [.advanced, .about]
    private var section: KiviSettingsSection { .resolve(model.settingsSection) }
    private var resetTitle: String? {
        switch section {
        case .general: "reset appearance"
        case .recordingIndicator: "reset indicator look"
        default: nil
        }
    }

    var body: some View {
        let _ = signals.revision
        HStack(spacing: 0) {
            sidebar
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    adaptiveRow {
                        Text(section.title).font(KiviType.headline)
                        if detailWidth >= 600 { Spacer() }
                        if let resetTitle {
                            Button { resetPage() } label: { Label(resetTitle, systemImage: "arrow.counterclockwise") }.buttonStyle(KiviButton(.quiet, size: .small)).help(section == .general ? "Restore system appearance and allow animations. Other settings stay unchanged." : "Restore the compact indicator, classic theme and waveform. Position, visibility and feedback stay unchanged.")
                        }
                    }.frame(minHeight: 30, alignment: .leading).padding(.bottom, KiviSpace.s32)
                    detail.kiviReveal(1)
                }.padding(.horizontal, KiviSpace.s32).padding(.top, KiviSpace.s48).padding(.bottom, KiviSpace.s48).frame(maxWidth: .infinity, alignment: .leading)
            }.id(model.settingsSection)
                .task(id: focusRow) {
                    guard !focusRow.isEmpty else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(focusRow, anchor: .center)
                    try? await Task.sleep(for: .seconds(1.8))
                    if !Task.isCancelled { focusRow = "" }
                }
                .transition(KiviMotion.pageSwap(reduce: reduceMotion))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
            }
        }
        .kiviInline(isPresented: $showingLanguage) { RecordingLanguageCard().frame(width: 520) }
        .foregroundStyle(KiviTheme.ink)
        .onAppear { model.refreshEngineStatus() }
        .onChange(of: keepHistory) { _, enabled in if !enabled { CleanupInspection.shared.clear() } }
        .onChange(of: section) { _, _ in showMicrophones = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissionRefresh.toggle(); model.refreshEngineStatus() }

    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: KiviSpace.s8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12))
                TextField("find a setting", text: $search).textFieldStyle(.plain).font(KiviType.footnote)
                    .onSubmit { if let hit = hits.first { jump(hit) } }
                if !search.isEmpty { IconButton(icon: "xmark", label: "clear settings search") { search = "" } }
            }.foregroundStyle(KiviTheme.muted).padding(.horizontal, KiviSpace.s12).frame(height: 30)
                .background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).stroke(KiviTheme.line))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(hits) { hit in
                        Button { jump(hit) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.section == .permissions ? "microphone access" : hit.title).font(KiviType.bodyStrong)
                                Text(hit.value).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).lineLimit(2)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(10).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    sidebarLabel("kivi")
                    ForEach(mainSections.filter { $0.matches(search) }) { sidebarRow($0) }
                    if privacySections.contains(where: { $0.matches(search) }) {
                        sidebarLabel("privacy").padding(.top, KiviSpace.s20)
                        ForEach(privacySections.filter { $0.matches(search) }) { sidebarRow($0) }
                    }
                    if moreSections.contains(where: { $0.matches(search) }) {
                        sidebarLabel("more").padding(.top, KiviSpace.s20)
                        ForEach(moreSections.filter { $0.matches(search) }) { sidebarRow($0) }
                    }
                    if hits.isEmpty && !KiviSettingsSection.allCases.contains(where: { $0.matches(search) }) {
                        Text("no settings match").font(KiviType.footnote).foregroundStyle(KiviTheme.muted).padding(KiviSpace.s12)
                        Button("clear search") { search = "" }.buttonStyle(KiviButton(.quiet, size: .small)).padding(.horizontal, KiviSpace.s12)
                    }
                }.padding(.vertical, KiviSpace.s16)
            }
            Spacer()
            Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.bottom, KiviSpace.s16)
            Text("kivi dev · \(AppConstants.appVersion)").font(KiviTheme.mono(10)).foregroundStyle(KiviTheme.muted).padding(.leading, KiviSpace.s12).padding(.bottom, KiviSpace.s6)
        }.padding(.horizontal, KiviSpace.s12).padding(.top, KiviSpace.s48).padding(.bottom, KiviSpace.s12).frame(width: 232)
            .background(KiviTheme.panel.opacity(0.13)).overlay(alignment: .trailing) { Rectangle().fill(KiviTheme.line).frame(width: 1) }
    }
    private func sidebarLabel(_ title: String) -> some View {
        Text(title).font(KiviTheme.mono(10)).foregroundStyle(KiviTheme.muted).padding(.leading, KiviSpace.s12).padding(.bottom, KiviSpace.s8)
    }
    private func sidebarRow(_ destination: KiviSettingsSection) -> some View {
        let isSelected = section == destination
        let isHovered = hoveredSettingsSection == destination
        return Button {
            withAnimation(reduceMotion ? nil : KiviMotion.out(0.28)) { model.settingsSection = destination.rawValue }
        } label: {
            HStack(spacing: KiviSpace.s8) {
                Image(systemName: destination.icon).font(.system(size: 13)).frame(width: 17)
                    .foregroundStyle(isSelected || isHovered ? KiviTheme.green : KiviTheme.muted)
                Text(destination.title).font(KiviType.body)
                Spacer()
            }.padding(.horizontal, KiviSpace.s12).frame(height: 34)
                .foregroundStyle(isSelected ? KiviTheme.green : KiviTheme.ink)
                .background(!isSelected && isHovered ? KiviTheme.panel.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(KiviTheme.green.opacity(0.10))
                            .matchedGeometryEffect(id: "settings-pill", in: sectionSpace)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
            .onHover { hovering in
                hoveredSettingsSection = hovering ? destination : (isHovered ? nil : hoveredSettingsSection)
            }
            .animation(KiviMotion.hover, value: isHovered)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    @ViewBuilder private var detail: some View {
        switch section {
        case .general: general
        case .writing: writing
        case .keyboardShortcuts: keyboardShortcuts
        case .recordingIndicator: recordingIndicator
        case .recording: recording
        case .permissions: permissions
        case .privacy: privacy
        case .advanced: advancedTools
        case .about: about
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("appearance")
            group {
                HStack(spacing: KiviSpace.s16) {
                    ForEach(["light", "dark", "system"], id: \.self) { appearanceChoice($0) }
                }.padding(KiviSpace.s20)
            }

            sectionLabel("behavior").padding(.top, KiviSpace.s32)
            group {
                settingsRow("open Kivi when I log in", "") { Toggle("open at login", isOn: $launchAtLogin).labelsHidden().toggleStyle(SettingsSwitchStyle()).onChange(of: launchAtLogin) { _, enabled in Task { do { if enabled { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() } } catch { launchAtLogin = SMAppService.mainApp.status == .enabled; model.notify("Couldn’t change login settings. Check Login Items in System Settings.") } } } }
                rowDivider
                settingsRow("reduce motion", "") {
                    Toggle("reduce motion", isOn: $model.saved.reduceMotion).labelsHidden().toggleStyle(SettingsSwitchStyle()).onChange(of: model.saved.reduceMotion) { model.persist() }
                }
            }
            sectionLabel("getting started").padding(.top, KiviSpace.s32)
            group {
                settingsRow("practice dictation", KiviPractice.instruction) { Button("practice") { model.showWelcome = true }.buttonStyle(KiviButton()) }
            }
        }
    }
    private func appearanceChoice(_ mode: String) -> some View {
        Button { model.saved.appearance = mode; model.persist() } label: {
            VStack(spacing: KiviSpace.s12) {
                GeometryReader { geometry in
                    ZStack {
                        appearanceMini(dark: mode == "dark")
                        if mode == "system" {
                            appearanceMini(dark: true).mask {
                                Path { p in p.move(to: CGPoint(x: 0, y: geometry.size.height)); p.addLine(to: CGPoint(x: geometry.size.width, y: 0)); p.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height)); p.closeSubpath() }
                            }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).stroke(model.saved.appearance == mode ? KiviTheme.green : KiviTheme.line, lineWidth: model.saved.appearance == mode ? 2 : 1))
                }.frame(height: 87)
                HStack(spacing: KiviSpace.s6) {
                    if model.saved.appearance == mode { Circle().fill(KiviTheme.green).frame(width: 5, height: 5) }
                    Text(mode).font(KiviType.body)
                }
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
    private func appearanceMini(dark: Bool) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: KiviSpace.s4) {
                    ForEach(0..<3) { i in Capsule().fill(i == 0 ? KiviTheme.green.opacity(0.45) : Color.gray.opacity(0.25)).frame(height: 4) }
                    Spacer(minLength: 0)
                }.padding(KiviSpace.s6).frame(width: geometry.size.width * 0.30).background(dark ? KiviTheme.panel : Color(white: 0.98))
                Rectangle().fill(Color.gray.opacity(0.2)).frame(width: 1)
                VStack(alignment: .leading, spacing: KiviSpace.s6) {
                    Capsule().fill(Color.gray.opacity(0.30)).frame(height: 5)
                    Capsule().fill(Color.gray.opacity(0.30)).frame(width: geometry.size.width * 0.44, height: 5)
                    Spacer(minLength: 0)
                    HStack { Spacer(); Circle().fill(dark ? KiviTheme.ink : Color(white: 0.12)).frame(width: 11, height: 11) }
                }.padding(KiviSpace.s8).frame(maxWidth: .infinity).background(dark ? KiviTheme.background : Color(red: 0.97, green: 0.96, blue: 0.92))
            }
        }
    }

    private var keyboardShortcuts: some View {
        VStack(alignment: .leading, spacing: KiviSpace.s24) {
            group {
                settingsRow("dictation shortcuts", "use the keyboard to start speaking") {
                    Toggle("dictation shortcuts", isOn: Binding(
                        get: { !model.services.hotkeyService.dictationHotkeysPaused },
                        set: { model.services.hotkeyService.dictationHotkeysPaused = !$0 }
                    )).labelsHidden().toggleStyle(SettingsSwitchStyle())
                }
            }
            group {
                KiviShortcutRow(slot: .hybrid, title: "kivi key", subtitle: "hold to speak and release to finish, or press once to start and again to stop").id("kivi key")
            }
            Button { showMoreShortcuts.toggle() } label: {
                HStack { Text(showMoreShortcuts ? "fewer shortcuts" : "more keyboard shortcuts"); Spacer(); Image(systemName: showMoreShortcuts ? "chevron.up" : "chevron.down") }
            }.buttonStyle(KiviButton()).accessibilityValue(showMoreShortcuts ? "expanded" : "collapsed")
            if showMoreShortcuts {
                group {
                    rowDivider
                    KiviShortcutRow(slot: .kiviEdit, title: "edit", subtitle: "say how to change the words you selected")
                    rowDivider
                    KiviShortcutRow(slot: .pushToTalk, title: "hold to dictate", subtitle: "release to finish recording")
                    rowDivider
                    KiviShortcutRow(slot: .toggle, title: "toggle recording", subtitle: "press once to start, again to finish")
                }
                group {
                    KiviShortcutRow(slot: .pasteLastTranscription, title: "paste last dictation", subtitle: "paste where you’re typing")
                    rowDivider
                    KiviShortcutRow(slot: .copyLastTranscription, title: "copy last dictation", subtitle: "copy the last words you spoke")
                    rowDivider
                    KiviShortcutRow(slot: .recentTranscriptions, title: "recent dictations", subtitle: "choose earlier text to paste")
                }
                group {
                    KiviShortcutRow(slot: .undoLastDictation, title: "undo last dictation", subtitle: "remove the last insertion when it is safe")
                    rowDivider
                    KiviShortcutRow(slot: .restoreRawTranscript, title: "restore original transcript", subtitle: "replace the last insertion with its raw text")
                    rowDivider
                    KiviShortcutRow(slot: .promptPalette, title: "workflow picker", subtitle: "process selected or copied text")
                    rowDivider
                    KiviShortcutRow(slot: .recorderToggle, title: "audio recorder", subtitle: "start or stop a recorder session")
                }.padding(.top, KiviSpace.s12)
            }
            caption("Click a shortcut to change it. Press Escape to cancel.")
        }
    }

    private var recordingIndicator: some View {
        VStack(alignment: .leading, spacing: 0) {
            caption("the compact indicator shows when Kivi is listening or processing your words.").padding(.bottom, KiviSpace.s20)
            group {
                settingsRow("preview indicator", "see the listening animation without using your microphone") {
                    Button(pillPreview.isActive ? "stop preview" : "preview") {
                        if pillPreview.isActive { pillPreview.stop() } else { pillPreview.start() }
                    }.buttonStyle(KiviButton())
                }
            }
            sectionLabel("visibility & position").padding(.top, KiviSpace.s32)
            group {
                VStack(alignment: .leading, spacing: KiviSpace.s16) {
                    Text("show indicator").font(KiviType.calloutStrong)
                    KiviSettingsChoices(label: "show indicator", selection: Binding(get: { dictation.notchIndicatorVisibility }, set: { dictation.notchIndicatorVisibility = $0 }),
                        options: [(.duringActivity, "while active"), (.always, "always"), (.never, "never")])
                }.padding(KiviSpace.s20)
                rowDivider
                VStack(alignment: .leading, spacing: KiviSpace.s16) {
                    Text("screen position").font(KiviType.calloutStrong)
                    KiviSettingsChoices(label: "screen position", selection: Binding(get: { dictation.overlayPosition }, set: { dictation.overlayPosition = $0 }),
                        options: [(.bottom, "bottom"), (.top, "top")])
                }.padding(KiviSpace.s20)
                rowDivider
                settingsRow("center indicator", "center it horizontally on its current screen") {
                    Button("center") { NotificationCenter.default.post(name: .centerRecordingPill, object: nil) }.buttonStyle(KiviButton())
                }
                rowDivider
                settingsRow("show in screen captures", "include the indicator in screenshots and screen sharing") {
                    Toggle("show in screen captures", isOn: Binding(get: { dictation.indicatorVisibleInScreenCaptures }, set: { dictation.indicatorVisibleInScreenCaptures = $0 })).labelsHidden().toggleStyle(SettingsSwitchStyle())
                }
            }
            sectionLabel("feedback").padding(.top, KiviSpace.s32)
            group {
                settingsRow("spoken feedback", "read feedback aloud") { Toggle("spoken feedback", isOn: Binding(get: { dictation.spokenFeedbackEnabled }, set: { dictation.spokenFeedbackEnabled = $0 })).labelsHidden().toggleStyle(SettingsSwitchStyle()) }
                rowDivider
                settingsRow("recording sounds", "play a sound when recording starts and stops") { Toggle("recording sounds", isOn: Binding(get: { dictation.soundFeedbackEnabled }, set: { dictation.soundFeedbackEnabled = $0 })).labelsHidden().toggleStyle(SettingsSwitchStyle()) }
            }
            advancedLink("more indicator options", detail: "advanced display, transcript and theme settings", destination: "appearance").padding(.top, KiviSpace.s24)
        }.onDisappear { pillPreview.stop() }
    }

    private var recording: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("input")
            group {
                settingsRow("microphone", devices.disconnectedDeviceName.map { "disconnected: \($0)" } ?? "choose the microphone Kivi records from") {
                    Button { showMicrophones = true } label: {
                        menuLabel(devices.selectedDeviceUID == nil ? "system default" : (devices.inputDevices.first(where: { $0.uid == devices.selectedDeviceUID })?.name ?? devices.disconnectedDeviceName ?? "microphone unavailable"))
                    }.buttonStyle(.plain).accessibilityLabel("choose microphone")
                        .popover(isPresented: $showMicrophones) {
                            KiviMicrophoneChooser(devices: devices, onClose: { showMicrophones = false })
                        }
                }
                rowDivider
                settingsRow("test microphone", devices.previewError == nil ? "speak to see if Kivi can hear you" : "check microphone access and try again") {
                    HStack(spacing: KiviSpace.s16) { KiviDeviceMeter(devices: devices, reduceMotion: model.saved.reduceMotion).fixedSize(); Button(devices.isPreviewActive ? "stop" : "test") { if devices.isPreviewActive { devices.stopPreview() } else { devices.startPreview() } }.buttonStyle(KiviButton()) }
                }
            }
            group {
                settingsRow("spoken language", spokenLanguage) {
                    Button("choose") { showingLanguage = true }.buttonStyle(KiviButton())
                }
            }.padding(.top, 12)
            sectionLabel("while recording").padding(.top, KiviSpace.s32)
            group {
                settingsRow("live typing", "show words as you speak in apps that support it") {
                    Toggle("live typing", isOn: Binding(get: { dictation.liveFieldTranscriptEnabled }, set: { dictation.liveFieldTranscriptEnabled = $0 })).labelsHidden().toggleStyle(SettingsSwitchStyle())
                }
                rowDivider
                settingsRow("cancel a recording", KiviCancellationChoice.all.first { $0.value == dictation.cancellationBehavior }?.title ?? "Escape") {
                    Button(showCancellationOptions ? "done" : "change") { showCancellationOptions.toggle() }
                        .buttonStyle(KiviButton())
                }
                if showCancellationOptions {
                    VStack(alignment: .leading, spacing: KiviSpace.s12) {
                        ForEach(KiviCancellationChoice.all) { choice in
                            Button { dictation.cancellationBehavior = choice.value; showCancellationOptions = false } label: {
                                HStack(spacing: KiviSpace.s12) {
                                    Image(systemName: dictation.cancellationBehavior == choice.value ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(dictation.cancellationBehavior == choice.value ? KiviTheme.green : KiviTheme.muted)
                                    VStack(alignment: .leading, spacing: KiviSpace.s4) {
                                        Text(choice.title).font(KiviType.bodyStrong)
                                        Text(choice.detail).font(KiviType.caption).foregroundStyle(KiviTheme.muted)
                                    }
                                    Spacer(minLength: 0)
                                }.padding(KiviSpace.s12).contentShape(Rectangle())
                            }.buttonStyle(KiviSettingsOptionStyle(selected: dictation.cancellationBehavior == choice.value, focused: focusedCancellation == choice.value))
                                .focused($focusedCancellation, equals: choice.value).focusEffectDisabled()
                                .accessibilityAddTraits(dictation.cancellationBehavior == choice.value ? .isSelected : [])
                        }
                    }.padding(KiviSpace.s20)
                }
            }
            group {
                settingsRow("recovery", "find missing words or unfinished recordings") { Button("open recovery") { KiviRecoveryWindow.shared.show() }.buttonStyle(KiviButton()) }
            }.padding(.top, KiviSpace.s16)
            advancedLink("more recording options", detail: "choose which microphone Kivi tries first", destination: "microphone").padding(.top, KiviSpace.s24)
        }.onDisappear { devices.stopPreview() }
    }

    private var permissions: some View {
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let micAllowed = micStatus == .authorized
        let accessibility = model.bridge.hasAccessibility
        return VStack(alignment: .leading, spacing: 0) {
            group {
                settingsRow("microphone", "lets kivi hear you when you dictate") {
                    if micAllowed { permissionBadge("granted") }
                    else if micStatus == .restricted { Text("restricted by macOS").font(KiviType.footnote).foregroundStyle(KiviTheme.muted) }
                    else {
                        Button(micStatus == .denied ? "open settings" : "allow") {
                            Task {
                                _ = await model.services.audioRecordingService.requestMicrophonePermission()
                                permissionRefresh.toggle()
                            }
                        }.buttonStyle(KiviButton())
                    }
                }
                rowDivider
                settingsRow("accessibility", "lets kivi type into your apps") {
                    if accessibility { permissionBadge("active this session") }
                    else { Button("allow") { model.bridge.requestAccessibility(); permissionRefresh.toggle() }.buttonStyle(KiviButton()) }
                }
            }.id(permissionRefresh)
            Button("practice dictation") { model.showWelcome = true }.buttonStyle(KiviButton()).padding(.top, 20)
        }
    }
    private func permissionBadge(_ text: String) -> some View {
        HStack(spacing: KiviSpace.s6) { Image(systemName: "checkmark.circle.fill").font(.system(size: 12)); Text(text).font(KiviType.footnote) }.foregroundStyle(KiviTheme.green)
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("your data")
            group {
                settingsRow("save takes", "keep completed dictations on this Mac") { Toggle("save takes", isOn: $keepHistory).labelsHidden().toggleStyle(SettingsSwitchStyle()).disabled(model.incognito) }
                rowDivider
                settingsRow("incognito", "new takes and correction learning are not saved") { Toggle("incognito", isOn: $model.incognito).labelsHidden().toggleStyle(SettingsSwitchStyle()) }
                rowDivider
                settingsRow("export your dictations", "save this app’s history as a text file") { Button("export") { model.exportHistory() }.buttonStyle(KiviButton()) }
            }
            sectionLabel("processing").padding(.top, 28)
            group {
                settingsRow("chat", model.talk.usesGroq ? "Messages go to an online service, even in Incognito." : "Processed on this Mac.") {
                    Button("configure") { model.settingsSection = "writing" }.buttonStyle(KiviButton())
                }
                rowDivider
                settingsRow("dictation cleanup", cleanupName) {
                    Button("configure") { model.settingsSection = "writing" }.buttonStyle(KiviButton())
                }
                rowDivider
                settingsRow("learn from corrections", model.incognito ? "paused in Incognito" : "remember repeated edits in supported apps") { KiviLearningSwitch() }
            }
            sectionLabel("on this Mac").padding(.top, KiviSpace.s32)
            group {
                settingsRow("local storage", "your saved takes and settings are kept on this Mac") { Image(systemName: "internaldrive").foregroundStyle(KiviTheme.green) }
                rowDivider
                settingsRow("retention and backups", "manage recording audio, history retention and local backups") { Button("configure") { model.openAdvanced("privacy") }.buttonStyle(KiviButton()) }
            }
            Text(model.dataDirectory.path).font(KiviTheme.mono(11)).foregroundStyle(KiviTheme.muted).textSelection(.enabled).padding(.top, KiviSpace.s20)
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 0) {
            group {
                HStack(spacing: KiviSpace.s16) {
                    if let icon = NSImage(named: NSImage.applicationIconName) { Image(nsImage: icon).resizable().frame(width: 46, height: 46) }
                    if let wordmark = KiviTheme.image("kivi-wordmark") { Image(nsImage: wordmark).resizable().scaledToFit().frame(width: 94, height: 60) }
                    else { Text("kivi").font(KiviTheme.serif(60)) }
                    Spacer()
                    Button { model.notify("Independent private UI study of Kivi by Sarvam AI. Combined version 1.0. Original artwork and fonts belong to their respective owners.") } label: { Image(systemName: "questionmark.circle").font(.system(size: 17)) }.buttonStyle(.plain).foregroundStyle(KiviTheme.muted).help("About this independent recreation")
                }.padding(KiviSpace.s20)
                rowDivider
                settingsRow("version " + AppConstants.appVersion, "Independent local edition. No subscription is connected.") {
                    Button("copy project link") { model.copy("https://github.com/orcus108/kivi") }.buttonStyle(KiviButton())
                }
            }
            sectionLabel("follow kivi").padding(.top, KiviSpace.s32)
            group {
                settingsRow("come talk to us", "@heykiviai") {
                    HStack(spacing: KiviSpace.s8) {
                        Link(destination: URL(string: "https://x.com/heykiviai")!) { Text("𝕏").font(.system(size: 17)).frame(width: 32, height: 30).overlay(RoundedRectangle(cornerRadius: 6).stroke(KiviTheme.line)) }
                        Link(destination: URL(string: "https://www.instagram.com/heykiviai/")!) { Image(systemName: "camera").font(.system(size: 15)).frame(width: 32, height: 30).overlay(RoundedRectangle(cornerRadius: 6).stroke(KiviTheme.line)) }
                    }.foregroundStyle(KiviTheme.ink)
                }
            }
            group { settingsRow("privacy policy", "how kivi handles your data") { Link(destination: URL(string: "https://heykivi.ai/privacy")!) { Image(systemName: "arrow.up.right").font(.system(size: 13)).frame(width: 30, height: 28) }.foregroundStyle(KiviTheme.muted) } }.padding(.top, KiviSpace.s16)
            Text("Kivi Dev · private build · TypeWhisper foundation · no Sarvam affiliation").font(KiviTheme.mono(10)).foregroundStyle(KiviTheme.muted).padding(.top, KiviSpace.s20)
        }
    }

    private var writing: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("dictation cleanup")
            group { KiviCleanupSetup() }
            if hybridMode != "none" {
                sectionLabel("text processing").padding(.top, KiviSpace.s32)
                group {
                    if model.saved.literal {
                        caption("Literal mode pauses cleanup, formatting, dictionary corrections and phrases.").padding(16)
                    }
                    settingsRow("light cleanup", "remove “um” and repeated words") { Toggle("light cleanup", isOn: $cleanup).labelsHidden().toggleStyle(SettingsSwitchStyle()) }
                    rowDivider
                    settingsRow("format spoken lists", "start a new paragraph when you say “new paragraph”") { Toggle("format spoken lists", isOn: $structure).labelsHidden().toggleStyle(SettingsSwitchStyle()) }
                    rowDivider
                    settingsRow("literal mode", "keep your exact words without corrections or formatting") { Toggle("literal mode", isOn: $model.saved.literal).labelsHidden().toggleStyle(SettingsSwitchStyle()).onChange(of: model.saved.literal) { model.persist() } }
                }
            }
            sectionLabel("personalization").padding(.top, KiviSpace.s32)
            group {
                settingsRow("learn from corrections", model.incognito ? "paused while incognito is on" : "remember names you correct repeatedly in supported apps") { KiviLearningSwitch() }
                rowDivider
                settingsRow("styles & rules", "choose how Kivi writes in each app") { Button("open styles") { model.page = .styles }.buttonStyle(KiviButton()) }
            }
            sectionLabel("chat").padding(.top, KiviSpace.s32)
            group { KiviTalkModelSettings(conversation: model.talk) }

        }
    }

    private var advancedTools: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("latest take")
            group {
                settingsRow("read back", "listen to the latest dictated text") {
                    Button("read back") { model.services.dictationViewModel.readBackLastTranscription() }
                        .buttonStyle(KiviButton())
                        .disabled(model.services.dictationViewModel.lastTranscribedText == nil)
                }
            }
            sectionLabel("editing & recording").padding(.top, KiviSpace.s32)
            group {
                settingsRow("edit selected text", "review a rewrite, then apply or copy it") { Button("open editor") { MenuBarActionDispatcher.performInLastExternalApplication { IntentSelectionEditor.shared.captureSelection() } }.buttonStyle(KiviButton()) }
                rowDivider
                settingsRow("edit pasted text", "paste text and describe the change you want") {
                    Button("paste text") { model.openEditor() }.buttonStyle(KiviButton())
                }
                rowDivider
                settingsRow("spoken selection editing", "record an instruction for selected text") {
                    HStack {
                        Button("record") { MenuBarActionDispatcher.performInLastExternalApplication { DictationViewModel.shared.startSelectionInstruction() } }.buttonStyle(KiviButton())
                        Button("stop") { model.services.dictationViewModel.stopSelectionInstruction() }.buttonStyle(KiviButton())
                    }
                }
                rowDivider
                settingsRow("transcribe a file", "turn an existing audio file into text") { Button("open files") { model.openAdvanced("files") }.buttonStyle(KiviButton()) }
                rowDivider
                settingsRow("audio recorder", "record and manage longer sessions") { Button("open recorder") { model.openAdvanced("recorder") }.buttonStyle(KiviButton()) }
            }
            sectionLabel("models & workflows").padding(.top, KiviSpace.s32)
            group {
                settingsRow("workflows", "configure reusable processing steps") { Button("open workflows") { model.openAdvanced("workflows") }.buttonStyle(KiviButton()) }
                rowDivider
                settingsRow("speech engine", model.modelStatus) { Button("manage engines") { model.openAdvanced("models") }.buttonStyle(KiviButton()) }
                rowDivider
                settingsRow("older provider settings", "manage previous Groq or Gemini keys. Choose your dictation cleanup service in Writing.") {
                    Button("older settings") { model.openAdvanced("general") }.buttonStyle(KiviButton())
                }
            }
            sectionLabel("diagnostics").padding(.top, KiviSpace.s32)
            group { CleanupInspector() }.padding(.bottom, KiviSpace.s12)
            group {
                settingsRow("error log", "inspect recent technical errors") {
                    Button("open log") { ManagedAppWindowOpener.shared.open(id: "errors") }.buttonStyle(KiviButton())
                }
            }
        }
    }

    private func advancedLink(_ title: String, detail: String, destination: String) -> some View {
        VStack(alignment: .leading, spacing: KiviSpace.s8) {
            Button(title) { model.openAdvanced(destination) }.buttonStyle(KiviButton(size: .small))
            caption(detail + " · opens advanced settings")
        }
    }

    private func sectionLabel(_ text: String) -> some View { Text(text).font(KiviType.calloutStrong).padding(.bottom, KiviSpace.s8) }
    private func caption(_ text: String) -> some View { Text(text).font(KiviType.footnote).foregroundStyle(KiviTheme.muted).fixedSize(horizontal: false, vertical: true) }
    private func group<Content: View>(@ViewBuilder content: () -> Content) -> some View { VStack(spacing: 0, content: content).frame(maxWidth: .infinity).background(KiviTheme.panel, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(KiviTheme.line)) }
    private var rowDivider: some View { Rectangle().fill(KiviTheme.line).frame(height: 1).padding(.horizontal, KiviSpace.s20) }
    private func settingsRow<Content: View>(_ title: String, _ subtitle: String, info: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        adaptiveRow {
            VStack(alignment: .leading, spacing: KiviSpace.s6) {
                HStack(spacing: KiviSpace.s6) { Text(title).font(KiviType.calloutStrong); if info { Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(KiviTheme.muted) } }
                if !subtitle.isEmpty { Text(subtitle).font(KiviType.body).foregroundStyle(KiviTheme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            if detailWidth >= 600 { Spacer(minLength: 4) }
            content().environment(\.kiviButtonSize, .small)
        }.padding(.horizontal, KiviSpace.s20).padding(.vertical, KiviSpace.s12).frame(minHeight: 66)
            .background(focusRow == title ? KiviTheme.green.opacity(0.12) : .clear).id(title)
    }
    private func adaptiveRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let layout = detailWidth < 600
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: KiviSpace.s12))
            : AnyLayout(HStackLayout(spacing: KiviSpace.s20))
        return layout(content)
    }
    private func menuLabel(_ value: String) -> some View { HStack(spacing: KiviSpace.s20) { Text(value).font(KiviType.footnote).lineLimit(1).truncationMode(.middle); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)) }.padding(.horizontal, KiviSpace.s12).frame(maxWidth: 240).frame(height: 28).background(KiviTheme.wash.opacity(KiviTint.rest), in: RoundedRectangle(cornerRadius: KiviRadius.control, style: .continuous)) }
    private func resetPage() {
        switch section {
        case .general: model.saved.appearance = "system"; model.saved.reduceMotion = false; model.persist()
        case .recordingIndicator: dictation.indicatorStyle = .minimal; dictation.indicatorTheme = .classic; dictation.notchIndicatorRightContent = .waveform
        default: break
        }
    }

}

struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { SettingsSwitchBody(configuration: configuration) }
}
private struct SettingsSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.kiviReduceMotion) private var appReduceMotion
    var body: some View {
        Button { configuration.isOn.toggle() } label: { EmptyView() }
            .buttonStyle(KiviSwitchStyle(isOn: configuration.isOn, reduceMotion: systemReduceMotion || appReduceMotion))
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
private struct KiviDeviceMeter: View {
    @ObservedObject var devices: AudioDeviceService
    var reduceMotion: Bool
    var body: some View { Waveform(level: Double(devices.previewAudioLevel), reduceMotion: reduceMotion || !devices.isPreviewActive) }
}

private struct KiviCleanupSetup: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(KiviOpenAICleanup.modeKey) private var mode: String?
    @AppStorage(UserDefaultsKeys.historyEnabled) private var history = true
    @State private var key = ""
    @State private var connecting: Task<Void, Never>?
    @State private var message: String?
    @State private var editing: CleanupProvider?
    @State private var managing = false
    @AppStorage(KiviOpenAICleanup.fallbackKey) private var backupMode: String?
    @State private var settingBackup = false
    @AppStorage("kivi.free.cleanup.provider") private var freeChoice: String?
    @FocusState private var focused: Bool

    private var local: Bool {
        guard let id = model.services.modelManagerService.selectedProviderId else { return false }
        return PluginManager.shared?.loadedTranscriptionPlugin(for: id)?.manifest.resolvedHosting == .local
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                choice("off", selected: mode == "none") { select(nil) }
                choice("free API", selected: isFree) { select(freeProvider) }.help("Use Groq or Gemini for transcript cleanup")
                choice("OpenAI", selected: current == .openAI) { select(.openAI) }
            }
            if let editing {
                setup(editing)
            } else {
                if current == nil {
                    Text("Free API uses Groq or Gemini. Both API modes send dictated text to the selected service.").font(KiviType.footnote).foregroundStyle(KiviTheme.muted)
                }
                if let current {
                    Text(!local ? "Paused. Choose on-device dictation to use cleanup." :
                        model.saved.literal || model.incognito || !history ? "Paused during literal mode, incognito or when history is off." :
                        "Each dictated transcript goes to \(current.name). Audio stays on your Mac.")
                        .font(KiviType.body).foregroundStyle(KiviTheme.muted)
                } else if mode == "none" {
                    Text("Your words stay as transcribed. No cleanup request is sent.").font(KiviType.body)
                } else {
                    Text(legacyDescription).font(KiviType.body)
                }
                if current == .openAI { fallbackOptions }
                if isFree {
                    freeOptions
                }
                Button(managing ? "hide keys" : "manage keys") { managing.toggle() }
                    .buttonStyle(KiviButton(.quiet, size: .small))
                if managing {
                    ForEach([CleanupProvider.openAI, .groq, .gemini], id: \.self) { provider in
                        HStack {
                            Text(provider.name).font(KiviType.body)
                            Spacer()
                            Button("set key") { begin(provider) }.buttonStyle(KiviButton(size: .small))
                            Button("remove from Keychain") { disconnect(provider) }.buttonStyle(KiviButton(.quiet, size: .small))
                        }
                    }
                    Text("Removing a key here leaves older keys saved in other tools alone.").font(KiviType.footnote)
                }
            }
            if let message { Text(message).font(KiviType.body) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).onDisappear { reset() }
    }

    private var current: CleanupProvider? { CleanupProvider(rawValue: mode ?? "") }
    private var isFree: Bool { current == .groq || current == .gemini }
    private var legacyDescription: String {
        if mode == nil && IntentTextPipeline.enabled(SelfCorrectionService.enabledKey) {
            return "Previous settings apply. Spoken corrections may go to \(SelfCorrectionService.groqSelected ? "Groq" : "Gemini")."
        }
        return "Local settings apply. Choose off for the original transcript."
    }
    private var freeProvider: CleanupProvider {
        if freeChoice == "groq" { return .groq }
        if freeChoice == "gemini" { return .gemini }
        let preferred: CleanupProvider = SelfCorrectionService.groqSelected ? .groq : .gemini
        let other: CleanupProvider = preferred == .groq ? .gemini : .groq
        return preferred.savedKey() == nil && other.savedKey() != nil ? other : preferred
    }
    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(KiviChoiceStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var fallbackOptions: some View {
        let backup = KiviOpenAICleanup.fallback(backupMode)
        return VStack(alignment: .leading, spacing: 8) {
            Text("if OpenAI is unavailable").font(KiviType.bodyStrong)
            HStack(spacing: 8) {
                choice("no API", selected: backup == nil) { reset(); backupMode = nil }
                ForEach([CleanupProvider.groq, .gemini], id: \.self) { provider in
                    choice(provider.name, selected: backup == provider) {
                        if provider.savedKey() == nil {
                            begin(provider)
                            settingBackup = true
                        } else {
                            reset()
                            backupMode = provider.rawValue
                        }
                    }
                }
            }
            Text(backup.map { "Kivi sends the transcript to " + $0.name + " once if OpenAI fails. If both fail, cleanup stays on this Mac." }
                ?? "Cleanup stays on this Mac if OpenAI fails. Choose Groq or Gemini to send the transcript there instead.")
                .font(KiviType.footnote).foregroundStyle(KiviTheme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var freeOptions: some View {
        HStack {
            choice("Groq", selected: current == .groq) { select(.groq) }
            choice("Gemini", selected: current == .gemini) { select(.gemini) }
            Text("Your provider’s limits and rates apply.").font(KiviType.footnote)
        }
    }
    @ViewBuilder private func setup(_ provider: CleanupProvider) -> some View {
        if provider != .openAI && !settingBackup { freeOptions }
        Text("Add a \(provider.name) key").font(KiviType.bodyStrong)
        SecureField("\(provider.name) API key", text: $key).textFieldStyle(.plain).font(KiviType.body)
            .padding(12).background(KiviTheme.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? KiviTheme.green : KiviTheme.line))
            .focused($focused).disabled(connecting != nil).accessibilityLabel("\(provider.name) API key")
        Text(settingBackup ? "Checks a sample and saves the key in Keychain. Only sends transcripts to " + provider.name + " if OpenAI is unavailable." : "Checks a sample, saves the key in Mac Keychain, then sends dictated text to \(provider.name). Your current choice stays active until then.")
            .font(KiviType.body).foregroundStyle(KiviTheme.muted)
        HStack {
            Button(connecting == nil ? (settingBackup ? "check & use as fallback" : "check & turn on") : "checking…") { connect(provider) }
                .buttonStyle(KiviButton(primary: true)).disabled(key.isEmpty || connecting != nil)
            Button("cancel") { reset() }.buttonStyle(KiviButton(.quiet)).keyboardShortcut(.cancelAction)
        }
    }
    private func reset() {
        settingBackup = false
        connecting?.cancel()
        connecting = nil
        key = ""
        editing = nil
        message = nil
        managing = false
    }
    private func begin(_ provider: CleanupProvider) {
        reset()
        editing = provider
        focused = true
    }
    private func select(_ provider: CleanupProvider?) {
        reset()
        if let provider, provider.savedKey() == nil { begin(provider); return }
        activate(provider)
    }
    private func activate(_ provider: CleanupProvider?) {
        if provider == .groq || provider == .gemini { freeChoice = provider?.rawValue }
        mode = provider?.rawValue ?? "none"
        CleanupInspection.shared.clear()
    }
    private func disconnect(_ provider: CleanupProvider) {
        if backupMode == provider.rawValue { backupMode = nil }
        if current == provider { activate(nil) }
        do {
            try KeychainService.delete(service: provider.service)
            message = "No \(provider.name) cleanup key in Keychain."
        } catch { message = "Couldn’t remove the key. Unlock Mac Keychain and try again." }
    }
    private func connect(_ provider: CleanupProvider) {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = provider == .openAI ? "sk-" : provider == .groq ? "gsk_" : "AIza"
        guard token.hasPrefix(prefix), !token.contains(where: \.isWhitespace) else {
            message = "Paste a \(provider.name) key beginning with \(prefix)."
            return
        }
        message = nil
        connecting = Task { @MainActor in
            do {
                let sample = KiviOpenAICleanup.sample
                let request = try provider.request(sample, key: token)
                _ = try await KiviOpenAICleanup.send(request, text: sample, provider: provider)
                guard !Task.isCancelled else { return }
                try KeychainService.save(key: token, service: provider.service)
                if settingBackup {
                    backupMode = provider.rawValue
                    settingBackup = false
                } else {
                    activate(provider)
                }
                key = ""
                editing = nil
            } catch {
                guard !Task.isCancelled else { return }
                if error is KeychainError { message = "Couldn’t save the key. Unlock Mac Keychain and try again." }
                else { message = "Couldn’t check the sample. Check the key and connection, then retry." }
            }
            connecting = nil
        }
    }
}

struct CleanupInspector: View {
    @ObservedObject private var inspection: CleanupInspection

    init(inspection: CleanupInspection = .shared, expanded: Bool = false, showBody: Bool = false) {
        self.inspection = inspection
        _expanded = State(initialValue: expanded)
        _showBody = State(initialValue: showBody)
    }
    @AppStorage(KiviOpenAICleanup.modeKey) private var mode: String?
    @AppStorage(UserDefaultsKeys.historyEnabled) private var history = true
    @State private var expanded = false
    @State private var showBody = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(expanded ? "hide cleanup comparison" : "compare dictation cleanup") {
                expanded.toggle()
                showBody = false
            }.buttonStyle(KiviButton(.quiet)).accessibilityValue(expanded ? "expanded" : "collapsed")
            if expanded {
                if !history || CleanupProvider(rawValue: mode ?? "") == nil {
                    Text("Choose Free API or OpenAI in Writing and enable saved takes outside incognito.")
                } else if let report = inspection.report {
                    Text(report.provider.name + " · " + report.provider.model).font(KiviType.bodyStrong)
                    Text(report.outcome)
                    field(report.body == nil ? "original · not sent" : "before · transcript", report.before)
                    if let reply = report.reply { field("after · provider reply", reply) }
                    if report.result != report.reply { field("after local cleanup", report.result) }
                    if let body = report.body {
                        Button(showBody ? "hide request body" : "show request body") { showBody.toggle() }
                            .buttonStyle(KiviButton(size: .small))
                        if showBody { field("request body", String(decoding: body, as: UTF8.self)) }
                    }
                    Button("clear") { inspection.clear(); showBody = false }.buttonStyle(KiviButton())
                } else {
                    Text("Keeps one comparison in memory for 10 minutes. Use on-device dictation outside literal mode. No extra API call.")
                    if inspection.ticket != nil {
                        Text("Waiting for your next eligible dictation…").font(KiviType.bodyStrong)
                        Button("cancel") { inspection.clear() }.buttonStyle(KiviButton())
                    } else {
                        Button("inspect next dictation") { showBody = false; inspection.arm() }.buttonStyle(KiviButton())
                    }
                }
            }
        }.font(KiviType.body).padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: history) { _, enabled in if !enabled { inspection.clear() } }
    }
    private func field(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(KiviType.footnoteStrong).foregroundStyle(KiviTheme.muted)
            Text(verbatim: value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
