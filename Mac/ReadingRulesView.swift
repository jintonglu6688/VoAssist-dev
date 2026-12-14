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

    private var selectedIndex: Int? { rules.firstIndex { $0.id == selection } }
    private var selected: ReadingRule? { rules.first { $0.id == selection } }

    private var previewScheme: VoiceScheme {
        var s = scheme
        s.useRules = true
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text("朗读修正规则")).font(.title2).accessibilityAddTraits(.isHeader)
            if original == nil {
                Text(L10n.text("无法读取已有规则。"))
                Button(L10n.text("重新读取规则"), action: load)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Table(rules, selection: $selection) {
                        TableColumn(L10n.text("原词"), value: \.find)
                        TableColumn(L10n.text("替换为")) { rule in
                            Text(rule.replace.isEmpty ? L10n.text("（不朗读）") : rule.replace)
                        }
                        TableColumn(L10n.text("状态")) { rule in
                            Text(rule.enabled ? L10n.text("已启用") : L10n.text("已停用"))
                        }
                        .width(L10n.locale.languageCode == "en" ? 90 : 70)
                    }
                    .accessibilityLabel(L10n.text("朗读修正规则"))
                    .focused($tableFocused)
                    .contextMenu(forSelectionType: ReadingRule.ID.self) { _ in
                        EmptyView()
                    } primaryAction: { ids in
                        editing = rules.first { ids.contains($0.id) }
                    }
                    .onDeleteCommand(perform: selected == nil ? nil : removeSelected)
                    .frame(height: 190)
                    .overlay {
                        if rules.isEmpty { Text(L10n.text("还没有规则")).foregroundStyle(.secondary).allowsHitTesting(false) }
                    }

                    AdaptiveActions {
                        Button(L10n.text("添加规则…")) { editing = ReadingRule(find: "", replace: "") }
                        Button(L10n.text("编辑…")) { editing = selected }.disabled(selected == nil)
                        Button(L10n.text("移除"), action: removeSelected).disabled(selected == nil)
                        Button(L10n.text("上移")) { move(-1) }.disabled(selectedIndex == nil || selectedIndex == 0)
                        Button(L10n.text("下移")) { move(1) }.disabled(selectedIndex == nil || selectedIndex == rules.count - 1)
                        Menu(L10n.text("更多")) {
                            Button(selected?.enabled == true ? L10n.text("停用所选规则") : L10n.text("启用所选规则")) {
                                if let selectedIndex { rules[selectedIndex].enabled.toggle() }
                            }.disabled(selected == nil)
                            Button(L10n.text("添加示例规则")) {
                                let examples = ReadingRule.examples.map { example in
                                    var rule = example
                                    rule.id = UUID()
                                    return rule
                                }
                                rules.append(contentsOf: examples)
                                selection = examples.first?.id
                            }
                        }.fixedSize()
                    }
                }
                Text(L10n.text("规则按表格顺序生效，供开启朗读修正的方案共用。"))
                    .font(.callout)
                Divider()
                Form {
                    DraftPreview(scheme: previewScheme, rules: rules, text: "请重新打开 Finder 查看编号 1234。")
                }
            }
            HStack {
                Spacer()
                Button(L10n.text("取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("保存")) {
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
        .frame(width: L10n.locale.languageCode == "en" ? 720 : 560)
        .onAppear(perform: load)
        .sheet(item: $editing, onDismiss: { tableFocused = true }) { rule in
            RuleEditor(draft: rule, scheme: previewScheme, isNew: !rules.contains { $0.id == rule.id }) { updated in
                if let index = rules.firstIndex(where: { $0.id == updated.id }) {
                    rules[index] = updated
                } else {
                    rules.append(updated)
                }
                selection = updated.id
            }
        }
        .alert(L10n.text("旁白助手"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L10n.text("好")) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func load() {
        original = RuleBook.loadRulesIfOpen()
        rules = original ?? []
    }

    private func move(_ offset: Int) {
        guard let selectedIndex, rules.indices.contains(selectedIndex + offset) else { return }
        rules.swapAt(selectedIndex, selectedIndex + offset)
        tableFocused = true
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
    let scheme: VoiceScheme
    let isNew: Bool
    let apply: (ReadingRule) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var findFocused: Bool
    @State private var error: String?

    private var testRule: ReadingRule {
        var rule = draft
        rule.enabled = true
        return rule
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isNew ? L10n.text("添加规则") : L10n.text("编辑规则")).font(.title2).accessibilityAddTraits(.isHeader)
            Form {
                TextField(draft.regex ? L10n.text("正则表达式") : L10n.text("原词"), text: $draft.find).focused($findFocused)
                TextField(L10n.text("替换为"), text: $draft.replace, prompt: Text(L10n.text("留空则不朗读")))
                Toggle(L10n.text("正则表达式"), isOn: $draft.regex)
                Toggle(L10n.text("忽略大小写"), isOn: $draft.ignoreCase)
                if !draft.regex { Toggle(L10n.text("只匹配完整英文单词"), isOn: $draft.wholeWord) }
                TextField(L10n.text("备注"), text: $draft.note)
                Toggle(L10n.text("启用此规则"), isOn: $draft.enabled)
            }
            Divider()
            Form { DraftPreview(scheme: scheme, rules: [testRule], testSingleRule: true, text: draft.regex ? "" : draft.find) }
            HStack {
                Spacer()
                Button(L10n.text("取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? L10n.text("添加") : L10n.text("好")) {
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
        .frame(width: L10n.locale.languageCode == "en" ? 600 : 460)
        .onAppear { findFocused = true }
        .alert(L10n.text("无法使用这条规则"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L10n.text("好")) { error = nil }
        } message: { Text(error ?? "") }
    }
}
