# 验证记录

日期：2026-12-30。范围：首轮原生 iOS 开发版。云端验证已通过，尚不能作为门店营业或真机同步验收结论。

验证源码：`801e37af7f6547316bbb5ffd4485b9ed56760ec8`。GitHub Actions 运行地址：`https://github.com/nanchengHorizon/jinban-ios/actions/runs/52769334350`，结果 `success`。

环境：标准 Intel macOS 15 运行器、Xcode 16.4、Apple Swift 6.1.2、iPhone 16 Pro / iOS 18.5 模拟器。证据：[测试摘录](docs/validation/2026-12-30/evidence.txt)、[工作台](docs/validation/2026-12-30/01-workspace.png)、[579.60 元报价](docs/validation/2026-12-30/02-exchange-quote.png)、[本地草稿](docs/validation/2026-12-30/03-local-draft.png)。

| 检查 | 结果 | 说明 |
| --- | --- | --- |
| Swift 语法树解析 | 通过 | tree-sitter-swift 解析 19 个 Swift 文件，无 ERROR / 缺失节点；不是类型检查 |
| Xcode 对象引用 | 通过 | 66 个 PBX 对象，未发现重复或悬空编号 |
| 应用与 UI 测试源码引用 | 通过 | 13 个应用 Swift 文件、1 个 UI 测试文件均被工程引用 |
| Plist / 隐私清单 | 通过 | 两个 XML plist 可解析 |
| Scheme / Workspace | 通过 | 两个 XML 文件可解析，Scheme 目标编号存在 |
| 图片资源 | 通过 | 3 个资源 JSON 可解析，图标引用文件存在 |
| 仓库待发布文件检查 | 通过 | 未发现开发账号邮箱、私钥块或常见访问令牌；不含本机业务文件 |
| 应用及 UI 测试包编译 | 通过 | 云端 Xcode `build-for-testing`，模拟器临时签名 |
| 业务 XCTest | 通过 | Mac 上执行 22 个用例，0 失败；Linux 独立运行也通过 |
| 原生 UI XCTest | 通过 | 执行 1 个用例，0 失败；进入工作台、检查 579.60 元报价、保存本地草稿 |
| iPhone 模拟器 | 通过 | iPhone 16 Pro / iOS 18.5 上完成上述冒烟流程 |
| 真实双机同步 | 未执行 | 未验证相机扫码、真实 Wi-Fi 发现、配对及订单传输 |
| 20 台设备并发、断网及锁屏恢复 | 未执行 | 需店内网络和实机验收 |
| 加密备份往返、换机及中断恢复 | 未执行 | 已有实现，尚未验收 |
| 签名安装 / TestFlight | 未配置 | 未提供或上传开发者凭据 |

基础结构检查仅需 Python 标准库：

```sh
python scripts/validate_source.py
```

额外语法解析需在独立 Python 环境安装 `tree-sitter` 与 `tree-sitter-swift`，然后运行：

```sh
python scripts/validate_source.py --swift-syntax
```

业务用例覆盖 579.60 元样例、金额取整、独立新旧金价、不同工费、一口价、提成未配置与零值、分类提成、草稿隔离、精确版本回执、幂等合并、跨店跨员工拒绝、同版本冲突、批次校验、更正、作废/退货、旧备份版本、历史快照、操作权限、同步时机和 Codable 往返。

提交前修复：邀请先保留可分享的签名数据；二维码生成失败时，仍可使用邀请文件分享，不会因二维码失败丢失页面上的文件分享入口。此修复通过语法解析，待真机验证。

云端验证期间已修复：Debug 应用与本地 Swift 包架构不一致；模拟器禁用签名导致 Keychain 返回 `-34018`；UI 测试现在使用独立数据目录、真实临时签名 Keychain，并关闭测试模式下的网络监听。Release 不识别测试绕过参数。构建、模拟器启动与界面测试已分为独立步骤，设有超时，保存截图和结果包。

最早 `macos-latest` 任务因运行器容量不足未进入编译，现固定 `macos-15-intel`。成功构建仍出现 Xcode App Intents SSU 训练工具的 `Could not archive SSU artifacts` 诊断，但构建退出码为 0，界面测试也通过；快捷指令发现与调用尚未真机验收。模拟器通过不代表 App Intents 或所有服务已经完成测试。

## 后续验收顺序

1. 已完成 Mac 上的 `swift test`、模拟器构建和基本 UI 冒烟测试。后续补充小屏幕、键盘、权限拒绝和错误提示验收。
2. 配置正式 Bundle ID、开发团队和签名，生成真机可安装版本；目前未使用 Apple 开发证书。
3. 两台 iPhone：邀请绑定、草稿不传、完结自动复制、落盘回执、去重、更正、退货、断线补传。
4. 两店切换与员工隔离；旧规则快照、提成配置更新、停用员工、过期/续期邀请。
5. 加密备份密码错误、内容预览、恢复、照片、换机和故障恢复；验证数据不会被误覆盖。
6. 店内 Wi-Fi 及约 20 台设备验收，再处理签名分发。
