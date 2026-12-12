import AVFoundation
import SwiftUI

struct SchemeEditor: View {
    @State var draft: VoiceScheme
    let isNew: Bool
    let originalLanguage: String
    @ObservedObject var voiceCatalog: VoiceMenuCatalog
    let save: (VoiceScheme) throws -> Void
    let remove: () throws -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    private var voices: [VoiceEntry] { voiceCatalog.voices }
    private var voiceLabels: [String: String] { voiceCatalog.labels }
    @State private var loading = true
    @State private var samples: [String: String] = [:]
    @State private var confirmDelete = false
    @State private var pendingVoice: VoiceEntry?
    @State private var pendingRole: RunVoice = .main
    @State private var error: String?

    @StateObject private var sampler = MacVoiceSampler()
    @State private var confirmLanguageChange = false
    @State private var live = false
    @State private var auditionID = UUID()

    private var canSave: Bool { !isNew || voices.contains { $0.id == draft.main.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? L10n.text("新建语音方案") : L10n.text("编辑方案")).font(.title2).accessibilityAddTraits(.isHeader)
            ScrollView {
            Form {
                TextField(L10n.text("方案名称"), text: $draft.name).focused($nameFocused)
                if loading {
                    ProgressView(L10n.text("正在读取可用声音…")).controlSize(.small)
                } else if voices.isEmpty {
                    Text(L10n.text("未能取得可用声音。"))
                    Button(L10n.text("重新读取声音"), action: loadVoices)
                } else {
                    voicePicker(L10n.text("主语音"), current: draft.main, options: voices, optional: false) { voice in
                        guard let voice, voice.id != draft.main.id else { return }
                        selectVoice(voice, role: .main)
                    }
                    .alert(L10n.text("语音语言重复"), isPresented: Binding(
                        get: { pendingVoice != nil }, set: { if !$0 { pendingVoice = nil } }
                    )) {
                        Button(L10n.text("是，清除另一个副语音"), role: .destructive) {
                            if let voice = pendingVoice { applyVoice(voice, role: pendingRole, clearing: pendingConflicts) }
                            pendingVoice = nil
                        }
                        Button(L10n.text("否，当前副语音不使用"), role: .cancel) {
                            applyVoice(nil, role: pendingRole, clearing: [])
                            pendingVoice = nil
                        }
                    } message: { Text(duplicateVoiceMessage) }
                    voicePicker(L10n.text("副语音 1"), current: draft.secondary, options: voices, optional: true) { voice in
                        selectVoice(voice, role: .other)
                    }
                    voicePicker(L10n.text("副语音 2"), current: draft.third, options: voices, optional: true) { voice in
                        selectVoice(voice, role: .third)
                    }
                }
                if !loading && !voices.isEmpty { Button(L10n.text("刷新可用声音"), action: loadVoices) }
                BoostSlider(title: draft.speedLabel(.main), value: Binding(get: { draft.boost }, set: {
                    if draft.secondary != nil { draft.secondaryBoost = draft.boost(for: .other) }
                    if draft.third != nil { draft.thirdBoost = draft.boost(for: .third) }
                    draft.boost = $0
                }))
                if draft.secondary != nil {
                    BoostSlider(title: draft.speedLabel(.other), value: Binding(get: { draft.boost(for: .other) }, set: { draft.secondaryBoost = $0 }))
                    DisclosureGroup(L10n.text("高级语速设置")) {
                        BoostSlider(title: L10n.text("副语音 1相对语速"), value: $draft.secondaryRate, range: VoiceScheme.secondaryRateRange)
                    }
                }
                if draft.third != nil {
                    BoostSlider(title: draft.speedLabel(.third), value: Binding(get: { draft.boost(for: .third) }, set: { draft.thirdBoost = $0 }))
                }
                TransitionSlider(value: Binding(get: { Double(draft.effectiveSwitchPauseMs) }, set: {
                    draft.switchPauseMs = min(100, max(0, Int($0.rounded())))
                }))
                .disabled(draft.secondary == nil && draft.third == nil)
                if draft.secondary != nil || draft.third != nil {
                    if draft.role(forLanguage: "zh") != draft.role(forLanguage: "ja") {
                        ChinesePreferenceSlider(percent: $draft.chineseThresholdPercent)
                    }
                    Toggle(L10n.text("附加声音音量平衡"), isOn: $draft.balanceVolume)
                }
                Picker(L10n.text("数字读法"), selection: $draft.numbers) {
                    Text(L10n.text("跟随系统")).tag(NumberReading.system)
                    Text(L10n.text("按数值读")).tag(NumberReading.values)
                    Text(L10n.text("逐位读")).tag(NumberReading.digits)
                }
                Toggle(L10n.text("使用朗读修正规则"), isOn: $draft.useRules)
                if !isNew {
                    Toggle(L10n.text("用旁白试用当前改动"), isOn: $live).disabled(draft.language != originalLanguage)
                }
                DraftPreview(scheme: draft, showsRate: true)
            }
            }.frame(maxHeight: 580)
            HStack {
                if !isNew {
                    Button(L10n.text("删除方案…"), role: .destructive) { confirmDelete = true }
                        .confirmationDialog(L10n.text("删除这个语音方案？"), isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button(L10n.text("删除方案"), role: .destructive) { finish(remove) }
                            Button(L10n.text("取消"), role: .cancel) {}
                        } message: {
                            Text(L10n.text("如果旁白正在使用这个声音，请先在旁白实用工具中选好其他声音。"))
                        }
                }
                Spacer()
                Button(L10n.text("取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("保存")) {
                    if draft.hasDuplicateLanguages {
                        error = L10n.text("同一方案不能包含重复语言，请调整语音选择。简繁中文和粤语视为同一种语言。")
                    } else { requestSave() }
                }
                .confirmationDialog(L10n.text("将方案移到新的语言列表？"), isPresented: $confirmLanguageChange, titleVisibility: .visible) {
                    Button(L10n.text("保存"), action: commit)
                } message: { Text(L10n.text("保存后，你可能需要在旁白实用工具中重新选择这个声音。")) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: L10n.locale.languageCode == "en" ? 680 : 480)
        .onAppear { nameFocused = true; loadVoices() }
        .task(id: [draft.main.id, draft.secondary?.id ?? "", String(draft.balanceVolume)]) {
            guard draft.secondaryGainDB == nil, draft.balanceVolume, draft.secondary != nil else { return }
            let gain = await measuredGain(draft)
            if !Task.isCancelled { draft.secondaryGainDB = gain }
        }
        .task(id: [draft.main.id, draft.third?.id ?? "", String(draft.balanceVolume)]) {
            guard draft.thirdGainDB == nil, draft.balanceVolume, draft.third != nil else { return }
            let gain = await measuredGain(draft, role: .third)
            if !Task.isCancelled { draft.thirdGainDB = gain }
        }
        .onChange(of: live) { _ in updateAudition() }
        .onChange(of: draft) { _ in
            if live && draft.language != originalLanguage { live = false }
            else if live { updateAudition() }
        }
        .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
            if live { updateAudition() }
        }
        .onDisappear {
            SchemeAudition.end(owner: auditionID)
            sampler.stop()
        }
        .alert(L10n.text("旁白助手"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L10n.text("好")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func roleTitle(_ role: RunVoice) -> String {
        role == .main ? L10n.text("主语音") : role == .other ? L10n.text("副语音 1") : L10n.text("副语音 2")
    }

    private func conflicts(for voice: VoiceEntry, role: RunVoice) -> [RunVoice] {
        RunVoice.allCases.filter {
            $0 != role && draft.entry(for: $0).map { LanguageRuns.languageGroup($0.lang) == LanguageRuns.languageGroup(voice.lang) } == true
        }
    }

    private var pendingConflicts: [RunVoice] {
        pendingVoice.map { conflicts(for: $0, role: pendingRole) } ?? []
    }

    private func voiceNames(for roles: [RunVoice]) -> String {
        roles.map { role in
            let name = draft.entry(for: role).map { voiceLabels[$0.id] ?? $0.name } ?? ""
            return "\(roleTitle(role))「\(name)」"
        }.joined(separator: "、")
    }

    private var duplicateVoiceMessage: String {
        let names = voiceNames(for: pendingConflicts)
        return L10n.text("所选语音与\(names)属于同一语言大类。是否清除\(names)，并使用所选语音？选择“否”将使\(roleTitle(pendingRole))不使用。简繁中文和粤语视为同一种语言。")
    }

    private func selectVoice(_ voice: VoiceEntry?, role: RunVoice) {
        guard voice != draft.entry(for: role) else { return }
        guard let voice else { applyVoice(nil, role: role, clearing: []); return }
        let duplicates = conflicts(for: voice, role: role)
        guard !duplicates.isEmpty else { applyVoice(voice, role: role, clearing: []); return }
        let names = voiceNames(for: duplicates)
        if role == .main {
            applyVoice(voice, role: role, clearing: duplicates)
            error = L10n.text("主语音已更换。因语言重复，已将\(names)设为“不使用”。简繁中文和粤语视为同一种语言。")
        } else if duplicates.contains(.main) {
            applyVoice(nil, role: role, clearing: [])
            error = L10n.text("所选语音与主语音的语言重复，已将\(roleTitle(role))设为“不使用”。简繁中文和粤语视为同一种语言。")
        } else {
            pendingRole = role
            pendingVoice = voice
        }
    }

    private func applyVoice(_ voice: VoiceEntry?, role: RunVoice, clearing conflicts: [RunVoice]) {
        for cleared in conflicts {
            if cleared == .other { draft.secondary = nil; draft.secondaryGainDB = nil }
            if cleared == .third { draft.third = nil; draft.thirdGainDB = nil }
            samples[roleTitle(cleared)] = nil
        }
        samples[roleTitle(role)] = nil
        switch role {
        case .main:
            guard let voice else { return }
            draft.main = voice
            draft.secondaryGainDB = nil
            draft.thirdGainDB = nil
        case .other: draft.secondary = voice; draft.secondaryGainDB = nil
        case .third: draft.third = voice; draft.thirdGainDB = nil
        }
    }

    private func requestSave() {
        if !isNew && draft.language != originalLanguage { confirmLanguageChange = true }
        else { commit() }
    }

    private func updateAudition() {
        if !live || draft.hasDuplicateLanguages { SchemeAudition.end(owner: auditionID) }
        else if !SchemeAudition.publish(draft, owner: auditionID) {
            live = false
            error = L10n.text("无法试用这份草稿。")
        }
    }

    private func finish(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func commit() {
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.name = draft.main.name }
        finish { try save(draft) }
    }

    private func voicePicker(_ title: String, current: VoiceEntry?, options: [VoiceEntry], optional: Bool,
                             choose: @escaping (VoiceEntry?) -> Void) -> some View {
        let groups = Dictionary(grouping: options, by: \.lang)
        let (common, others) = Languages.split(Array(groups.keys))
        return VStack(alignment: .leading) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            HStack {
                Menu(current.map { "\(voiceLabels[$0.id] ?? $0.name) · \(L10n.locale.localizedString(forIdentifier: $0.lang) ?? $0.lang)" } ?? L10n.text("不使用")) {
                    if optional { Button(L10n.text("不使用")) { sampler.stop(); choose(nil) } }
                    ForEach(common + others, id: \.self) { lang in
                        Menu(Languages.name(lang)) {
                            ForEach(groups[lang] ?? [], id: \.id) { entry in
                                Button { sampler.stop(); choose(entry) } label: {
                                    if current?.id == entry.id { Label(voiceLabels[entry.id] ?? entry.name, systemImage: "checkmark") }
                                    else { Text(voiceLabels[entry.id] ?? entry.name) }
                                }
                                .help(entry.id)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(Text("\(title)，\(current.map { voiceLabels[$0.id] ?? $0.name } ?? "不使用")"))
                Button(L10n.text("试听")) {
                    guard let current else { return }
                    sampler.play(current, text: samples[title] ?? VoiceSamples.text(for: current.lang)) { error = $0 }
                }
                .accessibilityLabel(Text(L10n.text("试听\(title)"))).disabled(!options.contains { $0.id == current?.id } || (samples[title] ?? VoiceSamples.text(for: current?.lang ?? "")).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let current {
                TextField(L10n.text("\(title)试听文字"), text: Binding(get: { samples[title] ?? VoiceSamples.text(for: current.lang) }, set: { samples[title] = $0 }))
                    .onChange(of: current.lang) { _ in samples[title] = nil; sampler.stop() }
            }
        }
    }

    private func loadVoices() {
        loading = true
        Task {
            guard let catalogue = await voiceCatalog.refresh() else { loading = false; return }
            error = catalogue.warning
            if isNew {
                draft.main = voices.first { $0.id == draft.main.id } ?? voices.first(where: { LanguageRuns.isChinese($0.lang) }) ?? voices.first ?? draft.main
                draft.secondary = voices.first { $0.id == draft.secondary?.id } ?? voices.first { LanguageRuns.languageGroup($0.lang) != LanguageRuns.languageGroup(draft.main.lang) }
            }
            loading = false
        }
    }
}

private struct ChinesePreferenceSlider: View {
    @Binding var percent: Int

    var body: some View {
        let title = L10n.text("东亚字符优先使用中文概率")
        let hint = L10n.text("纯汉字的前两种候选语言为中文和日语时，中文概率超过设定值就优先中文。默认 20%，调低更偏向中文，调到 50% 关闭优先。")
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).accessibilityHidden(true)
                Spacer()
                Text(verbatim: "\(percent)%").monospacedDigit().accessibilityHidden(true)
            }
            Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0.rounded()) }),
                   in: 0...50, step: 1) { Text(title) }
                .labelsHidden()
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(verbatim: "\(percent)%"))
                .accessibilityHint(Text(hint))
            Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct TransitionSlider: View {
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Slider(value: $value, in: 0...100, step: 1) {
                    Text(L10n.text("无标点语音衔接"))
                }
                .accessibilityLabel(Text(L10n.text("无标点语音衔接")))
                .accessibilityValue(Text("\(Int(value)) ms"))
                Text("\(Int(value)) ms").monospacedDigit()
                    .frame(minWidth: 58, alignment: .trailing).accessibilityHidden(true)
            }
            Text(L10n.text("仅影响当前方案；数值越大，换声音越舒缓。不随语速变化。"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 主界面和编辑菜单共享同一份目录及名称，避免启动时的回退目录与刷新后的菜单不一致。
@MainActor
final class VoiceMenuCatalog: ObservableObject {
    @Published private(set) var voices: [VoiceEntry] = []
    @Published private(set) var labels: [String: String] = [:]
    private var generation = UUID()

    func refresh() async -> SpeechCatalog? {
        let request = UUID()
        generation = request
        let catalogue = await Task.detached { NativeOrRemoteSpeechBackend.catalogue(refresh: true) }.value
        guard !Task.isCancelled, generation == request else { return nil }
        voices = catalogue.voices
        labels = VoiceDisplayNames.labels(for: catalogue.voices)
        return catalogue
    }
}
