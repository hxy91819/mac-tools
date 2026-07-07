//
//  FanSpeedWatcher.swift
//  mac-tools
//
//  后台定时刷新风扇转速，回调到主线程更新 UI。
//

import Foundation

/// 风扇转速监视器。后台串行队列定时读取，主线程回调。
///
/// 资源占用：
/// - 单条 GCD 串行队列（`.utility` QoS），5 秒一次采样。
/// - 每次仅读 1–2 个 SMC 键，亚毫秒级，不阻塞主线程。
/// - 空闲时不持续占用 CPU（GCD 定时源在间隔到期才唤醒）。
///
/// 测试钩子：设 `UserDefaults` 的 `mtTestEmit` 为 `true` 时，每次采样在 stdout
/// 打印一行 `FAN_SAMPLE: <rpm1> <rpm2> ...`（无风扇则 `FAN_SAMPLE:`），
/// 供端到端验收脚本无需辅助功能/录屏权限即可读取。正式运行不受影响。
final class FanSpeedWatcher {

    /// 采样结果。`rpms` 为空表示无风扇机型。
    struct Sample {
        let rpms: [Int]        // 各风扇转速，下标即风扇序号
    }

    /// 每次采样后在主线程回调。
    var onUpdate: ((Sample) -> Void)?

    /// 测试模式：每次采样在 stdout 打印一行，便于验收脚本读取。
    private let testEmit: Bool

    /// 刷新间隔（秒）。默认 5 秒——风扇转速变化平缓，无需高频。
    private let interval: TimeInterval
    private let reader: FanSpeedReader
    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?

    /// - Parameters:
    ///   - interval: 刷新间隔，默认 5 秒。
    ///   - reader: 注入读取器，便于测试。默认新建。
    init(interval: TimeInterval = 5, reader: FanSpeedReader = FanSpeedReader()) {
        self.interval = interval
        self.reader = reader
        self.testEmit = UserDefaults.standard.bool(forKey: "mtTestEmit")
        // 串行队列保证采样不重叠；utility QoS 不与前台竞争。
        self.queue = DispatchQueue(label: "com.mason.mac-tools.fan-sampler",
                                   qos: .utility)
    }

    /// 启动定时采样。重复调用安全（先停旧定时器）。
    func start() {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let fans = self.reader.readFanSpeeds()
            let sample = Sample(rpms: fans.map { $0.rpm })
            if self.testEmit {
                let rpms = sample.rpms.map(String.init).joined(separator: " ")
                print("FAN_SAMPLE: \(rpms)")
            }
            DispatchQueue.main.async {
                self.onUpdate?(sample)
            }
        }
        timer.resume()
        self.timer = timer
    }

    /// 停止采样。
    func stop() {
        timer?.cancel()
        timer = nil
    }
}