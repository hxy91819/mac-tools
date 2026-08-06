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
/// - 通过 `FNum` SMC 键获取风扇数量，再逐个读 `F0Ac`...`F(n-1)Ac`。
/// - 区分三种情况：
///   1. 有风扇，正常转速 → "N RPM"
///   2. 有风扇，转速为 0（停转）→ "0 RPM"
///   3. 无风扇机型（FNum=0 或读不到 FNum 且 F0Ac 不存在）→ 不显示
final class FanSpeedReader {

    /// 单台风扇的转速。
    struct Fan: Equatable {
        let index: Int      // 0 起始，对应 F0Ac/F1Ac
        let rpm: Int        // 实际转速；0 表示风扇存在但停转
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
    ///
    /// 判定逻辑：
    /// 1. 优先用 `FNum` 获取风扇数量，逐个读 `FiAc`。
    /// 2. `FNum` 读不到时回退到探测 `F0Ac`/`F1Ac`（键存在即计入）。
    /// 3. 风扇键存在但值为 0（停转）仍计入列表，rpm=0。
    /// 4. 风扇键不存在（SMCReadKey 失败）则不计入。
    func readFanSpeeds() -> [Fan] {
        guard let conn = ensureConnection() else { return [] }

        // 优先用 FNum 获取风扇数量。
        let count = Int(SMCGetUInt8Value(conn, "FNum"))
        if count > 0 {
            return (0..<count).compactMap { index in
                readFanRPM(conn: conn, index: index)
            }
        }

        // FNum 读不到，回退探测 F0Ac/F1Ac。
        var fans: [Fan] = []
        for index in 0...1 {
            if let fan = readFanRPM(conn: conn, index: index) {
                fans.append(fan)
            }
        }
        return fans
    }

    /// 读取单台风扇转速。键存在返回 Fan（rpm 可为 0），键不存在返回 nil。
    private func readFanRPM(conn: io_connect_t, index: Int) -> Fan? {
        var keyData = SMCKeyData_t()
        let key = "F\(index)Ac"
        let result = key.withCString { cKey -> kern_return_t in
            SMCReadKey(conn, cKey, &keyData)
        }
        guard result == 0 else { return nil }  // 键不存在

        let dataType = keyData.keyInfo.dataType
        var rpm: Double = 0

        if dataType == 1718383648 {
            // flt 类型：IEEE-754 float（Apple Silicon 风扇键）
            var f: Float = 0
            withUnsafeMutableBytes(of: &keyData.bytes) { ptr in
                guard let base = ptr.baseAddress else { return }
                memcpy(&f, base, 4)
            }
            rpm = Double(f)
        } else if dataType == 1718641970 {
            // fpe2 类型：定点 15.2，2 字节大端（部分 Intel Mac 风扇键）
            var raw = 0
            withUnsafeMutableBytes(of: &keyData.bytes) { ptr in
                guard let base = ptr.baseAddress else { return }
                let b0 = base.load(as: UInt8.self)
                let b1 = base.advanced(by: 1).load(as: UInt8.self)
                raw = (Int(b0) << 8) | Int(b1)
            }
            rpm = Double(raw) / 4.0
        } else {
            return nil  // 未知类型，跳过
        }
        return Fan(index: index, rpm: Int(rpm))
    }
}
