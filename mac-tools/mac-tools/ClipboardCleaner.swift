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

    /// 对当前 pasteboard 执行一次深度去 Markdown 清理。
    /// 不依赖 `isPlainTextOnly()`：Markdown 源码通常是纯文本（无 rich 类型），
    /// 会被常规 `cleanOnce` 跳过，故深度清理走独立路径。
    /// - Returns: `true` 表示已剥离 Markdown 标签并写回；`false` 表示跳过（空 / 无 Markdown 标签 / 写回失败）。
    @discardableResult
    func deepCleanOnce() -> Bool {
        let plain = pasteboard.string(forType: .string) ?? ""
        guard !plain.isEmpty else { return false }

        let stripped = Self.stripMarkdown(plain)
        // 无 Markdown 标签或剥离后为空：不写回，避免无谓改变 changeCount。
        guard !stripped.isEmpty, stripped != plain else { return false }

        pasteboard.clearContents()
        let didWrite = pasteboard.setString(stripped, forType: .string)
        guard didWrite else { return false }

        lastSelfChangeCount = pasteboard.changeCount
        return true
    }

    /// 剥离常用 Markdown 标签，保留文本内容。
    ///
    /// 覆盖常用子集：围栏代码块、图片、链接、行内代码、粗体/斜体/删除线、
    /// 标题/列表/引用前导、分隔线、行内 HTML 标签。不做完整 CommonMark（表格、脚注等留待后续）。
    /// 处理顺序敏感：图片先于链接（共享 `[]()` 语法），粗体先于斜体（`**` 会被 `*` 误吞）。
    static func stripMarkdown(_ s: String) -> String {
        var result = s

        // (pattern, template, options) 三元组，按顺序应用。
        let rules: [(String, String, NSRegularExpression.Options)] = [
            // 1. 围栏代码块：去掉 ``` 围栏行，保留内部文本（多行匹配，跨行）。
            (#"```[^\n]*\n(.*?)```"#, "$1", [.dotMatchesLineSeparators]),
            // 2. 图片：![alt](url) → 整段删除。
            (#"!\[([^\]]*)\]\([^)]*\)"#, "", []),
            // 3. 链接：[text](url) → 保留 text。
            (#"\[([^\]]*)\]\([^)]*\)"#, "$1", []),
            // 4. 行内代码：`code` → 保留 code。
            (#"`([^`]+)`"#, "$1", []),
            // 5. 粗体：**text** / __text__ → 保留 text。
            //    __ 要求两侧为单词边界，避免 snake_case（foo_bar_baz）被误删下划线。
            (#"\*\*([^*]+)\*\*"#, "$1", []),
            (#"(?<=\s|^|[\(\[\"'，。、])__([^_]+)__(?=\s|$|[\)\]\"'，。、])"#, "$1", []),
            // 6. 斜体：*text* / _text_ → 保留 text。
            //    _ 要求左侧为空白/行首、右侧为空白/行尾，避免 intra-word underscore 误删。
            (#"(?<=\s|^)\*([^*]+)\*(?=\s|$)"#, "$1", []),
            (#"(?<=\s|^)_([^_]+)_(?=\s|$)"#, "$1", []),
            // 7. 删除线：~~text~~ → 保留 text。
            (#"~~([^~]+)~~"#, "$1", []),
            // 8. 标题前导：# ~ ###### 后跟空白 → 去掉。
            (#"^#{1,6}\s+"#, "", [.anchorsMatchLines]),
            // 9. 无序列表前导：- / * / + 后跟空白 → 去掉。
            (#"^[-*+]\s+"#, "", [.anchorsMatchLines]),
            // 10. 有序列表前导：数字. 后跟空白 → 去掉。
            (#"^\d+\.\s+"#, "", [.anchorsMatchLines]),
            // 11. 引用前导：> 后可选空白 → 去掉。
            (#"^>\s*"#, "", [.anchorsMatchLines]),
            // 12. 分隔线：--- / *** / ___ 独占一行 → 整行删除（含换行）。
            (#"^(---|\*\*\*|___)\s*$\n?"#, "", [.anchorsMatchLines]),
            // 13. 行内 HTML 标签：仅匹配合法标签（<tag ...> 或 </tag>），保留内容。
            //    避免误删 `if x < y` 等普通文本中的尖括号。
            (#"</?[a-zA-Z][a-zA-Z0-9]*[^>]*>"#, "", []),
        ]

        for (pattern, template, options) in rules {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { continue }
            let range = NSRange(location: 0, length: result.utf16.count)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
        }
        return result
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
