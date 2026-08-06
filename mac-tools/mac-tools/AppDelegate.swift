//
//  AppDelegate.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit
import Carbon

// 菜单栏常驻 App：不用 Storyboard/`@main`，手动启动 NSApplication 并设 delegate。
// 删除 NSMainStoryboardFile 后，`@main` 的 NSApplicationMain 无法连接 delegate，
// 故改为显式 main.swift 驱动（见 main.swift）。
final class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - 依赖

    private let cleaner = ClipboardCleaner()
    private lazy var watcher = ClipboardWatcher(cleaner: cleaner)
    private let hotKey = HotKeyRegistry()
    private let autoStart = AutoStart()

    // MARK: - 风扇转速

    private let fanWatcher = FanSpeedWatcher()

    // MARK: - UI

    private var statusItem: NSStatusItem!
    private var autoCleanMenuItem: NSMenuItem!
    private var autoDeepCleanMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!
    private var fanSpeedMenuItem: NSMenuItem!

    // MARK: - 持久化（唯一运行时磁盘写入点）

    /// 自动清理开关的 UserDefaults 键。仅用户切换菜单时写入。
    private let autoCleanKey = "autoCleanEnabled"

    /// 自动深度清理（去 Markdown）开关的 UserDefaults 键。
    private let autoDeepCleanKey = "autoDeepCleanEnabled"

    /// 风扇转速显示开关的 UserDefaults 键。
    private let fanSpeedKey = "fanSpeedEnabled"

    /// 自动清理是否开启。setter 同步持久化并更新菜单勾选与 watcher。
    private var autoCleanEnabled: Bool {
        get { UserDefaults.standard.object(forKey: autoCleanKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: autoCleanKey)
            autoCleanMenuItem.state = newValue ? .on : .off
            watcher.isAutoCleanEnabled = newValue
        }
    }

    /// 自动深度清理是否开启。setter 同步持久化并更新菜单勾选与 watcher。
    private var autoDeepCleanEnabled: Bool {
        get { UserDefaults.standard.object(forKey: autoDeepCleanKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: autoDeepCleanKey)
            autoDeepCleanMenuItem.state = newValue ? .on : .off
            watcher.isDeepCleanEnabled = newValue
        }
    }

    /// 风扇转速显示是否开启。关闭时停止采样并恢复剪贴板图标，零资源占用。
    private var fanSpeedEnabled: Bool {
        get { UserDefaults.standard.object(forKey: fanSpeedKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: fanSpeedKey)
            fanSpeedMenuItem.state = newValue ? .on : .off
            if newValue {
                fanWatcher.start()
                statusItem.button?.image = fanStatusImage()
            } else {
                fanWatcher.stop()
                statusItem.button?.title = ""
                statusItem.button?.image = NSImage(
                    systemSymbolName: "text.alignleft",
                    accessibilityDescription: "Mac Tools"
                )
            }
        }
    }

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        setupStatusItem()
        setupHotKey()
        setupFanWatcher()
        watcher.isAutoCleanEnabled = autoCleanEnabled
        watcher.isDeepCleanEnabled = autoDeepCleanEnabled
        watcher.start()
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        watcher.stop()
        hotKey.unregister()
        fanWatcher.stop()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - 菜单栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let button = statusItem.button
        if fanSpeedEnabled {
            button?.image = fanStatusImage()
            button?.imagePosition = .imageLeft
            button?.title = "—"  // 首次采样前占位
        } else {
            button?.image = NSImage(
                systemSymbolName: "text.alignleft",
                accessibilityDescription: "Mac Tools"
            )
        }

        let menu = NSMenu()

        // 手动清理项，右侧标注快捷键 ⌘⇧K（单击常规，双击叠加深度）。
        let cleanItem = menu.addItem(
            withTitle: "清理剪贴板",
            action: #selector(cleanNow),
            keyEquivalent: ""
        )
        cleanItem.target = self
        cleanItem.keyEquivalentModifierMask = [.command, .shift]
        cleanItem.keyEquivalent = "k"

        // 深度清理（去 Markdown）项：菜单点击触发，无快捷键（双击 ⌘⇧K 可替代）。
        let deepCleanItem = menu.addItem(
            withTitle: "深度清理（去 Markdown）",
            action: #selector(deepCleanNow),
            keyEquivalent: ""
        )
        deepCleanItem.target = self

        menu.addItem(.separator())

        // 自动清理格式勾选项。
        autoCleanMenuItem = menu.addItem(
            withTitle: "自动清理格式",
            action: #selector(toggleAutoClean),
            keyEquivalent: ""
        )
        autoCleanMenuItem.target = self
        autoCleanMenuItem.state = autoCleanEnabled ? .on : .off

        // 自动深度清理勾选项。
        autoDeepCleanMenuItem = menu.addItem(
            withTitle: "自动深度清理（去 Markdown）",
            action: #selector(toggleAutoDeepClean),
            keyEquivalent: ""
        )
        autoDeepCleanMenuItem.target = self
        autoDeepCleanMenuItem.state = autoDeepCleanEnabled ? .on : .off

        // 开机启动勾选项。需代码签名（Development Team），否则注册失败。
        launchAtLoginMenuItem = menu.addItem(
            withTitle: "开机启动",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginMenuItem.target = self
        launchAtLoginMenuItem.state = autoStart.isEnabled ? .on : .off

        // 风扇转速显示勾选项。关闭时停止 SMC 采样，零资源占用。
        fanSpeedMenuItem = menu.addItem(
            withTitle: "显示风扇转速",
            action: #selector(toggleFanSpeed),
            keyEquivalent: ""
        )
        fanSpeedMenuItem.target = self
        fanSpeedMenuItem.state = fanSpeedEnabled ? .on : .off

        menu.addItem(.separator())

        let quitItem = menu.addItem(
            withTitle: "退出",
            action: #selector(NSApp.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]

        statusItem.menu = menu
    }

    private func fanStatusImage() -> NSImage? {
        NSImage(
            systemSymbolName: "fan",
            accessibilityDescription: "Mac Tools"
        ) ?? NSImage(
            systemSymbolName: "text.alignleft",
            accessibilityDescription: "Mac Tools"
        )
    }

    // MARK: - 风扇转速

    /// 启动风扇转速监视器，回调更新菜单栏 button 标题（图标右侧）。
    /// 仅在 `fanSpeedEnabled` 时启动；关闭时不读 SMC，零资源占用。
    private func setupFanWatcher() {
        guard fanSpeedEnabled else { return }
        fanWatcher.onUpdate = { [weak self] sample in
            self?.statusItem.button?.title = sample.title
        }
        fanWatcher.start()
    }

    // MARK: - 热键

    /// 上次 ⌘⇧K 触发时间，用于双击检测。两次间隔 < 0.4s 视为双击，叠加深度清理。
    private var lastCleanKeyTime: Date = .distantPast

    private func setupHotKey() {
        hotKey.onTrigger = { [weak self] id in
            switch id {
            case 1:
                self?.cleanKeyTriggered()
            default:
                break
            }
        }
        // id 1 = ⌘⇧K。单击常规清理，双击（<0.4s）叠加深度清理。⌘⇧D 已移除。
        hotKey.register(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey), id: 1)
    }

    // MARK: - 动作

    /// ⌘⇧K 触发逻辑（方案 B）：
    /// - 单击：立即执行常规清理（零延迟）。
    /// - 双击（<0.4s）：在常规清理基础上叠加深度清理（去 Markdown）。
    ///   双击时先 cleanOnce 再 deepCleanOnce，两次都生效，行为可预测。
    @objc private func cleanKeyTriggered() {
        let now = Date()
        let isDouble = now.timeIntervalSince(lastCleanKeyTime) < 0.4
        lastCleanKeyTime = now

        cleaner.cleanOnce()
        if isDouble {
            cleaner.deepCleanOnce()
        }
    }

    /// 菜单点击：手动触发常规清理（与 ⌘⇧K 单击等价）。
    @objc private func cleanNow() {
        cleaner.cleanOnce()
    }

    /// 菜单点击：手动触发深度去 Markdown 清理。
    @objc private func deepCleanNow() {
        cleaner.deepCleanOnce()
    }

    /// 切换自动清理开关。
    @objc private func toggleAutoClean() {
        autoCleanEnabled.toggle()
    }

    /// 切换自动深度清理开关。
    @objc private func toggleAutoDeepClean() {
        autoDeepCleanEnabled.toggle()
    }

    /// 切换风扇转速显示开关。关闭时停止 SMC 采样，零资源占用。
    @objc private func toggleFanSpeed() {
        fanSpeedEnabled.toggle()
    }

    /// 切换开机启动。注册/注销 SMAppService login item。
    /// 首次注册若需用户批准，AutoStart 会打开系统设置引导。
    @objc private func toggleLaunchAtLogin() {
        do {
            if autoStart.isEnabled {
                try autoStart.disable()
            } else {
                _ = try autoStart.enable()
            }
        } catch {
            // 注册/注销失败（如未设 Development Team）：保持原状态，刷新勾选。
        }
        launchAtLoginMenuItem.state = autoStart.isEnabled ? .on : .off
    }
}
