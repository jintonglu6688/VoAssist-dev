# macOS 开发与打包说明

本文件只适用于 macOS 助手及其语音服务、安装器和发布流程，不规定 iOS 的开发或打包方式。以下命令均在仓库根目录执行。

## 沟通与修改范围

- 默认使用简体中文说明工作，提交日志使用中文，说明具体修改内容。
- 保持方案名称、系统声音名称、用户内容及代码标识原样，不做翻译。
- 工程配置来源是根目录的 `project.yml`，通过 `xcodegen generate` 生成工程；不要只修改生成的 `.xcodeproj`。
- 修改共享源码或 `project.yml` 时保持 iOS 配置和行为兼容，不因 macOS 打包任务调整 iOS 的签名或发布配置。

## 先确定签名身份

- 使用当前开发者自己钥匙串中的有效证书，不使用仓库作者或其他人的签名身份。仓库中的默认 `DEVELOPMENT_TEAM` 不能视为当前开发者已选定的团队。
- 先检查当前会话是否已经指定并授权使用某个证书和 Team ID。已有明确选择时沿用，不重复询问。
- 可运行 `security find-identity -v -p codesigning` 检查本机有效身份。尚未明确授权选择、存在多个候选或团队不明时，向开发者确认使用哪个证书及 Team ID，再进行签名构建。
- 没有有效身份时，请开发者在 Xcode → Settings → Accounts → Manage Certificates 中配置自己的证书。不要请求上传证书私钥、`.p12` 文件、Apple ID 密码或钥匙串密码。
- 证书名称末尾括号中的编号不一定是 Team ID，需要核实实际团队。通过构建参数覆盖团队和证书，不将个人签名信息或本机专用脚本提交到仓库。
- 本机试用使用开发者自己的 `Apple Development` 身份；公开分发使用适合分发的 `Developer ID Application` 身份及相应公证流程。生成 DMG 不等于完成公证，不得把开发签名包描述为已公证的公开发布包。
- 安装器、主 App、语音扩展和两个服务必须使用同一签名团队。助手组件的 App Group 为 `<Team ID>.com.zdyi.voassist.mac`，安装器本身无需加入该 App Group。

## 标准签名构建

需要完整 Xcode、XcodeGen 和可用的 Swift 工具链。将下列占位符替换为已确认的本机身份：

```sh
xcodegen generate
xcodebuild -project VoAssist.xcodeproj \
  -scheme VoAssistMacInstaller -configuration Release \
  -derivedDataPath build/LocalSigned \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=YOUR_CERTIFICATE_SHA1 \
  build
```

- 发布包必须构建 `VoAssistMacInstaller` scheme，它会同时构建完整助手，并将助手 App 直接嵌入安装器，不使用 ZIP 载荷。
- 输出目录为 `build/LocalSigned/Build/Products/Release/`，包含 `旁白助手.app` 和 `安装旁白助手.app`。
- 不要仅构建 `VoAssistMac` 后搭配旧安装器打包，也不要单独复制或分发 appex、XPC 或后台服务。
- 保持主 App 和独立服务非沙盒、语音扩展和内嵌 XPC 启用沙盒，避免破坏后台服务注册。
- 若签名遇到 `errSecInternalComponent`，检查登录钥匙串及系统交互权限；必要时在当前登录用户的桌面终端执行。由用户在系统提示中授权私钥访问，不导出私钥，也不为通过构建而关闭签名。
- `CODE_SIGNING_ALLOWED=NO` 仅用于编译检查，其产物不能当作正式安装包或完整运行验证结果。

## 标准 DMG 发布包

签名构建成功后运行：

```sh
python3 Scripts/package-mac-dmg.py \
  build/LocalSigned/Build/Products/Release/旁白助手.app \
  --output-dir "$HOME/Downloads"
```

- 保持 DMG 内包含 `安装旁白助手.app`、`旁白助手.app` 和指向 `/Applications` 的快捷方式，不另外生成 ZIP。
- 默认文件名为 `旁白助手-<版本号>-<构建号>.dmg`，从 App 的版本信息读取，不手填与实际产物不一致的版本。未指定输出目录时写入 `build/MacDistribution`。
- 安装器默认从助手 App 的同级目录读取；仅在确有需要时使用 `--installer` 指定另一位置。
- 打包脚本会检查必需组件、签名、团队、App Group 和安装器内外 App 的一致性，创建镜像后校验并只读挂载复查。检查失败须解决原因，不绕过检查发布。
- 默认不覆盖已有文件。用户已要求替换同名镜像时添加 `--replace`；新镜像验证通过后，再按用户要求删除旧版本或旧的无版本号镜像。
- 打包与本机安装是两个操作。仅要求构建或打包时，不要运行安装流程、替换 `/Applications` 或停止正在使用的旁白服务。

## 必须保留的安装行为

- 点击“安装或更新”后，先提示用户将旁白切换到系统内置语音并保存正在编辑的方案；只有点击“确定”才继续，取消不停止服务或修改应用。
- 显示检查安装包、准备文件、退出旧助手、停止语音服务、清理残留进程、替换应用和启动新版等状态，并显示具体失败原因。
- 安装器先验证签名并准备新版文件，再自动停止旧版服务、退出助手及清理相关进程；不要求用户手动完成这些操作，也不结束 VoiceOver 或无关进程。
- 旧版未停止时不覆盖。使用原子替换及失败回滚；正常成功后不留旧版备份，回滚异常时保留恢复目录。保留已有方案和朗读修正规则。
- 新版启动时恢复后台服务注册，但尊重用户此前主动停用服务的设置。
- Finder 手动拖放不触发安装器，也不能保证自动停服；说明中必须区分两种安装方式。

## 验证与交付

- 根据修改范围运行检查。共享核心变更运行 `swift test`；安装逻辑变更运行安装器隔离测试：

```sh
xcodegen generate
xcodebuild -project VoAssist.xcodeproj \
  -scheme VoAssistMacInstallerTests -configuration Debug \
  -derivedDataPath build/InstallerTests \
  CODE_SIGNING_ALLOWED=NO test
```

- 测试使用临时目录和隔离进程，不为测试停止用户实际使用中的语音服务；真实覆盖安装需有用户授权并确认已切换到系统内置语音。
- 交付时报告最终 DMG 路径、版本、签名和镜像验证结果，以及实际执行的测试。区分隔离验证与真实旁白升级验收，不将未测试的行为写成已验证。
- 不提交构建产物、DMG、私钥或本机签名脚本。提交、推送和更新 PR 按用户在当前任务中的授权执行。
