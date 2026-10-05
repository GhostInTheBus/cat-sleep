import Foundation

struct BrainConfig {
    var dBPerStep = 4.0        // noise change that earns one volume key step
    var hysteresis = 1.0       // extra dB past a step boundary before moving
    var holdSeconds = 3.0      // the new target must persist this long
    var maxSteps = 3
    var stepSize = 1.0 / 16.0  // one volume key step
    var increment = 1.0 / 64.0
    var rampSeconds = 6.0
    var settleSeconds = 10.0   // one full noise floor window
}

/// Decides the volume from the noise floor. Pure logic: time is passed in.
struct Brain {
    enum Phase {
        case homing(until: Double)
        case tracking
        case ramping(nextAt: Double, interval: Double, floorBefore: Double)
        case settling(until: Double, floorBefore: Double)

        var name: String {
            switch self {
            case .homing: return "homing"
            case .tracking: return "tracking"
            case .ramping: return "ramping"
            case .settling: return "settling"
            }
        }
    }

    var cfg = BrainConfig()
    private(set) var home = 0.0
    private(set) var volume = 0.0
    private(set) var steps = 0
    private(set) var refFloor: Double?
    private(set) var selfBias = 0.0
    private(set) var delta = 0.0
    private(set) var phase: Phase = .tracking
    private var pending: (steps: Int, since: Double)?

    var target: Double { min(1, max(0, home + Double(steps) * cfg.stepSize)) }

    /// A volume the user chose. The reference floor is taken one window later,
    /// once the mic has heard the room (and the Mac's own sound) at this volume.
    mutating func rehome(volume v: Double, now: Double) {
        home = v
        volume = v
        steps = 0
        refFloor = nil
        selfBias = 0
        delta = 0
        pending = nil
        phase = .homing(until: now + cfg.settleSeconds)
    }

    /// Returns a new volume to apply, or nil to leave it alone.
    mutating func tick(floor: Double?, now: Double) -> Double? {
        guard let floor else { return nil }
        switch phase {
        case .homing(let until):
            if now >= until {
                refFloor = floor
                phase = .tracking
            }
            return nil

        case .tracking:
            guard let ref = refFloor else {
                refFloor = floor
                return nil
            }
            delta = floor - ref - selfBias
            let want = home < cfg.increment ? 0 : wantedSteps(delta)
            guard want != steps else {
                pending = nil
                return nil
            }
            guard let p = pending, p.steps == want else {
                pending = (want, now)
                return nil
            }
            guard now - p.since >= cfg.holdSeconds else { return nil }
            pending = nil
            steps = want
            let count = max(1, (abs(target - volume) / cfg.increment).rounded(.up))
            phase = .ramping(nextAt: now, interval: cfg.rampSeconds / count, floorBefore: floor)
            return tick(floor: floor, now: now)

        case .ramping(let nextAt, let interval, let floorBefore):
            guard now >= nextAt else { return nil }
            let diff = target - volume
            if abs(diff) <= cfg.increment + 1e-9 {
                volume = target
                phase = .settling(until: now + cfg.settleSeconds, floorBefore: floorBefore)
            } else {
                volume += diff > 0 ? cfg.increment : -cfg.increment
                phase = .ramping(nextAt: now + interval, interval: interval, floorBefore: floorBefore)
            }
            return volume

        case .settling(let until, let floorBefore):
            // Whatever the floor did while we moved is treated as our own
            // sound reaching the mic, so it can't trigger another move.
            if now >= until {
                selfBias += floor - floorBefore
                phase = .tracking
            }
            return nil
        }
    }

    private func wantedSteps(_ d: Double) -> Int {
        var s = steps
        while s < cfg.maxSteps, d >= (Double(s) + 0.5) * cfg.dBPerStep + cfg.hysteresis { s += 1 }
        while s > -cfg.maxSteps, d <= (Double(s) - 0.5) * cfg.dBPerStep - cfg.hysteresis { s -= 1 }
        return s
    }
}
