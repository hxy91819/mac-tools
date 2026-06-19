# Deferred Work

来自 quick-dev step-04 review 的 defer 类发现（非本故事引入的 pre-existing 或低优先级问题，留待后续专注处理）。

## 功能缺口

### DW-1: AutoStart 未接入菜单，开机自启不可达
- **来源**: 盲#5、边#8、审#1
- **现状**: `AutoStart.swift` 实现完整（SMAppService.mainApp），但 AppDelegate 只持有实例无调用，菜单无"开机启动"勾选项。
- **阻碍**: ad-hoc 签名下 `SMAppService.register()` 需稳定 Team ID；用户需先在 Xcode 设 Development Team。
- **建议**: 设好 Team 后，菜单加"开机启动"勾选项，启动时同步 `autoStart.isEnabled`，切换调 enable/disable。首次 requiresApproval 引导打开系统设置。

### DW-2: 启动瞬间已有富文本不被清理
- **来源**: 边#4
- **现状**: cleaner 与 watcher 初始化时基线 = 当前 changeCount，启动时已存在的富文本被视为"已知状态"不清理。
- **判定**: 设计选择（Get Plain Text 类工具通常只处理启动后的新复制）。若期望启动即清理当前富文本，需在 `applicationDidFinishLaunching` 末尾主动调一次 `cleaner.cleanOnce()`。
- **建议**: 交用户决定是否要此行为。

## 性能

### DW-3: MB 级富文本主线程阻塞
- **来源**: 边#2
- **现状**: `extractPlainText`（NSAttributedString 解析 RTF/HTML）在 `DispatchQueue.main.async` 内执行，大剪贴板会卡主线程。
- **建议**: 把只读的 `extractPlainText` 重活移到后台 queue，仅 `clearContents/setString` 写回留主线程。

## 健壮性

### DW-4: richTypes UTI 覆盖不全
- **来源**: 边#11
- **现状**: `richTypes` = public.rtf / public.html / com.apple.flat-rtfd。遗漏 dyn.* 动态 UTI、老式 styled TEXT/styl、com.apple.traditional-mac-plain-text 等。
- **建议**: 改用"types 含 public.utf8-plain-text 之外任何非纯文本 UTI"的差集判定，或扩展集合。

### DW-5: HTML 硬编码 UTF-8
- **来源**: 盲#7
- **现状**: HTML 解析强制 `.characterEncoding: utf8`，非 UTF-8 HTML 会乱码，回退 plain 兜底。
- **建议**: 从 HTML meta 或 pasteboard 推断编码。

### DW-6: delegate weak 引用靠 main.swift 局部变量维持
- **来源**: 盲#10
- **现状**: `NSApplication.delegate` 为 weak，`let delegate = AppDelegate()` 是唯一强引用，靠 `app.run()` 阻塞维持。当前能工作，重构隐患。
- **建议**: 用 NSApplication 子类强持 delegate，或存为静态属性。

### DW-7: SMAppService status 同步读可能误判
- **来源**: 盲#11
- **现状**: `register()` 后立即同步读 `service.status`，可能处于过渡态误报失败。
- **建议**: 实测 SMAppService 在 register 返回后 status 是否同步；必要时改 KVO 异步。

### DW-8: openLoginItemsSettings URL 在 macOS 13 可能不正确
- **来源**: 审#10
- **现状**: `x-apple.systempreferences:com.apple.LoginItems-Settings.extension` 在 macOS 14+ 有效，13 上行为不一致。
- **建议**: 按系统版本分支 URL（依赖 DW-1 接入后才有意义）。

### DW-9: RTF 优先于 HTML，文本不一致时取 RTF
- **来源**: 盲#12
- **现状**: extractPlainText 顺序 RTF→RTFD→HTML，首个成功即返回。
- **判定**: 设计选择，常见来源文本一致。非 bug。