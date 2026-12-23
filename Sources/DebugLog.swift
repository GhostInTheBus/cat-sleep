import Foundation

/// Appends timestamped lines to ~/Library/Logs/CatSleep.log (levels only, never audio).
final class DebugLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/CatSleep.log")
    private let handle: FileHandle?
    private let formatter = DateFormatter()

    init() {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: Self.url.path)[.size] as? Int) ?? 0
        if size == 0 || size > 5_000_000 {
            fm.createFile(atPath: Self.url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: Self.url)
        _ = try? handle?.seekToEnd()
        formatter.dateFormat = "HH:mm:ss"
    }

    func write(_ line: String) {
        handle?.write(Data("\(formatter.string(from: Date())) \(line)\n".utf8))
    }
}
