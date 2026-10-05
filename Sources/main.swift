import AppKit

let arguments = CommandLine.arguments
if arguments.contains("--probe") {
    Audio.probe()
    for symbol in ["ear", "ear.fill"] {
        print("symbol \(symbol): \(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate(debug: arguments.contains("--debug") || UserDefaults.standard.bool(forKey: "debug"))
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
