# 金伴 · iOS

为黄金门店销售人员制作的原生 iPhone 应用，使用 SwiftUI。首轮开发版已通过云端 Xcode 模拟器构建、22 项业务测试及 1 项原生界面冒烟测试。尚未完成真机同步验收和开发者签名分发，当前源码包不能直接安装到 iPhone。

## 首轮实现范围

- 店长创建多家门店，员工用独立手机通过二维码或邀请文件加入；本机设备身份与系统解锁验证，不依赖服务器账号密码。
- 按克销售、一口价、换款补差价；门店金价、工费、折旧费与组合提成配置。
- 草稿留在员工手机；每单完结进入同步队列。更正、作废和整单退货保留历史版本。
- 店长设备自动保存员工订单副本，按订单编号与版本去重；落盘后自动回执，无人工接收步骤。
- 完结后、每日首次可连接店长设备、下班时间及前台补传时尝试同步。
- 客户记录、跟进提醒、商品与本机照片、密码加密备份和恢复。
- App Intents 提供打开开单页、打开同步页的入口。

计算样例：旧金 3 克、折旧费 36 元/克，新金 3.2 克、工费 90 元/克，金价 918 元/克：

```text
3.2 × (918 + 90) + 3 × 36 − 3 × 918 = 579.60 元
```

采用 Decimal 计算，最终金额四舍五入到分。历史订单保存当时规则；未配置提成与提成为零分开显示。

## 工程结构

```text
Jinban.xcodeproj/       Xcode 工程与共享 Scheme
Jinban/App/            应用入口与业务协调
Jinban/Views/          SwiftUI 页面
Jinban/Services/       本地持久化、设备同步、邀请与备份
Packages/JinbanCore/   独立业务模型、计价、订单状态和同步合并
JinbanUITests/         原生界面冒烟测试
scripts/               源码结构检查
.github/workflows/    GitHub Actions 的手动 macOS 验证入口
```

## 编译与测试

最低目标 iOS 17。需要 macOS 和支持该目标的 Xcode；Windows 上的源码结构检查不能替代 Swift 编译。

在 Mac 上打开 `Jinban.xcodeproj`，选择 `Jinban` Scheme 和可用 iPhone 模拟器，执行 Build / Test。也可运行：

```sh
cd Packages/JinbanCore
swift test
cd ../..
xcodebuild -list -project Jinban.xcodeproj
xcrun simctl list devices available
# 将下面占位值换为上一条命令列出的 iPhone 模拟器 UDID。
xcodebuild test -project Jinban.xcodeproj -scheme Jinban \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
```

`.github/workflows/validate-ios.yml` 提供 GitHub Actions 的手动 Mac 验证入口，使用标准 Intel Mac 运行器，分开执行编译、模拟器启动与界面测试。模拟器使用临时签名以便正常访问 Keychain，不需要 Apple 开发证书；禁止关闭签名后把钥匙串错误误判为业务数据损坏。另有 `validate-core.yml` 在 Ubuntu 上独立检查业务规则。Gitee 用于存放源码，不会执行这些 GitHub 工作流。

真机签名需在 Xcode 中选择自己的开发团队，并把占位 Bundle ID `com.example.jinban` 改为团队可用的唯一标识。仓库不含开发证书、描述文件、Apple 登录信息或签名密钥。当前没有签名发布或 TestFlight 流程。

## 本地使用与同步边界

店长先创建门店并配置计价规则，再为每位员工生成邀请。员工核对门店与姓名后加入，在店内 Wi-Fi 下与打开金伴的店长手机完成首次配对。

数据以本地文件保存，设备身份和配对密钥存于 Keychain。业务数据不依赖本仓库，也不上传到代码托管平台。邀请文件含入店凭据，不应公开分享或提交 Git。

可靠的设备同步需要双方应用处于前台、手机解锁，并允许局域网访问。店内网络须允许设备之间通信；访客 Wi-Fi 的设备隔离可能阻止发现。iOS 后台不能保证在下班时刻自动执行完整同步，当前使用提醒及回到前台后的补传。多店数据按门店隔离，目前一次连接所选门店，店长需切换门店查看和接收相应数据。

照片、商品目录和客户档案当前保留在本机；订单副本携带订单填写的客户与商品信息。邀请和加密备份可通过系统分享发送；尚未提供 AirDrop 订单同步包。

换机应先备份，再在新设备预览恢复内容、输入确认文字恢复；恢复后停止用旧设备继续开单，避免身份和版本冲突。请妥善保存备份密码。恢复流程尚未完成真机故障及中断测试。

## 当前验收状态与待办

详见 [验证记录](VALIDATION.md)。2026-12-30 已在云端 Mac / Xcode 16.4 完成 22 项业务测试、应用及 UI 测试包构建，以及 iPhone 16 Pro / iOS 18.5 模拟器上的报价与草稿冒烟测试。验证源码为 `801e37af7f6547316bbb5ffd4485b9ed56760ec8`；后续文档提交不改变应用。仍需完成双机配对/同步、断网重试、备份恢复及约 20 台设备的验证。

模拟器截图与精简测试证据保存在 `docs/validation/2026-12-30/`。UI 测试只验证工作台、579.60 元报价及本地草稿保存，未覆盖真实局域网；业务合并单元测试通过不能代替双机通信验收。

客户转交、部分退货、商品目录共享、跨设备完整客户档案同步、复杂折扣权限等尚未实现。正式使用前还需确认门店业务验收与数据恢复流程。

本仓库公开可见；尚未选择开源许可证。
