import Foundation

/// Synthetic flight used for the first-run demo and for previews. It is
/// clearly labelled as demo data everywhere in the UI.
enum DemoLogFactory {
    struct Demo {
        var log: FlightLogData
        var metadata: LogMetadata
    }

    static func make() -> Demo {
        let sampleRate = 500.0
        let duration = 75.0
        let count = Int(sampleRate * duration)
        let dt = 1.0 / sampleRate

        var time = [Double](repeating: 0, count: count)
        var roll = FlightLogData.Axis()
        var pitch = FlightLogData.Axis()
        var yaw = FlightLogData.Axis()
        var motors = [[Double]](repeating: [], count: 4)
        var throttle = [Double]()

        var rollState = 0.0, rollVelocity = 0.0
        var pitchState = 0.0, pitchVelocity = 0.0
        var yawState = 0.0

        var rollSetpoint = 0.0
        var pitchSetpoint = 0.0
        var yawSetpoint = 0.0
        var rng = SystemRandomNumberGenerator()
        func noise(_ scale: Double) -> Double { Double.random(in: -scale...scale, using: &rng) }

        for index in 0..<count {
            let t = Double(index) * dt
            time[index] = t

            // Stick inputs: fast taps, one axis at a time, like a tuning flight.
            let slot = Int(t / 1.3)
            let local = t.truncatingRemainder(dividingBy: 1.3)
            let hold = 0.34
            let edge = 0.008
            let activeScale = local < hold ? min(1, min(local, hold - local) / edge) : 0

            rollSetpoint = 0
            pitchSetpoint = 0
            yawSetpoint = 0

            switch slot % 6 {
            case 0: rollSetpoint = 170 * activeScale
            case 1: rollSetpoint = -150 * activeScale
            case 2: pitchSetpoint = 130 * activeScale
            case 3: pitchSetpoint = -110 * activeScale
            case 4: yawSetpoint = 90 * activeScale
            case 5: yawSetpoint = -80 * activeScale
            default: break
            }

            // Second order closed loops. Pitch is deliberately a little softer
            // than roll so the three traces stay readable in the charts.
            let omega = 2 * Double.pi * 9.0
            let zeta = 0.68
            let rollAccel = omega * omega * (rollSetpoint - rollState) - 2 * zeta * omega * rollVelocity
            rollVelocity += rollAccel * dt
            rollState += rollVelocity * dt

            let pitchOmega = 2 * Double.pi * 7.0
            let pitchZeta = 0.74
            let pitchAccel = pitchOmega * pitchOmega * (pitchSetpoint - pitchState) - 2 * pitchZeta * pitchOmega * pitchVelocity
            pitchVelocity += pitchAccel * dt
            pitchState += pitchVelocity * dt

            yawState += ((yawSetpoint - yawState) * 0.04 + noise(0.6)) * 1.0

            let resonance = 2.4 * sin(2 * .pi * 140 * t)
            let motorHum = 0.7 * sin(2 * .pi * 185 * t)

            roll.gyro.append(rollState + resonance + motorHum + noise(1.4))
            pitch.gyro.append(pitchState + resonance * 0.8 + motorHum * 0.7 + noise(1.2))
            yaw.gyro.append(yawState + noise(1.8))

            roll.setpoint.append(rollSetpoint)
            pitch.setpoint.append(pitchSetpoint)
            yaw.setpoint.append(yawSetpoint)

            let throttleValue = 1450 + 60 * sin(2 * .pi * 0.08 * t)
            throttle.append(throttleValue)
            for motor in 0..<4 {
                let trim: Double = motor == 0 ? 12 : (motor == 1 ? -8 : (motor == 2 ? 6 : -10))
                motors[motor].append(throttleValue + trim)
            }
        }

        var log = FlightLogData()
        log.time = time
        log.axes = [roll, pitch, yaw]
        log.motors = motors
        log.throttle = throttle
        log.sampleRate = sampleRate
        log.duration = duration
        log.gyroFieldName = "gyroADC"
        log.corruptFrames = 0

        var metadata = LogMetadata()
        metadata.craftName = "Demo 5-inch"
        metadata.firmware = "Demo data"
        metadata.firmwareVersion = "synthetic"
        metadata.logDate = ISO8601DateFormatter().string(from: Date())
        metadata.sampleRateHz = sampleRate
        metadata.duration = duration
        metadata.frameCount = count
        metadata.hasSetpoint = true
        metadata.hasMotors = true
        metadata.rollPid = PidTriplet(p: 45, i: 80, d: 40)
        metadata.pitchPid = PidTriplet(p: 47, i: 84, d: 42)
        metadata.yawPid = PidTriplet(p: 45, i: 80, d: 0)
        metadata.filters = FilterInfo(
            gyroLowpassHz: "180",
            gyroLowpass2Hz: "90",
            dTermLowpassHz: "150",
            dTermLowpass2Hz: "100",
            dynamicNotchQ: "300",
            dynamicNotchMinHz: "120",
            dynamicNotchMaxHz: "600"
        )
        metadata.headers = [
            "I interval": "32",
            "P interval": "1/2",
            "minthrottle": "1070",
            "maxthrottle": "2000"
        ]

        return Demo(log: log, metadata: metadata)
    }
}
