import SwiftUI

struct SchemeEditor: View {
    @State var draft: VoiceScheme
    let isNew: Bool
    let save: (VoiceScheme) throws -> Void
    let remove: () throws -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var voices: [VoiceEntry] = []
    @State private var loading = true
    @State private var confirmDelete = false
    @State private var error: String?

    private var mainVoices: [VoiceEntry] { voices.filter { LanguageRuns.isChinese($0.lang) } }
    private var otherVoices: [VoiceEntry] { voices.filter { $0.lang == "en" || $0.lang.hasPrefix("en-") } }
    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!isNew || (!mainVoices.isEmpty && !otherVoices.isEmpty))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "新建双语方案" : "编辑方案").font(.title2).accessibilityAddTraits(.isHeader)
            Form {
                TextField("方案名称", text: $draft.name).focused($nameFocused)
                if loading {
                    ProgressView("正在读取可用声音…").controlSize(.small)
                } else if mainVoices.isEmpty || otherVoices.isEmpty {
                    Text("未能取得可用的中文和英文声音。")
                    Button("重新读取声音", action: loadVoices)
                } else {
                    Picker("中文主声音", selection: Binding(get: { draft.main.id }, set: { id in
                        if let voice = mainVoices.first(where: { $0.id == id }) { draft.main = voice }
                    })) {
                        if !mainVoices.contains(where: { $0.id == draft.main.id }) {
                            Text("\(draft.main.name)（当前不可用）").tag(draft.main.id)
                        }
                        ForEach(mainVoices, id: \.id) { Text(voiceName($0)).tag($0.id) }
                    }
                    Picker("英文副声音", selection: Binding(get: { draft.secondary?.id ?? "" }, set: { id in
                        if let voice = otherVoices.first(where: { $0.id == id }) { draft.secondary = voice }
                    })) {
                        if let other = draft.secondary {
                            if !otherVoices.contains(where: { $0.id == other.id }) {
                                Text("\(other.name)（当前不可用）").tag(other.id)
                            }
                        } else {
                            Text("未设置").tag("")
                        }
                        ForEach(otherVoices, id: \.id) { Text(voiceName($0)).tag($0.id) }
                    }
                }
                BoostSlider(title: "中文语速", value: Binding(get: { draft.boost }, set: {
                    draft.secondaryBoost = draft.boost(for: .other)
                    draft.boost = $0
                }))
                if draft.secondary != nil {
                    BoostSlider(title: "英文语速", value: Binding(get: { draft.boost(for: .other) }, set: { draft.secondaryBoost = $0 }))
                }
                Picker("数字读法", selection: $draft.numbers) {
                    Text("跟随系统").tag(NumberReading.system)
                    Text("按数值读").tag(NumberReading.values)
                    Text("逐位读").tag(NumberReading.digits)
                }
                Toggle("使用朗读修正规则", isOn: $draft.useRules)
                DraftPreview(scheme: draft)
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
                Button("保存") { finish { try save(draft) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear { nameFocused = true; loadVoices() }
        .onChange(of: draft.main.id) { _ in draft.secondaryGainDB = nil }
        .onChange(of: draft.secondary?.id) { _ in draft.secondaryGainDB = nil }
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func finish(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func voiceName(_ voice: VoiceEntry) -> String {
        "\(voice.name) · \(Locale.current.localizedString(forIdentifier: voice.lang) ?? voice.lang)"
    }

    private func loadVoices() {
        loading = true
        ExtensionProbe.usableVoices { list in
            DispatchQueue.main.async {
                voices = (list ?? []).filter { VoiceEntry.isWrappable($0.id) }
                    .sorted { ($0.lang, $0.name, $0.id) < ($1.lang, $1.name, $1.id) }
                if isNew {
                    draft.main = mainVoices.first { $0.id == draft.main.id } ?? mainVoices.first ?? draft.main
                    draft.secondary = otherVoices.first { $0.id == draft.secondary?.id } ?? otherVoices.first
                }
                loading = false
            }
        }
    }
}
