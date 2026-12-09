import AVFoundation
import SwiftUI

struct SchemeEditor: View {
    @State var draft: VoiceScheme
    let isNew: Bool
    let originalLanguage: String
    let save: (VoiceScheme) throws -> Void
    let remove: () throws -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var voices: [VoiceEntry] = []
    @State private var voiceLabels: [String: String] = [:]
    @State private var loading = true
    @State private var confirmDelete = false
    @State private var error: String?

    @StateObject private var sampler = MacVoiceSampler()
    @State private var confirmLanguageChange = false
    @State private var live = false
    @State private var auditionID = UUID()

    private var otherVoices: [VoiceEntry] {
        voices.filter { LanguageRuns.isChinese($0.lang) != LanguageRuns.isChinese(draft.language) }
    }
    private var canSave: Bool { !isNew || voices.contains { $0.id == draft.main.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "新建语音方案" : "编辑方案").font(.title2).accessibilityAddTraits(.isHeader)
            Form {
                TextField("方案名称", text: $draft.name).focused($nameFocused)
                if loading {
                    ProgressView("正在读取可用声音…").controlSize(.small)
                } else if voices.isEmpty {
                    Text("未能取得可用声音。")
                    Button("重新读取声音", action: loadVoices)
                } else {
                    voicePicker("主声音", current: draft.main, options: voices, optional: false) { voice in
                        guard let voice, voice.id != draft.main.id else { return }
                        draft.main = voice
                        if let other = draft.secondary, LanguageRuns.isChinese(other.lang) == LanguageRuns.isChinese(voice.lang) {
                            draft.secondary = nil
                        }
                        draft.secondaryGainDB = nil
                    }
                    voicePicker("副声音", current: draft.secondary, options: otherVoices, optional: true) { voice in
                        if draft.secondary != voice { draft.secondary = voice; draft.secondaryGainDB = nil }
                    }
                }
                if !loading && !voices.isEmpty { Button("刷新可用声音", action: loadVoices) }
                BoostSlider(title: draft.speedLabel(.main), value: Binding(get: { draft.boost }, set: {
                    if draft.secondary != nil { draft.secondaryBoost = draft.boost(for: .other) }
                    draft.boost = $0
                }))
                if draft.secondary != nil {
                    BoostSlider(title: draft.speedLabel(.other), value: Binding(get: { draft.boost(for: .other) }, set: { draft.secondaryBoost = $0 }))
                    Toggle("副声音音量平衡", isOn: $draft.balanceVolume)
                    DisclosureGroup("高级语速设置") {
                        BoostSlider(title: "副声音相对语速", value: $draft.secondaryRate, range: VoiceScheme.secondaryRateRange)
                    }
                }
                Picker("数字读法", selection: $draft.numbers) {
                    Text("跟随系统").tag(NumberReading.system)
                    Text("按数值读").tag(NumberReading.values)
                    Text("逐位读").tag(NumberReading.digits)
                }
                Toggle("使用朗读修正规则", isOn: $draft.useRules)
                if !isNew {
                    Toggle("用旁白试用当前改动", isOn: $live).disabled(draft.language != originalLanguage)
                }
                DraftPreview(scheme: draft, showsRate: true)
            }
            HStack {
                if !isNew {
                    Button("删除方案…", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("删除这个语音方案？", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("删除方案", role: .destructive) { finish(remove) }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text("如果旁白正在使用这个声音，请先在旁白实用工具中选好其他声音。")
                        }
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if !isNew && draft.language != originalLanguage { confirmLanguageChange = true }
                    else { commit() }
                }
                .confirmationDialog("将方案移到新的语言列表？", isPresented: $confirmLanguageChange, titleVisibility: .visible) {
                    Button("保存", action: commit)
                } message: { Text("保存后，你可能需要在旁白实用工具中重新选择这个声音。") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear { nameFocused = true; loadVoices() }
        .task(id: [draft.main.id, draft.secondary?.id ?? "", String(draft.balanceVolume)]) {
            guard draft.secondaryGainDB == nil, draft.balanceVolume, draft.secondary != nil else { return }
            let gain = await measuredGain(draft)
            if !Task.isCancelled { draft.secondaryGainDB = gain }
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
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func updateAudition() {
        if !live { SchemeAudition.end(owner: auditionID) }
        else if !SchemeAudition.publish(draft, owner: auditionID) {
            live = false
            error = "无法试用这份草稿。"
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
        return LabeledContent(title) {
            Menu(current.map { "\(voiceLabels[$0.id] ?? $0.name) · \(Locale.current.localizedString(forIdentifier: $0.lang) ?? $0.lang)" } ?? "不使用") {
                if optional { Button("不使用副声音") { choose(nil) } }
                ForEach(common + others, id: \.self) { lang in
                    Menu(Languages.name(lang)) {
                        ForEach(groups[lang] ?? [], id: \.id) { entry in
                            Button { choose(entry) } label: {
                                if current?.id == entry.id { Label(voiceLabels[entry.id] ?? entry.name, systemImage: "checkmark") }
                                else { Text(voiceLabels[entry.id] ?? entry.name) }
                            }
                            .help(entry.id)
                        }
                    }
                }
            }
            .accessibilityLabel(Text("\(title)，\(current.map { voiceLabels[$0.id] ?? $0.name } ?? "不使用")"))
            Button("试听") {
                guard let current else { return }
                sampler.play(current) { error = $0 }
            }
            .accessibilityLabel(Text("试听\(title)")).disabled(!options.contains { $0.id == current?.id })
        }
    }

    private func loadVoices() {
        loading = true
        Task {
            let result = await Task.detached { Result<SpeechCatalog, Error> { NativeOrRemoteSpeechBackend.catalogue(refresh: true) } }.value
            switch result {
            case .success(let catalogue):
                voices = catalogue.voices
                voiceLabels = VoiceDisplayNames.labels(for: voices)
                error = catalogue.warning
                if isNew {
                    draft.main = voices.first { $0.id == draft.main.id } ?? voices.first(where: { LanguageRuns.isChinese($0.lang) }) ?? voices.first ?? draft.main
                    draft.secondary = otherVoices.first { $0.id == draft.secondary?.id } ?? otherVoices.first
                }
            case .failure(let failure):
                voices = []; voiceLabels = [:]; error = failure.localizedDescription
            }
            loading = false
        }
    }
}
