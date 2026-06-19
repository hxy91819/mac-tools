//
//  ClipboardCleaner.swift
//  mac-tools
//
//  Created by Mason Huang on 2026/6/19.
//

import AppKit

/// 剪贴板纯文本清理器：检测富文本类型，提取纯文本，写回单一 `public.utf8-plain-text` 类型。
///
/// 运行时不落盘：所有操作都在 `NSPasteboard`（系统共享内存服务）上完成。
final class ClipboardCleaner {

    /// 需要清理的富文本 UTI 集合。只要 pasteboard 的 types 含其中任一，即视为需要去格式。
    static let richTypes: [NSPasteboard.PasteboardType] = [
        .init("public.rtf"),
        .init("public.html"),
        .init("com.apple.flat-rtfd"),
    ]

    private let pasteboard: NSPasteboard

    /// 最近一次由本工具写回所产生的 changeCount。
    /// 轮询方据此跳过自身写回，避免"清理 → changeCount 变 → 再清理"的自循环。
    private(set) var lastSelfChangeCount: Int = 0

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        // 初始化时对齐当前 changeCount，避免启动瞬间误判。
        self.lastSelfChangeCount = pasteboard.changeCount
    }

    /// 当前 pasteboard 是否仅含纯文本、无富文本类型。若是则无需清理。
    func isPlainTextOnly() -> Bool {
        let types = pasteboard.types ?? []
        for rich in Self.richTypes where types.contains(rich) {
            return false
        }
        return true
    }

    /// 对当前 pasteboard 执行一次去格式清理。
    /// - Returns: `true` 表示已清理并写回；`false` 表示跳过（已是纯文本 / 空剪贴板 / 无可提取内容）。
    @discardableResult
    func cleanOnce() -> Bool {
        // 已是纯文本（无 rich 类型）：跳过，不写回、不改变 changeCount。
        // 注意：此判定只看 types 是否含 rich 类型，不依赖 plain string 是否存在，
        // 故"有 rich 无 plain"的富文本不会被误判跳过。
        guard !isPlainTextOnly() else {
            return false
        }

        // 提取纯文本：优先从富文本数据解析。
        // NSAttributedString(html:/rtf:) 对损坏数据不返回 nil 而是空串或乱码，
        // 故解析结果为空时回退到 pasteboard 已有的 plain string。
        // 若富文本解析全部失败且无 plain string，则无可写内容，不写回（保留原状）。
        var plain = extractPlainText() ?? ""
        if plain.isEmpty {
            plain = pasteboard.string(forType: .string) ?? ""
        }
        if plain.isEmpty {
            // 有富类型但既无法解析也无 plain：放弃清理，不改变剪贴板。
            return false
        }

        // 写回：先清空所有类型，再只写 public.utf8-plain-text。
        // setString 对普通字符串几乎不失败；若失败则不更新 lastSelfChangeCount，
        // watcher 会在下一轮重试（此时剪贴板已被 clearContents 清空，重试会因无可提取内容而跳过）。
        pasteboard.clearContents()
        let didWrite = pasteboard.setString(plain, forType: .string)
        guard didWrite else { return false }

        // 记录自身写回的 changeCount，供轮询方跳过本次变化。
        lastSelfChangeCount = pasteboard.changeCount
        return true
    }

    /// 从富文本数据（RTF / RTFD / HTML）中提取纯文本。
    private func extractPlainText() -> String? {
        // RTF
        if let rtfData = pasteboard.data(forType: .init("public.rtf")) {
            if let attrStr = try? NSAttributedString(
                data: rtfData,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            ) {
                return attrStr.string
            }
        }
        // RTFD（带附件的扁平化形式）
        if let rtfdData = pasteboard.data(forType: .init("com.apple.flat-rtfd")) {
            if let attrStr = try? NSAttributedString(
                data: rtfdData,
                options: [.documentType: NSAttributedString.DocumentType.rtfd],
                documentAttributes: nil
            ) {
                return attrStr.string
            }
        }
        // HTML
        if let htmlData = pasteboard.data(forType: .init("public.html")) {
            if let attrStr = try? NSAttributedString(
                data: htmlData,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue,
                ],
                documentAttributes: nil
            ) {
                return attrStr.string
            }
        }
        return nil
    }
}