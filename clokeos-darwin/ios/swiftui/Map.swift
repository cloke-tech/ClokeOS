// _MapKit_SwiftUI für ClokeOS: Kartenmaterial gibt es nicht, die Ansicht zeigt stattdessen Ort und Koordinaten der Markierungen als Text
import Foundation
import CoreLocation
import SwiftUI
import UIKit

@preconcurrency @MainActor public protocol MapContent {
    associatedtype Body: MapContent
    @MainActor @preconcurrency var body: Self.Body { get }
    @MainActor @preconcurrency static func _makeMapContent(content: _GraphValue<Self>, inputs: _MapContentInputs) -> _MapContentOutputs
    @MainActor @preconcurrency static func _mapContentCount(inputs: _MapContentInputs) -> Int?
}
public struct _MapContentInputs {}
public struct _MapContentOutputs {}
extension MapContent {
    public static func _makeMapContent(content: _GraphValue<Self>, inputs: _MapContentInputs) -> _MapContentOutputs { _MapContentOutputs() }
    public static func _mapContentCount(inputs: _MapContentInputs) -> Int? { nil }
}
extension MapContent where Body == Never { public var body: Never { fatalError() } }
extension Never: MapContent {}
@MainActor private protocol Places { var places: [(String, CLLocationCoordinate2D)] { get } }
@MainActor private func places(_ a: Any) -> [(String, CLLocationCoordinate2D)] { (a as? any Places)?.places ?? [] }
@MainActor @preconcurrency public struct Marker<Label>: MapContent where Label: View { let title: String, at: CLLocationCoordinate2D
    public typealias Body = Never
    @_disfavoredOverload @MainActor @preconcurrency public init<S>(_ title: S, systemImage: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image>, S: StringProtocol { self.title = String(title); at = coordinate }
}
extension Marker: Places { fileprivate var places: [(String, CLLocationCoordinate2D)] { [(title, at)] } }
extension Optional: MapContent where Wrapped: MapContent { public typealias Body = Never }
extension Optional: Places where Wrapped: MapContent { fileprivate var places: [(String, CLLocationCoordinate2D)] { map { _MapKit_SwiftUI.places($0) } ?? [] } }
extension ForEach: MapContent where Content: MapContent {
    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @MapContentBuilder content: @escaping (Data.Element) -> Content) { self.init(_ukData: data, id: id, content: content) }
}
extension ForEach: Places where Content: MapContent { fileprivate var places: [(String, CLLocationCoordinate2D)] { data.flatMap { _MapKit_SwiftUI.places(content($0)) } } }
@resultBuilder public struct MapContentBuilder { public static func buildBlock<C>(_ c: C) -> C where C: MapContent { c } }
@MainActor @preconcurrency public struct MapContentView<SelectionValue, Content>: View where SelectionValue: Hashable, Content: MapContent {
    let content: Content
    public var body: some View { Text(verbatim: places(content).map { $0.0 + "\n" + String(format: "%.5f, %.5f", $0.1.latitude, $0.1.longitude) }.joined(separator: "\n\n")) }
}
public struct MapCameraBounds { }
public struct MapInteractionModes: OptionSet {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let pan = Self(rawValue: 1), zoom = Self(rawValue: 2), all = Self(rawValue: 15)
}
@MainActor @preconcurrency public struct Map<Content>: View where Content: View { let content: Content; public var body: some View { content } }
extension Map {
    @_disfavoredOverload @MainActor @preconcurrency public init<SelectedValue, C>(bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all, selection: Binding<SelectedValue?>, scope: Namespace.ID? = nil,
        @MapContentBuilder content: () -> C) where Content == MapContentView<SelectedValue, C>, SelectedValue: Hashable, C: MapContent { self.content = MapContentView(content: content()) }
}
