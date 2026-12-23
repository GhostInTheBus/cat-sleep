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
    var maxCoupling = 6.0      // most dB one step of our own volume can add at the mic
}

/// Kept on disk while the volume is away from home, so a crash or force quit
/// can be undone at the next launch.
struct SavedHome {
    var home: Double
    var volume: Double  // what the speakers were last set to

    /// The old home, unless the volume was changed since we last set it.
    func home(ifStillAt current: Double) -> Double? {
        (0...1).contains(home) && abs(current - volume) < 0.01 ? home : nil
    }
}

/// Decides the volume from the noise floor. Pure logic: time is passed in.
struct Brain {
    enum Phase {
        case homing(until: Double)
        case tracking
        case ramping(nextAt: Double, interval: Double, floorBefore: Double, moved: Int)
        case settling(until: Double, floorBefore: Double, moved: Int)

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
            var want = home < cfg.increment ? 0 : wantedSteps(delta)
            // selfBias may hold real room noise that arrived during the last
            // move. Stop at home first, where it is cleared, before deciding
            // to go past it.
            if want.signum() * steps.signum() < 0 { want = 0 }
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
            let moved = want - steps
            steps = want
            let count = max(1, (abs(target - volume) / cfg.increment).rounded(.up))
            phase = .ramping(nextAt: now, interval: cfg.rampSeconds / count, floorBefore: floor, moved: moved)
            return tick(floor: floor, now: now)

        case .ramping(let nextAt, let interval, let floorBefore, let moved):
            guard now >= nextAt else { return nil }
            let diff = target - volume
            if abs(diff) <= cfg.increment + 1e-9 {
                volume = target
                phase = .settling(until: now + cfg.settleSeconds, floorBefore: floorBefore, moved: moved)
            } else {
                volume += diff > 0 ? cfg.increment : -cfg.increment
                phase = .ramping(nextAt: now + interval, interval: interval, floorBefore: floorBefore, moved: moved)
            }
            return volume

        case .settling(let until, let floorBefore, let moved):
            // Our own sound reaching the mic can only push the floor the way
            // we moved, and only so far. That much is set aside so it can't
            // trigger another move; at home there is nothing to set aside.
            if now >= until {
                if steps == 0 {
                    selfBias = 0
                } else {
                    let change = floor - floorBefore
                    let limit = Double(abs(moved)) * cfg.maxCoupling
                    selfBias += moved > 0 ? min(max(change, 0), limit) : max(min(change, 0), -limit)
                }
                delta = floor - (refFloor ?? floor) - selfBias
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
