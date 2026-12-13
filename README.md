# NodeLane

<img src="Resources/NodeLane.png" width="90" alt="NodeLane 应用图标">

NodeLane 是一款原生 macOS 应用。为每个应用或命令行程序选择 HTTP 或 SOCKS5 代理，在菜单栏切换分流方案。

## 定制自己的工作方式

- **分流方案**　点击侧栏的“日常”，复制一份作为“开发”或“办公”。每个方案单独保存应用和分配关系，所有方案共用节点库。
- **分享模板**　从方案菜单导出 JSON。模板只保留应用文件名和编号，接收者在导入时为编号选择本机节点。自定义程序的文件名也会出现在模板里。
- **外观**　从侧栏齿轮或 `⌘,` 切换主题、强调色、行距、路径显示和菜单栏方案列表。

## 使用

1. 把 `NodeLane.app` 放进“应用程序”。首次打开时会将本机兼容的旧版节点和规则导入独立配置。
2. 在“代理节点”中选用 macOS 当前的代理地址，或填写独立的地址和端口。需要指定某个节点时，使用代理客户端为它提供的独立监听端口。共用端口会跟随客户端里选中的线路。
3. 将应用拖到“应用分流”，或用加号选取可执行文件。点击应用右侧的菜单选择节点。选“跟随系统”可移除该应用的指定节点。
4. 点击“开启分流”，在 macOS 提示时允许 NodeLane 后台运行。切换工具前先停止原有的应用分流或 TUN，保留提供上游端口的客户端。

运行中修改规则后，点击“应用更改”统一生效。关闭窗口后可以从菜单栏重新打开。端口检查仅尝试建立到所选地址的 TCP 连接。配置位于 `~/Library/Application Support/com.serein431.nodelane/plan.json`。

## 网络变化

系统 DNS 顺序变化、重复地址或短暂消失时继续使用现有连接。网络恢复后，助手会检查接口和路由。持续的路由异常会触发有限重连。遇到其他 VPN 或 TUN 接管默认路由时，打开“连接记录”查看冲突原因。

## 构建

使用 macOS 14 或更高版本与 Swift 5.10 或更高版本。在项目目录运行 `./scripts/build.sh` 生成 `dist/NodeLane.app` 和对应架构的 ZIP。首次构建会获取并校验固定版本的 sing-box 压缩包，也可将原版压缩包放入 `.tools` 供离线构建使用。当前本地构建支持 Apple Silicon，其他架构需要设置 `CODE_SIGN_IDENTITY`，使应用、助手和内核使用同一开发团队签名。带 XCTest 的 Xcode 工具链可用 `swift test` 运行测试。

NodeLane 使用 SwiftUI 和 AppKit。网络转发由独立进程 [sing-box 1.14.4](https://github.com/SagerNet/sing-box/tree/v1.14.4) 提供，随包附有其 [许可证声明](Resources/sing-box-LICENSE.txt) 和 [GPLv3 全文](Resources/GPL-3.0.txt)。
