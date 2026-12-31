// Ansichten, Werkzeugleiste, Blätter (Grundsätze in Core.swift)
import Foundation
import UIKit

// MARK: Farben

public protocol ShapeStyle { associatedtype Resolved: ShapeStyle = Never; func resolve(in environment: EnvironmentValues) -> Self.Resolved }
extension Never: ShapeStyle { public typealias Resolved = Never }
extension ShapeStyle where Resolved == Never { public func resolve(in environment: EnvironmentValues) -> Never { nie() } }
@_documentation(visibility: private) open class AnyColorBox { let ui: UIColor; init(_ c: UIColor) { ui = c } }
@frozen public struct Color: Hashable, ShapeStyle, View {
    var provider: AnyColorBox
    public init(uiColor: UIColor) { provider = AnyColorBox(uiColor) }
    public static func == (a: Color, b: Color) -> Bool { a.provider.ui == b.provider.ui }
    public func hash(into h: inout Hasher) { h.combine(provider.ui) }
    public typealias Resolved = Never
    public typealias Body = Never
}
public struct Material: ShapeStyle {
    let effect: UIBlurEffect.Style
    public static let regular = Material(effect: .systemMaterial), thick = Material(effect: .systemThickMaterial), thin = Material(effect: .systemThinMaterial)
    public typealias Resolved = Never
}
extension Material: @unchecked Sendable {}

// MARK: Text und Bild

@frozen public struct LocalizedStringKey: Equatable, ExpressibleByStringInterpolation {
    var key: String
    var hasFormatting: Bool = false
    private var arguments: [FormatArgument] = []
    public init(_ value: String) { key = value }
    @_semantics("swiftui.localized_string_key.init_literal") public init(stringLiteral value: String) { key = value }
    @_semantics("swiftui.localized_string_key.init_interpolation") public init(stringInterpolation s: StringInterpolation) { key = s.t }
    @usableFromInline struct FormatArgument: Equatable { @usableFromInline static func == (a: FormatArgument, b: FormatArgument) -> Bool { true } }
    public struct StringInterpolation: StringInterpolationProtocol {
        var t = ""
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { t += literal }
        public mutating func appendInterpolation(_ string: String) { t += string }
    }
}
open class AnyTextStorage { let s: String; init(_ s: String) { self.s = s } }
@frozen public struct Text: Equatable, View {
    @usableFromInline @frozen enum Storage: Equatable {
        case verbatim(String), anyTextStorage(AnyTextStorage)
        var string: String { switch self { case let .verbatim(s): return s; case let .anyTextStorage(a): return a.s } }
        @usableFromInline static func == (a: Storage, b: Storage) -> Bool { a.string == b.string }
    }
    @usableFromInline var storage: Storage
    @usableFromInline var modifiers: [AnyObject] = []
    @inlinable public init(verbatim content: String) { storage = .verbatim(content) }
    @_disfavoredOverload public init<S>(_ content: S) where S: StringProtocol { storage = .verbatim(String(content)) }
    public init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: Bundle? = nil, comment: StaticString? = nil) {
        storage = .anyTextStorage(AnyTextStorage((bundle ?? .main).localizedString(forKey: key.key, value: nil, table: tableName)))
    }
    public static func == (a: Text, b: Text) -> Bool { a.storage == b.storage }
    public typealias Body = Never
}
open class AnyImageProviderBox { let image: UIImage?; init(_ i: UIImage?) { image = i } }
@frozen public struct Image: Equatable, View {
    var provider: AnyImageProviderBox
    public init(_ name: String, bundle: Bundle? = nil) { provider = AnyImageProviderBox(UIImage(named: name, in: bundle, compatibleWith: nil)) }
    public init(systemName: String) { provider = AnyImageProviderBox(UIImage(systemName: systemName)) }
    public init(uiImage: UIImage) { provider = AnyImageProviderBox(uiImage) }
    public static func == (a: Image, b: Image) -> Bool { a.provider.image == b.provider.image }
    public typealias Body = Never
}
public struct Label<Title, Icon>: View where Title: View, Icon: View {
    let title: Title, icon: Icon
    nonisolated public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) { self.title = title(); self.icon = icon() }
    public typealias Body = Never
}
extension Label where Title == Text, Icon == Image {
    nonisolated public init(_ titleKey: LocalizedStringKey, systemImage name: String) { self.init { Text(titleKey) } icon: { Image(systemName: name) } }
    @_disfavoredOverload nonisolated public init<S>(_ title: S, systemImage name: String) where S: StringProtocol { self.init { Text(title) } icon: { Image(systemName: name) } }
}
public struct Button<Label>: View where Label: View {
    let action: () -> Void, label: Label
    nonisolated public init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) { self.action = action; self.label = label() }
    public typealias Body = Never
}
extension Button where Label == Text {
    nonisolated public init(_ titleKey: LocalizedStringKey, action: @escaping () -> Void) { self.init(action: action) { Text(titleKey) } }
    @_disfavoredOverload nonisolated public init<S>(_ title: S, action: @escaping () -> Void) where S: StringProtocol { self.init(action: action) { Text(title) } }
}
public struct ForEach<Data, ID, Content> where Data: RandomAccessCollection, ID: Hashable {
    public var data: Data
    public var content: (Data.Element) -> Content
    let id: KeyPath<Data.Element, ID>
    public init(_ukData data: Data, id: KeyPath<Data.Element, ID>, content: @escaping (Data.Element) -> Content) { self.data = data; self.id = id; self.content = content }
}
extension ForEach: View where Content: View {
    public typealias Body = Never
    nonisolated public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) { self.init(_ukData: data, id: id, content: content) }
}

// MARK: Navigation und Werkzeugleiste

public struct NavigationPath { var items: [AnyHashable] = []; public init() {}; public var count: Int { items.count }; public var isEmpty: Bool { items.isEmpty } }
public struct NavigationStack<Data, Root>: View where Root: View {
    let root: Root
    nonisolated public init(@ViewBuilder root: () -> Root) where Data == NavigationPath { self.root = root() }
    public typealias Body = Never
}
@preconcurrency @MainActor public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @MainActor @preconcurrency var body: Self.Body { get }
    nonisolated static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs
    nonisolated static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList)
}
extension ToolbarContent {
    nonisolated public static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs { nie() }
    nonisolated public static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList) { nie() }
}
extension ToolbarContent where Body == Never { public var body: Never { nie() } }
extension Never: ToolbarContent {}
public struct ToolbarItemPlacement {
    enum Role { case automatic, principal, primaryAction, leading, trailing, bottom }
    let role: Role
    public static let automatic = Self(role: .automatic), principal = Self(role: .principal), navigation = Self(role: .leading), primaryAction = Self(role: .primaryAction)
    public static let confirmationAction = Self(role: .trailing), cancellationAction = Self(role: .leading), destructiveAction = Self(role: .trailing)
    public static let navigationBarLeading = Self(role: .leading), navigationBarTrailing = Self(role: .trailing), bottomBar = Self(role: .bottom)
}
public struct ToolbarItem<ID, Content>: ToolbarContent where Content: View {
    let placement: ToolbarItemPlacement, content: Content
    public typealias Body = Never
}
extension ToolbarItem where ID == () {
    nonisolated public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) { self.placement = placement; self.content = content() }
}
public struct TupleToolbarContent<T>: ToolbarContent { let value: T; nonisolated public init(_ value: T) { self.value = value }; public typealias Body = Never }
struct ToolbarModifier<C: ToolbarContent>: ViewModifier { let items: C; typealias Body = Never }
struct SheetModifier<Item: Identifiable, C: View>: ViewModifier { let item: Binding<Item?>, onDismiss: (() -> Void)?, content: (Item) -> C; typealias Body = Never }
struct PresentationModifier: ViewModifier { var detents: Swift.Set<PresentationDetent>?, background: Any?; typealias Body = Never }
extension View {
    nonisolated public func toolbar<Content>(content: () -> Content) -> some View where Content: ToolbarContent { modifier(ToolbarModifier(items: content())) }
    nonisolated public func sheet<Item, Content>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some View where Item: Identifiable, Content: View {
        modifier(SheetModifier(item: item, onDismiss: onDismiss, content: content))
    }
    nonisolated public func presentationDetents(_ detents: Swift.Set<PresentationDetent>) -> some View { modifier(PresentationModifier(detents: detents, background: nil)) }
    nonisolated public func presentationBackground<S>(_ style: S) -> some View where S: ShapeStyle { modifier(PresentationModifier(detents: nil, background: style)) }
}
public struct PresentationDetent: Hashable {
    enum Kind: Hashable { case medium, large, fraction(CGFloat), height(CGFloat) }
    let kind: Kind
    public static let medium = Self(kind: .medium), large = Self(kind: .large)
    public static func fraction(_ fraction: CGFloat) -> PresentationDetent { Self(kind: .fraction(fraction)) }
    public static func height(_ height: CGFloat) -> PresentationDetent { Self(kind: .height(height)) }
}
