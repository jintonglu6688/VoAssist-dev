import SwiftUI

struct ReadingRulesView: View {
    let scheme: VoiceScheme
    @Environment(\.dismiss) private var dismiss
    @State private var original: [ReadingRule]?
    @State private var rules: [ReadingRule] = []
    @State private var selection: ReadingRule.ID?
    @State private var editing: ReadingRule?
    @State private var error: String?
    @FocusState private var tableFocused: Bool

    private var selected: ReadingRule? { rules.first { $0.id == selection } }

    private var previewScheme: VoiceScheme {
        var s = scheme
        s.useRules = true
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("朗读修正规则").font(.title2).accessibilityAddTraits(.isHeader)
            if original == nil {
                Text("无法读取已有规则。")
                Button("重新读取规则", action: load)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Table(rules, selection: $selection) {
                        TableColumn("原词", value: \.find)
                        TableColumn("替换为") { rule in
                            Text(rule.replace.isEmpty ? "（不朗读）" : rule.replace)
                        }
                        TableColumn("状态") { rule in
                            Text(rule.enabled ? "已启用" : "已停用")
                        }
                        .width(70)
                    }
                    .accessibilityLabel("朗读修正规则")
                    .focused($tableFocused)
                    .contextMenu(forSelectionType: ReadingRule.ID.self) { _ in
                        EmptyView()
                    } primaryAction: { ids in
                        editing = rules.first { ids.contains($0.id) }
                    }
                    .onDeleteCommand(perform: selected == nil ? nil : removeSelected)
                    .frame(height: 190)
                    .overlay {
                        if rules.isEmpty { Text("还没有规则").foregroundStyle(.secondary).allowsHitTesting(false) }
                    }

                    HStack {
                        Button("添加规则…") { editing = ReadingRule(find: "", replace: "") }
                        Button("编辑…") { editing = selected }.disabled(selected == nil)
                        Button("移除", action: removeSelected).disabled(selected == nil)
                    }
                }
                Text("规则按表格顺序生效，供开启朗读修正的方案共用。")
                    .font(.callout)
                Divider()
                Form {
                    DraftPreview(scheme: previewScheme, rules: rules, text: "请重新打开 Finder 查看编号 1234。")
                }
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard let original else { return }
                    do {
                        try RuleBook.save(rules, replacing: original)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(original == nil || rules.contains { $0.find.isEmpty })
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear(perform: load)
        .sheet(item: $editing, onDismiss: { tableFocused = true }) { rule in
            RuleEditor(draft: rule, isNew: !rules.contains { $0.id == rule.id }) { updated in
                if let index = rules.firstIndex(where: { $0.id == updated.id }) {
                    rules[index] = updated
                } else {
                    rules.append(updated)
                }
                selection = updated.id
            }
        }
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func load() {
        original = RuleBook.loadRulesIfOpen()
        rules = original ?? []
    }

    private func removeSelected() {
        guard let index = rules.firstIndex(where: { $0.id == selection }) else { return }
        rules.remove(at: index)
        selection = rules.dropFirst(index).first?.id ?? rules.last?.id
        tableFocused = true
    }
}

private struct RuleEditor: View {
    @State var draft: ReadingRule
    let isNew: Bool
    let apply: (ReadingRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var findFocused: Bool
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? "添加规则" : "编辑规则").font(.title2).accessibilityAddTraits(.isHeader)
            Form {
                TextField(draft.regex ? "正则表达式" : "原词", text: $draft.find).focused($findFocused)
                TextField("替换为", text: $draft.replace, prompt: Text("留空则不朗读"))
                Toggle("启用此规则", isOn: $draft.enabled)
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "添加" : "好") {
                    switch draft.compiled() {
                    case .success:
                        apply(draft)
                        dismiss()
                    case .failure(let failure):
                        error = failure.message
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.find.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear { findFocused = true }
        .alert("无法使用这条规则", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }
}
