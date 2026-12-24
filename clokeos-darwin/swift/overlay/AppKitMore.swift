// Zwei Funktionen aus Apples Swift-Zusatz für AppKit (Modulname "AppKit")
import CoreFoundation

extension CGRect {
  public func fill(using operation: NSCompositingOperation = .sourceOver) { __NSRectFillUsingOperation(self, operation) }
}
extension NSSound {
  public static func beep() { __NSBeep() }
}
