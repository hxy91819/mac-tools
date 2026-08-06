//
//  HotKeyRegistry.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit
import Carbon

/// 全局热键注册器：用 Carbon `RegisterEventHotKey` 注册多个全局热键，零第三方依赖。
///
/// `NSEvent.addGlobalMonitorForEvents` 不可消费事件且触发输入监控 TCC，故不采用。
/// Carbon 路径不触发任何 TCC 弹窗。
final class HotKeyRegistry {

    /// 按下热键时触发（已在主线程派发），参数为注册时传入的 `id`，用于区分来源。
    var onTrigger: ((UInt32) -> Void)?

    /// 已注册热键引用，按 id 索引；支持多热键并存。
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?

    /// 四字符码签名，标识本 App 注册的热键。
    private let signature: OSType = {
        var result: UInt32 = 0
        for c in "mtk1".unicodeScalars { result = (result << 8) | c.value }
        return result
    }()

    /// 注册一个全局热键。重复注册同一 id 安全（已注册则跳过）。
    /// - Parameters:
    ///   - keyCode: 虚拟键码（如 `kVK_ANSI_K`）。
    ///   - modifiers: 修饰键位掩码（如 `cmdKey | shiftKey`）。
    ///   - id: 热键标识，回调时回传给 `onTrigger` 以区分来源。
    /// - Returns: `true` 注册成功或已注册；`false` 安装 handler 或注册热键失败。
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) -> Bool {
        // 已注册同一 id：跳过。
        if hotKeyRefs[id] != nil { return true }

        // 1. 首次注册时安装键盘热键事件处理器。
        if eventHandler == nil {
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
        }

        // 2. 注册指定热键。
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard regStatus == noErr, let ref = ref else {
            // 若为首个热键且注册失败，移除已安装的 handler，避免半残留状态。
            if hotKeyRefs.isEmpty, let handler = eventHandler {
                RemoveEventHandler(handler)
                eventHandler = nil
            }
            return false
        }
        hotKeyRefs[id] = ref
        return true
    }

    /// 注销全部热键与事件处理器。App 退出时调用。
    func unregister() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }
}

// MARK: - Carbon C 回调

/// Carbon 事件处理器要求 C 调用约定。`@convention(c)` 只能用于类型（闭包），
/// 故定义为闭包常量。通过 `userData` 取回 `HotKeyRegistry` 实例，
/// 从事件参数取出 `EventHotKeyID.id`，派发到主线程触发 `onTrigger(id)`。
private let hotKeyEventHandlerCallback: @convention(c) (
    EventHandlerCallRef?,
    EventRef?,
    UnsafeMutableRawPointer?
) -> OSStatus = { nextHandler, event, userData in
    guard let event = event, let userData = userData else { return noErr }

    guard GetEventClass(event) == OSType(kEventClassKeyboard) else { return noErr }
    guard GetEventKind(event) == UInt32(kEventHotKeyPressed) else { return noErr }

    // 取出热键 id，区分来源。
    var hotKeyID = EventHotKeyID()
    let paramStatus = GetEventParameter(
        event,
        OSType(kEventParamDirectObject),
        OSType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard paramStatus == noErr else { return noErr }

    let registry = Unmanaged<HotKeyRegistry>.fromOpaque(userData).takeUnretainedValue()
    let id = hotKeyID.id
    DispatchQueue.main.async {
        registry.onTrigger?(id)
    }
    return noErr
}
