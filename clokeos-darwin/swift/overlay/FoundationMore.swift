// Teile von Apples Foundation-Overlay, die weder FoundationEssentials noch das alte offene Overlay (5.3) hat und die Mac-Programme importieren
// (Anlass: Logic Pros Klangbibliothek): NSPredicate(format:), lokalisierte Texte (String.LocalizationValue), Zahlformate, NSScanner,
// NSKeyedUnarchiver, NSData als Sammlung, NSDecimal, einfache Markdown-Texte. Eigene Fassung nach der veröffentlichten Schnittstelle,
// übersetzt zusammen mit dem alten Overlay (swift/foundation-objc.sh, fo2.dylib).
import FoundationEssentials
import ObjectiveC
import Darwin
import _SwiftFoundationOverlayShims

// MARK: NSPredicate, NSKeyedUnarchiver

extension NSPredicate {
    public convenience init(format predicateFormat: __shared String, _ args: CVarArg...) {
        let list = getVaList(args)
        self.init(format: predicateFormat, arguments: list)
    }
}

private func clkBytes(_ d: Data) -> NSData { return d.withUnsafeBytes { NSData(bytes: $0.baseAddress, length: $0.count) } }
extension NSKeyedUnarchiver {
    public static func unarchivedObject<DecodedObjectType>(ofClass cls: DecodedObjectType.Type, from data: Data) throws -> DecodedObjectType? where DecodedObjectType: NSObject, DecodedObjectType: NSCoding {
        return try unarchivedObject(ofClasses: [cls], from: data) as? DecodedObjectType
    }
    public static func unarchivedObject(ofClasses classes: [AnyClass], from data: Data) throws -> Any? {
        var error: NSError?
        let o = __NSKeyedUnarchiverSecureUnarchiveObjectOfClasses(NSSet(array: classes), clkBytes(data), &error)
        if let e = error { throw e }
        return o
    }
}

// MARK: NSScanner, NSData, NSDecimal

extension Scanner {
    public enum NumberRepresentation { case decimal, hexadecimal }
    private func clkHex() -> UInt64? {
        var v: UInt64 = 0
        return scanHexInt64(&v) ? v : nil
    }
    public func scanInt(representation: NumberRepresentation = .decimal) -> Int? {
        if representation == .hexadecimal { return clkHex().map { Int(truncatingIfNeeded: $0) } }
        var v = 0
        return scanInt(&v) ? v : nil
    }
    public func scanDouble(representation: NumberRepresentation = .decimal) -> Double? {
        if representation == .hexadecimal { return clkHex().map { Double($0) } }
        var v = 0.0
        return scanDouble(&v) ? v : nil
    }
    public func scanFloat(representation: NumberRepresentation = .decimal) -> Float? { return scanDouble(representation: representation).map { Float($0) } }
}

extension NSData {
    public var startIndex: Int { return 0 }
    public var endIndex: Int { return length }
    public subscript(position: Int) -> UInt8 {
        precondition(position >= 0 && position < length, "Index out of range")
        return bytes.load(fromByteOffset: position, as: UInt8.self)
    }
}

extension Foundation.Decimal {
    public init(integerLiteral value: Int) { self = NSDecimalNumber(value: value).decimalValue }
    public func _bridgeToObjectiveC() -> NSDecimalNumber { return NSDecimalNumber(decimal: self) }
}
public func pow(_ x: Foundation.Decimal, _ y: Int) -> Foundation.Decimal {
    var base = x, result = Foundation.Decimal(integerLiteral: 1)
    if y >= 0 { NSDecimalPower(&result, &base, y, .plain) }
    return result
}

// MARK: Lokalisierte Texte

extension String {
    /// Schlüssel mit Platzhaltern (%@) und die eingesetzten Werte
    public struct LocalizationValue: Equatable, ExpressibleByStringInterpolation {
        var key: String
        var arguments: [String]
        public init(_ value: String) { key = value; arguments = [] }
        public init(stringLiteral value: String) { key = value; arguments = [] }
        public init(stringInterpolation: StringInterpolation) { key = stringInterpolation.key; arguments = stringInterpolation.arguments }
        public struct StringInterpolation: StringInterpolationProtocol {
            var key = ""
            var arguments: [String] = []
            public init(literalCapacity: Int, interpolationCount: Int) {}
            public mutating func appendLiteral(_ literal: String) { for c in literal { key += c == "%" ? "%%" : String(c) } }
            public mutating func appendInterpolation(_ string: String) { key += "%@"; arguments.append(string) }
        }
        /// eingesetzter Text: %@, %1$@, %lld, %d und %% werden ersetzt
        func fill(_ pattern: String) -> String {
            var out = "", next = 0
            var i = pattern.startIndex
            while i < pattern.endIndex {
                guard pattern[i] == "%" else { out.append(pattern[i]); i = pattern.index(after: i); continue }
                var j = pattern.index(after: i), position = 0
                while j < pattern.endIndex, let d = pattern[j].wholeNumberValue { position = position * 10 + d; j = pattern.index(after: j) }
                if j < pattern.endIndex, pattern[j] == "$" { j = pattern.index(after: j) } else { position = 0 }
                while j < pattern.endIndex, pattern[j] == "l" { j = pattern.index(after: j) }
                guard j < pattern.endIndex else { break }
                if pattern[j] == "%" { out.append("%") } else {
                    let n = position > 0 ? position - 1 : next
                    if position == 0 { next += 1 }
                    if n < arguments.count { out += arguments[n] }
                }
                i = pattern.index(after: j)
            }
            return out
        }
    }
    public init(localized keyAndValue: String.LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        let text = (bundle ?? Bundle.main).localizedString(forKey: keyAndValue.key, value: nil, table: table)
        self = keyAndValue.arguments.isEmpty && !text.contains("%%") ? text : keyAndValue.fill(text)
    }
}

// MARK: Zahlformate

public enum NumberFormatStyleConfiguration {
    public struct Precision: Hashable, Sendable {
        var minimum: Int, maximum: Int
        public static func fractionLength(_ length: Int) -> Precision { return Precision(minimum: length, maximum: length) }
        public static func fractionLength<R: RangeExpression>(_ limits: R) -> Precision where R.Bound == Int {
            let r = limits.relative(to: 0 ..< 20)
            return Precision(minimum: r.lowerBound, maximum: Swift.max(r.lowerBound, r.upperBound - 1))
        }
    }
}
private func clkFormat(_ value: Double, percent: Bool, locale: Locale?, precision: NumberFormatStyleConfiguration.Precision?, rule: FloatingPointRoundingRule?, increment: Double?) -> String {
    var v = percent ? value * 100 : value
    if let i = increment, i > 0 { v = (v / i).rounded(rule ?? .toNearestOrEven) * i }
    let f = NumberFormatter()
    f.numberStyle = .decimal
    if let l = locale { f.setValue(NSLocale(localeIdentifier: l.identifier), forKey: "locale") }
    f.minimumFractionDigits = precision?.minimum ?? 0
    f.maximumFractionDigits = precision?.maximum ?? (percent ? 0 : 6)
    let s = f.string(from: NSNumber(value: v)) ?? "\(v)"
    return percent ? s + "%" : s
}

public struct FloatingPointFormatStyle<Value: BinaryFloatingPoint>: Codable, Hashable, Sendable {
    var identifier: String
    var minimum: Int?, maximum: Int?
    public init(locale: Locale = .autoupdatingCurrent) { identifier = locale.identifier }
    public func precision(_ p: NumberFormatStyleConfiguration.Precision) -> Self { var s = self; s.minimum = p.minimum; s.maximum = p.maximum; return s }
    public func format(_ value: Value) -> String {
        return clkFormat(Double(value), percent: false, locale: Locale(identifier: identifier), precision: minimum.map { .init(minimum: $0, maximum: maximum ?? $0) }, rule: nil, increment: nil)
    }
    public func locale(_ locale: Locale) -> Self { var s = self; s.identifier = locale.identifier; return s }

    public struct Percent: Codable, Hashable, Sendable {
        var identifier: String
        var minimum: Int?, maximum: Int?, increment: Double?, down = false, up = false
        public init(locale: Locale = .autoupdatingCurrent) { identifier = locale.identifier }
        public func precision(_ p: NumberFormatStyleConfiguration.Precision) -> Self { var s = self; s.minimum = p.minimum; s.maximum = p.maximum; return s }
        public func rounded(rule: FloatingPointRoundingRule = .toNearestOrEven, increment: Double? = nil) -> Self {
            var s = self
            s.increment = increment ?? 1
            s.down = rule == .down || rule == .towardZero
            s.up = rule == .up || rule == .awayFromZero
            return s
        }
        public func format(_ value: Value) -> String {
            return clkFormat(Double(value), percent: true, locale: Locale(identifier: identifier), precision: minimum.map { .init(minimum: $0, maximum: maximum ?? $0) }, rule: down ? .down : up ? .up : nil, increment: increment)
        }
        public func locale(_ locale: Locale) -> Self { var s = self; s.identifier = locale.identifier; return s }
    }
}
extension FloatingPointFormatStyle: FormatStyle {}
extension FloatingPointFormatStyle.Percent: FormatStyle {}

public struct IntegerFormatStyle<Value: BinaryInteger>: Codable, Hashable, Sendable {
    public struct Percent: Codable, Hashable, Sendable {
        var identifier: String
        public init(locale: Locale = .autoupdatingCurrent) { identifier = locale.identifier }
        public func format(_ value: Value) -> String { return clkFormat(Double(value) / 100, percent: true, locale: Locale(identifier: identifier), precision: nil, rule: nil, increment: nil) }
        public func locale(_ locale: Locale) -> Self { var s = self; s.identifier = locale.identifier; return s }
    }
}
extension IntegerFormatStyle.Percent: FormatStyle {}

extension BinaryInteger {
    public func formatted() -> String { return clkFormat(Double(self), percent: false, locale: nil, precision: nil, rule: nil, increment: nil) }
    public func formatted<S>(_ format: S) -> S.FormatOutput where Self == S.FormatInput, S: FormatStyle { return format.format(self) }
}
extension BinaryFloatingPoint {
    public func formatted() -> String { return clkFormat(Double(self), percent: false, locale: nil, precision: nil, rule: nil, increment: nil) }
    public func formatted<S>(_ format: S) -> S.FormatOutput where Self == S.FormatInput, S: FormatStyle { return format.format(self) }
}

// MARK: AttributedString

extension AttributedString {
    public struct FormattingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
    }
    public init(localized keyAndValue: String.LocalizationValue, options: FormattingOptions = [], table: String? = nil, bundle: Bundle? = nil, locale: Locale? = nil, comment: StaticString? = nil) {
        self.init(String(localized: keyAndValue, table: table, bundle: bundle, locale: locale ?? .current, comment: comment))
    }
    public struct MarkdownParsingOptions: Sendable {
        public enum InterpretedSyntax: Sendable { case full, inlineOnly, inlineOnlyPreservingWhitespace }
        public enum FailurePolicy: Sendable { case throwError, returnPartiallyParsedIfPossible }
        public var allowsExtendedAttributes: Bool
        public var interpretedSyntax: InterpretedSyntax
        public var failurePolicy: FailurePolicy
        public var languageCode: String?
        public init(allowsExtendedAttributes: Bool = false, interpretedSyntax: InterpretedSyntax = .full, failurePolicy: FailurePolicy = .throwError, languageCode: String? = nil) {
            self.allowsExtendedAttributes = allowsExtendedAttributes
            self.interpretedSyntax = interpretedSyntax
            self.failurePolicy = failurePolicy
            self.languageCode = languageCode
        }
    }
    /// Der Text ohne die Auszeichnung: **fett**, *kursiv*, `Code` und [Text](Ziel) verlieren ihre Zeichen, Attribute entstehen nicht
    public init(markdown: String, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        var out = "", rest = Substring(markdown)
        while let c = rest.first {
            if c == "\\", let n = rest.dropFirst().first { out.append(n); rest = rest.dropFirst(2); continue }
            if c == "*" || c == "`" { rest = rest.dropFirst(); continue }
            if c == "[", let close = rest.firstIndex(of: "]"), rest[close...].dropFirst().first == "(", let end = rest[close...].firstIndex(of: ")") {
                out += rest[rest.index(after: rest.startIndex) ..< close]
                rest = rest[rest.index(after: end)...]
                continue
            }
            out.append(c)
            rest = rest.dropFirst()
        }
        self.init(out)
    }
}
extension AttributedStringProtocol {
    public func range<T: StringProtocol>(of stringToFind: T, options: NSString.CompareOptions = [], locale: Locale? = nil) -> Range<AttributedString.Index>? {
        let all = Array(characters), find = Array(String(stringToFind))
        let fold = options.contains(.caseInsensitive)
        func same(_ a: Character, _ b: Character) -> Bool { return a == b || fold && a.lowercased() == b.lowercased() }
        guard !find.isEmpty, all.count >= find.count else { return nil }
        let starts = Array(0 ... all.count - find.count)
        for s in options.contains(.backwards) ? starts.reversed() : starts where (0 ..< find.count).allSatisfy({ same(all[s + $0], find[$0]) }) {
            let a = characters.index(characters.startIndex, offsetBy: s)
            return a ..< characters.index(a, offsetBy: find.count)
        }
        return nil
    }
}

// MARK: Texte und Sammlungen als Formatargumente (%@); in Apples Foundation, nicht in der Stdlib

extension String: CVarArg {}
extension Array: CVarArg {}
extension Dictionary: CVarArg {}
extension Set: CVarArg {}
