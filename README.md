# 顺手开 · DirTap

在访达里右键点一个文件夹，即可用常用应用打开它。也可以在窗口或桌面的空白处点右键，打开当前目录。支持 macOS 15 及以上版本，菜单覆盖个人主目录及其子目录。中文界面显示“顺手开”，英文界面显示“DirTap”。

- 在线文档与展示：[https://sinosaurus.github.io/DirTap/](https://sinosaurus.github.io/DirTap/)
- 开源协议：[MIT License](LICENSE)

## 安装与设置

如果你刚克隆本仓库，请先在 Mac 上进入项目根目录，运行 `./build.sh` 生成安装器。

1. 双击 `build/Install DirTap.app`（中文显示名“安装顺手开”），点“打开顺手开设置”。初次安装到 `~/Applications/DirTap.app`。升级会识别同一应用的旧副本，在目标名称可用时将它从 Foldwing（叠羽）、右启或 TerminalHere 更名为 DirTap。
2. 首次打开设置，如果常用编辑器，可在“提前设置文件夹访问”里点“授权常用文件夹…”，选择存放项目的父目录。例如选择“项目”后，里面已有和新建的项目都会复用这份只读授权。只用系统终端可以点“稍后设置”。在“右键菜单应用”里打开常用工具的开关。默认开启系统终端，另有 Visual Studio Code 和 iTerm2 可选。点“添加应用…”可从本机选取其他支持打开文件夹的应用。自选应用可以从列表移除。
3. 在访达中右键点一个文件夹，选“在此处打开终端”，工作目录就是这个文件夹。如果已经进入文件夹，右键点窗口空白处即可打开当前目录。在桌面空白处操作则打开桌面。右键点项目时，顺手开的菜单仅适用于单个普通文件夹。顺手开优先调用 macOS 的终端服务。对于其他应用，或终端服务不可用时，可在设置中点“授权常用文件夹…”，一次选择常用父目录后，其中的子目录会复用同一份只读授权。
4. 下次更改配置时，直接打开顺手开。开关会自动保存，重新点开右键菜单即可使用新配置。窗口底部显示扩展是否启用，也可从这里进入系统扩展设置。“隐私与帮助”菜单可查阅政策、联系中美区支持，或清除已记住的文件夹授权。

在设置右上角的地球图标旁选择“跟随系统”“简体中文”或“English”。设置窗口会立即切换，访达下次打开菜单时会使用同一语言。安装器使用 macOS 为安装器选择的语言。

顺手开把要打开的文件夹位置交给你选择的工具。自选应用如何处理该目录，取决于应用自身的支持。卸载时可先在扩展设置中关闭顺手开，再将安装的应用移到废纸篓。

## Getting started in English

If you cloned this repository, run `./build.sh` from the project root on your Mac to build the installer.

1. Open `build/Install DirTap.app`, then choose **Open DirTap Settings**.
2. On first launch, choose **Authorize a Folder…** to grant access to the parent folder where you keep projects. Existing and future subfolders can reuse that access. If you only use Terminal, choose **Set Up Later**. Turn on the apps you want to see in Finder. Terminal is enabled by default. Use **Add App…** to choose another app that opens folders.
3. In your home directory, right-click a single folder and choose **Open Terminal Here** or **Open Folder with …**. To open the directory you are viewing, right-click an empty area of the Finder window instead. Right-clicking an empty area of the desktop opens the Desktop folder. DirTap uses the built-in service for Terminal. For other apps, or when the service is unavailable, use **Authorize a Folder…** in Settings to choose a parent folder once for its subfolders.
4. Use the language menu beside the globe in Settings to choose **System Default**, **简体中文**, or **English**. Your choice applies to the settings window and the next Finder menu.

## 本地开发

在项目根目录运行一条命令，即可重新构建并执行离线回归测试。

```sh
./build.sh
```

构建脚本使用本机 macOS SDK、Swift 编译器和 Python 3。它先在临时目录生成当前架构的应用及安装器，运行终端打开回归、目录授权和菜单路由、安装升级、签名权限及双语资源检查。全部通过后，才更新 `build/DirTap.app` 和 `build/Install DirTap.app`。可用 `./Tests/run-all.sh` 对现有安装包重跑同一组检查。离线测试不会弹出终端窗口或安装应用。

要把真实桌面打开流程也纳入本次打包，在已登录图形界面的 Mac 上运行 `./build.sh --test-terminal`。脚本先跑离线测试，再实际请求终端打开桌面目录。只有新增窗口数、终端会话数和工作目录的检查也通过，才更新安装包。仅重跑真实终端回归可以使用 `python3 Tests/terminal-integration.py`。在 Terminal 已运行或已退出时执行，分别覆盖热启动和冷启动。

### 重跑回归

在有桌面会话的测试 Mac 上执行 `./build.sh --full` 可用一条命令重新打包并验收。它先在临时目录生成应用和安装器，对该候选运行离线测试、双语界面、真实终端、归档和构建门禁。所有已执行检查通过后才替换工作区里的上次产物。正式发布前还需核对[人工和账号验收项目](Tests/测试用例.md)。

从已构建的本地安装包运行 `python3 Tests/verify.py`，可一次检查离线功能、打包失败时能否保住上个版本、商店工程能否生成双架构归档。每组结果和日志保存在单独的 `build/QA-…` 目录。任一已执行的检查失败，命令会在其余独立检查完成后返回非零状态。

在已登录图形界面的 Mac 上运行 `python3 Tests/verify.py --live`，还会渲染中英文窗口、检查最小窗口滚动、向临时接收应用交付目录，并实际打开系统终端。终端原本已运行时会标出冷启动待测；原本已退出时会连续验证冷、热两种状态。测试创建的真实终端窗口需自行关闭。全部场景、预期结果与需要独立账户验证的项目见[测试用例](Tests/测试用例.md)。

同时验证真实 VS Code 和 iTerm 可使用 `python3 Tests/verify.py --live --real-apps`。这会为 VS Code 创建临时配置，并在两款应用里打开空的测试目录。应在 VS Code 已退出的测试会话执行，结果日志会列出可在关闭测试窗口后清理的文件。

- `Sources/App/SettingsWindow.swift` 是原生设置窗口。`FolderAccess.swift` 负责经用户授权打开目录。
- `Sources/Shared/MenuPreferences.swift` 在首次运行时将已有菜单和语言设置导入宿主的私有偏好。设置改动同时发布到 App Group，供访达扩展读取。宿主处理右键操作时从私有偏好检查目标应用的开关。文件夹授权书签也只保存在宿主中。
- `Sources/FinderExtension/FinderSync.swift` 提供空白处和单个文件夹的访达菜单。菜单没出现时，可以查看配置窗口底部的状态，再用 `pluginkit -m -v -i local.mactools.TerminalHere.FinderExtension` 核对系统选中的本地开发副本路径。

## Mac App Store 准备

打开 `DirTap.xcodeproj`，选择 DirTap 方案。商店工程会把访达扩展嵌入一个沙盒应用中。本机试用的一键安装器单独构建。

- 顺手开 / DirTap 的正式图标沿用「蓝瓷光泽」配色，用深蓝开口区分白色文件夹的前后两层，橙色指针落在右下角。应用、访达扩展和安装器共用同一套资源。[1024 像素原图](Assets/AppIcon-1024.png) · [macOS 图标](Assets/AppIcon.icns)
- [中英文商店文案](Release/商店文案.md)包含描述、关键词和审核员可操作的演示步骤。[商店截图](Release/Screenshots)包含简体中文和英文的设置窗口；本机执行 `python3 Release/Tools/render-screenshots.py` 可从已编译应用重新生成。
- 执行 `python3 Release/Tools/export-website.py` 生成 `build/DirTap-website.zip`。可以将其内容放到免费 GitHub Pages 或已有网站的子目录。在 App Store Connect 为简体中文和英文分别填写公开的支持页和隐私政策地址。中国区支持邮箱为 qixilian@sina.com，美国区为 shuiqing1991@gmail.com。应用内也随包提供两种语言的页面。
- 用 `python3 Release/Tools/archive-store.py` 按 Xcode 中配置的团队、标识和 App Group 创建并检查签名归档。也可通过参数指定这些值和可选的 HTTPS 网站根地址。归档后由团队在 Organizer 验证分发签名。本地版本沿用原有标识以承接旧配置。若正式发行选择新标识，存储空间及已有授权也将独立。完整流程见[提交指南](Release/提交指南.md)。
- Apple 将 Finder Sync 定位于同步目录的集成。本应用通过该接口在空白处和单个文件夹的右键菜单中提供启动操作，审核备注须如实说明，并由 Apple 审核其适用性。[Finder Sync 指南](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Finder.html)
