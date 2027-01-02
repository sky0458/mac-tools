# MacTools 1.0 真机验收

个人使用先在 Mac mini M2 上验收常规 CI 制品 `MacTools-macOS-arm64`。这个候选包使用临时签名，正式公证待配置。安装、日常操作和退出恢复的结果填入下方记录表。

## 下载、核对与安装

1. 用有仓库访问权限的 GitHub 账号打开 `macOS CI` 一次成功的运行。在页面底部的 **Artifacts** 下载 `MacTools-macOS-arm64`。 [GitHub Actions](https://github.com/sky0458/mac-tools/actions/workflows/macos.yml)
2. 在访达解开下载的外层 ZIP。在解出的同一个目录里找到 `MacTools-macOS-arm64.zip`、`MacTools-macOS-arm64.sha256` 和 `MacTools-1.0.0-build.txt`。把该目录拖到终端的 `cd ` 后并按回车，运行下面的命令。记录包名后的 `OK` 和本机系统版本。M2 的 `uname -m` 应显示 `arm64`。

   ```sh
   sw_vers
   uname -m
   shasum -a 256 -c MacTools-macOS-arm64.sha256
   ```

3. 校验通过后，在访达解开内层 `MacTools-macOS-arm64.zip`。若已有旧版，先从菜单栏选「退出桌面工具箱」。将解出的 `MacTools.app` 拖到「应用程序」（`/Applications`）。首次打开前核对已安装应用的签名完整性和架构。

   ```sh
   codesign --verify --deep --strict --verbose=2 /Applications/MacTools.app
   file /Applications/MacTools.app/Contents/MacOS/MacTools
   ```

4. `codesign` 应成功，`file` 应显示 `arm64`。SHA-256、签名校验或架构任一项异常时，停止并记下输出。核验通过后，继续首次打开流程。

## 首次打开 CI 候选包

1. 在访达的「应用程序」双击 `MacTools.app`。若直接启动，记录「直接打开」，继续验收。若 macOS 提示无法验证开发者或无法验证应用，关闭该提示。
2. 打开「系统设置 → 隐私与安全性」，向下滚动到「安全性」。确认提示针对 MacTools，点「仍要打开」（Open Anyway）。若按钮未出现，先回访达尝试打开同一份 `/Applications/MacTools.app`，随即返回该页。
3. 在确认框选择「打开」或「仍要打开」，按系统提示完成本机认证。确认菜单栏出现「桌面工具箱」图标。系统会将这份应用记为单独放行的例外。 [Apple 支持](https://support.apple.com/zh-cn/102445)

若系统明确报告应用已损坏或包含恶意软件，或重试后仍没有放行入口，停在该步并记录原文。成功启动后，辅助功能和输入监控在对应功能需要时按应用内提示授权。

## Mac mini M2 验收记录表

从 `MacTools-1.0.0-build.txt` 复制 `Product`、`Bundle build`、`Revision`、`GitHub Actions` 和应用 ZIP 的 SHA-256。该文件中的系统版本来自 CI，验收机版本以本机 `sw_vers` 为准。

| 验收信息 | 实测记录 |
| --- | --- |
| 日期、机器 | ____，Mac mini M2 |
| macOS 版本与构建号、架构 | ____ |
| 应用版本、提交 SHA、Actions 运行链接 | ____ |
| 应用 ZIP SHA-256 | ____ |
| 实际测试外设及连接方式 | ____ |
| 总体结果 | 待验 |
| 正式公证 | 待配置 |

按表中顺序检查，结果填写「通过」「失败」或「待验」。测试所需的设备暂缺时，记为待验并写明原因。遇到失败，记下操作、实际现象和系统提示原文。安装、首启、退出重开以及个人日常使用的模块全部通过后，可记录个人使用验收通过。

| 项目 | 操作和通过标准 | 结果 | 实测记录 |
| --- | --- | --- | --- |
| 安装校验 | 确认应用 ZIP 的 SHA-256 为 `OK`，已安装应用的签名校验通过，二进制为 `arm64`。 | 待验 | ____ |
| 首次打开 | 按上面的步骤启动。菜单栏出现图标，能打开「设置… → 关于」，版本和构建号与 `build.txt` 一致。记录直接打开或单独放行。 | 待验 | ____ |
| 启动器 | 在「设置… → 启动器」打开「同时搜索已安装应用」，从菜单或 `⌥Space` 呼出，搜索「文本编辑」并按回车。搜索结果可用键盘选中，目标应用打开。 | 待验 | ____ |
| 便签 | 从菜单选「启用并打开便签…」或「便签…」，新建便签并键入一段测试文字。「显示或隐藏所有便签」可隐藏、再显示纸窗。退出 MacTools 后重开，原便签文字仍可读。 | 待验 | ____ |
| 菜单栏管理 | 展开时能列出当前系统菜单栏上的应用图标。用 `⌘` 直接拖图标和分隔线，核对两个隐藏区和恢复显示。 | 待验 | ____ |
| 滚动 | 在同一长页面先试一次鼠标滚轮。在「设置… → 滚动」按需授权并启用修改，将鼠标纵向设为「反转」。回到该页确认方向改变，再用菜单「暂停输入修改」，确认回到原方向。 | 待验 | ____ |
| 本地键盘 | 在「设置… → 键盘」按需授予输入监控，选择已确认的外接键盘。记下文本编辑里触发 `⌘A` 的实体键，启用左侧 Win／Alt 交换并点「应用映射」，验证触发键改变。选「恢复键盘默认」，确认恢复原键位。 | 待验 | ____ |
| 界面与响应 | 在浅色和深色外观下各打开菜单、设置、启动器和一张便签。切换到访达或浏览器时，「设置」和「菜单栏项目」继续置顶，关闭和重新打开可用。 | 待验 | ____ |
| 退出与重开 | 选「退出桌面工具箱」后图标消失，菜单栏和输入状态恢复。从访达重新打开 `/Applications/MacTools.app` 后直接出现图标，菜单和设置可用。 | 待验 | ____ |

### 菜单栏发现与拖拽验收

1. 将候选包安装到 `/Applications`。点 MacTools 图标打开「设置… → 菜单栏」，启用管理并授予辅助功能权限。若替换候选后原授权失效，在辅助功能列表重新添加已安装的 MacTools。
2. 从 MacTools 菜单选择「整理菜单栏…」。窗口应列出项目。从左到右依次是**始终隐藏 ┆ 普通隐藏 │ 箭头 · 常显**。箭头紧贴实线右侧，点击原 MacTools 图标仍会打开工具箱。在 macOS 27 上，MacTools 图标可留在原位。
3. 按住 `⌘` 将两个不同应用的图标分别拖到虚线左侧和两条分隔线之间。点箭头收起，确认只剩箭头，实线和虚线都消失。等至少 3 秒，再启动另一个应用，确认两个图标仍然收起。再点箭头应只展开普通隐藏区和实线。按 `⌥` 点箭头应临时展开两个隐藏区，同时显示两条分隔线。再按 `⌥` 点一次回到先前的显隐状态。
4. 按 `⌥` 点箭头全部展开。用 `⌘` 把一个始终隐藏的图标移过虚线放到普通隐藏区，或移过实线放到常显区。再拖动分隔线让另一个图标换区，确认实线移动时箭头跟随。对调两条分隔线，核对左侧成为虚线，右侧成为实线并带着箭头。用箭头收起再展开，确认新的分区生效。
5. 在「设置… → 菜单栏」启用自动收起，将延时设为 5 秒。关闭设置和项目窗口，展开普通隐藏区，把鼠标停在已展开的图标上超过 5 秒，应保持展开。打开该图标的下拉菜单并把鼠标移到菜单里，再等超过 5 秒，应保持展开。关闭下拉菜单并把鼠标移到桌面，应从此时重新等约 5 秒才收起。计时中途返回菜单栏，再次移开后应重等完整延时。关闭自动收起后，移开鼠标应保持展开。
6. 在设置或项目窗口仍打开时点击访达或浏览器。窗口继续在当前桌面置顶且可正常关闭。在 MacTools 菜单选择「恢复菜单栏显示」，确认分隔线和箭头消失，图标恢复。重新整理后在收起状态下退出 MacTools，确认退出也恢复显示。

macOS 27 的显隐按应用生效，同一应用的多个图标以最靠可见一侧的图标为准。用 `MenuBarProbe` 时，把它的两枚图标一起放到同一区。时钟、控制中心等系统锁定项可核对列表，拖拽测试选择已安装在「应用程序」中的第三方应用。macOS 14 至 26 使用分隔线宽度改变显隐，请将两条分隔线都放在 MacTools 图标左侧。

| 菜单栏专项 | 结果 | 实测记录 |
| --- | --- | --- |
| 项目发现 | 待验 | macOS 构建号、列表条数、缺失项目名称 |
| 原生拖拽 | 待验 | 图标跨区、箭头跟随实线、分隔线对调 |
| 显隐与恢复 | 待验 | 收起仅留箭头、普通展开仅显示实线、`⌥` 展开两区及两条线、启动应用后仍收起、恢复和退出 |
| 自动收起 | 待验 | 悬停图标、使用下拉菜单、离开后完整延时、计时中返回、关闭自动收起 |
| 设置置顶 | 待验 | 切到其他应用后两个窗口的可见性 |

若仍出现空列表或收起失败，记下辅助功能授权状态、实际收起的图标和窗口提示原文。macOS 27 使用辅助功能树，并动态探测 `MenuBarClientCore`。系统已接受收起时，重排造成的项目读回缺项会保留收起。系统拒绝请求或控制入口丢失时会恢复显示。macOS 14 至 26 从菜单栏窗口成员读回，并支持窗口内移动与撤销。 [Ice 菜单栏枚举](https://github.com/jordanbaird/Ice/blob/11edd39115f3f43a83ae114b5348df6a0e1741cf/Ice/Bridging/Bridging.swift) · [Hidden Bar macOS 27 实测](https://github.com/consolelabs/hidden/blob/8b35f7328f96ec22d63a684e67c32d36cbc79d87/docs/macos27-known-limits.md)

以下扩展项覆盖远程键盘、迁移、显示与性能。按对应场景记录实测，保留暂缺设备或暂未运行的项目。

## 准备合成数据和探针

在解出同一次 CI 的源码前，可以校验源码归档。使用独立的测试账户运行迁移及故障测试。

```sh
shasum -a 256 -c MacTools-1.0.0-source.sha256
```

在对应源码根目录创建合成场景。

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

## 扩展模块验收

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

## 正式公证包检查

正式分发使用 `MacTools-macOS-arm64-notarized` 制品，在干净的 macOS 用户账户按安装和升级流程复测。安装公证包后检查装订票据和 Gatekeeper 结果。

```sh
xcrun stapler validate /Applications/MacTools.app
spctl --assess --type execute --verbose=2 /Applications/MacTools.app
```
