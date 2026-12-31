// Auswerten und Darstellen: body -> Kästen (Box) -> UIKit-Ansichten. Jede Zustandsänderung wertet den ganzen Baum des Wirts neu aus; Node hält
// den Zustand (State, Beobachter, untergeordnete Controller) je Stelle im Baum über die Auswertungen hinweg fest.
import Foundation
import UIKit

@MainActor final class Node {
    var type: Any.Type; var kids: [Int: Node] = [:]; var slots: [Int: Any] = [:]; var keep: AnyObject?
    nonisolated init(_ t: Any.Type) { type = t }
    func child(_ i: Int, _ t: Any.Type) -> Node { if let k = kids[i], k.type == t { return k }; let k = Node(t); kids[i] = k; return k }
}
protocol HostLike: UIViewController { func takeToolbar(_ items: [(ToolbarItemPlacement.Role, UIBarButtonItem)]); func takePresentation(_ d: Swift.Set<PresentationDetent>?, _ background: Any?) }
final class Ctx {   // nur vom Hauptthread benutzt
    var env: EnvironmentValues; let changed: () -> Void; unowned let host: HostLike
    init(_ e: EnvironmentValues, _ h: HostLike, _ c: @escaping () -> Void) { env = e; host = h; changed = c }
    func with(_ f: (inout EnvironmentValues) -> Void) -> Ctx { let c = Ctx(env, host, changed); f(&c.env); return c }
}
// Ein Kasten: Ansicht, gewünschte Größe für einen Vorschlag; pad liegt außen herum
@MainActor struct Box {
    let view: UIView; var pad = UIEdgeInsets.zero; var size: (CGSize) -> CGSize
    var spacer = false, rowInsets: EdgeInsets?, rowBackground: Box.Ref?, separator = true
    final class Ref { let b: Box; init(_ b: Box) { self.b = b } }
    init(view: UIView, size: @escaping (CGSize) -> CGSize) { self.view = view; self.size = size }
    func outer(_ s: CGSize) -> CGSize {
        let w = pad.left + pad.right, h = pad.top + pad.bottom, q = size(CGSize(width: max(0, s.width - w), height: max(0, s.height - h))); return CGSize(width: q.width + w, height: q.height + h)
    }
    func place(_ r: CGRect) { let t = view.transform; view.transform = .identity; view.frame = r.inset(by: pad); view.transform = t }
    // dieselben Zusätze an einer neuen Ansicht (Rahmen, Beschnitt, Hintergrund)
    func wrapped(_ v: UIView, _ f: @escaping (CGSize) -> CGSize) -> Box { var b = Box(view: v, size: f); b.rowInsets = rowInsets; b.rowBackground = rowBackground; b.separator = separator; return b }
}
let endless: CGFloat = 1e6      // Vorschlag "beliebig groß"
@MainActor func fill(_ s: CGSize) -> CGSize { CGSize(width: s.width >= endless ? 10 : s.width, height: s.height >= endless ? 10 : s.height) }

@MainActor protocol Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] }
@MainActor protocol PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] }

@_silgen_name("$ss13_forEachField2of7options4bodySbypXp_s01_bC7OptionsVSbSPys4Int8VG_SiypXps13_MetadataKindOtXEtF")
private func forEachField(of type: Any.Type, options: UInt32, body: (UnsafePointer<CChar>, Int, Any.Type, UInt8) -> Bool) -> Bool
@MainActor private func installField<P: DynamicProperty>(_: P.Type, _ raw: UnsafeMutableRawPointer, _ slot: inout Any?, _ c: Ctx) {
    let p = raw.assumingMemoryBound(to: P.self)
    guard var i = p.pointee as? any Installable else { return }
    i.install(&slot, c); p.pointee = i as! P
}
@MainActor func render<V: View>(_ v: V, _ c: Ctx, _ n: Node) -> [Box] {
    if let p = v as? any Primitive { return p.boxes(c, n) }
    if let u = v as? any UIViewRepresentable { return represent(u, c, n) }
    if let s = v as? any Shape { let v = ShapeView(s, c); return [Box(view: v) { fill($0) }] }
    guard V.Body.self != Never.self else { NSLog("SwiftUI (ClokeOS): %@ is not supported", "\(V.self)"); return [] }
    var v = v, fields: [(Int, any DynamicProperty.Type)] = []
    _ = forEachField(of: V.self, options: 0) { _, o, t, _ in if let d = t as? any DynamicProperty.Type { fields.append((o, d)) }; return true }
    withUnsafeMutableBytes(of: &v) { b in
        for (o, t) in fields { var s = n.slots[o]; installField(t, b.baseAddress! + o, &s, c); n.slots[o] = s }
    }
    return render(v.body, c, n.child(0, V.Body.self))
}

// MARK: Grundansichten

extension EmptyView: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { [] } }
extension AnyView: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { storage.boxes(c, n) } }
extension _ViewModifier_Content: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { self.boxes(c, n) } }
extension Text: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        let l = UILabel(); l.text = storage.string; l.numberOfLines = c.env.lineLimit ?? 0; l.font = (modifiers.lazy.compactMap { $0 as? AnyFontBox }.first ?? c.env.font?.provider)?.ui ?? .preferredFont(forTextStyle: .body)
        l.textColor = (modifiers.lazy.compactMap { $0 as? AnyColorBox }.first ?? c.env.foregroundColor?.provider)?.ui ?? .label
        return [Box(view: l) { let q = l.sizeThatFits($0); return CGSize(width: min(ceil(q.width), $0.width), height: ceil(q.height)) }]
    }
}
extension Image: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] { let v = UIImageView(image: provider.image); if let f = c.env.foregroundColor { v.tintColor = f.provider.ui }; let s = provider.image?.size ?? .zero; return [Box(view: v) { _ in s }] }
}
extension Color: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { let v = UIView(); v.backgroundColor = provider.ui; return [Box(view: v) { fill($0) }] } }
extension Spacer: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { let m = minLength ?? 8; var b = Box(view: UIView()) { _ in CGSize(width: m, height: m) }; b.spacer = true; return [b] } }
extension Group: Primitive where Content: View { func boxes(_ c: Ctx, _ n: Node) -> [Box] { render(content, c, n.child(0, Content.self)) } }
extension Optional: Primitive where Wrapped: View { func boxes(_ c: Ctx, _ n: Node) -> [Box] { map { render($0, c, n.child(0, Wrapped.self)) } ?? { n.kids = [:]; return [] }() } }
extension _ConditionalContent: Primitive where TrueContent: View, FalseContent: View {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] { switch storage { case let .trueContent(t): n.kids[1] = nil; return render(t, c, n.child(0, TrueContent.self)); case let .falseContent(f): n.kids[0] = nil; return render(f, c, n.child(1, FalseContent.self)) } }
}
extension TupleView: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] { Mirror(reflecting: value).children.enumerated().flatMap { i, k -> [Box] in (k.value as? any View).map { anyRender($0, c, n, i) } ?? [] } }
}
@MainActor private func anyRender<V: View>(_ v: V, _ c: Ctx, _ n: Node, _ i: Int) -> [Box] { render(v, c, n.child(i, V.self)) }
@MainActor private func one(_ v: UIView & Sizing) -> [Box] { [Box(view: v) { v.fit($0) }] }
extension VStack: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { one(StackView(render(_tree.content, c, n.child(0, Content.self)), false, _tree.root.alignment.f, _tree.root.spacing)) } }
extension HStack: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { one(StackView(render(_tree.content, c, n.child(0, Content.self)), true, _tree.root.alignment.f, _tree.root.spacing)) } }
extension ZStack: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { one(LayerView(render(_tree.content, c, n.child(0, Content.self)), _tree.root.alignment)) } }
extension PrimitiveButtonStyleConfiguration.Label: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { view.boxes(c, n) } }
extension List: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] { let v = n.keep as? ListView ?? ListView(); n.keep = v; v.rows = render(content, c, n.child(0, Content.self)); return [Box(view: v) { fill($0) }] }
}
@MainActor private final class Shown { let view: UIView, coordinator: Any; let gone: () -> Void; init(_ v: UIView, _ c: Any, _ g: @escaping () -> Void) { view = v; coordinator = c; gone = g }; deinit { let g = gone; DispatchQueue.main.async { g() } } }
@MainActor private func represent<R: UIViewRepresentable>(_ r: R, _ c: Ctx, _ n: Node) -> [Box] {
    let s: Shown, x: UIViewRepresentableContext<R>
    if let k = n.keep as? Shown { s = k; x = .init(coordinator: k.coordinator as! R.Coordinator, env: c.env) } else {
        x = .init(coordinator: r.makeCoordinator(), env: c.env); let v = r.makeUIView(context: x), k = x.coordinator; s = Shown(v, k) { R.dismantleUIView(v, coordinator: k) }; n.keep = s
    }
    let v = s.view as! R.UIViewType; r.updateUIView(v, context: x)
    return [Box(view: v) { p in
        if let q = r.sizeThatFits(ProposedViewSize(width: p.width, height: p.height), uiView: v, context: x) { return q }
        let i = v.intrinsicContentSize, f = fill(p); return CGSize(width: i.width < 0 ? f.width : i.width, height: i.height < 0 ? f.height : i.height)
    }]
}
extension Label: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        one(StackView(render(icon, c, n.child(0, Icon.self)) + render(title, c, n.child(1, Title.self)), true))
    }
}
extension Button: Primitive {
    var bar: UIBarButtonItem? {
        let run = action; let a = UIAction(title: (label as? Text)?.storage.string ?? "", image: (label as? Image)?.provider.image) { _ in run() }
        return label is Text || label is Image ? UIBarButtonItem(primaryAction: a) : nil
    }
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        let run = action, b = UIButton(type: .system); b.addAction(UIAction { _ in run() }, for: .touchUpInside); if let t = c.env.tintColor { b.tintColor = t.provider.ui }
        if !c.env.plainButtons, let t = label as? Text { b.setTitle(t.storage.string, for: .normal); b.titleLabel?.font = .preferredFont(forTextStyle: .body); return [Box(view: b) { b.sizeThatFits($0) }] }
        let v = StackView(render(label, c, n.child(0, Label.self)), true); v.isUserInteractionEnabled = false; b.addSubview(v); v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return [Box(view: b) { v.fit($0) }]
    }
}
extension ForEach: Primitive where Content: View {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] { data.enumerated().flatMap { render(content($0.element), c, n.child($0.offset, Content.self)) } }
}
extension NavigationStack: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        let nav: UINavigationController
        if let k = n.keep as? UINavigationController, let h = k.viewControllers.first as? UIHostingController<Root> { nav = k; h.env = c.env; h.outer = c.host; h.rootView = root }
        else {
            let h = UIHostingController(rootView: root); h.env = c.env; h.outer = c.host
            nav = UINavigationController(rootViewController: h); n.keep = nav; c.host.addChild(nav); nav.didMove(toParent: c.host)
        }
        return [Box(view: nav.view) { fill($0) }]
    }
}

// MARK: Modifikatoren

extension ModifiedContent: Primitive where Content: View, Modifier: ViewModifier {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        if let p = modifier as? any PrimitiveModifier { return p.apply(c, n) { render(content, $0, n.child(0, Content.self)) } }
        let inner = content; return render(modifier.body(content: _ViewModifier_Content { c, n in render(inner, c, n) }), c, n.child(0, Modifier.Body.self))
    }
}
extension _PaddingLayout: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] {
        let i = insets ?? EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
        return content(c).map { b in
            var b = b; if edges.contains(.top) { b.pad.top += i.top }; if edges.contains(.leading) { b.pad.left += i.leading }
            if edges.contains(.bottom) { b.pad.bottom += i.bottom }; if edges.contains(.trailing) { b.pad.right += i.trailing }; return b
        }
    }
}
extension _EnvironmentKeyWritingModifier: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c.with { $0[keyPath: keyPath] = value }) } }
extension PresentationModifier: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { c.host.takePresentation(detents, background); return content(c) } }

@MainActor protocol ToolbarPrimitive { func items(_ c: Ctx, _ n: Node) -> [(ToolbarItemPlacement.Role, UIBarButtonItem)] }
@MainActor private func toolbar<T: ToolbarContent>(_ t: T, _ c: Ctx, _ n: Node) -> [(ToolbarItemPlacement.Role, UIBarButtonItem)] {
    if let p = t as? any ToolbarPrimitive { return p.items(c, n) }
    return T.Body.self == Never.self ? [] : toolbar(t.body, c, n.child(0, T.Body.self))
}
extension ToolbarItem: ToolbarPrimitive {
    func items(_ c: Ctx, _ n: Node) -> [(ToolbarItemPlacement.Role, UIBarButtonItem)] {
        if let b = (content as? any BarButton)?.bar { return [(placement.role, b)] }
        let v = StackView(render(content, c, n.child(0, Content.self)), true); v.frame.size = v.fit(CGSize(width: 200, height: 44)); return [(placement.role, UIBarButtonItem(customView: v))]
    }
}
@MainActor protocol BarButton { var bar: UIBarButtonItem? { get } }
extension Button: BarButton {}
extension TupleToolbarContent: ToolbarPrimitive {
    func items(_ c: Ctx, _ n: Node) -> [(ToolbarItemPlacement.Role, UIBarButtonItem)] {
        Mirror(reflecting: value).children.enumerated().flatMap { i, k -> [(ToolbarItemPlacement.Role, UIBarButtonItem)] in
            guard let t = k.value as? any ToolbarContent else { return [] }; return toolbar(t, c, n.child(i, type(of: t)))
        }
    }
}
extension ToolbarModifier: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { c.host.takeToolbar(toolbar(items, c, n.child(1, C.self))); return content(c) }
}
@MainActor private final class SheetState { var id: AnyHashable?; weak var vc: UIViewController? }
extension SheetModifier: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] {
        let s = n.keep as? SheetState ?? SheetState(); n.keep = s
        let want = item.wrappedValue, host = c.host, b = item, done = onDismiss, make = self.content, env = c.env
        if want.map({ AnyHashable($0.id) }) != s.id {
            let old = s.vc; s.id = want.map { AnyHashable($0.id) }; s.vc = nil
            DispatchQueue.main.async {      // erst nach dem Aufbau: während body darf nichts erscheinen oder verschwinden
                let show = {
                    guard let w = want, s.id == AnyHashable(w.id) else { return }
                    let h = UIHostingController(rootView: make(w)); h.env = env; h.env.dismiss = DismissAction { b.wrappedValue = nil }
                    h.gone = { if s.id == AnyHashable(w.id) { s.id = nil; s.vc = nil; b.wrappedValue = nil; done?() } }
                    s.vc = h; host.present(h, animated: true)
                }
                if let o = old { o.dismiss(animated: true) { done?(); show() } } else { show() }
            }
        }
        return content(c)
    }
}

extension _FrameLayout: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] {
        content(c).map { b in b.wrapped(LayerView([b], alignment)) { p in let q = b.outer(CGSize(width: width ?? p.width, height: height ?? p.height)); return CGSize(width: width ?? q.width, height: height ?? q.height) } }
    }
}
private func lim(_ v: CGFloat, _ lo: CGFloat?, _ hi: CGFloat?) -> CGFloat { max(min(v, hi ?? .infinity), lo ?? 0) }
extension _FlexFrameLayout: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] {
        return content(c).map { b in b.wrapped(LayerView([b], alignment)) { p in
            let q = b.outer(CGSize(width: lim(p.width, minWidth, maxWidth), height: lim(p.height, minHeight, maxHeight)))
            func dim(_ p: CGFloat, _ q: CGFloat, _ lo: CGFloat?, _ ideal: CGFloat?, _ hi: CGFloat?) -> CGFloat { p >= endless ? lim(ideal ?? q, lo, hi) : hi != nil ? lim(max(p, lo ?? min(q, hi!)), lo, hi) : lo != nil ? max(q, lo!) : q }
            return CGSize(width: dim(p.width, q.width, minWidth, idealWidth, maxWidth), height: dim(p.height, q.height, minHeight, idealHeight, maxHeight))
        } }
    }
}
extension _FixedSizeLayout: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c).map { b in var x = b; x.size = { b.size(CGSize(width: horizontal ? endless : $0.width, height: vertical ? endless : $0.height)) }; return x } }
}
extension _OffsetEffect: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c).map { b in b.view.transform = b.view.transform.translatedBy(x: offset.width, y: offset.height); return b } } }
extension _ClipEffect: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c).map { b in let v = LayerView([b], .center); v.clip = shape; return b.wrapped(v) { b.outer($0) } } }
}
@MainActor private func behind(_ b: Box, _ back: [Box], _ a: Alignment) -> Box { let v = LayerView([b], a); v.back = back; return b.wrapped(v) { b.outer($0) } }
@MainActor private func styled(_ s: Any, _ c: Ctx) -> [Box] {
    if let m = s as? Material { return [Box(view: UIVisualEffectView(effect: UIBlurEffect(style: m.effect))) { fill($0) }] }
    return color(s).map { Color(uiColor: $0).boxes(c, Node(Color.self)) } ?? []
}
@MainActor private func color(_ s: Any) -> UIColor? { (s as? Color)?.provider.ui ?? (s as? HierarchicalShapeStyle)?.ui }
extension _BackgroundModifier: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c).enumerated().map { behind($1, render(background, c, n.child($0 + 1, Background.self)), alignment) } } }
extension _BackgroundStyleModifier: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c).map { behind($0, styled(style, c), .center) } } }
extension _ForegroundStyleModifier: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c.with { if let u = color(style) { $0.foregroundColor = Color(uiColor: u) } }) } }
extension _SafeAreaIgnoringLayout: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { content(c) } }
@MainActor private final class Appear { let gone: (() -> Void)?; init(_ g: (() -> Void)?) { gone = g }; deinit { if let g = gone { DispatchQueue.main.async { g() } } } }
extension _AppearanceActionModifier: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] { if n.keep == nil { n.keep = Appear(disappear); if let a = appear { DispatchQueue.main.async { a() } } }; return content(c) }
}
extension _TraitWritingModifier: PrimitiveModifier {
    func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] {
        content(c).enumerated().map { i, b in var b = b
            if let e = value as? EdgeInsets { b.rowInsets = e }
            if let a = value as? AnyView, let r = a.boxes(c, n.child(i + 1, AnyView.self)).first { b.rowBackground = .init(r) }
            return b
        }
    }
}
extension ListOption: PrimitiveModifier { func apply(_ c: Ctx, _ n: Node, _ content: (Ctx) -> [Box]) -> [Box] {
    content(c).map { b in var b = b; if separator == .hidden { b.separator = false }
        if let l = b.view as? ListView { if background == .hidden { l.backgroundColor = .clear }; if let s = bounce { l.alwaysBounceVertical = s.id != 2 } }; return b } } }

// MARK: Anordnen

protocol Sizing { func fit(_ s: CGSize) -> CGSize }
// Reihe oder Spalte; wer mehr nimmt als seinen Anteil (Karte, Farbe), bekommt den Rest, Spacer teilen sich, was übrig bleibt
final class StackView: UIView, Sizing {
    var items: [Box] = [] { didSet { swap(self, items); setNeedsLayout() } }
    private let row: Bool, f: CGFloat, gap: CGFloat
    init(_ b: [Box], _ row: Bool, _ f: CGFloat = 0.5, _ gap: CGFloat? = nil) { self.row = row; self.f = f; self.gap = gap ?? 8; super.init(frame: .zero); defer { items = b } }
    required init?(coder: NSCoder) { nie() }
    private func sizes(_ s: CGSize) -> [CGSize] {
        let whole = row ? s.width : s.height; var out = [CGSize](repeating: .zero, count: items.count), rest = whole - gap * CGFloat(max(0, items.count - 1))
        func long(_ q: CGSize) -> CGFloat { row ? q.width : q.height }
        func with(_ l: CGFloat) -> CGSize { row ? CGSize(width: l, height: s.height) : CGSize(width: s.width, height: l) }
        let sp = items.indices.filter { items[$0].spacer }, real = items.indices.filter { !items[$0].spacer }
        for i in sp { rest -= long(items[i].outer(.zero)) }
        let probe = Dictionary(uniqueKeysWithValues: real.map { ($0, real.count > 1 ? long(items[$0].outer(with(max(0, rest)))) : 0) }); var left = real.count
        for i in real.sorted(by: { probe[$0]! < probe[$1]! }) { let q = items[i].outer(with(whole >= endless ? endless : max(0, rest / CGFloat(left)))); out[i] = q; rest -= long(q); left -= 1 }     // die kleinsten zuerst
        for i in sp { let l = long(items[i].outer(.zero)) + (whole >= endless ? 0 : max(0, rest) / CGFloat(sp.count)); out[i] = row ? CGSize(width: l, height: 0) : CGSize(width: 0, height: l) }
        return out
    }
    func fit(_ s: CGSize) -> CGSize {
        let q = sizes(s), g = gap * CGFloat(max(0, q.count - 1))
        return row ? CGSize(width: q.reduce(g) { $0 + $1.width }, height: q.map(\.height).max() ?? 0) : CGSize(width: q.map(\.width).max() ?? 0, height: q.reduce(g) { $0 + $1.height })
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { fit(size) }
    override func layoutSubviews() {
        super.layoutSubviews(); let s = bounds.inset(by: safe).size, q = sizes(s), all = fit(s); var p = row ? (s.width - all.width) / 2 : (s.height - all.height) / 2
        for (b, z) in zip(items, q) {
            b.place(CGRect(origin: row ? CGPoint(x: safe.left + p, y: safe.top + (s.height - z.height) * f) : CGPoint(x: safe.left + (s.width - z.width) * f, y: safe.top + p), size: z)); p += (row ? z.width : z.height) + gap
        }
    }
    var root = false        // nur die oberste Ansicht hält Abstand zu Leisten; Navigationsansichten und Listen füllen alles
    private var safe: UIEdgeInsets { root && !(items.count == 1 && (items[0].view is UIScrollView || items[0].view.next is UINavigationController)) ? safeAreaInsets : .zero }
    override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); setNeedsLayout() }
}
@MainActor private func swap(_ v: UIView, _ items: [Box]) {
    let new = Swift.Set(items.map { ObjectIdentifier($0.view) }); for o in v.subviews where !new.contains(ObjectIdentifier(o)) { o.removeFromSuperview() }
    for b in items { v.addSubview(b.view) }      // auch schon vorhandene: die Reihenfolge zählt
}
// Übereinander, mit Hintergrund und Beschnitt
final class LayerView: UIView, Sizing {
    let items: [Box], at: Alignment; var back: [Box] = [] { didSet { swap(self, back + items) } }; var clip: (any Shape)?
    init(_ b: [Box], _ a: Alignment) { items = b; at = a; super.init(frame: .zero); swap(self, b) }
    required init?(coder: NSCoder) { nie() }
    func fit(_ s: CGSize) -> CGSize { let q = items.map { $0.outer(s) }; return CGSize(width: q.map(\.width).max() ?? 0, height: q.map(\.height).max() ?? 0) }
    override func layoutSubviews() {
        super.layoutSubviews(); let s = bounds.size
        for b in back + items { let z = b.outer(s); b.place(CGRect(x: (s.width - z.width) * at.horizontal.f, y: (s.height - z.height) * at.vertical.f, width: z.width, height: z.height)) }
        guard let k = clip else { return }
        if let r = k as? RoundedRectangle { layer.cornerRadius = min(r.cornerSize.width, s.width / 2, s.height / 2); layer.masksToBounds = true }
        else if k is Circle { layer.cornerRadius = min(s.width, s.height) / 2; layer.masksToBounds = true }
        else { let m = CAShapeLayer(); m.path = k.path(in: bounds).cg; layer.mask = m }
    }
}
final class ShapeView: UIView {
    let shape: any Shape, fillColor: UIColor
    init(_ s: any Shape, _ c: Ctx) { shape = s; fillColor = c.env.foregroundColor?.provider.ui ?? .label; super.init(frame: .zero); backgroundColor = .clear; isOpaque = false; contentMode = .redraw }
    required init?(coder: NSCoder) { nie() }
    override func draw(_ r: CGRect) { guard let g = UIGraphicsGetCurrentContext() else { return }; g.addPath(shape.path(in: bounds).cg); g.setFillColor(fillColor.cgColor); g.fillPath() }
}
// Liste ohne Wiederverwendung der Zeilen: genug für die üblichen kurzen Listen
final class ListView: UIScrollView {
    private var lines: [UIView] = []
    var rows: [Box] = [] { didSet { for v in lines { v.removeFromSuperview() }; lines = rows.map { _ in let v = UIView(); v.backgroundColor = .separator; return v }; swap(self, rows.compactMap { $0.rowBackground?.b } + rows); for v in lines { addSubview(v) }; setNeedsLayout() } }
    init() { super.init(frame: .zero); backgroundColor = .systemBackground; alwaysBounceVertical = true }
    required init?(coder: NSCoder) { nie() }
    override func layoutSubviews() {
        super.layoutSubviews(); let w = bounds.width; var y: CGFloat = 0
        for (i, b) in rows.enumerated() {
            let e = b.rowInsets ?? EdgeInsets(top: 11, leading: 20, bottom: 11, trailing: 20), q = b.outer(CGSize(width: max(0, w - e.leading - e.trailing), height: endless)), h = max(q.height + e.top + e.bottom, b.rowInsets == nil ? 44 : 0)
            b.rowBackground?.b.place(CGRect(x: 0, y: y, width: w, height: h)); b.place(CGRect(x: e.leading, y: y + e.top + (h - e.top - e.bottom - q.height) / 2, width: q.width, height: q.height)); y += h
            lines[i].isHidden = !b.separator || i == rows.count - 1; lines[i].frame = CGRect(x: e.leading, y: y - 0.5, width: w - e.leading, height: 0.5)
        }
        if contentSize != CGSize(width: w, height: y) { contentSize = CGSize(width: w, height: y) }
    }
}

// MARK: Wirt

@MainActor @preconcurrency open class UIHostingController<Content>: UIViewController, HostLike where Content: View {
    var env = EnvironmentValues(); weak var outer: HostLike?; var gone: (() -> Void)?
    private let node = Node(Content.self); private var planned = false; private var blur: UIVisualEffectView?
    @MainActor @preconcurrency public var rootView: Content { didSet { plan() } }
    @MainActor @preconcurrency public init(rootView: Content) { self.rootView = rootView; super.init(nibName: nil, bundle: nil); ready() }
    @MainActor @preconcurrency public init?(coder aDecoder: NSCoder, rootView: Content) { self.rootView = rootView; super.init(coder: aDecoder); ready() }
    @MainActor @preconcurrency public required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) must be implemented in a subclass and call super.init(coder:, rootView:)") }
    private func ready() { env.dismiss = DismissAction { [weak self] in MainActor.assumeIsolated { self?.dismiss(animated: true) } } }
    private func plan() {
        guard isViewLoaded, !planned else { return }; planned = true
        DispatchQueue.main.async { [weak self] in self?.update() }
    }
    private func update() {
        planned = false; guard let v = view as? StackView else { return }
        env.colorScheme = traitCollection.userInterfaceStyle == .dark ? .dark : .light; env.horizontalSizeClass = traitCollection.horizontalSizeClass == .regular ? .regular : .compact
        let c = Ctx(env, self) { [weak self] in MainActor.assumeIsolated { self?.plan() } }
        v.items = render(rootView, c, node.child(0, Content.self))
    }
    open override func loadView() { let v = StackView([], false); v.root = true; v.backgroundColor = .systemBackground; view = v; update() }
    open override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isBeingDismissed || presentingViewController == nil { gone?() } }
    public func sizeThatFits(in size: CGSize) -> CGSize { loadViewIfNeeded(); return (view as? StackView)?.fit(size) ?? .zero }
    func takeToolbar(_ items: [(ToolbarItemPlacement.Role, UIBarButtonItem)]) {
        navigationItem.leftBarButtonItems = items.filter { $0.0 == .leading }.map(\.1)
        navigationItem.rightBarButtonItems = items.filter { $0.0 != .leading && $0.0 != .principal }.map(\.1).reversed()
        if let p = items.first(where: { $0.0 == .principal })?.1 { navigationItem.titleView = p.customView }
    }
    func takePresentation(_ d: Swift.Set<PresentationDetent>?, _ background: Any?) {
        if let o = outer { o.takePresentation(d, background); return }
        if let d = d, let s = sheetPresentationController {
            s.detents = d.map { x -> UISheetPresentationController.Detent in
                switch x.kind {
                case .medium: return .medium()
                case .large: return .large()
                case let .fraction(f): return .__customDetent(withIdentifier: nil) { $0.maximumDetentValue * f }
                case let .height(h): return .__customDetent(withIdentifier: nil) { min(h, $0.maximumDetentValue) }
                }
            }
        }
        if let c = background as? Color { view.backgroundColor = c.provider.ui }
        if let m = background as? Material, blur == nil {
            let b = UIVisualEffectView(effect: UIBlurEffect(style: m.effect)); b.frame = view.bounds; b.autoresizingMask = [.flexibleWidth, .flexibleHeight]; blur = b
            view.backgroundColor = .clear; view.layer.insertSublayer(b.layer, at: 0)
        }
    }
}
