import Foundation

@main
enum LogicTest {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print(ok ? "ok   \(what)" : "FAIL \(what)")
        if !ok { failures += 1 }
    }

    /// Runs the brain at 5 Hz. `floor` gets the time and the current volume.
    static func run(_ brain: inout Brain, from: Double, to: Double, floor: (Double, Double) -> Double) {
        var t = from
        while t < to {
            _ = brain.tick(floor: floor(t, brain.volume), now: t)
            t += 0.2
        }
    }

    static func main() {
        var nf = NoiseFloor()
        for i in 0..<50 { nf.add(i % 5 < 3 ? -20 : -50) }
        check(nf.value == -50, "speech bursts over a steady floor give the floor")
        var partial = NoiseFloor()
        partial.add(-40)
        check(partial.value == nil, "no floor until the window is full")

        var b = Brain()
        b.rehome(volume: 0.5, now: 0)
        run(&b, from: 0, to: 15) { _, _ in -50 }
        check(b.volume == 0.5 && b.steps == 0, "steady room: no movement")
        run(&b, from: 15, to: 50) { _, _ in -42 }
        check(b.steps == 2 && abs(b.volume - 0.625) < 1e-9, "+8 dB gives +2 steps")
        run(&b, from: 50, to: 90) { _, _ in -50 }
        check(b.steps == 0 && abs(b.volume - 0.5) < 1e-9, "noise gone: back to home")

        b.rehome(volume: 0.5, now: 100)
        run(&b, from: 100, to: 160) { t, _ in -50 + (Int(t * 5) % 2 == 0 ? 1 : -1) }
        check(b.steps == 0, "±1 dB jitter: no movement")

        b.rehome(volume: 0.5, now: 200)
        run(&b, from: 200, to: 215) { _, _ in -50 }
        run(&b, from: 215, to: 260) { _, _ in -20 }
        check(b.steps == 3 && abs(b.volume - 0.6875) < 1e-9, "clamped at +3 steps")
        run(&b, from: 260, to: 300) { _, _ in -90 }
        check(b.steps == -3 && abs(b.volume - 0.3125) < 1e-9, "clamped at -3 steps")

        // Playback dominates the mic: each volume step adds 4 dB to the floor.
        b.rehome(volume: 0.5, now: 400)
        let coupled: (Double, Double) -> Double = { t, v in -40 + (v - 0.5) * 16 * 4 + (t >= 415 ? 3.5 : 0) }
        run(&b, from: 400, to: 520, floor: coupled)
        check(b.steps == 1, "own sound in the mic does not run away (steps \(b.steps))")

        run(&b, from: 520, to: 580) { t, v in -40 + (v - 0.5) * 16 * 4 }
        check(b.steps == 0 && abs(b.volume - 0.5) < 1e-9, "and comes back when the noise goes")

        // A noise that is gone again by the time the move finishes.
        b.rehome(volume: 0.5, now: 800)
        run(&b, from: 800, to: 815) { _, _ in -69 }
        run(&b, from: 815, to: 822) { _, _ in -65 }
        run(&b, from: 822, to: 880) { _, _ in -69 }
        check(b.steps == 0 && abs(b.volume - 0.5) < 1e-9, "short-lived noise does not ratchet the volume up (steps \(b.steps))")

        // Noise that builds up slowly, like an A/C spinning up, then stops.
        // Part of the rise is mistaken for our own sound; that must not leave
        // the volume on the far side of home afterwards.
        for rise in [5.0, 15, 20, 25, 30, 60] {
            for change in [8.0, -8.0] {
                b.rehome(volume: 0.5, now: 1000)
                run(&b, from: 1000, to: 1015) { _, _ in -50 }
                run(&b, from: 1015, to: 1120) { t, _ in -50 + change * min(1, (t - 1015) / rise) }
                check(b.steps * Int(change) > 0, "\(change) dB over \(Int(rise)) s moves the right way (steps \(b.steps))")
                run(&b, from: 1120, to: 1220) { _, _ in -50 }
                check(b.steps == 0 && abs(b.volume - 0.5) < 1e-9, "and is back at home after it (steps \(b.steps))")
            }
        }

        let saved = SavedHome(home: 0.5, volume: 0.625)
        check(saved.home(ifStillAt: 0.626) == 0.5, "volume as we left it: old home is restored")
        check(saved.home(ifStillAt: 0.4) == nil, "volume changed since: old home is dropped")
        check(SavedHome(home: 7, volume: 0.625).home(ifStillAt: 0.625) == nil, "nonsense home is dropped")

        b.rehome(volume: 0.5, now: 600)
        run(&b, from: 600, to: 615) { _, _ in -50 }
        b.rehome(volume: 0.75, now: 615)
        run(&b, from: 615, to: 660) { _, _ in -45 }
        check(b.home == 0.75 && b.steps == 0, "manual change becomes home at the level heard after it")

        b.rehome(volume: 0, now: 700)
        run(&b, from: 700, to: 715) { _, _ in -50 }
        run(&b, from: 715, to: 750) { _, _ in -30 }
        check(b.volume == 0, "volume at zero stays at zero")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
