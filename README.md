# 旁白助手（VoAssist）

让 iOS 旁白（VoiceOver）用**系统自带的苹果声音**读得更顺心：语速加倍、中英双语、朗读修正、数字读法，方案可以分享给别人。不带任何第三方语音库。

原生 Mac 开发版支持单语和双语方案，中文、英文语速均可在 0.5–6 倍之间独立调节。[Mac 版的使用与编译](#原生-mac-开发版)

> VoAssist is an iOS speech synthesis extension (`AVSpeechSynthesisProviderAudioUnit`) for VoiceOver users. Inside the extension it reads with Apple's own built-in voices and adds what VoiceOver lacks: a Sonic speed boost (the same version NVDA uses), Chinese/English reading with a second voice, user reading rules, number reading and shareable voice schemes. The documentation is in Chinese.

## 功能

- **语音方案**：在 App 里定义方案（主语音、副语音、语速加倍……）。系统的声音列表里只显示方案名，每个方案出现在主语音那种语言的列表里（点开“旁白助手”分组）；主语音是中文（普通话、台湾国语、粤语）的方案在这三种中文的列表里都有，比如粤语方案也能选作普通话的声音。
- **语速加倍**：旁白 100% 已是苹果声音本身的最快速度，方案的“语速加倍”在此之上再快 1–6 倍，不变调。用的是 NVDA“语速加倍”同一版本的 Sonic 算法。
- **原生停顿**：iOS 27 上按旁白发来的 SSML 读（每种语言一段，交给各自的合成器），停顿、句读和旁白直接用这个声音时一模一样。iOS 26 及更早，旁白自己把一个元素拆成几段发来（名称、“按钮”、提示……），按段读。
- **中英双语**：中文方案里的英文交给副语音（如 Samantha），其他语言方案里的汉字交给中文副语音，同一句话里接着读。副语音可以单独调相对语速；音量平衡默认打开，把副语音调到和主语音一样响。
- **数字读法**：默认交给系统声音；也可以选“数值”（1234 读一千两百三十四）或“数字”（逐位读一二三四）。
- **朗读修正规则**：自己写替换规则（普通文字或正则表达式），修正多音字、英文读法、数字和符号的读法。规则全局一份，每个方案决定用不用。
- **分享**：方案和规则可以导出成文字或 `.voassist` 文件发给别人，对方一键导入。

## 系统要求

- iOS 16 或更新（第三方声音扩展从 iOS 16 开始）。
- iOS 26 及更早有个系统问题：扩展里的苹果合成器每读一句，都会把文字作为“播报”推给旁白，旁白收到后就丢掉这个元素后面的“按钮”、提示等。扩展在这些系统上用了一个系统内部接口把它挡掉（`Extension/AnnouncementGuard.swift`，原因和做法见[开发笔记](docs/开发笔记.md#实现要点踩过的坑)）。App Store 不允许用内部接口：要上架 App Store 的话，得去掉这个文件，并把最低系统设为 iOS 27。
- 只能用系统**内置**的苹果声音（婷婷、美嘉、善怡、Samantha 等）。语音扩展的沙盒拿不到下载的增强、高音质声音和 Siri 声音，App 的声音选择页也只列能用的声音。原因见[开发笔记](docs/开发笔记.md#实现要点踩过的坑)。

## 使用

1. 安装后先打开一次 App：它会建好默认方案“婷婷+Samantha”（婷婷读中文、Samantha 读英文），并测量手机上的语速曲线。
2. 打开 设置 → 辅助功能 → 旁白 → 语音，在方案对应的语言里点开“旁白助手”，选择方案。新建或改名的方案最多要约 30 秒才出现；一直不出现就重启一次手机。旁白会按文字的语言换声音：比如手机语言是简体中文时，状态栏的时间、电量按普通话读。想全部用粤语方案读，就在“声音”（普通话）里也选上这个粤语方案。
3. 旁白自己的语速滑块和转子照常用，管的是苹果声音本身的快慢；加速、双语、规则、数字读法都在 App 的方案里设置，旁白读下一句就生效。

遇到问题时：在 App 主页的“日志”里打开“记录日志”（一小时后自动关闭），把问题重现一遍，再点“发送日志”，用微信、邮件等发给开发者。日志默认不记旁白读的文字，只记字数；排查读法问题时可以再打开“记录朗读内容”。日志只存在手机上，App 不联网，只有你自己点发送时才会离开手机。

编辑已有方案时，改动马上对旁白生效，方便直接用旁白试听；点“取消”或下滑关掉编辑页，方案恢复原样。名称和换成另一种语言的主语音要点“保存”才生效。方案编辑页里也可以直接试听。

### 方案设置

| 项 | 说明 | 默认 |
| --- | --- | --- |
| 名称 | 系统里显示的名字 | 主语音的名字 |
| 主语音 | 系统内置的苹果声音，先选语言再选声音（常用语言在上） | — |
| 副语音 | 中文主语音（普通话、台湾、粤语）配非中文声音读英文；其他主语音配中文声音读汉字；可以不用 | — |
| 语速加倍 | 1–6 倍（Sonic） | 1 倍 |
| 副语音相对语速 | 0.5–2 倍 | 1 倍 |
| 副语音音量平衡 | 自动测两个声音的响度，把副语音调到一样响（最多 ±12 dB） | 开 |
| 使用修正规则 | 用不用全局的朗读修正规则 | 开 |
| 数字读法 | 默认（交给系统声音）/ 数值 / 数字 | 默认 |

各项的具体规则（中英怎么分段、数字怎么转换、分享文件的格式）见[开发笔记](docs/开发笔记.md)。

## 自己编译

需要 Xcode 15 或更新（开发时用的是 Xcode 27.1）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```sh
swift test                 # 核心代码的单元测试（Mac 上跑）
xcodegen generate          # 生成 VoAssist.xcodeproj
open VoAssist.xcodeproj    # 选自己的 iPhone 运行
```

第三方声音只有真机上的旁白能选用，模拟器只能跑 App 和扩展自检。

要装到自己的手机上，得换成自己的开发者团队和标识（下表各处一起改，必须保持一致；两个 Info.plist 由 XcodeGen 按 `project.yml` 生成，不用手改）：

| 项 | 本仓库的值 | 在哪里改 |
| --- | --- | --- |
| 开发者团队 | `H9V8GVBZSS` | `project.yml`（`DEVELOPMENT_TEAM`） |
| App | `com.zdyi.voassist` | `project.yml` |
| 扩展 | `com.zdyi.voassist.voice` | `project.yml` |
| App Group | `group.com.zdyi.voassist` | `project.yml`、`Sources/BoostCore/SharedSettings.swift`（`groupID`） |
| 方案的声音标识前缀 | `com.zdyi.voassist.s.` | `Sources/BoostCore/Scheme.swift`（`providerPrefix`） |
| 分享文件类型 | `com.zdyi.voassist.share`（`.voassist`） | `project.yml`、`App/AppModel.swift` |
| AudioComponent | `ausp` / `VoAs` / `Zdyi` | `project.yml`、`App/ExtensionProbe.swift`（`extensionComponent`） |

在 Mac 上试听处理效果、真机调试、发布 TestFlight 的命令都在[开发笔记](docs/开发笔记.md#命令)里。

## 原生 Mac 开发版

### 从源码构建（包含独立语音服务）

Mac 代码在 `feature/native-macos` 分支。需要完整 Xcode、XcodeGen，以及本机可用的 Swift 工具链；本轮实测环境为 Apple 芯片、macOS 27.2.1、Xcode 27.2。工程部署目标为 macOS 13，但 Siri 声音是否可用取决于系统版本及已安装的声音资源。

```sh
git clone --branch feature/native-macos https://github.com/yxycode17/VoAssist-dev.git
cd VoAssist-dev
brew install xcodegen
xcodegen generate
swift test
```

在 Xcode → Settings → Accounts 登录自己的 Apple ID，通过 Manage Certificates 创建或选择 `Apple Development` 证书。证书和私钥保存在本机钥匙串，不需要仓库作者的证书。免费账号的开发证书已在本机验证通过；这不代表具备 Developer ID 分发或公证资格。

执行 `security find-identity -v -p codesigning` 查看有效证书，将下面的 `YOUR_CERTIFICATE_SHA1` 换成所选证书的 SHA-1，`YOUR_TEAM_ID` 换成该证书所属团队的 Team ID。证书显示名称末尾括号里的编号不一定是 Team ID。仓库默认的 `DEVELOPMENT_TEAM` 是原作者的配置，下面的命令会覆盖它，不必把个人团队信息提交到仓库。

```sh
xcodebuild -project VoAssist.xcodeproj \
  -scheme VoAssistMac -configuration Release \
  -derivedDataPath build/LocalSigned \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=YOUR_CERTIFICATE_SHA1 \
  build
```

在已登录的 Mac 桌面终端执行。若系统请求使用证书私钥，在系统窗口中允许；遇到 `errSecInternalComponent` 时先检查登录钥匙串是否解锁，以及当前终端是否允许钥匙串交互。也可打开 `VoAssist.xcodeproj`，选择 **VoAssistMac / My Mac**，为四个目标配置同一团队和开发证书后构建。重新运行 XcodeGen 会覆盖仅在生成工程中做的修改。

产物位于 `build/LocalSigned/Build/Products/Release/旁白助手.app`。`VoAssistMac` scheme 会自动构建、签名并嵌入以下组件，**无需另建服务安装包，也不要单独复制 appex 或服务文件**：

| 组件 | App 内位置 | 用途 |
| --- | --- | --- |
| `VoAssistMacVoice` | `Contents/PlugIns/VoAssistMacVoice.appex` | 沙盒语音扩展，供系统旁白选择方案 |
| `VoAssistNativeSpeechService` | `Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc` | 随扩展按需启动的沙盒合成服务，普通声音不依赖后台服务注册 |
| `VoAssistSpeechService` | `Contents/Library/VoAssistSpeech/VoAssistSpeechService` | 非沙盒后台服务，处理声音枚举与合成 |
| `TTSService.swift` | `Contents/Library/VoAssistSpeech/TTSService.swift` | 服务共享的常驻 Swift 脚本，补充原生路径不可见的声音 |
| LaunchAgent 配置 | `Contents/Library/LaunchAgents/com.zdyi.voassist.mac.voice.speech.plist` | 由助手通过 `SMAppService` 注册与注销 |

Mac App Group 自动采用 `<Team ID>.com.zdyi.voassist.mac`，App、appex 和两个服务必须使用同一签名团队。设置助手与独立后台服务为非沙盒，语音 appex 和内嵌 XPC 服务保留沙盒；不要给设置助手重新启用 App Sandbox，否则系统会拒绝注册非沙盒服务。当前配置用于本机使用及独立分发。

本机测试直接复制完整 App 即可。`CODE_SIGNING_ALLOWED=NO` 仅适用于编译检查，不应把该产物当作完整运行验证。

### 生成 DMG 发布包

使用 `VoAssistMacInstaller` scheme 完成签名构建（会同时构建并直接嵌入完整助手，不生成 ZIP）后运行：

```sh
python3 Scripts/package-mac-dmg.py \
  build/LocalSigned/Build/Products/Release/旁白助手.app \
  --output-dir "$HOME/Downloads"
```

脚本检查主应用、语音扩展、两个服务、脚本及 LaunchAgent 配置，验证签名团队和 App Group 一致性，再创建只读压缩 DMG。镜像包含 `安装旁白助手.app`、`旁白助手.app` 和指向 `/Applications` 的快捷方式，不生成 ZIP。安装器默认从输入 App 的同级目录读取，也可用 `--installer` 指定；脚本检查安装器签名和内嵌 App 与外部 App 的文件内容一致。创建后会校验镜像、只读挂载并再次验签，全部成功才发布到目标路径。默认拒绝覆盖已有镜像；需要更新同名包时添加 `--replace`。默认从 App 读取版本号及构建号，命名为 `旁白助手-<版本号>-<构建号>.dmg`，例如 `旁白助手-1.1.0-50.dmg`；省略 `--output-dir` 时输出到 `build/MacDistribution`，也可用 `--output` 自定义完整路径。

打包会保留输入 App 的签名，不会自动改用 Developer ID 或执行公证。公开分发时应使用完成 Developer ID 签名及公证的应用；当前 Apple Development 本机试用签名不会因换成 DMG 而变成已公证分发签名。

### 简短使用说明

1. 将完整的 `旁白助手.app` 放到 `/Applications`，打开一次。助手会注册后台服务；在“服务与帮助 → 后台服务”确认“已启用”，若提示等待批准，前往系统后台设置允许运行。
2. 声音列表按 identifier 合并原生和脚本两份枚举，不遗漏任一边独有的声音。点击“新建方案…”，选择主语音和独立可选的副语音 1、2，试听后保存。每个方案最多三种不同语言大类的语音。同语言下的重名声音会附加变体标记，例如 `gryphon` / `gryphon-neural`，可分别试听比较。下载新声音后点“刷新可用声音”。
3. 在“旁白实用工具 → 语音”中选择保存的方案。助手主界面选择方案只用于编辑、调速和试听，不会切换旁白当前使用的声音。
4. 设置 App 可以退出。普通声音通过扩展内嵌的 XPC 服务朗读，不要求先打开设置 App 或启用独立后台服务。脚本声音需要独立服务已注册并获系统批准，旁白请求时按需启动；Swift 脚本启动后常驻复用。当前服务只支持登录后的用户会话，不支持开机登录前界面。
5. 更新时运行 DMG 中的“安装旁白助手”，先将旁白切换为系统内置语音，再点击提示框中的“确定”；安装器自动停止旧服务、退出助手、清理残留进程并替换应用，显示每个阶段的状态。新版启动后恢复服务注册，但不会重新启用用户此前主动停用的服务。卸载时同样先切换到系统声音并卸载后台服务，再退出并删除 App。更换签名团队前先导出自定义方案和规则，因为 App Group 会随团队改变。

如果由早期沙盒版升级后仍提示 `Operation not permitted`，即使新进程已确认非沙盒，系统也可能保留旧判断；本机实测重启 Mac 后恢复。服务显示“已启用”只表示注册成功，首次配置后仍应检查声音列表、单独/混合试听，以及实际旁白的连续朗读和打断续读。

### 后台服务已启用，但找不到 Siri 声音

在 **macOS 27.2.1 和 27.3** 的测试中，旁白助手都能使用部分 Siri 声音。具体可用的角色因系统环境和已安装的声音资源而异，目前尚未确定支持 Siri 声音的最低系统版本。

在一台运行 **macOS 26.7.3** 的 Mac 上，系统旁白能用中文 Siri 朗读，但助手没有列出中文 Siri 声音。同一台 Mac 升级到 **macOS 27.3** 后，助手列出了普通话“声音2”和“声音4”，随包脚本用这两个角色都成功合成了语音。

先在方案编辑器点击“刷新可用声音”，检查对应语言下的“声音 1”等条目。菜单沿用系统名称，名称里可能没有 Siri 字样。服务已启用仅表示注册状态，不能确认 Swift 子进程已经返回扩展声音。

可将 [诊断脚本](Scripts/diagnose-mac-voices.py) 单独发给出现问题的用户。将文件放入“下载”目录，在终端运行以下命令。需要可用的 Xcode Command Line Tools 或 Xcode，无需编译助手，也不需要退出旁白或停用服务。

```sh
/usr/bin/python3 ~/Downloads/diagnose-mac-voices.py
```

默认检查 `/Applications/旁白助手.app`。可用 `--app` 指定其他路径，或用 `--voice` 加上精确的 Apple 声音标识测试固定短句的非静音采样数。脚本直接启动 App 内的 Swift 资源，不经过已注册服务。只需反馈开头的系统和工具链版本、三组数量、错误提示及目标声音所在行。

- 最小脚本和随包脚本均未列出目标声音时，先核对目标 Mac 是否下载了该声音，以及系统和工具链版本。仅凭数量相同无法判断两个清单完全一致。
- 最小脚本列出目标声音，随包脚本没有列出或运行失败时，检查随包脚本版本和运行错误。
- 随包脚本列出了目标声音，助手刷新后仍没有时，需继续检查后台服务的执行环境、IPC 返回和菜单显示。终端测试不能验证这几步。

### 详细操作

打开 DMG，运行 `安装旁白助手.app`，点击“安装或更新”。确认框出现后，先将旁白切换为系统内置语音并保存正在编辑的方案，点击“确定”才开始安装；“取消”不会停服或修改应用。安装器先检查签名并准备文件，再退出旧助手、停止独立服务及残留的扩展、XPC 和脚本进程，完成后替换并启动新版。窗口显示当前阶段及失败原因；停服失败时不覆盖，替换后验证失败则回滚。成功后不保留旧版备份，方案和规则不受影响。完成后退出安装器并推出镜像。

也可手动把 `旁白助手.app` 拖到“应用程序”快捷方式；Finder 拖放不会触发自动停服。手动更新前仍须切换系统语音、停用后台服务并退出所有旧版进程，更新后重新启用服务。不要直接从镜像运行助手。若仍有旧名 `VoAssistMac.app`，应先停用旧服务并移除旧 App，避免两份相同标识的扩展同时注册。

1. 打开 Mac 版旁白助手，点“新建方案…”（⌘N），选择主语音，再按需要选择副语音 1、2。可以用中文读正文、英文读外文，也可以反过来，或只用主声音。名称留空时使用主声音的名字。各语音语速都以旁白当前语速为基准，分别可设为 0.5–6 倍，例如中文 2 倍、英文 0.8 倍。可以自己输入文字，点“试听例句”听效果。按回车保存，或按 Esc 放弃本次编辑。
2. 在“旁白实用工具 → 语音”中为中文选择刚保存的方案名。普通话、台湾国语和粤语列表都能找到它，系统刷新可能需要片刻。原来的“婷婷+Samantha”也可继续使用。
3. 在“语音方案”菜单选中已有方案，主窗口已配置语音的语速滑块即时保存，下一次朗读生效。旧方案的两个倍率起初沿用原来的“语速加倍”值。点“编辑方案…”可以改名、换声音和设定数字读法。比如 `1234` 选“按数值读”会读成“一千两百三十四”，选“逐位读”会读成“一二三四”，也可以“跟随系统”。改名后旁白仍记得这个方案。要删除旁白正在使用的方案，请先在旁白实用工具里换好声音，再到编辑窗口点“删除方案…”。
4. 打开“朗读修正规则…”，表格按执行顺序列出原词、替换文字和启用状态。点表格下方的“添加规则…”，填入原词和希望读出的文字，再点“添加”。选中一行可点“编辑…”修改或停用，也可点“移除”。例如把“重新”替换成“虫新”，让“重”读成 chóng。在表格下方输入例句试听，点“保存”后，所有开启朗读修正的方案都会使用这些改动。

5. 声音选择菜单按语言分组。可以单独试听声音，打开“副声音音量平衡”，在“高级语速设置”里调节副声音的相对语速。Mac 会在后台测量本机语速曲线和已配置声音的响度。编辑已有方案时可开启“用旁白试用当前改动”，用实际旁白焦点评估同语言的改动；关闭试用或取消编辑会恢复原方案。“排列方案”可调整显示顺序，删除默认方案后可恢复。
6. 规则表格支持上移、下移。“更多”中可启停所选规则或添加默认停用的示例。编辑规则时可选择正则表达式、忽略大小写、完整英文单词，填写备注，并用例句单独测试。表格下方可以查看全部规则处理后的中英分段和试听。
7. “服务与帮助…”提供操作说明、开源许可和诊断日志。日志开启后一小时自动结束，朗读原文需另行勾选。重现问题后可将报告保存为文本、通过系统分享菜单发送或清空日志。

8. 在“分享与导入…”选择只导出方案、只导出规则或两者一起，可复制为文字、保存为 `.voassist` 文件或用系统分享菜单发送。可从剪贴板、文件或 Finder 的“打开方式”导入。导入会追加方案，保留原旁白声音的编号，跳过效果相同的规则。两端的内置声音会按标识匹配；本机没有的声音会在导入结果中提示。文件保留 Mac 的独立语速，在 iOS 上朗读仍采用 iOS 版的语速设置。

更多架构、测试与分发细节见[Mac 平台开发笔记](docs/开发笔记.md#原生-macos)。

构建 41 将 Mac 合成迁移到独立后台服务。助手首次打开时注册服务；如果系统要求批准，在“服务与帮助 → 后台服务”打开系统设置并允许后台运行。服务共享一个常驻 Swift 脚本进程，普通声音直接合成，只有脚本可见的声音通过脚本合成，声音菜单按 identifier 合并两份枚举结果。脚本声音需要本机可用的 Xcode Command Line Tools；缺少工具链时显示错误并保留原生声音列表。声音不可用时需要重新选择，不会静默替换为其他声音。

关闭助手窗口不停止旁白服务。卸载前先切换到其他旁白声音，在“后台服务”中选择“停用并卸载后台服务”，随后退出并删除 App；方案和规则会保留。独立服务、脚本与 LaunchAgent 配置均随完整 App 打包，开发者自行签名，仓库不包含签名证书或私钥。

构建 43 起，Mac 设置助手采用非沙盒配置，以便通过 `SMAppService` 管理非沙盒语音服务；语音 appex 继续使用沙盒。这是 Mac 本机使用及独立分发的配置。

## 目录

| 路径 | 内容 |
| --- | --- |
| `Sources/BoostCore/` | 平台无关的核心：SSML 改写（`ApplePlan.swift`）、Sonic 封装、静音裁剪、语速换算、中英分段、修正规则、数字读法（`Numbers.swift`）、语音方案与分享格式、响度测量、共享设置、系统声音驱动（`SystemVoice` / `BoostSynthesis`）、扩展的播放缓冲（`AudioRing`）与它的实时模拟（`PlaybackCheck`） |
| `Sources/CSonic/` | Sonic 原版 C 代码（NVDA 同一版本）和它的 Apache 2.0 许可证 |
| `Extension/` | 语音扩展本体（AU、合成线程和合成器组、iOS 27 以前挡掉合成器播报的 `AnnouncementGuard`） |
| `Mac/` | 原生 Mac 设置窗口、沙盒扩展、独立语音服务及常驻 Swift 脚本 |
| `App/` | 宿主 App：方案管理、规则管理、分享与导入、试听、诊断日志；开发用的测试工具（`-autotest`、`-latency`、`-focusTest`、`-interruptTest` 等，见开发笔记） |
| `Sources/render-samples/` | Mac 命令行工具：用 Mac 的系统声音跑同一条处理链，输出 WAV |
| `Tests/BoostCoreTests/` | 单元测试 |
| `docs/开发笔记.md` | 设计、处理流程、实测数据、踩过的坑、调试命令 |
| `project.yml` | XcodeGen 工程定义 |

## 许可证

本项目以 [Apache License 2.0](LICENSE) 发布。

`Sources/CSonic` 是 Bill Cox 的 [Sonic](https://github.com/waywardgeek/sonic)（Apache 2.0），在 NVDA 使用的那次提交（b93885d）上原样收录，未作修改，许可证见该目录下的 `LICENSE`；App 的“关于 → 开源许可”里也能查看。

## 致谢

- [Sonic](https://github.com/waywardgeek/sonic)（Bill Cox）：语速加倍的算法。
- [NVDA](https://github.com/nvaccess/nvda)：“语速加倍”对 Sonic 的用法（同一版本、同样的调用方式）。
- NVDA 的 Dual Voice、WorldVoice 插件：中英分段的思路。

## 声明

Apple、iPhone、VoiceOver、Siri 是 Apple Inc. 的商标。本项目与 Apple 无关，也未经 Apple 认可。
