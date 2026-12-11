// Swift-Testprogramm für das Foundation-Overlay auf ClokeOS (swift/swifttest.sh baut daraus SwiftTest.app)
import AppKit
import Foundation

struct Item: Codable, Equatable { var name: String; var count: Int; var tags: [String] }

func log(_ s: String) { print(s); fflush(stdout) }

let items = [Item(name: "Äpfel", count: 3, tags: ["obst", "rot"]), Item(name: "Brot", count: 1, tags: [])]
let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
let data = try! enc.encode(items)
let json = String(decoding: data, as: UTF8.self)
log("JSON: \(json)")
let back = try! JSONDecoder().decode([Item].self, from: data)
log("Rundreise: \(back == items ? "OK" : "FEHLER") (\(back.count) Einträge)")
let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("swifttest.json")
try! data.write(to: url)
let text = try! String(contentsOf: url, encoding: .utf8)
log("Datei \(url.path): \(text == json ? "gleich" : "anders")")

class Delegate: NSObject, NSApplicationDelegate {
  var window: NSWindow!
  var field: NSTextField!
  func applicationDidFinishLaunching(_ n: Notification) {
    window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 420, height: 160),
                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Swift-Test"
    field = NSTextField(frame: NSRect(x: 20, y: 90, width: 380, height: 24))
    field.stringValue = "\(back.count) Einträge: \(back.map { $0.name }.joined(separator: ", "))"
    let b = NSButton(frame: NSRect(x: 20, y: 30, width: 160, height: 32))
    b.title = "JSON zeigen"; b.bezelStyle = .rounded; b.target = self; b.action = #selector(show)
    window.contentView!.addSubview(field); window.contentView!.addSubview(b)
    window.makeKeyAndOrderFront(nil)
    log("Fenster offen")
  }
  @objc func show() { field.stringValue = json; log("Knopf gedrückt") }
  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
let d = Delegate(); app.delegate = d
app.setActivationPolicy(.regular)
app.run()
