//
//  ClipboardWatcher.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit

/// 用 GCD `DispatchSourceTimer` 轮询 `NSPasteboard.general.changeCount`。
/// 自动开关开启时，变化且非自身写回则触发清理。间隔 1.0s，响应足够且最省电。
final class ClipboardWatcher {

    private let cleaner: ClipboardCleaner
    private let interval: TimeInterval
    private let queue: DispatchQueue

    private var timer: DispatchSourceTimer?
    private var lastObservedChangeCount: Int

    /// 自动清理开关。关闭时不触发清理（手动快捷键不受此影响）。
    var isEnabled: Bool = true {
        didSet {
            // 开关从关→开时，重置基线 changeCount，避免把关闭期间的复制一次性清理掉。
            if isEnabled && !oldValue {
                lastObservedChangeCount = cleaner.lastSelfChangeCount
            }
        }
    }

    init(cleaner: ClipboardCleaner,
         interval: TimeInterval = 1.0,
         pasteboard: NSPasteboard = .general) {
        self.cleaner = cleaner
        self.interval = interval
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
        let pb = NSPasteboard.general
        let current = pb.changeCount
        guard current != lastObservedChangeCount else { return }

        // 若变化来自 cleaner 自身写回，跳过并同步基线，避免自循环。
        if current == cleaner.lastSelfChangeCount {
            lastObservedChangeCount = current
            return
        }

        // 有真实外部变化。先同步基线，再按开关决定是否清理。
        lastObservedChangeCount = current

        guard isEnabled else { return }

        // pasteboard 操作必须在主线程。
        DispatchQueue.main.async { [weak self] in
            self?.cleaner.cleanOnce()
        }
    }
}