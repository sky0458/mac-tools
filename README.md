# MacTools

MacTools 是面向 Apple Silicon 的 Swift 原生 macOS 菜单栏工具。设置窗口提供五个模块的开关、状态、快捷键和迁移入口。最低部署版本为 macOS 14。

| 模块 | 操作 |
| --- | --- |
| 菜单栏 | 右键点 MacTools 图标，选「整理菜单栏…」。点箭头展开普通隐藏区，按 `⌥` 点箭头展开两个隐藏区。全部展开后可按 `⌘` 拖动项目和标记，也可在 macOS 27 的列表内直接选择分区。 |
| 滚动 | 按鼠标、触控板、设备和应用设置横向、纵向与步长。菜单栏可以暂停输入修改。 |
| 键盘 | 交换所选外接键盘的 Win／Alt，或在远程会话转换 Option／Command。两种模式互斥，可恢复默认。 |
| 启动器 | 用菜单或 `⌥Space` 呼出。搜索分组和应用，保存项目热键，并在设置中管理快照。 |
| 便签 | 用菜单首次启用。新便签默认置顶，纸窗右上角可切换图钉。阅读时直接点选 Markdown 待办，用 `⇧F1` 暂时隐藏或恢复已打开的纸窗。 |

菜单栏收纳、滚动和键盘会在相关功能中引导所需的系统权限。从 Finder 重开 MacTools 可进入设置和恢复入口。Ice、Scroll Reverser、KeySwitch、Rolan 及 PA Notes 的导入入口位于「数据与迁移」。

左键点 MacTools 图标默认打开主面板。在「设置 → 通用 → 托盘图标左键」可改为启动器、便签、菜单栏项目或工具箱菜单。右键始终打开工具箱菜单。

箭头在收起和普通展开时居中显示。只有全部展开时才出现始终隐藏区的眼睛标记。系统会在标记消失时自动补齐空位，并按各图标的原生宽度排列。启用自动收起后，鼠标悬停或菜单栏的原生下拉菜单打开时会暂停计时，结束操作后从头计时。

macOS 27 按应用保存分区并在重开时恢复。首次升级时，眼睛标记左边缺少分区记录的图标先归入普通隐藏区。可以展开全部后拖动图标，也可以在列表中明确分区。启动新应用时保留当前显隐请求，确认回弹时才重新应用。系统输入法菜单由 macOS 管理。 [菜单栏操作与验收](VERIFYING.md#菜单栏发现与拖拽验收)

便签纸窗有独立的阅读和编辑视图。阅读视图支持标题、列表、引用、代码块和可点击的待办，勾选后显示波浪删除线。编辑视图可用 `Tab` 和 `Shift+Tab` 对当前行或选中的行缩进和反缩进。 [便签验收](VERIFYING.md#便签纸窗与-markdown-验收)

设置和「菜单栏项目」窗口默认在当前桌面置顶，切换到其他应用时仍可见。

## 构建与安装

GitHub Actions 使用 Xcode 26.6（17F113）、Apple Swift 6.3.3 和 Swift 6 语言模式。作业制品包含 ARM64 应用、校验值、对应源码和构建记录。 [GitHub Actions](https://github.com/sky0458/mac-tools/actions/workflows/macos.yml)

在 Apple Silicon Mac 从源码运行以下命令。应用包生成在 `dist/`。

```sh
bash Scripts/verify-ci-toolchain.sh
bash Scripts/ci-swift-test.sh .
bash Scripts/package-mac-tools.sh
```

将同一批次的应用包和校验值放在一起，并运行 `shasum -a 256 -c MacTools-macOS-arm64.sha256`。安装时解压并将 `MacTools.app` 放到 `/Applications`。在「关于」可手动检查项目已发布的版本。升级前可在启动器中创建快照，在便签中备份工作区。覆盖安装前先从菜单栏退出旧版本。

设置保存在 `~/Library/Application Support/MacTools/`。如果偏好损坏，「数据与迁移」会检查上一版设置。恢复时会归档损坏原件，再写入已核验的备份。打开较早的应用时，请选择支持当前设置格式的构建。

### 首次打开 CI 候选包

个人使用可从成功的 `macOS CI` 运行下载 `MacTools-macOS-arm64`，先比对同一次运行的 SHA-256，再在访达解开应用 ZIP，将 `MacTools.app` 放入 `/Applications`。候选包使用临时签名，正式公证待配置。Mac mini M2 的安装核对和记录表见 [真机验收](VERIFYING.md#mac-mini-m2-验收记录表)。

1. 在访达的「应用程序」双击 `MacTools.app`。若直接启动，即可从菜单栏打开设置。若 macOS 提示无法验证开发者或无法验证应用，关闭提示并继续下两步。
2. 打开「系统设置 → 隐私与安全性」，在「安全性」找到 MacTools，点「仍要打开」（Open Anyway）。若按钮未出现，再从访达尝试打开同一份应用，随后返回该页。
3. 在确认框点「打开」或「仍要打开」，按提示完成本机认证。出现菜单栏图标后即可从该图标打开设置。该放行仅针对这份应用。 [Apple 支持](https://support.apple.com/zh-cn/102445)

若系统明确报告应用已损坏或包含恶意软件，停止打开并记录提示。 [真机验收与排查步骤](VERIFYING.md#首次打开-ci-候选包)

### Developer ID 与公证

常规 CI 生成采用临时签名的候选件。正式分发可在 Actions 手动运行 `macOS CI`，选择 `notarize` 并使用常规构建。此模式启用 Hardened Runtime，使用 Developer ID Application 签名，提交 Apple 公证并验证装订后的票据与 Gatekeeper 结果。

| Actions secret | 内容 |
| --- | --- |
| `MAC_TOOLS_DEVELOPER_P12` | 包含 Developer ID Application 证书与私钥的 PKCS#12 文件，Base64 编码 |
| `MAC_TOOLS_DEVELOPER_P12_PASSWORD` | 导出 PKCS#12 时使用的密码 |
| `MAC_TOOLS_NOTARY_KEY` | App Store Connect 团队 API 密钥 `.p8`，Base64 编码 |
| `MAC_TOOLS_NOTARY_KEY_ID` | API Key ID |
| `MAC_TOOLS_NOTARY_ISSUER` | API Issuer ID |

在仓库的 Actions secrets 中配置凭据。通过后从 `MacTools-macOS-arm64-notarized` 下载应用、源码和构建记录。

## 贡献与许可

入口负责交互与呈现，Handler 组织用例和补偿，Domain 管理业务规则，Repository 和 System 封装存储与平台调用。宿主负责组装依赖。开发期间逐单元验证，并用 macOS Runner 核对打包结果。界面、实际设备和性能以现场验收记录为准。

项目按 GNU GPL v3 发行。应用包随附许可证和第三方归因。 [许可证](LICENSE) · [第三方归因](THIRD_PARTY_NOTICES.md)

真机探针、合成数据和采样步骤见验收清单。 [真机验收](VERIFYING.md)
