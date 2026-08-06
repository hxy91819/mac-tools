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

// MARK: - 深度去 Markdown

test("stripMarkdown_粗体斜体") {
    let s = "这是 **粗体** 和 *斜体* 还有 __粗体2__ 与 _斜体2_"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "这是 粗体 和 斜体 还有 粗体2 与 斜体2")
}

test("stripMarkdown_行内代码") {
    let s = "用 `print()` 输出"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "用 print() 输出")
}

test("stripMarkdown_链接保留文本") {
    let s = "见 [Apple](https://apple.com) 官网"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "见 Apple 官网")
}

test("stripMarkdown_图片删除") {
    let s = "前 ![alt text](img.png) 后"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "前  后")
}

test("stripMarkdown_标题前导") {
    let s = "# 标题一\n## 标题二\n正文"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "标题一\n标题二\n正文")
}

test("stripMarkdown_列表与引用前导") {
    let s = "- 项目一\n* 项目二\n+ 项目三\n1. 有序一\n> 引用行"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "项目一\n项目二\n项目三\n有序一\n引用行")
}

test("stripMarkdown_分隔线删除") {
    let s = "上\n---\n下"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "上\n下")
}

test("stripMarkdown_删除线") {
    let s = "~~删除我~~ 保留"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "删除我 保留")
}

test("stripMarkdown_无Markdown原样返回") {
    let s = "普通纯文本无任何标记"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, s)
}

test("stripMarkdown_snake_case下划线保留") {
    // snake_case 标识符的下划线不应被误判为 Markdown 斜体而删除。
    let s = "foo_bar_baz"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "foo_bar_baz")
}

test("stripMarkdown_多词snake_case保留") {
    let s = "hello_world test_case_value"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "hello_world test_case_value")
}

test("stripMarkdown_尖括号普通文本保留") {
    // 代码/数学表达式中的 < > 不应被误删为 HTML 标签。
    let s = "if x < y && y > z"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "if x < y && y > z")
}

test("stripMarkdown_HTML标签剥离但代码尖括号保留") {
    let s = "<b>bold</b> and if x < y"
    let r = ClipboardCleaner.stripMarkdown(s)
    assertEqual(r, "bold and if x < y")
}

test("deepCleanOnce_写回并更新changeCount") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("**粗体** 普通", forType: .string)
    let ccBefore = pb.changeCount

    assertTrue(cleaner.deepCleanOnce())
    assertTrue(pb.changeCount != ccBefore, "深度清理应改变 changeCount")
    assertEqual(pb.string(forType: .string) ?? "", "粗体 普通")
    assertEqual(cleaner.lastSelfChangeCount, pb.changeCount)
}

test("deepCleanOnce_无变化不写回") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()
    pb.setString("普通纯文本", forType: .string)
    let ccBefore = pb.changeCount

    assertFalse(cleaner.deepCleanOnce())
    assertEqual(pb.changeCount, ccBefore)
    assertEqual(pb.string(forType: .string) ?? "", "普通纯文本")
}

test("deepCleanOnce_空剪贴板跳过") {
    let pb = makePasteboard()
    let cleaner = ClipboardCleaner(pasteboard: pb)
    pb.clearContents()

    assertFalse(cleaner.deepCleanOnce())
}

// MARK: - 风扇转速标题格式化（FanSample.title 纯函数）

test("fanTitle_无风扇") {
    let s = FanSample(rpms: [])
    assertEqual(s.title, "无风扇")
}

test("fanTitle_单风扇正常转速") {
    let s = FanSample(rpms: [1352])
    assertEqual(s.title, "1352 RPM")
}

test("fanTitle_单风扇停转转速0") {
    let s = FanSample(rpms: [0])
    assertEqual(s.title, "0 RPM")
}

test("fanTitle_多风扇取最大值") {
    let s = FanSample(rpms: [1352, 1463])
    assertEqual(s.title, "1463 RPM")
}

test("fanTitle_多风扇含停转取最大值") {
    let s = FanSample(rpms: [0, 1463])
    assertEqual(s.title, "1463 RPM")
}

// MARK: - 结果

} // end runAll

runAll()

print("")
print("=============================")
print("单元测试结果: \(testsPassed) passed, \(testsFailed) failed")
print("=============================")
exit(testsFailed == 0 ? 0 : 1)
