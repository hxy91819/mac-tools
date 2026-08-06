//
//  AutoStart.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit
import ServiceManagement

/// 开机自启动封装：用 `SMAppService.mainApp`（macOS 13+）注册主 App 为登录项。
///
/// 非沙盒 App 可用；首次注册可能返回 `.requiresApproval`，需引导用户去系统设置手动批准
/// （macOS 安全设计，无法静默完成）。
final class AutoStart {

    private var service: SMAppService { .mainApp }

    /// 当前是否已启用为登录项。
    var isEnabled: Bool {
        service.status == .enabled
    }

    /// 注册为登录项。
    /// - Returns: `true` 已启用；`false` 需用户在系统设置中批准（`requiresApproval`）。
    /// - Throws: `SMAppService` 注册失败时抛出。
    @discardableResult
    func enable() throws -> Bool {
        switch service.status {
        case .enabled:
            return true
        case .requiresApproval:
            openLoginItemsSettings()
            return false
        default:
            try service.register()
            if service.status == .requiresApproval {
                openLoginItemsSettings()
                return false
            }
            return service.status == .enabled
        }
    }

    /// 注销登录项。
    func disable() throws {
        try service.unregister()
    }

    /// 打开系统设置 → 通用 → 登录项，引导用户批准。
    private func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
