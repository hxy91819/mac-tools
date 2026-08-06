//
//  FanSample.swift
//  mac-tools
//
//  风扇转速采样结果（纯数据 + 格式化，无 SMC/UI 依赖，可单独单元测试）。
//

/// 风扇转速采样结果。`rpms` 为空表示无风扇机型。
struct FanSample {
    let rpms: [Int]        // 各风扇转速，下标即风扇序号

    /// 将转速格式化为菜单栏标题（纯函数，无 UI 依赖，可单元测试）。
    /// - 无风扇 → "无风扇"
    /// - 单风扇（含停转 0）→ "N RPM"
    /// - 多风扇 → 取最大转速，显示 "N RPM"（多风扇取较高值代表整体负载）
    var title: String {
        if rpms.isEmpty {
            return "无风扇"
        } else {
            return "\(rpms.max() ?? 0) RPM"
        }
    }
}
