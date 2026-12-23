import AVFoundation
import Accelerate

/// Reports the input level in dBFS five times a second. Samples are reduced
/// to a sum of squares inside the tap and never stored.
final class MicMonitor {
    var onLevel: ((Double) -> Void)?
    var onConfigChange: (() -> Void)?
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func start() throws {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // While devices are switching the node can still describe the old one.
        guard format.sampleRate > 0, format.channelCount > 0,
              input.inputFormat(forBus: 0).sampleRate == format.sampleRate else {
            throw NSError(domain: "CatSleep", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "input has no usable format"])
        }
        let framesPerReport = Int(format.sampleRate / 5)
        var sumSquares = 0.0
        var frames = 0
        try catchingObjC {
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                guard let data = buffer.floatChannelData else { return }
                let count = Int(buffer.frameLength)
                var sum: Float = 0
                vDSP_svesq(data[0], 1, &sum, vDSP_Length(count))
                sumSquares += Double(sum)
                frames += count
                guard frames >= framesPerReport else { return }
                let dB = 10 * log10(sumSquares / Double(frames) + 1e-12)
                sumSquares = 0
                frames = 0
                DispatchQueue.main.async { self?.onLevel?(dB) }
            }
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.onConfigChange?() }
        do {
            var startError: Error?
            try catchingObjC {
                engine.prepare()
                do { try engine.start() } catch { startError = error }
            }
            if let startError { throw startError }
        } catch {
            input.removeTap(onBus: 0)
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            throw error
        }
        self.engine = engine
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }
}

private func catchingObjC(_ block: () -> Void) throws {
    var error: NSError?
    if !CatSleepTry(block, &error) {
        throw error ?? NSError(domain: "CatSleep", code: 2)
    }
}
