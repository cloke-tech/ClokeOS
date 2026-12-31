// Swift-Teil von UIKit für ClokeOS (docs/ios-apps.md, "Swift apps"): was Swift-Programme aus dem Modul UIKit linken und Objective-C nicht
// liefert. Nur der Grundstock; die Wertetypen (UIListContentConfiguration, UIButton.Configuration, Diffable Data Source ...) fehlen.
// Signaturen müssen denen der .swiftinterface im SDK gleichen, sonst stimmen die Symbolnamen nicht; der Inhalt ist eigener.
@_exported import UIKit
import Foundation
@_implementationOnly import UKSwift

@_silgen_name("UIApplicationMain")
private func cMain(_ argc: Int32, _ argv: UnsafeMutableRawPointer?, _ principal: NSString?, _ delegate: NSString?) -> Int32

public func UIApplicationMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<Int8>>!, _ principalClassName: String?,
                              _ delegateClassName: String?) -> Int32 {
    cMain(argc, UnsafeMutableRawPointer(argv), principalClassName as NSString?, delegateClassName as NSString?)
}
public func UIApplicationMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<Int8>?>, _ principalClassName: String?,
                              _ delegateClassName: String?) -> Int32 {
    cMain(argc, UnsafeMutableRawPointer(argv), principalClassName as NSString?, delegateClassName as NSString?)
}

extension UIEdgeInsets: Equatable {
    public static func == (a: UIEdgeInsets, b: UIEdgeInsets) -> Bool { a.top == b.top && a.left == b.left && a.bottom == b.bottom && a.right == b.right }
}
extension NSDirectionalEdgeInsets: Equatable {
    public static func == (a: NSDirectionalEdgeInsets, b: NSDirectionalEdgeInsets) -> Bool {
        a.top == b.top && a.leading == b.leading && a.bottom == b.bottom && a.trailing == b.trailing
    }
}
extension UIOffset: Equatable {
    public static func == (a: UIOffset, b: UIOffset) -> Bool { a.horizontal == b.horizontal && a.vertical == b.vertical }
}

extension UIAction {
    @_disfavoredOverload @MainActor @preconcurrency
    public convenience init(title: String = "", image: UIImage? = nil, identifier: UIAction.Identifier? = nil, discoverabilityTitle: String? = nil,
                            attributes: UIMenuElement.Attributes = [], state: UIMenuElement.State = .off, handler: @escaping UIActionHandler) {
        self.init(ukTitle: title, subtitle: nil, image: image, identifier: identifier, discoverability: discoverabilityTitle, attributes: attributes,
                  state: state, handler: handler)
    }
    @available(iOS 15.0, *) @_disfavoredOverload @MainActor @preconcurrency
    public convenience init(title: String = "", subtitle: String? = nil, image: UIImage? = nil, identifier: UIAction.Identifier? = nil,
                            discoverabilityTitle: String? = nil, attributes: UIMenuElement.Attributes = [], state: UIMenuElement.State = .off,
                            handler: @escaping UIActionHandler) {
        self.init(ukTitle: title, subtitle: subtitle, image: image, identifier: identifier, discoverability: discoverabilityTitle, attributes: attributes,
                  state: state, handler: handler)
    }
    @available(iOS 17.0, *) @_disfavoredOverload @MainActor @preconcurrency
    public convenience init(title: String = "", subtitle: String? = nil, image: UIImage? = nil, selectedImage: UIImage? = nil,
                            identifier: UIAction.Identifier? = nil, discoverabilityTitle: String? = nil, attributes: UIMenuElement.Attributes = [],
                            state: UIMenuElement.State = .off, handler: @escaping UIActionHandler) {
        // selectedImage kennt unser UIKit noch nicht
        self.init(ukTitle: title, subtitle: subtitle, image: image, identifier: identifier, discoverability: discoverabilityTitle, attributes: attributes,
                  state: state, handler: handler)
    }
}

extension UIMenu {
    @_disfavoredOverload @MainActor @preconcurrency
    public convenience init(title: String = "", image: UIImage? = nil, identifier: UIMenu.Identifier? = nil, options: UIMenu.Options = [],
                            children: [UIMenuElement] = []) {
        self.init(ukTitle: title, image: image, identifier: identifier, options: options, children: children)
    }
    @available(iOS 15.0, *) @_disfavoredOverload @MainActor @preconcurrency
    public convenience init(title: String = "", subtitle: String? = nil, image: UIImage? = nil, identifier: UIMenu.Identifier? = nil,
                            options: UIMenu.Options = [], children: [UIMenuElement] = []) {
        self.init(ukTitle: title, image: image, identifier: identifier, options: options, children: children)
    }
}

extension UIButton {
    @available(iOS 14.0, *) @MainActor @preconcurrency
    public convenience init(type buttonType: UIButton.ButtonType = .system, primaryAction: UIAction?) {
        self.init(ukType: buttonType, primaryAction: primaryAction)
    }
}

extension UIBarButtonItem {
    @available(iOS 14.0, *) @MainActor @preconcurrency
    public convenience init(systemItem: UIBarButtonItem.SystemItem, primaryAction: UIAction? = nil, menu: UIMenu? = nil) {
        self.init(ukItem: systemItem, primaryAction: primaryAction, menu: menu)
    }
    @available(iOS 14.0, *) @MainActor @preconcurrency
    public convenience init(title: String? = nil, image: UIImage? = nil, primaryAction: UIAction? = nil, menu: UIMenu? = nil) {
        self.init(ukTitle: title, image: image, primaryAction: primaryAction, menu: menu)
    }
}

extension IndexPath {
    public init(row: Int, section: Int) { self.init(indexes: [section, row]) }
    public init(item: Int, section: Int) { self.init(indexes: [section, item]) }
    public var section: Int { get { self[0] } set { self[0] = newValue } }
    public var row: Int { get { self[1] } set { self[1] = newValue } }
    public var item: Int { get { self[1] } set { self[1] = newValue } }
}
// Aus Foundation, dort noch nicht vorhanden (wie UIKit/UKExtra.m: flach gesucht)
extension IndexPath {
    @_silgen_name("$s10Foundation9IndexPathV19_bridgeToObjectiveCSo07NSIndexC0CyF")
    public func _ukNS() -> NSIndexPath { let a = Array(self); return a.withUnsafeBufferPointer { NSIndexPath(indexes: $0.baseAddress, length: a.count) } }
    @_silgen_name("$s10Foundation9IndexPathV36_unconditionallyBridgeFromObjectiveCyACSo07NSIndexC0CSgFZ")
    public static func _ukFrom(_ p: NSIndexPath?) -> IndexPath { guard let p = p else { return IndexPath() }; return IndexPath(indexes: (0..<p.length).map { p.index(atPosition: $0) }) }
}
extension Date {
    @_silgen_name("$s10Foundation4DateV9formattedSSyF")
    public func _ukFormatted() -> String { let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f.string(from: self) }
}
