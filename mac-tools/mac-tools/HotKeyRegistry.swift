//
//  HotKeyRegistry.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit
import Carbon

/// 全局热键注册器：用 Carbon `RegisterEventHotKey` 注册 ⌘⇧K，零第三方依赖。
///
/// `NSEvent.addGlobalMonitorForEvents` 不可消费事件且触发输入监控 TCC，故不采用。
/// Carbon 路径不触发任何 TCC 弹窗。
final class HotKeyRegistry {

    /// 按下热键时触发（已在主线程派发）。
    var onTrigger: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    /// 四字符码签名，标识本 App 注册的热键。
    private let signature: OSType = {
        var result: UInt32 = 0
        for c in "mtk1".unicodeScalars { result = (result << 8) | c.value }
        return result
    }()

    /// 注册全局热键 ⌘⇧K。重复调用安全（已注册则跳过）。
    /// - Returns: `true` 注册成功；`false` 安装 handler 或注册热键失败（如热键已被其他 app 占用）。
    @discardableResult
    func register() -> Bool {
        guard hotKeyRef == nil else { return true }

        // 1. 安装键盘热键事件处理器。
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventHandlerCallback,
            1,
            &eventSpec,
            selfPtr,
            &eventHandler
        )
        guard installStatus == noErr else {
            eventHandler = nil
            return false
        }

        // 2. 注册 ⌘⇧K。kVK_ANSI_K = 40。
        let hotKeyID = EventHotKeyID(signature: signature, id: 1)
        let regStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_K),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard regStatus == noErr else {
            // 热键注册失败：移除已安装的 handler，避免半残留状态。
            if let handler = eventHandler {
                RemoveEventHandler(handler)
                eventHandler = nil
            }
            hotKeyRef = nil
            return false
        }
        return true
    }

    /// 注销热键与事件处理器。App 退出时调用。
    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }
}

// MARK: - Carbon C 回调

/// Carbon 事件处理器要求 C 调用约定。`@convention(c)` 只能用于类型（闭包），
/// 故定义为闭包常量。通过 `userData` 取回 `HotKeyRegistry` 实例，派发到主线程触发 `onTrigger`。
private let hotKeyEventHandlerCallback: @convention(c) (
    EventHandlerCallRef?,
    EventRef?,
    UnsafeMutableRawPointer?
) -> OSStatus = { nextHandler, event, userData in
    guard let event = event, let userData = userData else { return noErr }

    // GetEventClass / GetEventKind 在 Swift 中为返回值形式（非 out 参数）。
    guard GetEventClass(event) == OSType(kEventClassKeyboard) else { return noErr }
    guard GetEventKind(event) == UInt32(kEventHotKeyPressed) else { return noErr }

    let registry = Unmanaged<HotKeyRegistry>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        registry.onTrigger?()
    }
    return noErr
}