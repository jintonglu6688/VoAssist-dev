# 旁白助手 macOS 版可行性评估

本文记录开发前的评估。原生开发版的实现及后续独立进程实测见[开发笔记](开发笔记.md#原生-macos)。

**可以开发。** 如果目的是先让 Apple 芯片 Mac 的用户用上旁白助手，项目已有一次成功记录。如果要交付有桌面设置界面、能独立验证和维护的原生 Mac 版，建议沿用现有语音引擎，开发 macOS 宿主和语音扩展。第一步应让真正的 Mac 旁白选中一个方案，验证苹果声音能在扩展里合成，再移植完整设置界面。

## 已有证据

| 证据 | 能据此判断什么 |
| --- | --- |
| Apple 自 macOS 13 提供 `AVSpeechSynthesisProviderAudioUnit`。系统扫描扩展的声音，供旁白等功能选择。官方示例包含原生 `macosx` 宿主和扩展，示例音频取自两段预录文件。[接口说明](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisprovideraudiounit) · [官方示例](https://developer.apple.com/documentation/avfaudio/creating-a-custom-speech-synthesizer) | 系统接入方式明确。macOS 13 是接口起点，产品最低系统仍取决于实际兼容测试。项目还需验证扩展进程里再次调用 `AVSpeechSynthesizer.write` 这一步。 |
| 项目曾在 **Apple 芯片、macOS 27、TestFlight 安装的 iPhone 版**上用 Mac 旁白成功朗读，笔记记载语速正常。该配置下婷婷、Samantha 是 `compact`，扩展还看到 Eloquence，未见 Siri 或高音质声音。[开发笔记](开发笔记.md#实现要点踩过的坑) | 已有 Mac 系统旁白实际使用本项目的先例。该记录覆盖一个系统版本和一种安装方式，原生 macOS 扩展、其他系统版本与 Intel 仍各需验证。 |
| Swift 包已声明 macOS 13，包含语音核心、Sonic、测试和命令行试听工具。现有 XcodeGen 工程中的 App 和扩展都只配置了 iOS。[Swift 包](../Package.swift) · [工程配置](../project.yml) | 中英分段、SSML、数字读法、修正规则、Sonic 加速和 `.voassist` 方案格式都可以沿用。 |

## 本轮在 Mac 上的验证

2026 年 12 月 6 日，Apple 芯片，macOS 26.7.3，Xcode 27.2。以下结果来自本机测试。

| 测试 | 结果 |
| --- | --- |
| 在 Mac 上运行 `swift test` | 94 项通过，0 项失败。 |
| 用精简版婷婷和 Samantha 合成“请打开 Safari，输入 1234，然后按 Return。”，旁白模拟语速固定在 50%，数字按位读 | 同一句话在 Sonic 1 倍、2 倍下分别生成 7.79 秒、3.88 秒的 WAV。两个文件均含非静音采样，分段记录显示 Safari 和 Return 交给副语音，1234 转为“一二三四”。[试听工具](../Sources/render-samples/main.swift) |
| 对整个扩展和共享源码以原生 `arm64-apple-macosx13.0` 为目标做类型检查 | 常规和 `DEBUG` 两种配置都通过。宿主按现状检查会在 `import UIKit` 报错。[扩展](../Extension/BoostAudioUnit.swift) · [宿主](../App/VoAssistApp.swift) |
| 在临时原生 Mac 进程中，用现有工厂创建音频单元，读取默认方案并连续两次发送中英混合请求、拉取音频 | 默认方案返回普通话、台湾国语和粤语三个语言条目。两次均取得约 5.5 秒非静音音频及结束标记。测试使用临时设置目录，关闭旧 iOS 的私有接口，直接调用仓库已有的渲染探针。这个结果覆盖实际扩展代码的合成和渲染，独立进程沙盒、系统注册、旁白选用及打断仍待验证。[扩展工厂](../Extension/BoostAudioUnit.swift) · [渲染探针](../App/ExtensionProbe.swift) |

## 原生版的改动与验证

1. **注册和共享方案。** 原生宿主嵌入 `com.apple.AudioUnit` 扩展，沿用 `ausp` 类型和现有工厂。宿主保存方案后调用 `updateSpeechVoices()`，扩展通过 `speechVoices` 发布；Apple 示例提示列表刷新可需约 30 秒。进入“旁白实用工具”的语音类别，选择该方案作为声音，再验证改名和删除。若沿用 `group.com.zdyi.voassist`，宿主和扩展的签名描述文件都应包含同一组授权，并配置 Mac 沙盒。保留宿主写 JSON、扩展只读的路径。笔记另记的扩展无法写入组容器来自 iPhone 实测。[工程配置](../project.yml) · [共享存储](../Sources/BoostCore/SharedSettings.swift) · [Apple 官方示例](https://developer.apple.com/documentation/avfaudio/creating-a-custom-speech-synthesizer) · [App Group 授权](https://developer.apple.com/documentation/xcode/accessing-app-group-containers) · [更改 Mac 旁白声音](https://support.apple.com/zh-hans/guide/voiceover/unac009/mac)
2. **声音选择。** 扩展已有查询实际可用声音的 `fullState` 和按语言回退的逻辑。主程序在查询无结果时只列 `.super-compact.`，收到列表后又用精确 ID 筛选可恢复的默认方案。Mac 上即使能通过语言回退读出婷婷，选择页仍可能找不到她，删除方案后也可能无法恢复。应按扩展实际能合成的声音匹配本机 ID，同时保留默认方案 UUID 和对外的声音标识。用导入的 iPhone 方案验证中英两种声音的回退，继续限定为苹果声音，避免扩展调用自身。[声音筛选](../App/AppModel.swift) · [按语言回退](../Sources/BoostCore/SystemVoice.swift) · [方案标识](../Sources/BoostCore/Scheme.swift)
3. **旁白请求与打断。** 扩展当前直接比较系统主版本是否小于 27，由此选择纯文本或 SSML、空闲渲染完成信号等行为。它还据此决定是否尝试安装专为旧 iOS 写的 `TTSSpeechAction` 私有钩子。原生 Mac 目标应排除这个钩子，根据 Mac 旁白的请求、取消和拉取音频时序选择策略。在 Finder 快速切换项目，核对名称、角色、值是否完整，长句能否立即打断；再以系统原声为基线，测冷启动和预热后首音、语速滑块、双语切换与有无断流。App Store 审核条款 2.5.1 要求使用公开 API。[扩展](../Extension/BoostAudioUnit.swift) · [iOS 的私有钩子](../Extension/AnnouncementGuard.swift) · [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#software-requirements)
4. **桌面设置。** 复用 SwiftUI 的方案、规则和数据模型，替换 UIKit 剪贴板、无障碍播报、设备诊断及仅供 iOS 使用的 `AVAudioSession` 配置。Apple 的扩展由系统播放；宿主内的试听才需要管理自己的播放。设置界面用键盘和旁白完成新建、修改、导入及导出即可验收。[宿主界面](../App/VoAssistApp.swift) · [播放和诊断](../App/AppModel.swift) · [Apple 对请求和播放的说明](https://developer.apple.com/videos/play/wwdc2023/10033/)

已有的兼容运行记录还提到，调试签名的 **iPhone 版**扩展出现 `launchd 163`，当时用 Mac 命令行也枚举不到 `ausp`。因此原生版应以实际签名构建、旁白声音选择器和真实朗读为验收依据。原生 Mac 包的分发和最低支持版本应在这些结果出来后确定。[开发笔记](开发笔记.md#实现要点踩过的坑)

## 建议的第一版

若近期目标是让 Apple 芯片用户试用，已有的 TestFlight iPhone 版是成本最低的途径。若目标是长期提供键盘可操作的桌面设置和可验证的 Mac 系统支持，建议新增原生 macOS 宿主与扩展目标，继续维护同一套核心。若计划支持 Intel，需另外验证兼容机型。[Apple 的兼容版分发说明](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/manage-availability-of-iphone-and-ipad-apps-on-macs-with-apple-silicon)

原生版第一个里程碑只需一个“婷婷 + Samantha”方案和可修改的加速倍率。在“旁白实用工具 → 语音”选中该方案，让 Finder 朗读中文文件名和英文词，确认切换焦点能立即取消旧句，改倍率后下一句生效。这样一次验证就能覆盖系统发现、扩展沙盒内合成、取消和跨进程读设置。通过后再接入完整的方案、规则及导入导出界面。
