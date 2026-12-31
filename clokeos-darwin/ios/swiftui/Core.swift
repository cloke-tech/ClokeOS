// SwiftUI für ClokeOS (docs/ios-apps.md, "SwiftUI"): eigene, kleine Fassung über unserem UIKit. Namen, Signaturen und die Felder der @frozen-Typen
// folgen der veröffentlichten .swiftinterface (sonst stimmen Symbole und Speicherlayout fertiger Programme nicht); der Inhalt ist eigener.
// Apples Attributgraph gibt es hier nicht: Host.swift wertet body aus und baut daraus UIKit-Ansichten. Die _make-Funktionen sind nur Platzhalter.
import Foundation
import UIKit
import Combine
import CoreData
import os

public struct _GraphValue<Value> {}
public struct _GraphInputs {}
public struct _ViewInputs {}
public struct _ViewOutputs {}
public struct _ViewListInputs {}
public struct _ViewListOutputs {}
public struct _ViewListCountInputs {}
public struct _DynamicPropertyBuffer {}
public struct _ToolbarInputs {}
public struct _ToolbarOutputs {}
public struct _ToolbarItemList {}
func nie() -> Never { fatalError("SwiftUI (ClokeOS): attribute graph is not available") }

// MARK: View

@preconcurrency @MainActor public protocol View {
    nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs
    nonisolated static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs
    nonisolated static func _viewListCount(inputs: _ViewListCountInputs) -> Int?
    associatedtype Body: View
    @ViewBuilder @MainActor @preconcurrency var body: Self.Body { get }
}
extension View {
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { nie() }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { nie() }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { nil }
}
extension Never: View { public typealias Body = Never; public var body: Never { nie() } }
extension View where Body == Never { public var body: Never { nie() } }

@resultBuilder public struct ViewBuilder {
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<Content>(_ content: Content) -> Content where Content: View { content }
}
@frozen public struct EmptyView: View { public init() {}; public typealias Body = Never }

@_documentation(visibility: private) open class AnyViewStorageBase { init() {} ; @MainActor func boxes(_ c: Ctx, _ n: Node) -> [Box] { [] }; var value: Any { () } }
final class AnyViewStorage<V: View>: AnyViewStorageBase {
    let v: V; init(_ v: V) { self.v = v; super.init() }
    override func boxes(_ c: Ctx, _ n: Node) -> [Box] { render(v, c, n.child(0, V.self)) }
    override var value: Any { v }
}
@frozen public struct AnyView: View {
    internal var storage: AnyViewStorageBase
    nonisolated public init<V>(_ view: V) where V: View { storage = AnyViewStorage(view) }
    public typealias Body = Never
}

// MARK: Modifier

@preconcurrency @MainActor public protocol ViewModifier {
    nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs
    nonisolated static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs
    nonisolated static func _viewListCount(inputs: _ViewListCountInputs, body: (_ViewListCountInputs) -> Int?) -> Int?
    associatedtype Body: View
    @ViewBuilder @MainActor @preconcurrency func body(content: Self.Content) -> Self.Body
    typealias Content = _ViewModifier_Content<Self>
}
public struct _Graph {}
extension ViewModifier {
    nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs { nie() }
    nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs { nie() }
    nonisolated public static func _viewListCount(inputs: _ViewListCountInputs, body: (_ViewListCountInputs) -> Int?) -> Int? { nil }
}
extension ViewModifier where Body == Never { public func body(content: Self.Content) -> Never { nie() } }
public struct _ViewModifier_Content<Modifier>: View where Modifier: ViewModifier {
    let boxes: @MainActor (Ctx, Node) -> [Box]
    public typealias Body = Never
}
@frozen public struct ModifiedContent<Content, Modifier> {
    public typealias Body = Never
    public var content: Content
    public var modifier: Modifier
    @inlinable nonisolated public init(content: Content, modifier: Modifier) { self.content = content; self.modifier = modifier }
}
extension ModifiedContent: View where Content: View, Modifier: ViewModifier {}
extension View { @inlinable nonisolated public func modifier<T>(_ modifier: T) -> ModifiedContent<Self, T> { .init(content: self, modifier: modifier) } }

@frozen public enum Edge: Int8, CaseIterable {
    case top, leading, bottom, trailing
    @frozen public struct Set: OptionSet {
        public typealias Element = Edge.Set
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1), leading = Set(rawValue: 2), bottom = Set(rawValue: 4), trailing = Set(rawValue: 8)
        public static let all = Set(rawValue: 15), horizontal = Set(rawValue: 10), vertical = Set(rawValue: 5)
        public init(_ e: Edge) { self.init(rawValue: 1 << e.rawValue) }
    }
}
@frozen public struct EdgeInsets: Equatable {
    public var top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat
    @inlinable public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) { self.top = top; self.leading = leading; self.bottom = bottom; self.trailing = trailing }
    @inlinable public init() { self.init(top: 0, leading: 0, bottom: 0, trailing: 0) }
}
@frozen public struct _PaddingLayout: ViewModifier {
    public var edges: Edge.Set
    public var insets: EdgeInsets?
    @inlinable nonisolated public init(edges: Edge.Set = .all, insets: EdgeInsets?) { self.edges = edges; self.insets = insets }
    public typealias Body = Never
}
@frozen public struct _EnvironmentKeyWritingModifier<Value>: ViewModifier {
    public var keyPath: WritableKeyPath<EnvironmentValues, Value>
    public var value: Value
    @inlinable nonisolated public init(keyPath: WritableKeyPath<EnvironmentValues, Value>, value: Value) { self.keyPath = keyPath; self.value = value }
    public typealias Body = Never
}
extension View {
    @inlinable nonisolated public func environment<V>(_ keyPath: WritableKeyPath<EnvironmentValues, V>, _ value: V) -> some View {
        modifier(_EnvironmentKeyWritingModifier(keyPath: keyPath, value: value))
    }
}

// MARK: Umgebung

public protocol EnvironmentKey { associatedtype Value; static var defaultValue: Self.Value { get }; static func _valuesEqual(_ lhs: Self.Value, _ rhs: Self.Value) -> Bool }
public struct EnvironmentValues: CustomStringConvertible {
    var d: [ObjectIdentifier: Any] = [:]
    public init() {}
    public subscript<K>(key: K.Type) -> K.Value where K: EnvironmentKey {
        get { d[ObjectIdentifier(key)].map { $0 as! K.Value } ?? K.defaultValue }
        set { d[ObjectIdentifier(key)] = newValue }
    }
    public var description: String { "\(d)" }
}
private struct TintKey: EnvironmentKey { static var defaultValue: Color? { nil } }
private struct DismissKey: EnvironmentKey { static var defaultValue: DismissAction { DismissAction(run: {}) } }
private struct ContextKey: EnvironmentKey { static let defaultValue = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType) }
extension EnvironmentValues {
    public var tintColor: Color? { get { self[TintKey.self] } set { self[TintKey.self] = newValue } }
    public internal(set) var dismiss: DismissAction { get { self[DismissKey.self] } set { self[DismissKey.self] = newValue } }
    public var managedObjectContext: NSManagedObjectContext { get { self[ContextKey.self] } set { self[ContextKey.self] = newValue } }
}
@preconcurrency @MainActor public struct DismissAction {
    let run: () -> Void
    nonisolated init(run: @escaping () -> Void) { self.run = run }
    @MainActor @preconcurrency public func callAsFunction() { run() }
}
@_silgen_name("os_log_create") private func logCreate(_ s: UnsafePointer<CChar>, _ c: UnsafePointer<CChar>) -> OSLog
public enum Log { private static let l = logCreate("com.apple.runtime-issues", "SwiftUI"); public static var runtimeIssuesLog: OSLog { l } }

// MARK: Zustand

public protocol DynamicProperty {
    static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs)
    static var _propertyBehaviors: UInt32 { get }
    static var _propertyStorageSize: Int? { get }
    mutating func update()
}
extension DynamicProperty {
    public static func _makeProperty<V>(in buffer: inout _DynamicPropertyBuffer, container: _GraphValue<V>, fieldOffset: Int, inputs: inout _GraphInputs) { nie() }
    public static var _propertyBehaviors: UInt32 { 0 }
    public static var _propertyStorageSize: Int? { nil }
    public mutating func update() {}
}
// Host.swift ruft install vor jedem body auf: slot bleibt für diese Stelle im Baum erhalten
protocol Installable { mutating func install(_ slot: inout Any?, _ c: Ctx) }

open class AnyLocationBase { init() {} }
open class AnyLocation<Value>: AnyLocationBase { func get() -> Value { nie() }; func set(_ v: Value) { nie() } }
final class Cell<Value>: AnyLocation<Value> {
    var v: Value; let changed: () -> Void
    init(_ v: Value, _ changed: @escaping () -> Void) { self.v = v; self.changed = changed }
    override func get() -> Value { v }
    override func set(_ n: Value) { v = n; changed() }
}
final class FuncLocation<Value>: AnyLocation<Value> {
    let g: () -> Value, s: (Value) -> Void
    init(_ g: @escaping () -> Value, _ s: @escaping (Value) -> Void) { self.g = g; self.s = s }
    override func get() -> Value { g() }
    override func set(_ n: Value) { s(n) }
}
@frozen public struct PropertyList { @usableFromInline var elements: AnyObject?; @inlinable init() { elements = nil } }
@frozen public struct Transaction { @usableFromInline var plist: PropertyList; @inlinable public init() { plist = PropertyList() } }
@frozen @propertyWrapper @dynamicMemberLookup public struct Binding<Value> {
    public var transaction: Transaction
    var location: AnyLocation<Value>
    var _value: Value
    init(_ l: AnyLocation<Value>) { transaction = Transaction(); location = l; _value = l.get() }
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { self.init(FuncLocation(get, set)) }
    public static func constant(_ value: Value) -> Binding<Value> { Binding(FuncLocation({ value }, { _ in })) }
    public var wrappedValue: Value { get { location.get() } nonmutating set { location.set(newValue) } }
    public var projectedValue: Binding<Value> { self }
    public subscript<Subject>(dynamicMember keyPath: WritableKeyPath<Value, Subject>) -> Binding<Subject> {
        let l = location; return Binding<Subject>(FuncLocation({ l.get()[keyPath: keyPath] }, { var v = l.get(); v[keyPath: keyPath] = $0; l.set(v) }))
    }
}
@frozen @propertyWrapper public struct State<Value>: DynamicProperty, Installable {
    @usableFromInline internal var _value: Value
    @usableFromInline internal var _location: AnyLocation<Value>?
    public init(wrappedValue value: Value) { _value = value; _location = nil }
    public var wrappedValue: Value { get { _location?.get() ?? _value } nonmutating set { _location?.set(newValue) } }
    public var projectedValue: Binding<Value> { Binding(_location ?? FuncLocation({ [_value] in _value }, { _ in })) }
    mutating func install(_ slot: inout Any?, _ c: Ctx) {
        if let l = slot as? Cell<Value> { _location = l } else { let l = Cell(_value, c.changed); slot = l; _location = l }
    }
}
@frozen @propertyWrapper public struct Environment<Value>: DynamicProperty, Installable {
    @usableFromInline @frozen internal enum Content { case keyPath(KeyPath<EnvironmentValues, Value>); case value(Value) }
    @usableFromInline internal var content: Environment<Value>.Content
    @inlinable public init(_ keyPath: KeyPath<EnvironmentValues, Value>) { content = .keyPath(keyPath) }
    public var wrappedValue: Value { switch content { case let .value(v): return v; case let .keyPath(k): return EnvironmentValues()[keyPath: k] } }
    mutating func install(_ slot: inout Any?, _ c: Ctx) { if case let .keyPath(k) = content { content = .value(c.env[keyPath: k]) } }
}
final class Watch { let o: AnyObject; let token: AnyObject; init(_ o: AnyObject, _ t: AnyObject) { self.o = o; token = t } }
@propertyWrapper @preconcurrency @MainActor @frozen public struct ObservedObject<ObjectType>: @preconcurrency DynamicProperty, @preconcurrency Installable where ObjectType: ObservableObject {
    @dynamicMemberLookup @preconcurrency @MainActor @frozen public struct Wrapper {
        internal let root: ObjectType
        public subscript<Subject>(dynamicMember keyPath: ReferenceWritableKeyPath<ObjectType, Subject>) -> Binding<Subject> {
            let r = root; return Binding(FuncLocation({ r[keyPath: keyPath] }, { r[keyPath: keyPath] = $0 }))
        }
    }
    @usableFromInline internal var _seed: Int = 0
    @MainActor @preconcurrency public init(wrappedValue: ObjectType) { self.wrappedValue = wrappedValue }
    @MainActor @preconcurrency public var wrappedValue: ObjectType
    @MainActor @preconcurrency public var projectedValue: Wrapper { Wrapper(root: wrappedValue) }
    mutating func install(_ slot: inout Any?, _ c: Ctx) {
        if let w = slot as? Watch, w.o === wrappedValue { return }
        let ch = c.changed; slot = Watch(wrappedValue, wrappedValue.objectWillChange.sink { _ in ch() })
    }
}

// MARK: Core Data

final class Fetch<Result: NSFetchRequestResult> {
    var items: [Result] = []; var token: NSObjectProtocol?
    deinit { if let t = token { NotificationCenter.default.removeObserver(t) } }
}
@propertyWrapper @preconcurrency @MainActor public struct FetchRequest<Result>: @preconcurrency DynamicProperty, @preconcurrency Installable where Result: NSFetchRequestResult {
    let request: NSFetchRequest<Result>; var fetch = Fetch<Result>()
    public init(fetchRequest: NSFetchRequest<Result>, animation: Animation? = nil) { request = fetchRequest }
    @MainActor @preconcurrency public var wrappedValue: FetchedResults<Result> { FetchedResults(items: fetch.items) }
    mutating func install(_ slot: inout Any?, _ c: Ctx) {
        if let f = slot as? Fetch<Result> { fetch = f } else {
            let f = Fetch<Result>(), ch = c.changed; slot = f; fetch = f
            f.token = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: c.env.managedObjectContext, queue: nil) { _ in ch() }
        }
        do { fetch.items = try c.env.managedObjectContext.fetch(request) } catch { NSLog("SwiftUI: FetchRequest: %@", "\(error)") }
    }
}
@preconcurrency @MainActor public struct FetchedResults<Result>: @preconcurrency RandomAccessCollection where Result: NSFetchRequestResult {
    let items: [Result]
    nonisolated public var startIndex: Int { 0 }
    @MainActor @preconcurrency public var endIndex: Int { items.count }
    @MainActor @preconcurrency public subscript(position: Int) -> Result { items[position] }
}
@frozen public struct Animation: Equatable { var box: AnyObject; public static func == (a: Animation, b: Animation) -> Bool { a.box === b.box } }
@frozen @propertyWrapper public struct Namespace: DynamicProperty { @usableFromInline var id: Int = 0; @inlinable public init() {}; public var wrappedValue: Namespace.ID { ID(id: id) }; @frozen public struct ID: Hashable { var id: Int } }
