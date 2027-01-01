# MacTools 1.0 真机验收

从同一次 GitHub Actions 构建取出应用、源码、SHA-256 和版本记录。在 Apple Silicon Mac 上核对后解压。正式分发验收使用 `MacTools-macOS-arm64-notarized` 制品，并在干净用户账户按安装和升级流程复测。

```sh
shasum -a 256 -c MacTools-macOS-arm64.sha256
shasum -a 256 -c MacTools-1.0.0-source.sha256
codesign --verify --deep --strict MacTools.app
```

签名公证版还可执行以下检查。

```sh
xcrun stapler validate MacTools.app
spctl --assess --type execute --verbose=2 MacTools.app
```

## 准备合成数据和探针

在对应源码根目录创建合成场景。使用独立的测试账户运行迁移及故障测试。

```sh
fixtures="$(mktemp -d)/MacTools-Fixtures"
python3 Scripts/create-acceptance-fixtures.py "$fixtures"
```

`Launcher-1000.csv` 提供 1,000 个项目，`Launcher-queries.csv` 提供 100 个查询和预期首项。`Launcher-Targets.json` 提供六种目标和一个需要重新定位的 Windows 文件。`PA-Notes-Performance` 包含 12 个已保存窗口、一张回收区便签、图片和恢复稿。前两张便签为 32 KiB 和 256 KiB。其余偏好副本覆盖 Ice、旧 Scroll Reverser 及本地和远程 KeySwitch。

```sh
xcrun swift run --package-path Probes/MenuBarCapability MenuBarProbe
xcrun swift run --package-path Probes/ScrollCapability ScrollProbe --request-access
xcrun swift run --package-path Probes/ScrollCapability RemoteSessionProbe --request-access
```

分别运行探针。菜单栏探针记录起点后，用 `⌘` 移动 `M0A`，核对位置，再移回并核对恢复。滚动探针用物理鼠标和触控板采样，核对两个轴和惯性。远程探针分别从本地和远端发送 Option+C、按住 Option 的 Tab，以及点击、拖动和滚动，记录远程客户端版本和汇总结果。

测试物理键盘前先连接明确可识别的外接键盘。使用探针交互选择目标，确认后观察该键盘的映射，按回车恢复。若在同一次启动中意外退出，保持原设备连接并运行 `KeyboardProbe --recover`。

```sh
xcrun swift run --package-path Probes/KeyboardCapability KeyboardProbe --request-access
xcrun swift run --package-path Probes/KeyboardCapability KeyboardProbe --apply
```

## 模块验收

| 功能 | 核对结果 |
| --- | --- |
| 首启与系统权限 | 新用户可打开启动器，便签按需启用。拒绝和撤回权限时仍可进入菜单、设置、启动器、便签和退出。登录项可以启停。 |
| 菜单栏 | 确认三区、移动与撤销、同区排序、搜索打开和自动收起。覆盖外屏、Space、全屏、锁定项目和恢复显示。关闭后核对分隔线和热键回收。 |
| 滚动 | 独立核对鼠标、触控板、方向、步长、未知来源、会话休眠和暂停后的系统滚动。 |
| 键盘 | 核对外接设备写入、读回、原始映射恢复和撤权。实际远程会话核对修饰键、按住连发、鼠标动作及两种键盘模式互斥。 |
| 启动器 | 检查焦点、键盘导航、每种目标、脚本核验、失效项重定位、快捷键冲突和快照回退。 |
| 便签 | 打开 12 张纸窗，检查置顶、全显隐、文本输入法、附件、预览和回收。模拟外部编辑与保存错误，用合成文件核对恢复稿。 |
| 数据与升级 | 从副本导入、重复导入、撤销，核对五来源报告。验证设置备份、损坏原件归档及工作区备份。旧包升级用独立测试数据演练。 |
| 视觉与无障碍 | 在简体中文和英语下核对深浅色、高对比、VoiceOver、键盘导航、窄菜单栏和不同显示器。 |

## 资源与性能

关闭业务窗口，等待后台待写和索引完成。在源码目录对运行中的进程采样，记录 `oneCorePercent` 和物理内存字节数。

```sh
pid="$(pgrep -n -x MacTools)"
bash Scripts/sample-macos-process.sh "$pid" 600
```

用 Instruments 记录 `Menu Bar Ready`、`Menu Bar Inventory`、`Launcher Index`、`Launcher Query`、`Open Note` 和 `Toggle Note Windows`。用固定数据记录 30 次独立启动、60 项菜单栏冷读与差量、100 个查询、两种尺寸便签和 12 窗显隐。记录 60 秒、5 分钟、30 分钟内存，以及 500 次循环和 8 小时后的趋势。

输入回调延迟使用 `measure_input` 构建。开始录入前运行下面的命令，完成滚动或远程输入夹具后停止对应模块，收集样本数量、P95 与 P99。前台端到端增量使用相同设备和前台夹具比较启用和暂停两次采样。

```sh
log stream --level info --predicate 'subsystem == "io.github.sky0458.mactools" AND category == "Input Performance"'
```

记录候选包哈希、macOS 构建号、芯片、内存、屏幕、外设、远程客户端、通过结果以及待验场景。首次验收只共享合成夹具结果和必要的系统版本。
