# NodeLane

<img src="Resources/NodeLane.png" width="90" alt="NodeLane 应用图标">

NodeLane 是一款原生 macOS 应用。为每个应用或命令行程序选择 HTTP 或 SOCKS5 代理，在菜单栏切换分流方案。

## 定制自己的工作方式

- **分流方案**　点击侧栏的“日常”，复制一份作为“开发”或“办公”。每个方案单独保存应用和分配关系，所有方案共用节点库。
- **分享模板**　从方案菜单导出 JSON。模板只保留应用文件名和编号，接收者在导入时为编号选择本机节点。自定义程序的文件名也会出现在模板里。
- **外观**　从侧栏齿轮或 `⌘,` 切换主题、强调色、行距、路径显示和菜单栏方案列表。

## 使用

1. 把 `NodeLane.app` 放进“应用程序”。首次打开时会将本机兼容的旧版节点和规则导入独立配置。
2. 在“代理节点”点加号，打开“自动发现”。搜索配置、线路或端口，选择正在监听的入口。混合端口可以在同一行切换 SOCKS5 和 HTTP。也可以切换到“手动填写”粘贴地址。
3. 将应用拖到“应用分流”，或用加号选取可执行文件。点击应用右侧的菜单选择节点。选“跟随系统”可移除该应用的指定节点。
4. 点击“开启分流”，在 macOS 提示时允许 NodeLane 后台运行。切换工具前先停止原有的应用分流或 TUN，保留提供上游端口的客户端。

运行中修改规则后，点击“应用更改”统一生效。关闭窗口后可以从菜单栏重新打开。端口检查仅尝试建立到所选地址的 TCP 连接。配置位于 `~/Library/Application Support/com.serein431.nodelane/plan.json`。

## 自动发现

打开选择器或点击刷新时，NodeLane 会读取本机 FlClash、Clash Verge Rev、ClashMac 的配置清单和生成配置，以及 Clash、Mihomo、sing-box 的常用配置路径和 macOS 系统代理。识别过程在本地完成，通过系统监听表核对端口和进程。

共享入口跟随客户端规则。独立入口显示监听配置里绑定的线路或策略组。其他线路收在每份配置下的“无独立端口的线路”中，可以按名称搜索。要单独选用其中一条，先在代理客户端给它分配本地监听端口，再刷新列表。保存的节点记录名称、协议、主机和端口，客户端更换端口后可在“编辑节点”里重新选择。

## 网络变化

系统 DNS 顺序变化、重复地址或短暂消失时继续使用现有连接。网络恢复后，助手会检查接口和路由。持续的路由异常会触发有限重连。遇到其他 VPN 或 TUN 接管默认路由时，打开“连接记录”查看冲突原因。

## 构建

使用 macOS 14 或更高版本与 Swift 5.10 或更高版本。在项目目录运行 `./scripts/build.sh` 生成 `dist/NodeLane.app` 和对应架构的 ZIP。首次构建会获取并校验固定版本的 sing-box 压缩包，也可将原版压缩包放入 `.tools` 供离线构建使用。当前本地构建支持 Apple Silicon，其他架构需要设置 `CODE_SIGN_IDENTITY`，使应用、助手和内核使用同一开发团队签名。带 XCTest 的 Xcode 工具链可用 `swift test` 运行测试。

NodeLane 使用 SwiftUI 和 AppKit。首次构建时，SwiftPM 会获取解析本地配置所需的 [Yams 6.2.2](https://github.com/jpsim/Yams/tree/6.2.2)。网络转发由独立进程 [sing-box 1.14.4](https://github.com/SagerNet/sing-box/tree/v1.14.4) 提供，随包附有其 [许可证声明](Resources/sing-box-LICENSE.txt) 和 [GPLv3 全文](Resources/GPL-3.0.txt)。
