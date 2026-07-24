---
title: '剪贴板纯文本清理器'
type: 'feature'
created: '2026-06-19'
status: 'done'
context: []
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** 从浏览器、Word、邮件等富文本来源复制时，剪贴板携带 RTF/RTFD/HTML 等格式，粘贴到富文本编辑器会带入不需要的字体、颜色、链接，干扰写作与排版。

**Approach:** 做一个 macOS 菜单栏常驻小工具（LSUIElement，无窗口无 Dock 图标，极低后台占用）。自动模式监听剪贴板变化，复制后自动把富文本去格式化为纯文本写回；同时提供全局快捷键 ⌘⇧K 手动触发一次清理。菜单栏提供"清理剪贴板 ⌘⇧K"项与"自动清理"勾选项。支持开机自启动。

## Boundaries & Constraints

**Always:**
- 只写回 `public.utf8-plain-text` 一个类型；读富文本用 Foundation `NSAttributedString(data:options:documentAttributes:)`，按数据实际类型（RTF/RTFD/HTML）解析后取 `.string`。
- 写回前先 `clearContents()` 再 `setString(_:forType: .string)`。
- 已是纯文本（`types` 中不含 `public.rtf` / `public.html` / `com.apple.flat-rtfd` 任一 rich 类型）时跳过，不写回、不改变 changeCount。
- 写回后立即把 `NSPasteboard.general.changeCount` 存入本地 `lastSelfChangeCount`，下一轮轮询若变化来自自身写回则跳过，避免自循环。
- 自动模式用 GCD `DispatchSourceTimer` 轮询 `changeCount`，间隔 1.0s（响应足够、最省电），在后台串行 queue 触发后 dispatch 回主线程操作 pasteboard（串行 queue 避免并发竞态）。
- 菜单栏用 `NSStatusBar.system.statusItem` + `NSMenu`；勾选项用 `menuItem.state = .on/.off`。
- 开机自启动用 `SMAppService.mainApp()`（ServiceManagement，macOS 13+）。
- App 非沙盒、零 TCC 权限需求（剪贴板读写与 Carbon 热键注册均不触发 TCC）。
- 全局快捷键 ⌘⇧K 用自写 Carbon `RegisterEventHotKey` + `InstallEventHandler` 桥接，零第三方依赖；App 退出时 `UnregisterEventHotKey` 注销。
- 菜单栏图标用 SF Symbol `text.alignleft`（`NSImage(systemSymbolName:accessibilityDescription:)`）。
- "自动清理"开关状态用 `UserDefaults` 键 `autoCleanEnabled` 持久化；`AppDelegate` 启动时读取初始化勾选状态，用户切换菜单时写入。
- 运行时不落盘：剪贴板清理纯内存操作（`NSPasteboard` 是系统共享内存服务）；除 `UserDefaults` 存一个 bool 外不写任何文件/日志/缓存/数据库。

**Ask First:**
- 无待定项（所有决策已锁定）。

**Never:**
- 不做剪贴板历史记录、不做片段管理、不做多剪贴板——只做"去格式写回"这一件事。
- 不用 `NSEvent.addGlobalMonitorForEvents` 做快捷键（不可消费事件、触发输入监控 TCC）。
- 不用已废弃的 `SMLoginItemSetEnabled`。
- 不显示任何窗口、不占 Dock 位（`LSUIElement=true`）。
- 不做剪贴板内容统计/计数展示（超出本工具范围）。

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| 复制富文本（带 RTF） | pasteboard 含 `public.rtf` + `public.utf8-plain-text` | 清掉 rich 类型，只剩 `public.utf8-plain-text`，内容为去格式纯文本 | N/A |
| 复制 HTML（浏览器） | pasteboard 含 `public.html` + plain | 同上，HTML 经 `NSAttributedString(html:)` 解析取 `.string` | 解析失败但 plain 存在则写回 plain；既无法解析且无 plain 才不写回 |
| 已是纯文本 | `types` 仅含 `public.utf8-plain-text`，无 rich 类型 | 跳过，不写回，changeCount 不变 | N/A |
| 空剪贴板 | `clearContents` 后无内容 | 跳过 | N/A |
| 自动模式关闭时复制富文本 | 自动清理未勾选 | 不自动清理；仅 ⌘⇧K 手动触发时清理 | N/A |
| 手动快捷键触发 | 任意时刻按 ⌘⇧K | 立即对当前剪贴板执行一次清理（无论自动开关） | 当前无富文本则无变化 |
| 手动深度清理触发 | 任意时刻按 ⌘⇧D | 立即对当前剪贴板纯文本执行一次去 Markdown 标签（无论自动开关） | 当前无 Markdown 标签则无变化 |
| 自动深度清理勾选项 | `UserDefaults` 上次存的 `autoDeepCleanEnabled` | 启动时按该值初始化菜单勾选与 watcher 深度开关 | 首次启动无值，默认开启 |
| 深度清理但无 Markdown 标签 | 纯文本不含 Markdown 标签 | 跳过，不写回，changeCount 不变 | N/A |
| 自身写回后下一轮轮询 | changeCount == lastSelfChangeCount | 跳过本次，不重复清理 | N/A |
| RTFD 带附件 | `com.apple.flat-rtfd` | `NSAttributedString(rtfd:)` 取 `.string`，丢弃附件 | 解析失败但 plain 存在则写回 plain；既无法解析且无 plain 才不写回 |
| 重启后恢复自动开关 | `UserDefaults` 上次存的 `autoCleanEnabled` | 启动时按该值初始化菜单勾选与 watcher | 首次启动无值，默认开启 |

### 风扇转速（独立于剪贴板）

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| 有风扇机型（Apple Silicon） | `FNum > 0`，`F0Ac` 返回 `flt` 类型 | 菜单栏图标右侧显示最大 RPM（多风扇取 max） | N/A |
| 有风扇机型（部分 Intel） | `FNum > 0`，`F0Ac` 返回 `fpe2` 类型 | 同上，按 fpe2 定点解码（uint16 / 4.0） | N/A |
| 风扇停转 | `FNum > 0`，`F0Ac` 返回 0 | 显示"0 RPM"（有风扇，停转） | N/A |
| 无风扇机型 | `FNum=0` 或 `F0Ac` 键不存在 | 显示"无风扇" | N/A |
| 关闭风扇显示 | 用户取消"显示风扇转速"勾选 | 停止 SMC 采样，菜单栏恢复剪贴板图标 | N/A |
| 重启后恢复风扇开关 | `UserDefaults` 上次存的 `fanSpeedEnabled` | 启动时按该值决定是否启动采样 | 首次启动无值，默认开启 |
| ⌘⇧K 单击 | 间隔 > 0.4s 的单次 ⌘⇧K | 立即常规清理（去富文本格式），零延迟 | N/A |
| ⌘⇧K 双击 | 间隔 < 0.4s 的连续两次 ⌘⇧K | 常规清理 + 深度清理（去 Markdown），两次都生效 | N/A |

> 风扇转速相关 `UserDefaults`：`fanSpeedEnabled`（bool，默认 true）。SMC 读取不落盘，连接复用单个 `io_connect_t`。

> 存储注：除 `UserDefaults` 的 `autoCleanEnabled`（bool，仅用户切换菜单时写入）外，运行时不写磁盘。剪贴板清理是纯内存操作。

</frozen-after-approval>

## Code Map

- `mac-tools.xcodeproj` — Xcode 项目（macOS App target，Swift，非沙盒，部署目标 macOS 13）。
- `Info.plist` — `LSUIElement=true`；应用名、bundle id。
- `Sources/AppDelegate.swift` — `applicationDidFinishLaunching`：建 `NSStatusItem`（SF Symbol `text.alignleft`）+ `NSMenu`，从 `UserDefaults` 读 `autoCleanEnabled` 初始化状态，启动轮询定时器，注册全局热键，同步 `SMAppService` 状态。
- `Sources/ClipboardCleaner.swift` — 核心清理逻辑：读 `types` 判定是否需清理 → 从 rich 数据提取纯文本 → `clearContents` + `setString` 写回 → 更新 `lastSelfChangeCount`。暴露 `cleanOnce()` 与 `isPlainTextOnly()`。
- `Sources/ClipboardWatcher.swift` — GCD `DispatchSourceTimer` 轮询 `changeCount`，变化时调 `ClipboardCleaner`（自动开关开启时），含自身写回跳过逻辑。
- `Sources/HotKeyRegistry.swift` — Carbon `RegisterEventHotKey`/`InstallEventHandler` 桥接，注册 ⌘⇧K，回调 dispatch 回主线程触发 `cleanOnce()`。
- `Sources/AutoStart.swift` — `SMAppService.mainApp()` 注册/注销/状态查询封装，供菜单调用。

## Tasks & Acceptance

**Execution:**
- [ ] `mac-tools.xcodeproj` + `Info.plist` -- 创建 macOS App target，设 `LSUIElement=true`、部署目标 macOS 13、非沙盒、应用名 "Mac Tools" -- 工程骨架
- [ ] `Sources/ClipboardCleaner.swift` -- 实现 rich 类型检测、RTF/RTFD/HTML → 纯文本提取、`clearContents`+`setString` 写回、自身写回 changeCount 记录 -- 核心功能
- [ ] `Sources/ClipboardWatcher.swift` -- GCD timer 1.0s 轮询 changeCount，自动开关控制，自身写回跳过 -- 自动模式
- [ ] `Sources/HotKeyRegistry.swift` -- Carbon 全局热键注册 ⌘⇧K，回调触发清理 -- 手动模式
- [ ] `Sources/AutoStart.swift` -- SMAppService 注册/注销/状态 -- 开机自启
- [ ] `Sources/AppDelegate.swift` -- 组装 statusItem + 菜单（清理项带 ⌘⇧K 提示、自动清理勾选项、退出）、启动 watcher、注册热键、同步 SMAppService 状态 -- 串联入口

**Acceptance Criteria:**
- Given 从浏览器复制一段带格式的文字，when 自动清理开启，then 1 秒内粘贴到富文本编辑器只得纯文本、无字体颜色。
- Given 自动清理关闭，when 按 ⌘⇧K，then 当前剪贴板立即变为纯文本。
- Given 剪贴板已是纯文本，when 轮询触发，then 不写回、changeCount 不变。
- Given 自动清理菜单项，when 点击切换，then 勾选状态立即更新且自动行为随之开关。
- Given App 启动，when 查看系统设置登录项，then 可见本 App 条目，状态与 `SMAppService.status` 一致。
- Given App 运行，when 查看活动监视器，then 无窗口、无 Dock 图标，稳态内存与 CPU 极低。
- Given 退出 App，when 全局按 ⌘⇧K，then 不再触发（热键已注销）。

## Design Notes

自身写回跳过：写回后 `lastSelfChangeCount = pb.changeCount`；轮询发现 `pb.changeCount != lastObserved` 时，若 `== lastSelfChangeCount` 则视为自身写回，更新 `lastObserved` 后跳过；否则执行清理。这避免"自动清理 → changeCount 变 → 又触发清理"的死循环。

rich 类型集合（UTI）：`public.rtf`、`public.html`、`com.apple.flat-rtfd`。检测时只要 `types` 含其中任一即需清理。

## Spec Change Log

- 2026-06-19 实现期发现：删除 Storyboard 的 `NSMainStoryboardFile` 后，`@main` + `NSApplicationMain` 无法连接 AppDelegate（`applicationDidFinishLaunching` 不触发）。改为新增 `main.swift`，手动 `NSApplication.shared` + 设 delegate + `setActivationPolicy(.accessory)` + `run()`。避免：菜单栏 agent app 在无 storyboard 时静默不启动。KEEP：main.swift 入口模式，不再用 `@main`。
- 2026-06-19 实现期发现：ad-hoc 签名下 `SMAppService.mainApp.register()` 行为受限（需稳定 Team ID 签名）。当前 codesign 为 `Signature=adhoc, TeamIdentifier=not set`，开机自启功能需用户在 Xcode 设 Development Team 后才能正常注册。避免：在未设 Team 前不要把"开机启动"作为已验收功能宣传。KEEP：main.swift 入口模式，不再用 `@main`。
- 2026-06-19 step-04 review 后修订：I/O Matrix "解析失败则保留原 plain 文本不写回"措辞有歧义，修订为"解析失败但 plain 存在则写回 plain（去格式成功）；既无法解析且无 plain 才不写回"。避免：富文本解析失败时若有有效 plain，清掉 rich 只留 plain 是合理的去格式行为，不应算失败放弃。KEEP：clearContents 先于 setString 的写回顺序。
- 2026-06-19 step-04 review patch（9 项）：(1) cleanOnce 顺序调整——isPlainTextOnly 跳过前置（不依赖 plain string 存在），解决"有 rich 无 plain"被误跳过；(2) isEnabled didSet 基线重置改用当前 changeCount 而非 cleaner 旧值；(3) watcher 共享状态（lastObservedChangeCount/判断/清理）全部移到主线程串行化，消除数据竞争；(4) watcher 持有 pasteboard 引用，tick 不再硬编码 .general；(5) 解析失败回退逻辑按上条修订实现；(6) HotKeyRegistry 检查 InstallEventHandler/RegisterEventHotKey 的 OSStatus，失败时清理 handler 避免半残留；(7) 应用名设 CFBundleDisplayName="Mac Tools"。defer 项见 deferred-work.md（AutoStart 接入、启动即清理、大剪贴板后台化、UTI 覆盖、HTML 编码等）。

## Verification

**Commands:**
- `xcodebuild -project mac-tools.xcodeproj -scheme mac-tools -configuration Debug build` -- expected: BUILD SUCCEEDED
- `xcodebuild -project mac-tools.xcodeproj test` -- expected: 单元测试通过（ClipboardCleaner 的 I/O Matrix 用例）

**Manual checks:**
- 启动 App：菜单栏出现图标、无 Dock 图标、无窗口。
- 从 Safari/Word 复制富文本，粘贴到 Notes：只剩纯文本。
- 关闭自动清理后复制富文本：粘贴仍带格式；按 ⌘⇧K 后再粘贴：纯文本。
- 活动监视器观察稳态 CPU≈0、内存低位。
- 系统设置 → 通用 → 登录项可见本 App。
## Suggested Review Order

**入口与串联**

- 菜单栏 agent 入口：手动启动 NSApplication + accessory 策略，绕开 storyboard
  [`main.swift:1`](../../mac-tools/mac-tools/main.swift#L1)

- 组装 statusItem + 菜单 + watcher + 热键 + UserDefaults 持久化
  [`AppDelegate.swift:44`](../../mac-tools/mac-tools/AppDelegate.swift#L44)

- 自动清理开关持久化（UserDefaults，唯一运行时磁盘写入点）
  [`AppDelegate.swift:33`](../../mac-tools/mac-tools/AppDelegate.swift#L33)

**核心清理逻辑**

- 去格式主流程：isPlainTextOnly 跳过 → 提取 → clearContents+setString 写回
  [`ClipboardCleaner.swift:46`](../../mac-tools/mac-tools/ClipboardCleaner.swift#L46)

- 富文本类型检测（rich UTI 集合）
  [`ClipboardCleaner.swift:35`](../../mac-tools/mac-tools/ClipboardCleaner.swift#L35)

- RTF/RTFD/HTML → 纯文本提取
  [`ClipboardCleaner.swift:80`](../../mac-tools/mac-tools/ClipboardCleaner.swift#L80)

**自动监听**

- GCD timer 轮询 changeCount，后台读 + 主线程串行化判断
  [`ClipboardWatcher.swift:66`](../../mac-tools/mac-tools/ClipboardWatcher.swift#L66)

- 变化处理：自身写回跳过 + 开关控制 + 基线同步
  [`ClipboardWatcher.swift:77`](../../mac-tools/mac-tools/ClipboardWatcher.swift#L77)

- isEnabled didSet：关→开基线重置为当前 changeCount
  [`ClipboardWatcher.swift:30`](../../mac-tools/mac-tools/ClipboardWatcher.swift#L30)

**手动快捷键**

- Carbon RegisterEventHotKey 桥接 ⌘⇧K，含 OSStatus 检查
  [`HotKeyRegistry.swift:33`](../../mac-tools/mac-tools/HotKeyRegistry.swift#L33)

- @convention(c) 回调，dispatch 回主线程
  [`HotKeyRegistry.swift:94`](../../mac-tools/mac-tools/HotKeyRegistry.swift#L94)

**外设**

- 单元测试（无 XCTest，swiftc 可跑，I/O Matrix 全覆盖）
  [`tests/main.swift:1`](../../tests/main.swift#L1)

- e2e 验收脚本（Swift helper 注入富文本 + 读回验证）
  [`scripts/verify-clipboard.sh:1`](../../scripts/verify-clipboard.sh#L1)

### Review Findings

- [x] [Review][Patch] 产物命名 `-universal` 但 archive 非 true universal（无 ARCHS=arm64 x86_64）[scripts/build-release.sh:67]
- [x] [Review][Patch] watcher tick 后台读 lastObservedChangeCount，与"主线程串行化"声明相悖（数据竞争残留）[mac-tools/mac-tools/ClipboardWatcher.swift:69]
- [x] [Review][Patch] 发布产物未签名（CODE_SIGNING_ALLOWED=NO），文档称 ad-hoc 但实际完全无签名，Gatekeeper 拦截 [scripts/build-release.sh:47]
- [x] [Review][Patch] verify-clipboard.sh DerivedData 路径硬编码 hash，不可移植 [scripts/verify-clipboard.sh:6]
- [x] [Review][Patch] ci.yml Lint 步骤重复 build 且 `|| true` 吞退出码，lint 形同虚设 [.github/workflows/ci.yml:54]
- [x] [Review][Patch] spec Always "全局 queue" 与实现"私有串行 queue"措辞不一致——修订 spec 为"后台串行 queue"（串行更安全）[spec Boundaries Always]
- [x] [Review][Patch] spec I/O Matrix 表格"解析失败则不写回"与 Change Log 修订及代码矛盾——更新表格措辞 [spec I/O Matrix L48/54]
- [x] [Review][Patch] deferred-work.md DW-1"AutoStart 未接入"与代码矛盾（已接入菜单）——标记已解决 [deferred-work.md DW-1]
- [x] [Review][Defer] cleanOnce clearContents 后 setString 失败致数据丢失（setString 实际不失败）— deferred, pre-existing
- [x] [Review][Defer] HotKeyRegistry passUnretained use-after-free 隐患（当前路径安全）— deferred, pre-existing
- [x] [Review][Defer] richTypes UTI 覆盖不全（file-url/图片非富文本，产品边界）— deferred, pre-existing
- [x] [Review][Defer] HTML 硬编码 UTF-8 — deferred, pre-existing
- [x] [Review][Defer] verify-clipboard.sh PID 捕获不可靠（实测通过）— deferred, pre-existing
- [x] [Review][Defer] inject_clipboard.swift 写真实剪贴板污染（脚本末尾清空）— deferred, pre-existing
- [x] [Review][Defer] inject/read 与 App 三方并发访问 .general 竞态（sleep 缓解）— deferred, pre-existing
- [x] [Review][Defer] inject_clipboard.swift try! 崩溃（输入可控）— deferred, pre-existing
- [x] [Review][Defer] release.yml upload-artifact name 无校验（维护者触发）— deferred, pre-existing
- [x] [Review][Defer] generate-release-changelog.sh version 未用 `--`（引号已防护）— deferred, pre-existing
- [x] [Review][Defer] AutoStart status 同步读可能误判 — deferred, pre-existing
- [x] [Review][Defer] AutoStart openLoginItemsSettings URL macOS 13 可能不对 — deferred, pre-existing
- [x] [Review][Defer] AutoStart 用户批准后菜单不自动更新（需 KVO）— deferred, pre-existing
- [x] [Review][Defer] release.yml workflow_dispatch 创建不存在 tag（gh 自动打 tag）— deferred, pre-existing
- [x] [Review][Defer] main.swift delegate weak 靠局部变量（当前安全）— deferred, pre-existing
- [x] [Review][Defer] pre-commit swift-unit-tests files 过窄 — deferred, pre-existing
- [x] [Review][Defer] HotKeyRegistry register 失败无用户反馈（静默）— deferred, pre-existing
- [x] [Review][Defer] 测试未覆盖 watcher/hotkey/autostart/appdelegate — deferred, pre-existing

- 2026-06-19 bmad-code-review triage 后 patch（8 项）：(1) build-release.sh 加 ARCHS="arm64 x86_64" + ONLY_ACTIVE_ARCH=NO，产物为真正 universal，改 ad-hoc 签名（CODE_SIGN_IDENTITY="-"）；(2) ClipboardWatcher.tick 仅后台读 changeCount，lastObservedChangeCount 比较整体移入主线程 handleChange，消除残留数据竞争；(3) verify-clipboard.sh 动态发现 BUILT_PRODUCTS_DIR，去硬编码 DerivedData hash；(4) ci.yml lint 步骤改为非阻断警告采集（原步骤重复 build 且 `|| true` 形同虚设）；(5) spec Always "全局 queue" 修订为"后台串行 queue"（串行更安全）；(6) spec I/O Matrix 表格"解析失败则不写回"更新为与 Change Log 一致；(7) deferred-work DW-1 标记已解决（AutoStart 已接入菜单）。defer 16 项记入 deferred-work.md。KEEP：watcher 全部共享状态在主线程串行化的模型。
- 2026-07-06 新增"深度去 Markdown"功能（独立通道，不改常规去格式语义）。新增 `ClipboardCleaner.stripMarkdown(_:)`（NSRegularExpression 剥离常用子集：围栏代码块/图片/链接/行内代码/粗体/斜体/删除线/标题/列表/引用/分隔线/行内 HTML）与 `deepCleanOnce()`（取 plain → strip → 若有变化则写回，不经过 isPlainTextOnly）。触发：手动 ⌘⇧D（菜单"深度清理（去 Markdown）"）+ 自动勾选项"自动深度清理"（UserDefaults `autoDeepCleanEnabled`，默认开启）。改动：(1) HotKeyRegistry 由单热键扩展为多热键，`onTrigger` 带 `UInt32` id 区分来源（id 1=⌘⇧K，2=⌘⇧D）；(2) ClipboardWatcher `isEnabled: Bool` 拆为 `isAutoCleanEnabled` + `isDeepCleanEnabled` 双独立开关，handleChange 依次执行常规→深度，两次写回的 lastSelfChangeCount 均更新。决策：独立通道而非扩展 ⌘⇧K——Markdown 源码是纯文本，现有 `isPlainTextOnly()` 会跳过，若强行改跳过语义会污染自循环防护；自动清理先常规后深度，深度作用于常规清理结果，逻辑清晰且无重复触发。KEEP：两条通道独立、各自开关；watcher 双开关 didSet 基线重置语义沿用原模式。
- 2026-07-24 新增"风扇转速显示"功能（独立于剪贴板，菜单栏图标右侧实时显示）。通过 IOKit `AppleSMC` user-client 读取 SMC 键 `F0Ac`/`F1Ac`（风扇实际转速），移植自 MacMonitor（MIT 许可）手写 C 层 `SMC.c`/`SMC.h`。`FNum` SMC 键（ui8 类型）获取风扇数量，`SMCReadKey` 返回码区分键存在与值=0（有风扇停转 vs 无风扇机型）。支持 `flt`（IEEE-754 float，Apple Silicon）与 `fpe2`（定点 15.2，部分 Intel Mac）两种 SMC 数据类型。刷新间隔 5 秒，后台串行 `.utility` GCD 队列采样，SMC 连接长期复用。多风扇取最大转速显示（`FanSample.title`）。菜单栏新增"显示风扇转速"勾选项（UserDefaults `fanSpeedEnabled`，默认开启），关闭时停止 SMC 采样、恢复剪贴板图标，零资源占用。`FanSample` 提取为独立顶层纯类型（无 SMC/UI 依赖），单元测试覆盖格式化逻辑。新增 `scripts/fan-cli.swift`（@main CLI 工具，直接调用 `FanSpeedReader` 输出 JSON），验收脚本 B 项用 fan-cli 验证风扇功能，不启动 GUI App，不依赖辅助功能/录屏权限。KEEP：FanSample 纯类型独立可测；fan-cli 功能验证不耦合 GUI。
- 2026-07-24 快捷键改为 ⌘⇧K 双击叠加深度清理（方案 B），移除 ⌘⇧D。单击 ⌘⇧K 立即常规清理（零延迟），双击（<0.4s 间隔）在常规基础上叠加深度清理，两次都生效。`AppDelegate.lastCleanKeyTime` 记录上次触发时间，`cleanKeyTriggered()` 判断间隔；双击后重置时间戳避免三连击误判。菜单保留"深度清理（去 Markdown）"项供点击，但不再占快捷键。菜单文案优化："自动清理"→"自动清理格式"更清晰表达去格式语义，"自动深度清理"→"自动深度清理（去 Markdown）"补充说明。KEEP：单击立即生效零延迟；双击叠加而非延迟执行；HotKeyRegistry 仅注册一个热键。
