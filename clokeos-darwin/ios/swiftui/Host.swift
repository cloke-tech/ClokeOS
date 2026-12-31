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
@MainActor struct Box { let view: UIView; var pad = UIEdgeInsets.zero; let size: (CGSize) -> CGSize }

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
        let l = UILabel(); l.text = storage.string; l.numberOfLines = 0; l.font = .preferredFont(forTextStyle: .body); l.textColor = .label; return [Box(view: l) { l.sizeThatFits($0) }]
    }
}
extension Image: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { let v = UIImageView(image: provider.image); let s = provider.image?.size ?? .zero; return [Box(view: v) { _ in s }] } }
extension Color: Primitive { func boxes(_ c: Ctx, _ n: Node) -> [Box] { let v = UIView(); v.backgroundColor = provider.ui; return [Box(view: v) { $0 }] } }
extension Label: Primitive {
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        let v = StackView(render(icon, c, n.child(0, Icon.self)) + render(title, c, n.child(1, Title.self)), true); return [Box(view: v) { v.sizeThatFits($0) }]
    }
}
extension Button: Primitive {
    var bar: UIBarButtonItem? {
        let run = action; let a = UIAction(title: (label as? Text)?.storage.string ?? "", image: (label as? Image)?.provider.image) { _ in run() }
        return label is Text || label is Image ? UIBarButtonItem(primaryAction: a) : nil
    }
    func boxes(_ c: Ctx, _ n: Node) -> [Box] {
        let run = action, b = UIButton(type: .system); b.addAction(UIAction { _ in run() }, for: .touchUpInside); if let t = c.env.tintColor { b.tintColor = t.provider.ui }
        if let t = label as? Text { b.setTitle(t.storage.string, for: .normal); b.titleLabel?.font = .preferredFont(forTextStyle: .body); return [Box(view: b) { b.sizeThatFits($0) }] }
        let v = StackView(render(label, c, n.child(0, Label.self)), true); v.isUserInteractionEnabled = false; b.addSubview(v); v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return [Box(view: b) { v.sizeThatFits($0) }]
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
        return [Box(view: nav.view) { $0 }]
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
        let v = StackView(render(content, c, n.child(0, Content.self)), true); v.frame.size = v.sizeThatFits(CGSize(width: 200, height: 44)); return [(placement.role, UIBarButtonItem(customView: v))]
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

// MARK: Anordnen

// Reihe oder Spalte, mittig; wer mehr nimmt als seinen Anteil (Karte, Farbe), bekommt den Rest
final class StackView: UIView {
    var items: [Box] = [] { didSet { let new = Swift.Set(items.map { ObjectIdentifier($0.view) }); for v in subviews where !new.contains(ObjectIdentifier(v)) { v.removeFromSuperview() }
        for b in items where b.view.superview !== self { addSubview(b.view) }; setNeedsLayout() } }
    let row: Bool; let gap: CGFloat = 8
    init(_ b: [Box], _ row: Bool) { self.row = row; super.init(frame: .zero); defer { items = b } }
    required init?(coder: NSCoder) { nie() }
    private func sizes(_ s: CGSize) -> [CGSize] {
        guard items.count > 1 else { return items.map { outer($0, s) } }
        var out = [CGSize](repeating: .zero, count: items.count), rest = (row ? s.width : s.height) - gap * CGFloat(items.count - 1), left = items.count
        let probe = items.map { b -> CGFloat in let q = outer(b, s); return row ? q.width : q.height }
        for i in items.indices.sorted(by: { probe[$0] < probe[$1] }) {      // die kleinsten zuerst
            let part = max(0, rest / CGFloat(left)), q = outer(items[i], row ? CGSize(width: part, height: s.height) : CGSize(width: s.width, height: part))
            out[i] = q; rest -= row ? q.width : q.height; left -= 1
        }
        return out
    }
    private func outer(_ b: Box, _ s: CGSize) -> CGSize {
        let w = b.pad.left + b.pad.right, h = b.pad.top + b.pad.bottom, q = b.size(CGSize(width: max(0, s.width - w), height: max(0, s.height - h)))
        return CGSize(width: q.width + w, height: q.height + h)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let q = sizes(size), g = gap * CGFloat(max(0, q.count - 1))
        return row ? CGSize(width: q.reduce(g) { $0 + $1.width }, height: q.map(\.height).max() ?? 0) : CGSize(width: q.map(\.width).max() ?? 0, height: q.reduce(g) { $0 + $1.height })
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let s = bounds.size, q = sizes(s), all = sizeThatFits(s); var p = row ? (s.width - all.width) / 2 : (s.height - all.height) / 2
        for (b, z) in zip(items, q) {
            let o = row ? CGPoint(x: p, y: (s.height - z.height) / 2) : CGPoint(x: (s.width - z.width) / 2, y: p)
            b.view.frame = CGRect(origin: o, size: z).inset(by: b.pad).integral; p += (row ? z.width : z.height) + gap
        }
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
        let c = Ctx(env, self) { [weak self] in MainActor.assumeIsolated { self?.plan() } }
        v.items = render(rootView, c, node.child(0, Content.self))
    }
    open override func loadView() { let v = StackView([], false); v.backgroundColor = .systemBackground; view = v; update() }
    open override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isBeingDismissed || presentingViewController == nil { gone?() } }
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
