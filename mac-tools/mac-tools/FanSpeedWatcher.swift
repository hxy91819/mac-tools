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
final class FanSpeedWatcher {

    /// 采样结果。`rpms` 为空表示无风扇机型。
    struct Sample {
        let rpms: [Int]        // 各风扇转速，下标即风扇序号
    }

    /// 每次采样后在主线程回调。
    var onUpdate: ((Sample) -> Void)?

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