// 注入富文本到剪贴板的辅助工具，供验收脚本调用。
// 用法: inject_clipboard.swift <rtf|html|plain> <内容>
import AppKit

enum Mode: String { case rtf, html, plain }

let args = CommandLine.arguments
guard args.count >= 3, let mode = Mode(rawValue: args[1]) else {
    FileHandle.standardError.write("usage: inject_clipboard <rtf|html|plain> <content>\n".data(using: .utf8)!)
    exit(2)
}
let content = args[2]

let pb = NSPasteboard.general
pb.clearContents()

switch mode {
case .plain:
    pb.setString(content, forType: .string)
case .rtf:
    // 构造带字体/颜色的 RTF 数据
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.boldSystemFont(ofSize: 18),
        .foregroundColor: NSColor.red,
    ]
    let attrStr = NSAttributedString(string: content, attributes: attrs)
    let rtfData = try! attrStr.data(from: NSRange(location: 0, length: attrStr.length),
                                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    // 同时写 plain + rtf，模拟富文本来源
    pb.setString(content, forType: .string)
    pb.setData(rtfData, forType: .init("public.rtf"))
case .html:
    let htmlData = content.data(using: .utf8)!
    // 写 plain（去标签后的文本）+ html
    let plain = (try? NSAttributedString(
        data: htmlData,
        options: [.documentType: NSAttributedString.DocumentType.html,
                  .characterEncoding: String.Encoding.utf8.rawValue],
        documentAttributes: nil))?.string ?? content
    pb.setString(plain, forType: .string)
    pb.setData(htmlData, forType: .init("public.html"))
}

// 报告写入的 types
print(pb.types?.map { $0.rawValue }.joined(separator: ", ") ?? "")
