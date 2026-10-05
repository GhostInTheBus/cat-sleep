import Foundation

/// Rolling window of mic levels; the floor is a low percentile so gaps in
/// speech reveal the steady room noise underneath.
struct NoiseFloor {
    let capacity: Int
    let percentile: Double
    private var samples: [Double] = []
    private var next = 0

    init(capacity: Int = 50, percentile: Double = 0.10) {
        self.capacity = capacity
        self.percentile = percentile
    }

    mutating func add(_ dB: Double) {
        if samples.count < capacity {
            samples.append(dB)
        } else {
            samples[next] = dB
            next = (next + 1) % capacity
        }
    }

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        next = 0
    }

    /// nil until the window is full.
    var value: Double? {
        guard samples.count == capacity else { return nil }
        return samples.sorted()[Int(Double(capacity) * percentile)]
    }
}
