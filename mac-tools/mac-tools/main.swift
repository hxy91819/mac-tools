//
//  main.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//
//  菜单栏常驻 App 入口：手动启动 NSApplication，设 delegate，激活（成为前台 app 以注册热键），
//  再 run。不依赖 Storyboard（已删 NSMainStoryboardFile）。
//

import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// 菜单栏 agent 仍需激活以接收事件（含 Carbon 热键）；LSUIElement 保证无 Dock/窗口。
app.setActivationPolicy(.accessory)
app.run()
