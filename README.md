<p align="center">
  <img src="docs/images/banner.png" width="100%" alt="NodeLane">
</p>

<p align="center"><strong>原生 macOS 应用分流工具，为每个应用单独选择代理节点。</strong></p>

<p align="center">
  <a href="https://github.com/serein431/NodeLane/releases/latest"><img alt="最新版本" src="https://img.shields.io/github/v/release/serein431/NodeLane?label=release&amp;color=c6603b"></a>
  <img alt="macOS 14 或更高版本" src="https://img.shields.io/badge/macOS-14%2B-393837?logo=apple&amp;logoColor=white">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-326967">
  <a href="https://linux.do/"><img alt="LINUX DO 社区" src="https://img.shields.io/badge/LINUX%20DO-Community-202020?labelColor=F5C94C&amp;color=393837"></a>
</p>

<p align="center">
  <a href="https://github.com/serein431/NodeLane/releases/latest/download/NodeLane-arm64.zip"><strong>下载 Mac 版</strong></a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#兼容性">兼容性</a> ·
  <a href="https://github.com/serein431/NodeLane/releases">更新记录</a> ·
  <a href="https://github.com/serein431/NodeLane/issues/new/choose">反馈问题</a> ·
  <a href="https://linux.do/">LINUX DO 社区</a>
</p>

让编辑器使用「开发环境」里的东京节点，给 Notion 选「工作空间」里的新加坡节点，Safari 继续跟随系统。NodeLane 可以同时使用多份配置里的节点，**无需为每个节点单独开端口**。

![NodeLane 应用分流窗口，展示各应用选用的节点、客户端和来源配置](docs/images/workspace.png)

## 快速开始

1. **安装。** 下载并解压 `NodeLane-arm64.zip`，把 `NodeLane.app` 拖到「应用程序」。升级时先退出旧版。当前安装包适用于搭载 Apple 芯片、运行 macOS 14 或更高版本的 Mac，采用本地签名，尚未经过 Apple 公证。
2. **添加应用。** 把应用拖进「应用分流」，或点右上角的 `+` 选择应用或命令行可执行文件。
3. **指定节点。** 点应用右侧的「选择节点…」或当前节点名，在左栏选配置，右栏选节点，点「分配节点」。点右侧箭头可以切换已保存的节点或恢复跟随系统。
4. **开启分流。** 先停用其他接管默认路由的 TUN 或 VPN，再点「开启分流」。首次使用时按 macOS 提示允许后台助手运行。运行中修改规则或切换方案后，点「应用更改」使新规则生效。

下图把 Visual Studio Code 分配给「开发环境」里的「新加坡 01」。即使其他配置也有同名节点，NodeLane 仍按选定的配置读取。两张界面图均使用示例数据。

<p align="center"><img src="docs/images/picker.png" width="760" alt="为 Visual Studio Code 选择节点，左栏列出配置，右栏选中新加坡 01"></p>

## 如何选择线路

| 使用场景 | 选择方式 | 连接行为 |
| --- | --- | --- |
| 让应用固定使用一条线路 | **配置节点** | 开启分流或应用更改时，从指定配置读取该节点和所需的前置代理，由内置内核连接。可选原客户端当前未启用的配置。 |
| 让原客户端决定线路 | **代理入口** | 共享端口跟随原客户端的规则，独立端口使用它绑定的节点或策略组。需保持提供入口的客户端运行。 |
| 已知代理地址 | **手动填写** | 填入 `主机:端口` 或免认证的 HTTP、SOCKS5 地址。混合端口可选择协议。 |
| 取消单个应用的分配 | **跟随系统** | 从该应用的节点菜单中移除指定节点。 |

同一节点可以分给多个应用。给其中一个应用换线路时，在该应用右侧重新选择即可。「代理节点」中的编辑操作会更新所有引用它的应用。移除共享节点时，先查看各方案里的应用清单，再选择替代节点，所有引用会一起更新。

运行中，点「查看变更」可对照每个应用的当前线路和待应用线路。重命名、调整未使用的节点或添加跟随系统的应用时，当前连接会继续运行。应用更改会重新建立分流连接，取消最后一条分配后，按钮会变成「停止分流」。

## 兼容性

| 来源 | 识别方式 |
| --- | --- |
| FlClash、Clash Verge Rev、ClashMac | 读取配置清单、本地配置文件和运行中的代理入口。 |
| Clash、Mihomo、sing-box、V2Ray、Xray | 扫描常用配置目录，解析支持的 `proxies` 或 `outbounds` 条目。 |
| 其他客户端 | 从「配置来源」选择「添加本地配置…」，关联兼容的 YAML 或 JSON 文件，或使用客户端提供的代理入口。 |
| macOS 系统代理 | 读取系统配置的 HTTP、HTTPS 和 SOCKS 入口，并核对本地端口的监听状态。 |

带前置策略组的线路可在选择器中指定「前置线路」。XHTTP 和部分需要原客户端校验证书指纹的线路，请通过原客户端的本地入口使用。

## 方案与数据

- **切换方案**　从侧栏的方案菜单新建或复制方案，分别保存办公、开发等场景的应用分配。所有方案共用节点库，关闭窗口后可从菜单栏切换。
- **分享模板**　选择「导出分享模板…」生成 JSON。模板保留应用文件名和节点编号，接收者导入时为每个编号指定本机节点。自定义程序名也会出现在模板中。
- **本地存储**　应用分配和节点库保存在 `~/Library/Application Support/com.serein431.nodelane/plan.json`。配置节点保存来源引用，连接时再读取线路参数。取消关联会保留原配置文件。首次启动会尝试导入本机兼容的旧版规则。
- **外观**　按 `⌘,` 可调整主题、强调色、行距、路径显示和菜单栏方案列表。

## 常见问题

<details>
<summary><strong>如何更新和校验安装包？</strong></summary>

在应用菜单选择「检查更新…」，或从「设置 → 关于」打开发布页。手动检查时，NodeLane 向 GitHub 请求正式版信息。下载同一版本的 ZIP 和 `.sha256` 文件，在下载目录执行以下命令。

```sh
shasum -a 256 -c NodeLane-arm64.zip.sha256
```

看到 `NodeLane-arm64.zip: OK` 后退出旧版，再将解压出的应用拖到「应用程序」进行替换。方案存放在应用包外。

</details>

<details>
<summary><strong>为什么找不到配置或节点？</strong></summary>

在「配置节点」中点刷新。若来源在自定义目录，从「配置来源」添加本地文件。配置被删除、线路更名或出现同名冲突时，请重新选择节点。灰色条目会显示具体原因。

</details>

<details>
<summary><strong>如何检查节点和网络状态？</strong></summary>

「代理节点」中的线路检查会验证配置能否由内核加载，端口检查会尝试建立 TCP 连接。切换网络或从休眠中恢复后，后台助手会检查接口和路由，遇到持续异常时会有限次重连。DNS 地址顺序改变、重复或短暂消失时会保留现有连接。可在「连接记录」查看恢复进度和路由冲突。

</details>

## 反馈与社区

遇到问题时，可在「连接记录」按关键词查找或筛选异常。在「设置 → 关于」复制版本、系统和架构摘要，附上复现步骤，提交到 [GitHub Issues](https://github.com/serein431/NodeLane/issues/new/choose)。请先隐去截图和日志中的地址、订阅链接及个人路径。

NodeLane 认可并支持 [LINUX DO 社区](https://linux.do/)。

## 从源码构建

准备 macOS 14 或更高版本和 Swift 5.10 或更高版本。在项目根目录运行以下命令。

```sh
./scripts/build.sh
```

构建产物为 `dist/NodeLane.app`、对应架构的 ZIP 及其 SHA-256 校验文件。脚本会下载并校验固定版本的 sing-box，也可预先将官方原版压缩包放入 `.tools/`。Intel 构建需要设置 `CODE_SIGN_IDENTITY`，使应用、助手和内核使用同一开发团队签名。

安装带 XCTest 的 Xcode 工具链后，可使用刚打包的内核离线校验配置并运行全部测试。

```sh
LANE_CHECK_BINARY="$PWD/dist/NodeLane.app/Contents/Resources/sing-box" swift test
```

NodeLane 使用 SwiftUI 和 AppKit 构建界面，通过 [Yams 6.2.2](https://github.com/jpsim/Yams/tree/6.2.2) 解析 YAML，由独立运行的 [sing-box 1.14.4](https://github.com/SagerNet/sing-box/tree/v1.14.4) 负责转发。相关许可随安装包分发。[sing-box 许可声明](Resources/sing-box-LICENSE.txt) · [GPLv3 全文](Resources/GPL-3.0.txt)
