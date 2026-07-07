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

    // MARK: - 持久化（唯一运行时磁盘写入点）

    /// 自动清理开关的 UserDefaults 键。仅用户切换菜单时写入。
    private let autoCleanKey = "autoCleanEnabled"

    /// 自动深度清理（去 Markdown）开关的 UserDefaults 键。
    private let autoDeepCleanKey = "autoDeepCleanEnabled"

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

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        if UserDefaults.standard.bool(forKey: "mtTestEmit") {
            print("FAN_APP_STARTED: mtTestEmit=on")
        }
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
        button?.image = NSImage(
            systemSymbolName: "fan.and.arrow.left.and.right",
            accessibilityDescription: "Mac Tools"
        )
        button?.imagePosition = .imageLeft
        button?.title = "—"  // 首次采样前占位

        let menu = NSMenu()

        // 手动清理项，右侧标注快捷键 ⌘⇧K。
        let cleanItem = menu.addItem(
            withTitle: "清理剪贴板",
            action: #selector(cleanNow),
            keyEquivalent: ""
        )
        cleanItem.target = self
        cleanItem.keyEquivalentModifierMask = [.command, .shift]
        cleanItem.keyEquivalent = "k"

        // 深度清理（去 Markdown）项，快捷键 ⌘⇧D。
        let deepCleanItem = menu.addItem(
            withTitle: "深度清理（去 Markdown）",
            action: #selector(deepCleanNow),
            keyEquivalent: ""
        )
        deepCleanItem.target = self
        deepCleanItem.keyEquivalentModifierMask = [.command, .shift]
        deepCleanItem.keyEquivalent = "d"

        menu.addItem(.separator())

        // 自动清理勾选项。
        autoCleanMenuItem = menu.addItem(
            withTitle: "自动清理",
            action: #selector(toggleAutoClean),
            keyEquivalent: ""
        )
        autoCleanMenuItem.target = self
        autoCleanMenuItem.state = autoCleanEnabled ? .on : .off

        // 自动深度清理勾选项。
        autoDeepCleanMenuItem = menu.addItem(
            withTitle: "自动深度清理",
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

        menu.addItem(.separator())

        let quitItem = menu.addItem(
            withTitle: "退出",
            action: #selector(NSApp.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]

        statusItem.menu = menu
    }

    // MARK: - 风扇转速

    /// 启动风扇转速监视器，回调更新菜单栏 button 标题（图标右侧）。
    private func setupFanWatcher() {
        fanWatcher.onUpdate = { [weak self] sample in
            guard let self else { return }
            let title: String
            if sample.rpms.isEmpty {
                title = "无风扇"
            } else if sample.rpms.count == 1 {
                title = "\(sample.rpms[0]) RPM"
            } else {
                // 多风扇机型，逐台列出。
                let parts = sample.rpms.enumerated().map { "\($0 + 1): \($1)" }
                title = parts.joined(separator: "  ") + " RPM"
            }
            self.statusItem.button?.title = title
            if UserDefaults.standard.bool(forKey: "mtTestEmit") {
                // 打印最终渲染到菜单栏的标题，供验收脚本端到端核对。
                print("FAN_TITLE: \(title)")
            }
        }
        fanWatcher.start()
    }

    // MARK: - 热键

    private func setupHotKey() {
        hotKey.onTrigger = { [weak self] id in
            switch id {
            case 1:
                self?.cleanNow()
            case 2:
                self?.deepCleanNow()
            default:
                break
            }
        }
        // id 1 = ⌘⇧K（常规清理），id 2 = ⌘⇧D（深度清理）。
        hotKey.register(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey), id: 1)
        hotKey.register(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(cmdKey | shiftKey), id: 2)
    }

    // MARK: - 动作

    /// 手动触发一次清理（菜单点击或 ⌘⇧K）。无论自动开关状态都执行。
    @objc private func cleanNow() {
        cleaner.cleanOnce()
    }

    /// 手动触发一次深度去 Markdown 清理（菜单点击或 ⌘⇧D）。无论自动开关状态都执行。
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