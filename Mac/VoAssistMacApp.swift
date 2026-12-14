import AVFoundation
import SwiftUI

@main
struct VoAssistMacApp: App {
    init() { SystemVoice.configureBackend { NativeOrRemoteSpeechBackend() } }
    var body: some Scene {
        Window(L10n.text("旁白助手"), id: "settings") {
            MacSettings()
                .padding(24)
                .frame(width: L10n.locale.languageCode == "en" ? 620 : 460)
        }
        .windowResizability(.contentSize)
    }
}

private struct SchemeDraft: Identifiable {
    let scheme: VoiceScheme
    let isNew: Bool
    var id: UUID { scheme.id }
}

private struct MacSettings: View {
    @StateObject private var voiceCatalog = VoiceMenuCatalog()
    @State private var schemes: [VoiceScheme] = []
    @SceneStorage("settingsScheme") private var selection = VoiceScheme.defaultTingting.id.uuidString
    @State private var editing: SchemeDraft?
    @State private var showingRules = false
    @State private var showingHelp = false
    @State private var showingShare = false
    @State private var error: String?
    @State private var preview = AVSpeechSynthesizer()

    private var selected: VoiceScheme? { schemes.first { $0.id.uuidString == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.text("语音方案"))
                Menu(selected?.name ?? L10n.text("请选择")) {
                    Picker(L10n.text("语音方案"), selection: $selection) {
                        ForEach(schemes) { Text($0.name).tag($0.id.uuidString) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .accessibilityLabel(Text(L10n.text("语音方案，\(selected?.name ?? L10n.text("未选择"))")))
                Button(L10n.text("新建方案…")) {
                    preview.stopSpeaking(at: .immediate)
                    editing = SchemeDraft(scheme: VoiceScheme(name: "", main: .tingting, secondary: .samantha), isNew: true)
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            if let selected {
                Text([selected.main, selected.secondary, selected.third].compactMap { $0 }.map { voiceCatalog.labels[$0.id] ?? $0.name }.joined(separator: " + "))
                BoostSlider(title: selected.speedLabel(.main), value: rateBinding(selected, .main))
                BoostSlider(title: selected.speedLabel(.other), value: rateBinding(selected, .other))
                    .disabled(selected.secondary == nil)
                BoostSlider(title: selected.speedLabel(.third), value: rateBinding(selected, .third))
                    .disabled(selected.third == nil)
                AdaptiveActions {
                    Button(L10n.text("编辑方案…")) {
                        preview.stopSpeaking(at: .immediate)
                        editing = SchemeDraft(scheme: selected, isNew: false)
                    }
                    Button(L10n.text("试听当前方案")) { play(selected) }
                    Menu(L10n.text("排列方案")) {
                        Button(L10n.text("上移")) { move(selected, by: -1) }.disabled(schemes.first?.id == selected.id)
                        Button(L10n.text("下移")) { move(selected, by: 1) }.disabled(schemes.last?.id == selected.id)
                    }.fixedSize()
                }
            }
            if VoiceScheme.defaults.contains(where: { preset in !schemes.contains { $0.id == preset.id } }) {
                Button(L10n.text("恢复默认方案")) {
                    do {
                        schemes = try VoiceScheme.restoreDefaults()
                        selection = VoiceScheme.defaultTingting.id.uuidString
                        AVSpeechSynthesisProviderVoice.updateSpeechVoices()
                    } catch { self.error = error.localizedDescription }
                }
            }
            Button(L10n.text("朗读修正规则…")) {
                preview.stopSpeaking(at: .immediate)
                showingRules = true
            }
            Button(L10n.text("分享与导入…")) { showingShare = true }
            Button(L10n.text("服务与帮助…")) { showingHelp = true }
            Text(L10n.text("在“旁白实用工具”的“语音”中选择用于朗读的方案。"))
                .font(.callout)
        }
        .onAppear {
            SpeechServiceManager.shared.startAfterLaunch()
            reload()
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            if CommandLine.arguments.contains("-autotest") {
                ExtensionProbe.run(text: DraftPreview.sample, scheme: .defaultTingting) { result in
                    print(result.lines.joined(separator: "\n"))
                    exit(result.ok ? 0 : 1)
                }
            }
        }
        .task(id: schemes.map { [$0.id.uuidString, $0.main.id, $0.secondary?.id ?? "", $0.third?.id ?? "", String($0.balanceVolume)] }) {
            await calibrate()
        }
        .task(id: [selection] + schemes.flatMap { [$0.main.id, $0.secondary?.id ?? "", $0.third?.id ?? ""] }) {
            _ = await voiceCatalog.refresh()
        }
        .sheet(isPresented: $showingShare) { MacShareView(didImport: imported) }
        .onOpenURL { url in
            Task { @MainActor in
                do { error = try await MacShareView.apply(MacShareView.read(url), didImport: imported) }
                catch { self.error = error.localizedDescription }
            }
        }
        .sheet(isPresented: $showingHelp) { MacHelpView() }
        .onDisappear { preview.stopSpeaking(at: .immediate) }
        .onChange(of: selection) { _ in preview.stopSpeaking(at: .immediate) }
        .sheet(item: $editing) { request in
            let original = request.scheme
            let isNew = request.isNew
            SchemeEditor(draft: original, isNew: isNew, originalLanguage: original.language, voiceCatalog: voiceCatalog) { draft in
                schemes = try VoiceScheme.store(draft, replacing: isNew ? nil : original)
                selection = draft.id.uuidString
                if isNew || original.name != draft.name || original.language != draft.language {
                    AVSpeechSynthesisProviderVoice.updateSpeechVoices()
                }
            } remove: {
                schemes = try VoiceScheme.remove(original)
                selection = schemes.first?.id.uuidString ?? ""
                AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            }
        }
        .sheet(isPresented: $showingRules) {
            ReadingRulesView(scheme: selected ?? .defaultTingting)
        }
        .alert(L10n.text("旁白助手"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L10n.text("好")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func imported(_ addedSchemes: Int) {
        if addedSchemes > 0 {
            reload()
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        }
    }

    private func move(_ scheme: VoiceScheme, by offset: Int) {
        do {
            schemes = try VoiceScheme.move(scheme.id, by: offset)
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
        } catch { self.error = error.localizedDescription }
    }

    @MainActor private func calibrate() async {
        guard let first = schemes.first else { return }
        if BoostSettings.load().rateMap == nil {
            let map = await Task.detached(priority: .utility) { RateMap.calibrate(voice: SystemVoice(), entry: first.main) }.value
            guard !Task.isCancelled else { return }
            if let map { _ = BoostSettings.update { if $0.rateMap == nil { $0.rateMap = map } } }
        }
        for scheme in schemes where scheme.balanceVolume {
            for role in [RunVoice.other, .third] {
                guard let entry = scheme.entry(for: role),
                      (role == .other ? scheme.secondaryGainDB : scheme.thirdGainDB) == nil else { continue }
                let gain = await measuredGain(scheme, role: role)
                guard !Task.isCancelled else { return }
                guard let gain, let current = VoiceScheme.loadIfOpen()?.first(where: { $0.id == scheme.id }),
                      current.main == scheme.main, current.entry(for: role) == entry, current.balanceVolume,
                      (role == .other ? current.secondaryGainDB : current.thirdGainDB) == nil else { continue }
                var updated = current
                if role == .other { updated.secondaryGainDB = gain } else { updated.thirdGainDB = gain }
                do { schemes = try VoiceScheme.store(updated, replacing: current) }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private func rateBinding(_ scheme: VoiceScheme, _ voice: RunVoice) -> Binding<Double> {
        Binding(get: { scheme.boost(for: voice) }, set: { value in
            if VoiceScheme.saveBoost(value, for: scheme.id, voice: voice) {
                reload()
            } else {
                error = L10n.text("语速保存失败，请检查共享方案是否可写。")
            }
        })
    }

    private func reload() {
        guard SharedStore.container != nil, let list = VoiceScheme.loadIfOpen() else {
            error = L10n.text("无法读取共享方案，请确认应用有权限访问 App Group。")
            return
        }
        schemes = list
        if selected == nil, let first = list.first { selection = first.id.uuidString }
    }

    private func play(_ scheme: VoiceScheme) {
        let id = scheme.providerIdentifier
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            $0.identifier == id || $0.identifier.hasSuffix("." + id)
        }) else {
            error = L10n.text("系统正在更新声音列表，请稍后再试听。")
            return
        }
        preview.stopSpeaking(at: .immediate)
        let phrase = AVSpeechUtterance(string: DraftPreview.sample)
        phrase.voice = voice
        preview.speak(phrase)
    }
}

struct BoostSlider: View {
    let title: String
    @Binding var value: Double
    var range = VoiceScheme.boostRange

    var body: some View {
        HStack {
            Slider(value: $value, in: range, step: 0.1) { Text(title) }
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(L10n.text("\(value.formatted()) 倍")))
            Text(L10n.text("\(value.formatted()) 倍")).monospacedDigit().accessibilityHidden(true)
        }
    }
}

extension VoiceScheme {
    func speedLabel(_ role: RunVoice) -> String {
        switch role {
        case .main: return L10n.text("主语音语速")
        case .other: return L10n.text("副语音 1语速")
        case .third: return L10n.text("副语音 2语速")
        }
    }
}

func measuredGain(_ scheme: VoiceScheme, role: RunVoice = .other) async -> Double? {
    guard let other = scheme.entry(for: role) else { return nil }
    return await Task.detached(priority: .utility) {
        let voice = SystemVoice()
        guard let a = Loudness.measure(voice: voice, entry: scheme.main),
              let b = Loudness.measure(voice: voice, entry: other) else { return nil }
        return Loudness.balanceDB(main: a, secondary: b)
    }.value
}

/// 按钮放不下时改为纵向排列，保留原来的键盘及旁白读取顺序。
struct AdaptiveActions<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) { content().fixedSize() }
            VStack(alignment: .leading, spacing: 8) { content() }
        }
    }
}
