//
//  FanSpeedReader.swift
//  mac-tools
//
//  通过 AppleSMC 读取风扇实际转速（RPM）。
//

/// 风扇转速读取器。封装 SMC 连接的开启/复用/关闭与单次读取。
///
/// 设计要点：
/// - SMC 连接（`io_connect_t`）在首次读取时惰性打开并长期复用，
///   避免每次读取都走 `IOServiceOpen`/`IOServiceClose`（开销大）。
/// - 单次读取仅发 1–2 个 `IOConnectCallStructMethod` 调用，亚毫秒级。
/// - 读取 `F0Ac`（风扇0）与 `F1Ac`（风扇1，部分机型才有）。
/// - 无风扇机型（如 MacBook Air M2）`F0Ac` 返回 0，`allRPM` 为空。
final class FanSpeedReader {

    /// 单台风扇的转速。
    struct Fan: Equatable {
        let index: Int      // 0 起始，对应 F0Ac/F1Ac
        let rpm: Int        // 实际转速，向下取整
    }

    private var connection: io_connect_t = 0

    deinit {
        if connection != 0 {
            _ = SMCClose(connection)
        }
    }

    /// 惰性打开 SMC 连接。失败返回 nil。
    private func ensureConnection() -> io_connect_t? {
        if connection != 0 { return connection }
        let conn = SMCOpen()
        guard conn != 0 else { return nil }
        connection = conn
        return conn
    }

    /// 读取所有可用风扇的实际转速。
    /// - Returns: 风扇列表；无风扇机型返回空数组。调用方在后台线程调用。
    func readFanSpeeds() -> [Fan] {
        guard let conn = ensureConnection() else { return [] }

        var fans: [Fan] = []
        // 支持 0、1 号风扇；超过两个风扇的机型（如 Mac Pro 多风扇）很少见，
        // 需要时再扩展 F2Ac/F3Ac。
        for index in 0...1 {
            let key = "F\(index)Ac"       // F0Ac / F1Ac
            let value = SMCGetFloatValue(conn, key)
            if value > 0 {
                fans.append(Fan(index: index, rpm: Int(value)))
            }
        }
        return fans
    }
}