// 读取剪贴板当前 types 与纯文本内容，供验收脚本调用。
import AppKit

let pb = NSPasteboard.general
let types = (pb.types ?? []).map { $0.rawValue }
print("TYPES: " + types.joined(separator: ", "))
print("STRING: " + (pb.string(forType: .string) ?? ""))
print("HASRTF: " + (pb.data(forType: .init("public.rtf")) != nil ? "yes" : "no"))
print("HASHTML: " + (pb.data(forType: .init("public.html")) != nil ? "yes" : "no"))
print("HASRTFD: " + (pb.data(forType: .init("com.apple.flat-rtfd")) != nil ? "yes" : "no"))
