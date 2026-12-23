//
//  PerformanceMonitorService.swift
//  sweezy
//
//  Simple FPS/hitch observer: watches ten seconds out of every minute. Counting frames keeps the screen and the
//  processor awake, so it must not run all the time.
//

import Foundation
import UIKit

@MainActor
final class PerformanceMonitorService {
    private weak var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var frameCountInWindow: Int = 0
    private var windowStart: CFTimeInterval = 0
    private var worstFrameMs: Double = 0
    private var hitchCount: Int = 0
    
    private let telemetry: TelemetryService
    private let windowDuration: CFTimeInterval = 10 // seconds
    private let restDuration: Duration = .seconds(50)
    private var rest: Task<Void, Never>?
    private let hitchThreshold: CFTimeInterval = 0.12 // 120ms
    
    init(telemetry: TelemetryService) {
        self.telemetry = telemetry
    }
    
    func start() {
        stop()
        resetWindow()
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.onTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }
    
    func stop() {
        rest?.cancel()
        displayLink?.invalidate()
    }

    private func resetWindow() {
        windowStart = CACurrentMediaTime()
        // Otherwise the pause would count as one very long frame.
        lastTimestamp = 0
        worstFrameMs = 0
        hitchCount = 0
        frameCountInWindow = 0
    }

    private func pause(_ link: CADisplayLink) {
        link.isPaused = true
        rest = Task { [weak self, restDuration] in
            try? await Task.sleep(for: restDuration)
            guard !Task.isCancelled, let self else { return }
            self.resetWindow()
            self.displayLink?.isPaused = false
        }
    }
    
    fileprivate func onFrame(_ link: CADisplayLink) {
        defer { lastTimestamp = link.timestamp }
        guard lastTimestamp > 0 else { return }
        frameCountInWindow += 1
        let dt = link.timestamp - lastTimestamp
        worstFrameMs = max(worstFrameMs, Double(dt * 1000))
        if dt > hitchThreshold { hitchCount += 1 }
        
        let now = CACurrentMediaTime()
        if now - windowStart >= windowDuration {
            let fps = Double(frameCountInWindow) / (now - windowStart)
            telemetry.info("perf_window", source: "ui", message: nil, meta: [
                "fps": String(format: "%.1f", fps),
                "hitches": "\(hitchCount)",
                "worst_ms": String(format: "%.1f", worstFrameMs)
            ])
            pause(link)
        }
    }
}

// MARK: - CADisplayLink target proxy to avoid retain cycles
private class DisplayLinkProxy: NSObject {
    private weak var owner: PerformanceMonitorService?
    init(_ owner: PerformanceMonitorService) { self.owner = owner }
    @MainActor @objc func onTick(_ link: CADisplayLink) { owner?.onFrame(link) }
}


