@preconcurrency import CoreMotion
import Foundation
import MusicCore
import Observation
import os

/// Thread-safe holder for reference `CMAttitude` accessed exclusively from the serial CoreMotion queue & recenter triggers.
private final class MotionCalibrationBox: @unchecked Sendable {
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var referenceAttitude: CMAttitude?
    private var pendingRecenter: Bool = true
    private var latestAttitude: CMAttitude?

    init() {
        self.lockPtr = .allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func requestRecenter() {
        os_unfair_lock_lock(lockPtr)
        if let latest = latestAttitude {
            referenceAttitude = latest.copy() as? CMAttitude
            pendingRecenter = false
        } else {
            referenceAttitude = nil
            pendingRecenter = true
        }
        os_unfair_lock_unlock(lockPtr)
    }

    func reset() {
        os_unfair_lock_lock(lockPtr)
        referenceAttitude = nil
        latestAttitude = nil
        pendingRecenter = true
        os_unfair_lock_unlock(lockPtr)
    }

    /// Computes relative `(yawRad, pitchRad)` against the calibrated forward attitude.
    func computeRelativePose(from attitude: CMAttitude) -> (yawRad: Double, pitchRad: Double) {
        guard let copied = attitude.copy() as? CMAttitude else {
            return (attitude.yaw, attitude.pitch)
        }
        os_unfair_lock_lock(lockPtr)
        latestAttitude = copied.copy() as? CMAttitude
        if pendingRecenter || referenceAttitude == nil {
            referenceAttitude = copied.copy() as? CMAttitude
            pendingRecenter = false
            os_unfair_lock_unlock(lockPtr)
            return (0, 0)
        }
        let ref = referenceAttitude
        os_unfair_lock_unlock(lockPtr)

        if let ref {
            copied.multiply(byInverseOf: ref)
        }
        return (
            SpatialHeadTrackDSP.wrapRadians(copied.yaw),
            min(Double.pi * 0.5, max(-Double.pi * 0.5, copied.pitch))
        )
    }
}

/// Nonisolated `CMHeadphoneMotionManagerDelegate` trampoline forwarding connect/disconnect events cleanly to `@MainActor`.
private final class HeadphoneMotionDelegateProxy: NSObject, CMHeadphoneMotionManagerDelegate, @unchecked Sendable {
    var onConnectionChanged: (@Sendable (Bool) -> Void)?

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        onConnectionChanged?(true)
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        onConnectionChanged?(false)
    }
}

/// Real-time AirPods / Beats head-tracking service powered by `CMHeadphoneMotionManager`.
/// Gracefully reports availability on Simulator & wired headphones and supports manual yaw preview testing.
@Observable
@MainActor
final class HeadTrackingSpatialService {
    static let shared = HeadTrackingSpatialService()

    private let motionManager = CMHeadphoneMotionManager()
    private let delegateProxy = HeadphoneMotionDelegateProxy()
    private let calibrationBox = MotionCalibrationBox()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.musicapp.headtracking.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    private(set) var isSensorAvailable: Bool
    private(set) var isTrackingActive: Bool = false
    private(set) var isAirPodsConnected: Bool = false
    private(set) var isManualPreviewActive: Bool = false
    private(set) var statusMessage: String = ""
    private(set) var liveYawDeg: Double = 0
    private(set) var livePitchDeg: Double = 0
    private(set) var lastErrorMessage: String?

    private init() {
        #if targetEnvironment(simulator)
        self.isSensorAvailable = false
        #else
        self.isSensorAvailable = motionManager.isDeviceMotionAvailable
        #endif

        delegateProxy.onConnectionChanged = { [weak self] connected in
            Task { @MainActor [weak self] in
                self?.handleAirPodsConnectionChanged(connected)
            }
        }
        motionManager.delegate = delegateProxy
        refreshStatusMessage()

        if ConvolverAndSpatialStore.shared.headTrackingEnabled {
            startTracking()
        }
    }

    /// Synchronizes CoreMotion capture lifecycle with `ConvolverAndSpatialStore.shared.headTrackingEnabled`.
    func syncWithStore() {
        if ConvolverAndSpatialStore.shared.headTrackingEnabled {
            startTracking()
        } else {
            stopTracking()
        }
    }

    func startTracking() {
        lastErrorMessage = nil
        #if targetEnvironment(simulator)
        isSensorAvailable = false
        isAirPodsConnected = false
        isTrackingActive = true
        isManualPreviewActive = true
        refreshStatusMessage()
        return
        #else
        isSensorAvailable = motionManager.isDeviceMotionAvailable
        guard isSensorAvailable else {
            isAirPodsConnected = false
            isTrackingActive = true
            isManualPreviewActive = true
            refreshStatusMessage()
            return
        }

        if motionManager.isDeviceMotionActive {
            isTrackingActive = true
            refreshStatusMessage()
            return
        }

        calibrationBox.reset()
        let calibration = calibrationBox
        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            if let error {
                let message = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.lastErrorMessage = message
                    self?.refreshStatusMessage()
                }
                return
            }
            guard let motion else { return }
            let pose = calibration.computeRelativePose(from: motion.attitude)
            // Update real-time DSP bridge directly on the motion queue for minimal latency.
            ConvolverSpatialRuntimeState.shared.updateHeadPose(
                yawRadians: pose.yawRad,
                pitchRadians: pose.pitchRad
            )
            let yawDeg = pose.yawRad * 180.0 / Double.pi
            let pitchDeg = pose.pitchRad * 180.0 / Double.pi
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAirPodsConnected = true
                self.isManualPreviewActive = false
                self.liveYawDeg = yawDeg
                self.livePitchDeg = pitchDeg
                ConvolverAndSpatialStore.shared.updateLiveHeadPose(
                    yawDeg: yawDeg,
                    pitchDeg: pitchDeg,
                    isConnected: true
                )
            }
        }

        isTrackingActive = true
        isManualPreviewActive = !isAirPodsConnected
        refreshStatusMessage()
        #endif
    }

    func stopTracking() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        calibrationBox.reset()
        isTrackingActive = false
        isManualPreviewActive = false
        liveYawDeg = 0
        livePitchDeg = 0
        ConvolverAndSpatialStore.shared.updateLiveHeadPose(
            yawDeg: 0,
            pitchDeg: 0,
            isConnected: isAirPodsConnected
        )
        refreshStatusMessage()
    }

    /// Captures the listener's current head orientation as the new 0° straight-ahead reference.
    func recenterForward() {
        calibrationBox.requestRecenter()
        liveYawDeg = 0
        livePitchDeg = 0
        ConvolverAndSpatialStore.shared.updateLiveHeadPose(
            yawDeg: 0,
            pitchDeg: 0,
            isConnected: isAirPodsConnected
        )
    }

    /// Manual head-turn preview (`-180° ... +180°`) for testing spatialization on Simulator or wired headphones.
    /// Convention: `+deg` = head turned LEFT, `-deg` = head turned RIGHT.
    func setManualPreviewYaw(degrees: Double) {
        let clamped = min(180.0, max(-180.0, degrees.isFinite ? degrees : 0))
        isManualPreviewActive = !isAirPodsConnected
        liveYawDeg = clamped
        ConvolverAndSpatialStore.shared.updateLiveHeadPose(
            yawDeg: clamped,
            pitchDeg: livePitchDeg,
            isConnected: isAirPodsConnected
        )
    }

    private func handleAirPodsConnectionChanged(_ connected: Bool) {
        isAirPodsConnected = connected
        if connected {
            calibrationBox.requestRecenter()
            isManualPreviewActive = false
        } else {
            isManualPreviewActive = isTrackingActive
            liveYawDeg = 0
            livePitchDeg = 0
            ConvolverAndSpatialStore.shared.updateLiveHeadPose(
                yawDeg: 0,
                pitchDeg: 0,
                isConnected: false
            )
        }
        refreshStatusMessage()
    }

    private func refreshStatusMessage() {
        #if targetEnvironment(simulator)
        statusMessage = "模拟器环境 · 支持手动转头预览"
        #else
        if isAirPodsConnected {
            statusMessage = isTrackingActive ? "AirPods 陀螺仪实时追踪中" : "AirPods 运动传感器已就绪"
        } else if !isSensorAvailable {
            statusMessage = "当前设备不支持耳机陀螺仪 · 可使用手动预览"
        } else if isTrackingActive {
            statusMessage = "等待连接 AirPods（支持手动转头预览）"
        } else {
            statusMessage = "未检测到 AirPods 传感器"
        }
        #endif
    }
}
