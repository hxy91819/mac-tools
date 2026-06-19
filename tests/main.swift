//
//  run_tests.swift
//  mac-tools
//
//  ClipboardCleaner 单元测试（无 XCTest 依赖，纯命令行可执行）。
//  用私有 NSPasteboard 注入，不污染系统剪贴板。
//  运行: swiftc 编译后执行，或 swift 直接跑。
//

import AppKit

// MARK: - 极简测试框架

var testsPassed = 0
var testsFailed = 0
var currentTest = ""

func assertEqual<T: Equatable>(_ got: T, _ expected: T, _ file: String = #file, _ line: Int = #line) {
    if got == expected {
        testsPassed += 1
    } else {
        testsFailed += 1
        print("  ❌ \(currentTest) [\(file):\(line)] expected \(expected), got \(got)")
    }
}

func assertTrue(_ cond: Bool, _ msg: String = "", _ file: String = #file, _ line: Int = #line) {
    if cond {
        testsPassed += 1
    } else {
        testsFailed += 1
        print("  ❌ \(currentTest) [\(file):\(line)] expected true: \(msg)")
    }
}

func assertFalse(_ cond: Bool, _ msg: String = "", _ file: String = #file, _ line: Int = #line) {
    assertTrue(!cond, msg, file, line)
}

func XCTAssertNil<T>(_ val: T?, _ file: String = #file, _ line: Int = #line) {
    if val == nil { testsPassed += 1 } else {
        testsFailed += 1
        print("  ❌ \(currentTest) [\(file):\(line)] expected nil, got \(String(describing: val))")
    }
}

func test(_ name: String, _ body: () -> Void) {
    currentTest = name
    let before = (testsPassed, testsFailed)
    body()
    let after = (testsPassed, testsFailed)
    if after.1 == before.1 {
        print("  ✅ \(name)")
    }
}

// MARK: - 临时 NSPasteboard 隔离

func makePasteboard() -> NSPasteboard {
    let n = UUID().uuidString
    return NSPasteboard(name: NSPasteboard.Name("test-" + n))
}

// MARK: - 辅助：构造 RTF/HTML/RTFD 数据

func rtfData(for string: String, attrs: [NSAttributedString.Key: Any] = [:]) -> Data {
    let attrStr = NSAttributedString(string: string, attributes: attrs)
    return try! attrStr.data(
        from: NSRange(location: 0, length: attrStr.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
    )
}

func rtfdData(for string: String) -> Data {
    let attrStr = NSAttributedString(string: string)
    return try! attrStr.data(
        from: NSRange(location: 0, length: attrStr.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]
    )
}

func htmlData(for html: String) -> Data {
    html.data(using: .utf8)!
}

// MARK: - 测试用例（覆盖 spec I/O & Edge-Case Matrix）

func runAll() {

// I/O: 复制富文本（带 RTF）→ 纯文本
test("RTF富文本转纯文本") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("BoldRedHello", forType: .string)
    pb.setData(rtfData(for: "BoldRedHello", attrs: [.foregroundColor: NSColor.red]), forType: .init("public.rtf"))

    assertTrue(cleaner.cleanOnce())
    XCTAssertNil(pb.data(forType: .init("public.rtf")))
    assertEqual(pb.string(forType: .string) ?? "", "BoldRedHello")
}

// I/O: HTML → 纯文本
test("HTML富文本转纯文本") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    let html = "<b>Bold</b> <i>italic</i> text"
    let plain = (try? NSAttributedString(
        data: htmlData(for: html),
        options: [.documentType: NSAttributedString.DocumentType.html,
                  .characterEncoding: String.Encoding.utf8.rawValue],
        documentAttributes: nil
    ))?.string ?? ""
    pb.clearContents()
    pb.setString(plain, forType: .string)
    pb.setData(htmlData(for: html), forType: .init("public.html"))

    assertTrue(cleaner.cleanOnce())
    XCTAssertNil(pb.data(forType: .init("public.html")))
    let result = pb.string(forType: .string) ?? ""
    assertTrue(result.contains("Bold") && result.contains("italic"), "HTML文本应保留: \(result)")
}

// I/O: 已是纯文本 → 跳过
test("已是纯文本跳过") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("plainonly", forType: .string)
    let ccBefore = pb.changeCount

    assertFalse(cleaner.cleanOnce())
    assertEqual(pb.changeCount, ccBefore)
    assertEqual(pb.string(forType: .string) ?? "", "plainonly")
    assertTrue(cleaner.isPlainTextOnly())
}

// I/O: 空剪贴板 → 跳过
test("空剪贴板跳过") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    let ccBefore = pb.changeCount

    assertFalse(cleaner.cleanOnce())
    assertEqual(pb.changeCount, ccBefore)
}

// I/O: RTFD 带附件 → 纯文本
test("RTFD带附件转纯文本") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("WithAttachment", forType: .string)
    pb.setData(rtfdData(for: "WithAttachment"), forType: .init("com.apple.flat-rtfd"))

    assertTrue(cleaner.cleanOnce())
    XCTAssertNil(pb.data(forType: .init("com.apple.flat-rtfd")))
    assertEqual(pb.string(forType: .string) ?? "", "WithAttachment")
}

// 自循环防护: lastSelfChangeCount 写回后更新
test("自身写回changeCount记录") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    let initialSelf = cleaner.lastSelfChangeCount
    assertEqual(initialSelf, pb.changeCount)

    pb.clearContents()
    pb.setString("X", forType: .string)
    pb.setData(rtfData(for: "X", attrs: [.foregroundColor: NSColor.red]), forType: .init("public.rtf"))

    assertTrue(cleaner.cleanOnce())
    assertEqual(cleaner.lastSelfChangeCount, pb.changeCount)
    assertTrue(cleaner.lastSelfChangeCount != initialSelf)
}

// isPlainTextOnly 检测
test("isPlainTextOnly检测") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("plain", forType: .string)
    assertTrue(cleaner.isPlainTextOnly())

    pb.setData(rtfData(for: "rich"), forType: .init("public.rtf"))
    assertFalse(cleaner.isPlainTextOnly())
}

// 写回后只剩 public.utf8-plain-text
test("写回后只剩纯文本类型") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("blue", forType: .string)
    pb.setData(rtfData(for: "blue", attrs: [.foregroundColor: NSColor.blue]), forType: .init("public.rtf"))
    pb.setData(htmlData(for: "<b>blue</b>"), forType: .init("public.html"))

    assertTrue(cleaner.cleanOnce())
    let remaining = (pb.types ?? []).map { $0.rawValue }
    assertFalse(remaining.contains("public.rtf"))
    assertFalse(remaining.contains("public.html"))
    assertTrue(remaining.contains("public.utf8-plain-text"))
}

// Edge: 富文本类型存在但 data 为 nil → 回退到已有 plain
test("富文本data缺失回退plain") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("datanilfallback", forType: .string)
    // 只声明 public.html 类型但不提供 data（极端但可能）
    pb.setData(nil, forType: .init("public.html"))

    assertTrue(cleaner.cleanOnce(), "应清理（回退到plain）")
    XCTAssertNil(pb.data(forType: .init("public.html")))
    assertEqual(pb.string(forType: .string) ?? "", "datanilfallback")
}

// Edge: RTF 类型存在但 data 为 nil → 回退到已有 plain
test("RTFdata缺失回退plain") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("rtfdatanil", forType: .string)
    pb.setData(nil, forType: .init("public.rtf"))

    assertTrue(cleaner.cleanOnce(), "应清理（回退到plain）")
    XCTAssertNil(pb.data(forType: .init("public.rtf")))
    assertEqual(pb.string(forType: .string) ?? "", "rtfdatanil")
}

// MARK: - 结果

} // end runAll

runAll()

print("")
print("=============================")
print("单元测试结果: \(testsPassed) passed, \(testsFailed) failed")
print("=============================")
exit(testsFailed == 0 ? 0 : 1)