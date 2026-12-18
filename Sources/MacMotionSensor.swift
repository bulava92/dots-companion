import Foundation
import QuartzCore
import IOKit
import IOKit.hid
import simd

/// Reads the Apple Silicon MacBook SPU accelerometer, gyroscope, and lid-angle sensor
/// directly via IOKit HID (no elevated privileges or privacy prompts required) to drive
/// real-time 3D depth parallax, gravity hair sway, shake reactions, and lid-open greetings.
final class MacMotionSensor: @unchecked Sendable {
    static let shared = MacMotionSensor()

    struct Sample: Sendable {
        var tilt: SIMD2<Float> = .zero       // Relative screen/body tilt [-1...1] for 3D parallax & gaze
        var gravityRollDeg: Float = 0        // Absolute lateral roll (deg) for gravity hair pull
        var active: Bool = false             // True while significant motion is occurring (boosts FPS)
        var shakeToken: UInt64 = 0           // Incremented on deliberate shake/knock
        var lidWakeToken: UInt64 = 0         // Incremented when lid opens from near-closed

        static let zero = Sample()
    }

    static let isHardwareAvailable: Bool = {
        let match = IOServiceMatching("AppleSPUHIDDevice")
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == kIOReturnSuccess else { return false }
        defer { IOObjectRelease(iter) }
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            let page = (IORegistryEntryCreateCFProperty(svc, "PrimaryUsagePage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
            let usage = (IORegistryEntryCreateCFProperty(svc, "PrimaryUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
            if (page == 0xFF00 && (usage == 3 || usage == 9)) || (page == 0x0020 && usage == 0x8A) {
                return true
            }
        }
        return false
    }()

    private let lock = NSLock()
    private var currentSample = Sample.zero
    private var running = false
    private var workerThread: Thread?
    private var workerRunLoop: CFRunLoop?

    // Sensor fusion state (accessed exclusively on workerThread)
    private var initialized = false
    private var startedAt: CFTimeInterval = 0
    private var lastAccelTime: CFTimeInterval = 0
    private var lastGyroTime: CFTimeInterval = 0
    private var smoothAccel = SIMD3<Float>(0, -0.86, -0.5)
    private var smoothPitchDeg: Float = 0
    private var smoothRollDeg: Float = 0
    private var basePitchDeg: Float = 0
    private var baseRollDeg: Float = 0
    private var smoothLidDeg: Float = -1
    private var baseLidDeg: Float = -1
    private var yawImpulse: Float = 0
    private var filteredTilt = SIMD2<Float>.zero
    private var lastShakeAt: CFTimeInterval = 0
    private var lastLidWakeAt: CFTimeInterval = 0
    private var lidWasNearlyClosed = false

    private init() {}

    func snapshot() -> Sample {
        lock.lock()
        let s = currentSample
        lock.unlock()
        return s
    }

    func setEnabled(_ enabled: Bool) {
        guard Self.isHardwareAvailable else { return }
        lock.lock()
        let already = running
        if enabled == already {
            lock.unlock()
            return
        }
        running = enabled
        if !enabled {
            let rl = workerRunLoop
            workerRunLoop = nil
            workerThread = nil
            currentSample.tilt = .zero
            currentSample.gravityRollDeg = 0
            currentSample.active = false
            lock.unlock()
            if let rl { CFRunLoopStop(rl) }
            return
        }
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.runLoopMain()
        }
        thread.name = "guru.shd.dots.mac-motion"
        thread.qualityOfService = .userInteractive
        lock.lock()
        if running {
            workerThread = thread
            lock.unlock()
            thread.start()
        } else {
            lock.unlock()
        }
    }

    private func runLoopMain() {
        autoreleasepool {
            guard let rl = CFRunLoopGetCurrent() else { return }
            lock.lock()
            guard running else { lock.unlock(); return }
            workerRunLoop = rl
            lock.unlock()

            initialized = false
            startedAt = CACurrentMediaTime()
            lastAccelTime = startedAt
            lastGyroTime = startedAt
            filteredTilt = .zero
            smoothLidDeg = -1
            baseLidDeg = -1
            yawImpulse = 0
            lidWasNearlyClosed = false

            // 1. Wake AppleSPUHIDDriver for accel (usage 3) and gyro (usage 9) at 50 Hz (20 ms)
            var wokenDrivers: [io_service_t] = []
            do {
                let match = IOServiceMatching("AppleSPUHIDDriver")
                var iter: io_iterator_t = 0
                if IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == kIOReturnSuccess {
                    defer { IOObjectRelease(iter) }
                    while case let drv = IOIteratorNext(iter), drv != 0 {
                        let page = (IORegistryEntryCreateCFProperty(drv, "PrimaryUsagePage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
                        let usage = (IORegistryEntryCreateCFProperty(drv, "PrimaryUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
                        if page == 0xFF00 && (usage == 3 || usage == 9) {
                            IORegistryEntrySetCFProperty(drv, "SensorPropertyReportingState" as CFString, 1 as CFNumber)
                            IORegistryEntrySetCFProperty(drv, "SensorPropertyPowerState" as CFString, 1 as CFNumber)
                            IORegistryEntrySetCFProperty(drv, "ReportInterval" as CFString, 20000 as CFNumber)
                            wokenDrivers.append(drv)
                        } else {
                            IOObjectRelease(drv)
                        }
                    }
                }
            }

            // 2. Open AppleSPUHIDDevice instances for accel, gyro, and lid-angle sensor (las)
            let accelRawBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
            let gyroRawBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
            accelRawBuf.initialize(repeating: 0, count: 64)
            gyroRawBuf.initialize(repeating: 0, count: 64)
            defer {
                accelRawBuf.deallocate()
                gyroRawBuf.deallocate()
            }
            var openedDevs: [IOHIDDevice] = []
            var lasDev: IOHIDDevice?
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            do {
                let match = IOServiceMatching("AppleSPUHIDDevice")
                var iter: io_iterator_t = 0
                if IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == kIOReturnSuccess {
                    defer { IOObjectRelease(iter) }
                    while case let svc = IOIteratorNext(iter), svc != 0 {
                        let page = (IORegistryEntryCreateCFProperty(svc, "PrimaryUsagePage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
                        let usage = (IORegistryEntryCreateCFProperty(svc, "PrimaryUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
                        if page == 0xFF00 && usage == 3, let dev = IOHIDDeviceCreate(kCFAllocatorDefault, svc) {
                            if IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
                                IOHIDDeviceRegisterInputReportCallback(dev, accelRawBuf, 64, Self.accelCallback, selfPtr)
                                IOHIDDeviceScheduleWithRunLoop(dev, rl, CFRunLoopMode.defaultMode.rawValue)
                                openedDevs.append(dev)
                            }
                        } else if page == 0xFF00 && usage == 9, let dev = IOHIDDeviceCreate(kCFAllocatorDefault, svc) {
                            if IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
                                IOHIDDeviceRegisterInputReportCallback(dev, gyroRawBuf, 64, Self.gyroCallback, selfPtr)
                                IOHIDDeviceScheduleWithRunLoop(dev, rl, CFRunLoopMode.defaultMode.rawValue)
                                openedDevs.append(dev)
                            }
                        } else if page == 0x0020 && usage == 0x8A, let dev = IOHIDDeviceCreate(kCFAllocatorDefault, svc) {
                            if IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
                                lasDev = dev
                                openedDevs.append(dev)
                            }
                        }
                        IOObjectRelease(svc)
                    }
                }
            }

            // 3. Lightweight 30 Hz lid-angle poll timer (3-byte HID feature report)
            // drives vertical 3D parallax when adjusting the lid on a desk + lid-open greeting.
            var lidTimer: CFRunLoopTimer?
            if let lasDev {
                let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 0.033, 1.0 / 30.0, 0, 0) { [weak self] _ in
                    self?.pollLidAngle(lasDev)
                }
                if let timer {
                    CFRunLoopAddTimer(rl, timer, .defaultMode)
                    lidTimer = timer
                }
            }

            if !openedDevs.isEmpty {
                CFRunLoopRun()
            }

            if let lidTimer {
                CFRunLoopTimerInvalidate(lidTimer)
            }
            for dev in openedDevs {
                IOHIDDeviceUnscheduleFromRunLoop(dev, rl, CFRunLoopMode.defaultMode.rawValue)
                IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone))
            }
            for drv in wokenDrivers {
                IOObjectRelease(drv)
            }

            lock.lock()
            if workerRunLoop === rl {
                workerRunLoop = nil
                workerThread = nil
            }
            lock.unlock()
        }
    }

    private static let accelCallback: IOHIDReportCallback = { context, _, _, _, _, report, len in
        guard let context, len >= 18 else { return }
        let sensor = Unmanaged<MacMotionSensor>.fromOpaque(context).takeUnretainedValue()
        let raw = UnsafeRawPointer(report)
        let x = Float(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 6, as: Int32.self))) / 65536.0
        let y = Float(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 10, as: Int32.self))) / 65536.0
        let z = Float(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 14, as: Int32.self))) / 65536.0
        sensor.handleAccel(SIMD3<Float>(x, y, z))
    }

    private static let gyroCallback: IOHIDReportCallback = { context, _, _, _, _, report, len in
        guard let context, len >= 18 else { return }
        let sensor = Unmanaged<MacMotionSensor>.fromOpaque(context).takeUnretainedValue()
        let raw = UnsafeRawPointer(report)
        let gx = Float(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 6, as: Int32.self))) / 65536.0
        let gy = Float(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 10, as: Int32.self))) / 65536.0
        let gz = Float(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 14, as: Int32.self))) / 65536.0
        sensor.handleGyro(SIMD3<Float>(gx, gy, gz))
    }

    private func handleGyro(_ gDegPerSec: SIMD3<Float>) {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.05, max(0.001, now - lastGyroTime)))
        lastGyroTime = now
        guard initialized else { return }
        // Base-mounted IMU on Apple Silicon MacBooks:
        // gx = pitch rate (forward/back), gy = roll rate (left/right tilt), gz = yaw rate (rotating laptop on desk).
        smoothPitchDeg += gDegPerSec.x * dt * 0.75
        smoothRollDeg += gDegPerSec.y * dt * 0.75
        let yawRate = abs(gDegPerSec.z) > 2.0 ? gDegPerSec.z : 0
        yawImpulse = yawImpulse * exp(-dt * 2.2) + yawRate * dt * 0.025
        yawImpulse = max(-0.85, min(0.85, yawImpulse))
    }

    private func handleAccel(_ a: SIMD3<Float>) {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.05, max(0.001, now - lastAccelTime)))
        lastAccelTime = now

        let mag = simd_length(a)
        guard mag > 0.25 && mag < 4.5 else { return }

        // Base-mounted IMU on Apple Silicon MacBooks (flat on desk: x≈0, y≈0, z≈-1.0g):
        // pitchDeg: forward/back tilt around X axis (0 deg on flat desk)
        // rollDeg:  lateral tilt around Y axis (0 deg on flat desk)
        let pitchDeg = atan2(a.y, -a.z) * 180.0 / .pi
        let rollDeg = atan2(a.x, max(0.05, hypot(a.y, a.z))) * 180.0 / .pi

        if !initialized {
            initialized = true
            smoothAccel = a
            smoothPitchDeg = pitchDeg
            smoothRollDeg = rollDeg
            basePitchDeg = pitchDeg
            baseRollDeg = rollDeg
            return
        }

        // High-pass jerk detection for deliberate shake/knock (ignores normal typing < 0.12g).
        let jerk = simd_length(a - smoothAccel)
        smoothAccel += (a - smoothAccel) * (1.0 - exp(-dt * 12.0))

        // Complementary blend with accel gravity vector + slow adaptive baseline (~3.2 s).
        let kSmooth = 1.0 - exp(-dt * 9.0)
        smoothPitchDeg += (pitchDeg - smoothPitchDeg) * kSmooth
        smoothRollDeg += (rollDeg - smoothRollDeg) * kSmooth

        let kBase = 1.0 - exp(-dt / 3.2)
        basePitchDeg += (smoothPitchDeg - basePitchDeg) * kBase
        baseRollDeg += (smoothRollDeg - baseRollDeg) * kBase
        yawImpulse *= exp(-dt * 1.4)

        // Soft dead-zone (0.8 deg) suppresses keyboard micro-vibrations (sensor noise is ~0.009g / <0.5 deg).
        func softDeadZone(_ v: Float, _ dz: Float) -> Float {
            let av = abs(v)
            guard av > dz else { return 0 }
            return (v > 0 ? 1 : -1) * (av - dz)
        }
        let relRoll = softDeadZone(smoothRollDeg - baseRollDeg, 0.8)
        let bodyPitch = softDeadZone(smoothPitchDeg - basePitchDeg, 0.8)
        let lidPitch = (smoothLidDeg >= 0 && baseLidDeg >= 0)
            ? softDeadZone(smoothLidDeg - baseLidDeg, 0.8)
            : 0

        // Combine body tilt, desk yaw rotation, and lid-angle pitch into smooth [-1...1] parallax.
        let targetTilt = SIMD2<Float>(
            tanh(relRoll / 10.0 - yawImpulse),
            tanh((bodyPitch + lidPitch * 0.9) / 10.0)
        )
        filteredTilt += (targetTilt - filteredTilt) * (1.0 - exp(-dt * 14.0))

        // Absolute lateral roll for gravity hair pull (dead-zone 3.0 deg, capped at +-28 deg).
        let absRoll = max(-28.0, min(28.0, softDeadZone(smoothRollDeg, 3.0)))
        let isMoving = simd_length(filteredTilt) > 0.02 || abs(relRoll) > 0.4 || abs(bodyPitch) > 0.4 || abs(lidPitch) > 0.4

        var didShake = false
        if now - startedAt > 1.0 && jerk > 0.45 && now - lastShakeAt > 4.0 {
            lastShakeAt = now
            didShake = true
        }

        lock.lock()
        currentSample.tilt = filteredTilt
        currentSample.gravityRollDeg = absRoll
        currentSample.active = isMoving
        if didShake { currentSample.shakeToken &+= 1 }
        lock.unlock()
    }

    private func pollLidAngle(_ dev: IOHIDDevice) {
        var rep = [UInt8](repeating: 0, count: 8)
        var len = rep.count
        guard IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 1, &rep, &len) == kIOReturnSuccess,
              len >= 3 else { return }
        let deg = Float(UInt16(rep[1]) | (UInt16(rep[2]) << 8))
        guard deg >= 0 && deg <= 185 else { return }

        if smoothLidDeg < 0 {
            smoothLidDeg = deg
            baseLidDeg = deg
        } else {
            smoothLidDeg += (deg - smoothLidDeg) * 0.35
            baseLidDeg += (smoothLidDeg - baseLidDeg) * 0.011
        }

        let now = CACurrentMediaTime()
        if deg < 42 {
            lidWasNearlyClosed = true
        } else if lidWasNearlyClosed && deg > 72 && now - lastLidWakeAt > 6.0 {
            lidWasNearlyClosed = false
            lastLidWakeAt = now
            lock.lock()
            currentSample.lidWakeToken &+= 1
            lock.unlock()
        }
    }
}
