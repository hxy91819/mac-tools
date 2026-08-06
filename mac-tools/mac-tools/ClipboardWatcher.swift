//
//  ClipboardWatcher.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit

/// 用 GCD `DispatchSourceTimer` 轮询 `NSPasteboard` 的 `changeCount`。
/// 自动开关开启时，变化且非自身写回则触发清理。间隔 1.0s，响应足够且最省电。
///
/// 线程模型：timer 在后台 queue 触发，仅做轻量的 changeCount 读取与比较；
/// 基线更新与清理决策都在主线程执行，避免与 cleaner 的主线程写回及菜单切换产生数据竞争。
final class ClipboardWatcher {

    private let cleaner: ClipboardCleaner
    private let interval: TimeInterval
    private let queue: DispatchQueue
    private let pasteboard: NSPasteboard

    private var timer: DispatchSourceTimer?

    /// 共享可变状态，只在主线程访问：
    /// - 由 tick 经 `DispatchQueue.main.async` 更新
    /// - 由菜单切换（主线程）经 `isAutoCleanEnabled`/`isDeepCleanEnabled` 的 didSet 更新
    private var lastObservedChangeCount: Int

    /// 常规自动清理开关（富类型→纯文本）。关闭时不触发常规清理（手动快捷键不受此影响）。
    var isAutoCleanEnabled: Bool = true {
        didSet {
            // 开关从关→开时，重置基线为**当前** changeCount（而非 cleaner 的旧 lastSelfChangeCount），
            // 避免把关闭期间的复制一次性清理掉。
            if isAutoCleanEnabled && !oldValue {
                lastObservedChangeCount = pasteboard.changeCount
            }
        }
    }

    /// 深度自动清理开关（去 Markdown）。关闭时不触发深度清理。
    /// 与 `isAutoCleanEnabled` 独立，可单独或同时开启。
    var isDeepCleanEnabled: Bool = true {
        didSet {
            if isDeepCleanEnabled && !oldValue {
                lastObservedChangeCount = pasteboard.changeCount
            }
        }
    }

    init(cleaner: ClipboardCleaner,
         interval: TimeInterval = 1.0,
         pasteboard: NSPasteboard = .general) {
        self.cleaner = cleaner
        self.interval = interval
        self.pasteboard = pasteboard
        self.queue = DispatchQueue(label: "com.mason.mac-tools.clipboard-watcher")
        self.lastObservedChangeCount = pasteboard.changeCount
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in
            self?.tick()
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        // 后台线程：仅读 changeCount（轻量且线程安全），把全部判断+基线更新派发到主线程串行化，
        // 消除 lastObservedChangeCount / isEnabled 的跨线程数据竞争。
        let current = pasteboard.changeCount
        DispatchQueue.main.async { [weak self] in
            self?.handleChange(current: current)
        }
    }

    /// 主线程执行：判断变化来源，更新基线，按开关触发清理。
    /// 全部共享状态访问（lastObservedChangeCount / cleaner.lastSelfChangeCount / isEnabled）在此串行化。
    private func handleChange(current: Int) {
        guard current != lastObservedChangeCount else { return }

        // 若变化来自 cleaner 自身写回，跳过并同步基线，避免自循环。
        if current == cleaner.lastSelfChangeCount {
            lastObservedChangeCount = current
            return
        }

        // 有真实外部变化。先同步基线，再按开关决定是否清理。
        lastObservedChangeCount = current

        // 常规清理（富类型→纯文本）与深度清理（去 Markdown）独立开关、依次执行。
        // 深度作用于常规清理后的剪贴板；两次写回的 lastSelfChangeCount 均更新，
        // 下一轮 tick 整体被识别为自循环跳过。
        if isAutoCleanEnabled {
            cleaner.cleanOnce()
        }
        if isDeepCleanEnabled {
            cleaner.deepCleanOnce()
        }
    }
}
