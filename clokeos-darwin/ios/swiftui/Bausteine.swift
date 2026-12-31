// Bausteine: Stapel, Rahmen, Formen, Schriften, Listen, UIViewRepresentable (Grundsätze in Core.swift, Darstellung in Host.swift)
import Foundation
import UIKit

// MARK: Ausrichtung und Stapel

@frozen public enum Axis: Int8, CaseIterable {
    case horizontal, vertical
    @frozen public struct Set: OptionSet { public typealias Element = Axis.Set; public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) }
}
@frozen public enum VerticalEdge: Int8, CaseIterable, Codable {
    case top, bottom
    @frozen public struct Set: OptionSet { public typealias Element = VerticalEdge.Set; public let rawValue: Int8; public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1), bottom = Set(rawValue: 2), all = Set(rawValue: 3) }
}
@frozen public struct AlignmentKey: Hashable, Comparable { let bits: UInt; init(_ b: UInt) { bits = b }; public static func < (a: AlignmentKey, b: AlignmentKey) -> Bool { a.bits < b.bits } }
@frozen public struct HorizontalAlignment: Equatable { public let key: AlignmentKey
    public static let leading = Self(key: .init(0)), center = Self(key: .init(1)), trailing = Self(key: .init(2)); var f: CGFloat { CGFloat(min(key.bits, 2)) / 2 } }
@frozen public struct VerticalAlignment: Equatable { public let key: AlignmentKey
    public static let top = Self(key: .init(0)), center = Self(key: .init(1)), bottom = Self(key: .init(2)), firstTextBaseline = Self(key: .init(3)), lastTextBaseline = Self(key: .init(4))
    var f: CGFloat { key.bits > 2 ? 0.5 : CGFloat(key.bits) / 2 } }
@frozen public struct Alignment: Equatable {
    public var horizontal: HorizontalAlignment, vertical: VerticalAlignment
    @inlinable public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) { self.horizontal = horizontal; self.vertical = vertical }
    public static let center = Self(horizontal: .center, vertical: .center), leading = Self(horizontal: .leading, vertical: .center), trailing = Self(horizontal: .trailing, vertical: .center)
    public static let top = Self(horizontal: .center, vertical: .top), bottom = Self(horizontal: .center, vertical: .bottom), topLeading = Self(horizontal: .leading, vertical: .top)
    public static let topTrailing = Self(horizontal: .trailing, vertical: .top), bottomLeading = Self(horizontal: .leading, vertical: .bottom), bottomTrailing = Self(horizontal: .trailing, vertical: .bottom)
}
public protocol _VariadicView_Root {}
public protocol _VariadicView_UnaryViewRoot: _VariadicView_Root {}
public enum _VariadicView {
    public typealias Root = _VariadicView_Root
    public typealias UnaryViewRoot = _VariadicView_UnaryViewRoot
    @frozen public struct Tree<Root, Content> where Root: _VariadicView_Root {
        public var root: Root, content: Content
        @inlinable public init(_ root: Root, @ViewBuilder content: () -> Content) { self.root = root; self.content = content() }
    }
}
@frozen public struct _VStackLayout: _VariadicView.UnaryViewRoot { public var alignment: HorizontalAlignment, spacing: CGFloat?
    @inlinable public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing } }
@frozen public struct _HStackLayout: _VariadicView.UnaryViewRoot { public var alignment: VerticalAlignment, spacing: CGFloat?
    @inlinable public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { self.alignment = alignment; self.spacing = spacing } }
@frozen public struct _ZStackLayout: _VariadicView.UnaryViewRoot { public var alignment: Alignment; @inlinable public init(alignment: Alignment = .center) { self.alignment = alignment } }
@frozen public struct VStack<Content>: View where Content: View { @usableFromInline var _tree: _VariadicView.Tree<_VStackLayout, Content>; public typealias Body = Never
    @inlinable nonisolated public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { _tree = .init(_VStackLayout(alignment: alignment, spacing: spacing), content: content) } }
@frozen public struct HStack<Content>: View where Content: View { @usableFromInline var _tree: _VariadicView.Tree<_HStackLayout, Content>; public typealias Body = Never
    @inlinable nonisolated public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { _tree = .init(_HStackLayout(alignment: alignment, spacing: spacing), content: content) } }
@frozen public struct ZStack<Content>: View where Content: View { @usableFromInline var _tree: _VariadicView.Tree<_ZStackLayout, Content>; public typealias Body = Never
    @inlinable nonisolated public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) { _tree = .init(_ZStackLayout(alignment: alignment), content: content) } }
@frozen public struct Spacer: View { public var minLength: CGFloat?; @inlinable public init(minLength: CGFloat? = nil) { self.minLength = minLength }; public typealias Body = Never }
@frozen public struct TupleView<T>: View { public var value: T; @inlinable nonisolated public init(_ value: T) { self.value = value }; public typealias Body = Never }
@frozen public struct Group<Content> { @usableFromInline var content: Content }
extension Group: View where Content: View { public typealias Body = Never; @inlinable nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() } }
@frozen public struct _ConditionalContent<TrueContent, FalseContent> {
    @frozen public enum Storage { case trueContent(TrueContent), falseContent(FalseContent) }
    public let storage: Storage
}
extension _ConditionalContent: View where TrueContent: View, FalseContent: View { public typealias Body = Never; nonisolated public init(storage: Storage) { self.storage = storage } }
extension Optional: View where Wrapped: View { public typealias Body = Never }
extension ViewBuilder {
    public static func buildBlock<each C>(_ c: repeat each C) -> TupleView<(repeat each C)> where repeat each C: View { TupleView((repeat each c)) }
    public static func buildIf<C>(_ c: C?) -> C? where C: View { c }
    public static func buildEither<T, F>(first: T) -> _ConditionalContent<T, F> where T: View, F: View { .init(storage: .trueContent(first)) }
    public static func buildEither<T, F>(second: F) -> _ConditionalContent<T, F> where T: View, F: View { .init(storage: .falseContent(second)) }
}

// MARK: Formen

public struct Path { let cg: CGPath; public init(_ path: CGPath) { cg = path } }
@preconcurrency public protocol Shape: Sendable, View { nonisolated func path(in rect: CGRect) -> Path }
extension Shape where Body == Never { public var body: Never { nie() } }
public enum RoundedCornerStyle: Sendable { case circular, continuous }
@frozen public struct RoundedRectangle: Shape {
    public var cornerSize: CGSize, style: RoundedCornerStyle
    @inlinable public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) { self.cornerSize = cornerSize; self.style = style }
    @inlinable public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) { self.init(cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style) }
    nonisolated public func path(in r: CGRect) -> Path { Path(CGPath(roundedRect: r, cornerWidth: min(cornerSize.width, r.width / 2), cornerHeight: min(cornerSize.height, r.height / 2), transform: nil)) }
    public typealias Body = Never
}
@frozen public struct Circle: Shape {
    @inlinable public init() {}
    nonisolated public func path(in r: CGRect) -> Path { let d = min(r.width, r.height); return Path(CGPath(ellipseIn: CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d), transform: nil)) }
    public typealias Body = Never
}
@frozen public struct Rectangle: Shape { @inlinable public init() {}; nonisolated public func path(in r: CGRect) -> Path { Path(CGPath(rect: r, transform: nil)) }; public typealias Body = Never }
@frozen public struct FillStyle: Equatable { public var isEOFilled: Bool, isAntialiased: Bool; @inlinable public init(eoFill: Bool = false, antialiased: Bool = true) { isEOFilled = eoFill; isAntialiased = antialiased } }
@frozen public struct HierarchicalShapeStyle: ShapeStyle {
    var id: UInt32; public typealias Resolved = Never
    public static let primary = Self(id: 0), secondary = Self(id: 1), tertiary = Self(id: 2), quaternary = Self(id: 3)
    var ui: UIColor { [UIColor.label, .secondaryLabel, .tertiaryLabel, .quaternaryLabel][Int(min(id, 3))] }
}

// MARK: Modifikatoren

@frozen public struct _ClipEffect<ClipShape>: ViewModifier where ClipShape: Shape { public var shape: ClipShape, style: FillStyle; public typealias Body = Never
    @inlinable nonisolated public init(shape: ClipShape, style: FillStyle = FillStyle()) { self.shape = shape; self.style = style } }
@frozen public struct _OffsetEffect: ViewModifier { public var offset: CGSize; @inlinable nonisolated public init(offset: CGSize) { self.offset = offset }; public typealias Body = Never }
@frozen public struct _FixedSizeLayout: ViewModifier { public typealias Body = Never
    @inlinable nonisolated public init(horizontal: Bool = true, vertical: Bool = true) { self.horizontal = horizontal; self.vertical = vertical }
    @usableFromInline var horizontal: Bool; @usableFromInline var vertical: Bool }
@frozen public struct _FrameLayout: ViewModifier { let width: CGFloat?, height: CGFloat?, alignment: Alignment; public typealias Body = Never
    @usableFromInline nonisolated init(width: CGFloat?, height: CGFloat?, alignment: Alignment) { self.width = width; self.height = height; self.alignment = alignment } }
@frozen public struct _FlexFrameLayout: ViewModifier { public typealias Body = Never
    let minWidth: CGFloat?, idealWidth: CGFloat?, maxWidth: CGFloat?, minHeight: CGFloat?, idealHeight: CGFloat?, maxHeight: CGFloat?, alignment: Alignment
    @usableFromInline nonisolated init(minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment) {
        self.minWidth = minWidth; self.idealWidth = idealWidth; self.maxWidth = maxWidth; self.minHeight = minHeight; self.idealHeight = idealHeight; self.maxHeight = maxHeight; self.alignment = alignment } }
@frozen public struct _BackgroundModifier<Background>: ViewModifier where Background: View { public var background: Background, alignment: Alignment; public typealias Body = Never
    @inlinable nonisolated public init(background: Background, alignment: Alignment = .center) { self.background = background; self.alignment = alignment } }
@frozen public struct _BackgroundStyleModifier<Style>: ViewModifier where Style: ShapeStyle { public var style: Style, ignoresSafeAreaEdges: Edge.Set; public typealias Body = Never
    @inlinable nonisolated public init(style: Style, ignoresSafeAreaEdges: Edge.Set) { self.style = style; self.ignoresSafeAreaEdges = ignoresSafeAreaEdges } }
@frozen public struct _ForegroundStyleModifier<Style>: ViewModifier where Style: ShapeStyle { public var style: Style; @inlinable nonisolated public init(style: Style) { self.style = style }; public typealias Body = Never }
@frozen public struct _SafeAreaIgnoringLayout: ViewModifier { public var edges: Edge.Set; @inlinable nonisolated public init(edges: Edge.Set = .all) { self.edges = edges }; public typealias Body = Never }
@frozen public struct _AppearanceActionModifier: ViewModifier { public var appear: (() -> Void)?, disappear: (() -> Void)?; public typealias Body = Never
    @inlinable nonisolated public init(appear: (() -> Void)? = nil, disappear: (() -> Void)? = nil) { self.appear = appear; self.disappear = disappear } }
public protocol _ViewTraitKey { associatedtype Value; static var defaultValue: Self.Value { get } }
@frozen public struct _TraitWritingModifier<Trait>: ViewModifier where Trait: _ViewTraitKey { public let value: Trait.Value; @inlinable nonisolated public init(value: Trait.Value) { self.value = value }; public typealias Body = Never }
public struct ListRowInsetsTraitKey: _ViewTraitKey { public static var defaultValue: EdgeInsets? { nil } }
public struct ListRowBackgroundTraitKey: _ViewTraitKey { public static var defaultValue: AnyView? { nil } }
extension EdgeInsets { @usableFromInline init(_all: CGFloat) { self.init(top: _all, leading: _all, bottom: _all, trailing: _all) } }
@frozen public enum Visibility: Hashable, CaseIterable { case automatic, visible, hidden }
public struct ScrollBounceBehavior: Sendable { let id: Int; public static var automatic: Self { Self(id: 0) }; public static var always: Self { Self(id: 1) }; public static var basedOnSize: Self { Self(id: 2) } }
struct ListOption: ViewModifier { var separator: Visibility?, background: Visibility?, bounce: ScrollBounceBehavior?; typealias Body = Never }
extension View {
    nonisolated public func listRowSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View { modifier(ListOption(separator: visibility)) }
    nonisolated public func scrollContentBackground(_ visibility: Visibility) -> some View { modifier(ListOption(background: visibility)) }
    nonisolated public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View { modifier(ListOption(bounce: behavior)) }
    nonisolated public func buttonStyle<S>(_ style: S) -> some View where S: PrimitiveButtonStyle { environment(\.plainButtons, style is PlainButtonStyle) }
}

// MARK: Schrift, Farben, Umgebung

open class AnyFontBox { let ui: UIFont; init(_ f: UIFont) { ui = f } }
@frozen public struct Font: Hashable, @unchecked Sendable {
    var provider: AnyFontBox
    public init(_ font: CTFont) { provider = AnyFontBox(font as UIFont) }
    init(_ s: UIFont.TextStyle) { provider = AnyFontBox(.preferredFont(forTextStyle: s)) }
    public static func == (a: Font, b: Font) -> Bool { a.provider.ui == b.provider.ui }
    public func hash(into h: inout Hasher) { h.combine(provider.ui) }
    public static let largeTitle = Font(.largeTitle), title = Font(.title1), title2 = Font(.title2), title3 = Font(.title3), headline = Font(.headline), subheadline = Font(.subheadline)
    public static let body = Font(.body), callout = Font(.callout), footnote = Font(.footnote), caption = Font(.caption1), caption2 = Font(.caption2)
}
extension Text {
    public func font(_ font: Font?) -> Text { var t = self; t.modifiers.removeAll { $0 is AnyFontBox }; if let f = font { t.modifiers.append(f.provider) }; return t }
    public func foregroundColor(_ color: Color?) -> Text { var t = self; t.modifiers.removeAll { $0 is AnyColorBox }; if let c = color { t.modifiers.append(c.provider) }; return t }
}
extension Color {
    public init(_ color: UIColor) { self.init(uiColor: color) }
    public static let clear = Color(uiColor: .clear), white = Color(uiColor: .white), black = Color(uiColor: .black), gray = Color(uiColor: .systemGray), red = Color(uiColor: .systemRed), green = Color(uiColor: .systemGreen)
    public static let blue = Color(uiColor: .systemBlue), orange = Color(uiColor: .systemOrange), yellow = Color(uiColor: .systemYellow), pink = Color(uiColor: .systemPink), purple = Color(uiColor: .systemPurple)
    public static let primary = Color(uiColor: .label), secondary = Color(uiColor: .secondaryLabel)
}
public enum ColorScheme: CaseIterable, Sendable { case light, dark }
public enum UserInterfaceSizeClass: Sendable { case compact, regular }
extension EnvironmentKey { public static func _valuesEqual(_ lhs: Self.Value, _ rhs: Self.Value) -> Bool { false } }
extension EnvironmentKey where Value: Equatable { public static func _valuesEqual(_ lhs: Self.Value, _ rhs: Self.Value) -> Bool { lhs == rhs } }
private struct K<T, Tag>: EnvironmentKey { static var defaultValue: T? { nil } }
private enum T1 {}; private enum T2 {}; private enum T3 {}; private enum T4 {}; private enum T5 {}; private enum T6 {}; private enum T7 {}
extension EnvironmentValues {
    public var colorScheme: ColorScheme { get { self[K<ColorScheme, T1>.self] ?? (UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light) } set { self[K<ColorScheme, T1>.self] = newValue } }
    public var foregroundColor: Color? { get { self[K<Color, T2>.self] } set { self[K<Color, T2>.self] = newValue } }
    public var horizontalSizeClass: UserInterfaceSizeClass? { get { self[K<UserInterfaceSizeClass, T3>.self] } set { self[K<UserInterfaceSizeClass, T3>.self] = newValue } }
    public var verticalSizeClass: UserInterfaceSizeClass? { get { self[K<UserInterfaceSizeClass, T4>.self] } set { self[K<UserInterfaceSizeClass, T4>.self] = newValue } }
    public var lineLimit: Int? { get { self[K<Int, T5>.self] } set { self[K<Int, T5>.self] = newValue } }
    public var font: Font? { get { self[K<Font, T6>.self] } set { self[K<Font, T6>.self] = newValue } }
    var plainButtons: Bool { get { self[K<Bool, T7>.self] ?? false } set { self[K<Bool, T7>.self] = newValue } }
}

// MARK: Knopfstil, Liste, UIKit-Ansichten

public struct PrimitiveButtonStyleConfiguration { public struct Label: View { let view: AnyView; public var body: some View { view } }; public let label: Label; let run: () -> Void; public func trigger() { run() } }
@preconcurrency @MainActor public protocol PrimitiveButtonStyle { associatedtype Body: View; @ViewBuilder @MainActor @preconcurrency func makeBody(configuration: Self.Configuration) -> Self.Body; typealias Configuration = PrimitiveButtonStyleConfiguration }
public struct PlainButtonStyle: PrimitiveButtonStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { configuration.label } }
public struct List<SelectionValue, Content>: View where SelectionValue: Hashable, Content: View { let content: Content; public typealias Body = Never }
extension List where SelectionValue == Never { nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() } }

@frozen public struct ProposedViewSize: Equatable { public var width: CGFloat?, height: CGFloat?; @inlinable public init(width: CGFloat?, height: CGFloat?) { self.width = width; self.height = height } }
public struct _ProposedSize: Sendable {}
public struct _LayoutTraits: Equatable, Sendable {}
public struct _IdentifiedViewProxy {}
public enum _IdentifiedViewTree { case empty, proxy(_IdentifiedViewProxy), array([_IdentifiedViewTree]) }
public struct _PlatformViewRepresentableLayoutOptions: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue } }
@preconcurrency @MainActor public struct UIViewRepresentableContext<Representable> where Representable: UIViewRepresentable {
    @MainActor @preconcurrency public let coordinator: Representable.Coordinator
    let env: EnvironmentValues
    @MainActor @preconcurrency public var transaction: Transaction { Transaction() }
    @MainActor @preconcurrency public var environment: EnvironmentValues { env }
}
@preconcurrency @MainActor public protocol UIViewRepresentable: View where Self.Body == Never {
    associatedtype UIViewType: UIView
    @MainActor @preconcurrency func makeUIView(context: Self.Context) -> Self.UIViewType
    @MainActor @preconcurrency func updateUIView(_ uiView: Self.UIViewType, context: Self.Context)
    @MainActor @preconcurrency static func dismantleUIView(_ uiView: Self.UIViewType, coordinator: Self.Coordinator)
    associatedtype Coordinator = Void
    @MainActor @preconcurrency func makeCoordinator() -> Self.Coordinator
    @MainActor @preconcurrency func _identifiedViewTree(in uiView: Self.UIViewType) -> _IdentifiedViewTree
    @MainActor @preconcurrency func sizeThatFits(_ proposal: ProposedViewSize, uiView: Self.UIViewType, context: Self.Context) -> CGSize?
    @MainActor @preconcurrency func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, uiView: Self.UIViewType)
    @MainActor @preconcurrency func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for uiView: Self.UIViewType)
    @MainActor @preconcurrency static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs)
    @MainActor @preconcurrency static func _layoutOptions(_ provider: Self.UIViewType) -> Self.LayoutOptions
    typealias Context = UIViewRepresentableContext<Self>
    typealias LayoutOptions = _PlatformViewRepresentableLayoutOptions
}
extension UIViewRepresentable where Coordinator == Void { @MainActor @preconcurrency public func makeCoordinator() -> Coordinator { () } }
extension UIViewRepresentable {
    @MainActor @preconcurrency public static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator) {}
    @MainActor @preconcurrency public func _identifiedViewTree(in uiView: UIViewType) -> _IdentifiedViewTree { .empty }
    @MainActor @preconcurrency public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize? { nil }
    @MainActor @preconcurrency public func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, uiView: UIViewType) {}
    @MainActor @preconcurrency public func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for uiView: UIViewType) {}
    @MainActor @preconcurrency public static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs) {}
    @MainActor @preconcurrency public static func _layoutOptions(_ provider: UIViewType) -> LayoutOptions { [] }
    nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { nie() }
    nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { nie() }
    @MainActor @preconcurrency public var body: Never { nie() }
}
