// Apples Swift-Zusatz für CoreGraphics, soweit Mac-Programme ihn importieren (Logic Pro zeichnet damit Pegel- und Faderskalen im Mixer).
// Wird mit CGFloat.swift als Modul "CoreGraphics" übersetzt, damit die Namen denen in Apples Bibliothek entsprechen.
import CoreFoundation

public enum CGPathFillRule: Int {
  case winding
  case evenOdd
}

extension CGPoint: Equatable {
  public static func == (a: CGPoint, b: CGPoint) -> Bool { a.x == b.x && a.y == b.y }
}
extension CGSize: Equatable {
  public static func == (a: CGSize, b: CGSize) -> Bool { a.width == b.width && a.height == b.height }
}
extension CGSize: Hashable {
  public func hash(into h: inout Hasher) { h.combine(Double(width)); h.combine(Double(height)) }
}
extension CGRect: Equatable {
  public static func == (a: CGRect, b: CGRect) -> Bool { a.origin == b.origin && a.size == b.size }
}

extension CGAffineTransform {
  public static var identity: CGAffineTransform { CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0) }
  var isId: Bool { a == 1 && b == 0 && c == 0 && d == 1 && tx == 0 && ty == 0 }
}

extension CGColor {
  public static var clear: CGColor { CGColor(gray: 0, alpha: 0) }
  public static var white: CGColor { CGColor(gray: 1, alpha: 1) }
  public static var black: CGColor { CGColor(gray: 0, alpha: 1) }
}

extension CGContext {
  public func setLineDash(phase: CGFloat, lengths: [CGFloat]) { __setLineDash(phase: phase, lengths: lengths, count: lengths.count) }
  public func move(to p: CGPoint) { __moveTo(x: p.x, y: p.y) }
  public func addLine(to p: CGPoint) { __addLineTo(x: p.x, y: p.y) }
  public func fillPath(using rule: CGPathFillRule = .winding) {
    switch rule {
    case .winding: __fillPath()
    case .evenOdd: __eoFillPath()
    }
  }
  public var textPosition: CGPoint {
    get { __textPosition }
    set { __setTextPosition(x: newValue.x, y: newValue.y) }
  }
  public func draw(_ image: CGImage, in rect: CGRect, byTiling: Bool = false) {
    if byTiling { __draw(in: rect, byTiling: image) } else { __draw(in: rect, image: image) }
  }
}

@inline(__always) func with<R>(_ t: CGAffineTransform, _ f: (UnsafePointer<CGAffineTransform>?) -> R) -> R {
  if t.isId { return f(nil) }
  var m = t
  return withUnsafePointer(to: &m) { f($0) }
}

extension CGMutablePath {
  public func move(to p: CGPoint, transform t: CGAffineTransform = .identity) { with(t) { __moveTo(transform: $0, x: p.x, y: p.y) } }
  public func addLine(to p: CGPoint, transform t: CGAffineTransform = .identity) { with(t) { __addLineTo(transform: $0, x: p.x, y: p.y) } }
  public func addLines(between ps: [CGPoint], transform t: CGAffineTransform = .identity) {
    with(t) { __addLines(transform: $0, between: ps, count: ps.count) }
  }
  public func addPath(_ p: CGPath, transform t: CGAffineTransform = .identity) { with(t) { __addPath(transform: $0, path: p) } }
}

// Ein Teilpfad als Folge von Kurven dritten Grades, damit er sich umdrehen lässt
private struct Sub {
  var start: CGPoint
  var segs: [(line: Bool, a: CGPoint, b: CGPoint, end: CGPoint)] = []
  var closed = false
  var area: Double {                                       // doppelte Fläche mit Vorzeichen, über die Stützpunkte
    var s = 0.0, p = start
    func add(_ q: CGPoint) { s += Double(p.x) * Double(q.y) - Double(q.x) * Double(p.y); p = q }
    for g in segs { if !g.line { add(g.a); add(g.b) }; add(g.end) }
    add(start)
    return s
  }
  var reversed: Sub {
    var r = Sub(start: segs.last?.end ?? start)
    r.closed = closed
    for i in segs.indices.reversed() {
      let g = segs[i]
      r.segs.append((g.line, g.b, g.a, i > 0 ? segs[i - 1].end : start))
    }
    return r
  }
  func add(to p: CGMutablePath) {
    p.__moveTo(transform: nil, x: start.x, y: start.y)
    for g in segs {
      if g.line { p.__addLineTo(transform: nil, x: g.end.x, y: g.end.y) }
      else { p.__addCurve(transform: nil, cp1x: g.a.x, cp1y: g.a.y, cp2x: g.b.x, cp2y: g.b.y, endingAtX: g.end.x, y: g.end.y) }
    }
    if closed { p.closeSubpath() }
  }
}
private final class Collector { var subs: [Sub] = [] }
private func subpaths(_ path: CGPath) -> [Sub] {
  let c = Collector()
  path.apply(info: Unmanaged.passUnretained(c).toOpaque()) { info, ep in
    let c = Unmanaged<Collector>.fromOpaque(info!).takeUnretainedValue(), e = ep.pointee, p = e.points
    if e.type == .moveToPoint { c.subs.append(Sub(start: p[0])); return }
    if c.subs.isEmpty { return }
    let n = c.subs.count - 1
    if c.subs[n].closed && e.type != .closeSubpath { c.subs.append(Sub(start: c.subs[n].start)) }
    let k = c.subs.count - 1, from = c.subs[k].segs.last?.end ?? c.subs[k].start
    switch e.type {
    case .addLineToPoint: c.subs[k].segs.append((true, from, p[0], p[0]))
    case .addQuadCurveToPoint:
      func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * (2.0 / 3.0) }
      c.subs[k].segs.append((false, CGPoint(x: mix(from.x, p[0].x), y: mix(from.y, p[0].y)),
                             CGPoint(x: mix(p[1].x, p[0].x), y: mix(p[1].y, p[0].y)), p[1]))
    case .addCurveToPoint: c.subs[k].segs.append((false, p[0], p[1], p[2]))
    default: c.subs[k].closed = true
    }
  }
  return c.subs
}

extension CGPath {
  public func contains(_ p: CGPoint, using rule: CGPathFillRule = .winding, transform t: CGAffineTransform = .identity) -> Bool {
    with(t) { __containsPoint(transform: $0, point: p, eoFill: rule == .evenOdd) }
  }
  // Näherung ohne Schnittpunktrechnung: der abgezogene Pfad läuft andersherum mit, die Umlaufzahl hebt sich in ihm auf. Genau, solange er
  // ganz innerhalb liegt (Aussparungen in Symbolen und Rahmen, dafür benutzt Logic es).
  public func subtracting(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
    let mine = subpaths(self), out = CGMutablePath()
    let sign = mine.reduce(0) { $0 + $1.area } >= 0
    for s in mine { s.add(to: out) }
    for s in subpaths(other) { ((s.area >= 0) == sign ? s.reversed : s).add(to: out) }
    return out
  }
}
