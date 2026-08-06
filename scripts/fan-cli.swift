// fan-cli.swift — 命令行直接调用 FanSpeedReader，输出 JSON。
// 不启动 GUI App，不依赖菜单栏/辅助功能/录屏权限。
// 供 verify-all.sh 验证风扇读取功能。
//
// 用法: fan-cli
// 输出: {"fan_count": 2, "rpms": [1352, 1463], "title": "1: 1352  2: 1463 RPM"}
import Foundation

@main
struct FanCLI {
    static func main() {
        func jsonStr(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
                     .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }

        let reader = FanSpeedReader()
        let fans = reader.readFanSpeeds()
        let rpms = fans.map { $0.rpm }
        let sample = FanSample(rpms: rpms)

        print("{\"fan_count\": \(fans.count), \"rpms\": [\(rpms.map(String.init).joined(separator: ", "))], \"title\": \(jsonStr(sample.title))}")
    }
}
