# MacTools

MacTools 是面向 Apple Silicon 的 Swift 原生 macOS 菜单栏工具。设置窗口提供五个模块的开关、状态、快捷键和迁移入口。最低部署版本为 macOS 14。

| 模块 | 操作 |
| --- | --- |
| 菜单栏 | 配置可见、隐藏和始终隐藏三区。按名称搜索，拖动或用键盘排序，并撤销已核验的移动。 |
| 滚动 | 按鼠标、触控板、设备和应用设置横向、纵向与步长。菜单栏可以暂停输入修改。 |
| 键盘 | 交换所选外接键盘的 Win／Alt，或在远程会话转换 Option／Command。两种模式互斥，可恢复默认。 |
| 启动器 | 用菜单或 `⌥Space` 呼出。搜索分组和应用，保存项目热键，并在设置中管理快照。 |
| 便签 | 用菜单首次启用。管理 Markdown 工作区、图钉、图片、回收和恢复。启用后可用 `⇧F1` 显隐。 |

菜单栏收纳、滚动和键盘会在相关功能中引导所需的系统权限。从 Finder 重开 MacTools 可进入设置和恢复入口。Ice、Scroll Reverser、KeySwitch、Rolan 及 PA Notes 的导入入口位于「数据与迁移」。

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
