import SwiftUI

struct ReadingRulesView: View {
    let scheme: VoiceScheme
    @Environment(\.dismiss) private var dismiss
    @State private var original: [ReadingRule]?
    @State private var rules: [ReadingRule] = []
    @State private var error: String?
    @FocusState private var focus: UUID?

    private var previewScheme: VoiceScheme {
        var s = scheme
        s.useRules = true
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("朗读修正规则").font(.title2).accessibilityAddTraits(.isHeader)
            Text("保存后，按列表顺序替换文字，适用于已开启“使用朗读修正规则”的方案。")
                .font(.callout)
            if original == nil {
                Text("无法读取已有规则。")
                Button("重新读取规则", action: load)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if rules.isEmpty { Text("还没有规则。") }
                            ForEach($rules) { $rule in
                                let id = rule.id
                                HStack {
                                    Toggle("启用", isOn: $rule.enabled)
                                        .accessibilityLabel(Text("启用规则 \(rule.find)"))
                                    TextField(rule.regex ? "正则表达式" : "原词", text: $rule.find)
                                        .accessibilityLabel(Text(rule.regex ? "正则表达式" : "原词"))
                                        .focused($focus, equals: rule.id)
                                    TextField("替换为", text: $rule.replace)
                                        .accessibilityLabel("替换为")
                                    Button("移除") { rules.removeAll { $0.id == id } }
                                        .accessibilityLabel(Text("移除规则 \(rule.find)"))
                                }
                                .id(rule.id)
                            }
                        }
                        .padding(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 140)
                    Button("添加规则") {
                        let rule = ReadingRule(find: "", replace: "")
                        rules.append(rule)
                        Task { @MainActor in
                            scroll.scrollTo(rule.id)
                            focus = rule.id
                        }
                    }
                }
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
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func load() {
        original = RuleBook.loadRulesIfOpen()
        rules = original ?? []
    }
}
