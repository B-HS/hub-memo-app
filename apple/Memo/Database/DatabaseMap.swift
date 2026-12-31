import MapKit
import MemoKit
import SwiftUI

/// The rows of a view where they are. Those that would lie over each other share a pin.
struct DatabaseMap: View {
    /// How close two pins can come before they share one, in points.
    private static let gatherWidth = 96.0
    private static let gatherHeight = 32.0
    /// Below this the map does not go any closer.
    private static let closest = 0.0008

    private struct Placed: Identifiable {
        let page: MemoPage
        let place: MapPlace
        let position: MapPosition
        var id: String { page.id }
    }

    private struct Pin: Identifiable {
        var rows: [Placed]
        var id: String { rows[0].id }
    }

    let view: ShownView
    let colors: RowColors
    @State private var camera = MapCameraPosition.automatic
    @State private var region: MKCoordinateRegion?
    @State private var size = CGSize.zero
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    var body: some View {
        if let property = view.source.placeProperty(of: view.view) {
            let known = view.shown.rows.compactMap { page -> (MemoPage, MapPlace)? in
                guard case .place(let place)? = page.value(of: property) else { return nil }
                return (page, place.place)
            }
            let placed = known.compactMap { page, place in PlaceFinder.shared.position(of: place.spot).map { Placed(page: page, place: place, position: $0) } }
            VStack(spacing: 0) {
                map(placed)
                if view.shown.rows.count > known.count {
                    Hairline()
                    Text(verbatim: words("map.without", ["count": .count(view.shown.rows.count - known.count)])).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
                        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(.card)
                }
            }
            .frame(width: planeSize.width)
            .frame(height: max(planeSize.height, minHeight))
            .task(id: known.map(\.0.id)) { for case .known(let id) in known.map(\.1.spot) { await PlaceFinder.shared.look(up: id) } }
        } else {
            EmptyBox(words("map.noPlaceTitle"), description: words("map.noPlaceDescription"), icon: .mapPinOff).frame(width: planeSize.width)
        }
    }

    private var minHeight: Double {
        switch view.view.look.mapHeight {
        case .small: 256
        case .medium: 320
        case .large: 480
        }
    }

    private func map(_ placed: [Placed]) -> some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            ForEach(gather(placed)) { pin in
                Annotation("", coordinate: pin.rows[0].position.coordinate, anchor: .bottom) { mark(pin) }.annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted))
        .mapControlVisibility(.hidden)
        .onMapCameraChange { region = $0.region }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .accessibilityLabel(words("database.viewType.map"))
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 0) {
                IconButton(words("map.closer"), .plus) { zoom(by: 0.5) }
                IconButton(words("map.farther"), .minus) { zoom(by: 2) }
                IconButton(words("map.fit"), .maximize) { withAnimation { camera = Self.camera(placed) } }
            }
            .background(.card)
            .overlay { Rectangle().strokeBorder(.border) }
            .padding(8)
        }
        .onChange(of: placed.map(\.id), initial: true) { camera = Self.camera(placed) }
    }

    private static func camera(_ placed: [Placed], factor: Double = 1.4) -> MapCameraPosition {
        guard let first = placed.first?.position else { return .automatic }
        let (latitudes, longitudes) = (placed.map(\.position.latitude), placed.map(\.position.longitude))
        let (bottom, top) = (latitudes.min() ?? first.latitude, latitudes.max() ?? first.latitude)
        let (left, right) = (longitudes.min() ?? first.longitude, longitudes.max() ?? first.longitude)
        return .region(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: (bottom + top) / 2, longitude: (left + right) / 2),
                span: MKCoordinateSpan(latitudeDelta: min(max((top - bottom) * factor, 0.01), 150), longitudeDelta: min(max((right - left) * factor, 0.01), 300))))
    }

    private func zoom(by factor: Double) {
        guard var next = region else { return }
        next.span.latitudeDelta = min(max(next.span.latitudeDelta * factor, 0.0005), 150)
        next.span.longitudeDelta = min(max(next.span.longitudeDelta * factor, 0.0005), 300)
        withAnimation { camera = .region(next) }
    }

    private func gather(_ placed: [Placed]) -> [Pin] {
        guard let region, size.width > 0 else { return placed.map { Pin(rows: [$0]) } }
        let (wide, high) = (region.span.longitudeDelta / size.width * Self.gatherWidth, region.span.latitudeDelta / size.height * Self.gatherHeight)
        var pins: [Pin] = []
        for one in placed {
            let near = pins.firstIndex { pin in
                abs(pin.rows[0].position.longitude - one.position.longitude) < wide && abs(pin.rows[0].position.latitude - one.position.latitude) < high
            }
            if let near { pins[near].rows.append(one) } else { pins.append(Pin(rows: [one])) }
        }
        return pins
    }

    @ViewBuilder private func mark(_ pin: Pin) -> some View {
        if pin.rows.count == 1 {
            let page = pin.rows[0].page
            let isOpened = page.id == view.openedRowId
            Button { view.onRowOpen(page.id) } label: {
                face(isDark: false, fill: colors.color(of: page)?.rowFill ?? .card, line: isOpened ? .ink : .border) {
                    Icon(.mapPin, size: 12).foregroundStyle(.mutedInk)
                    Text(verbatim: words.name(of: page)).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help(pin.rows[0].place.label)
        } else {
            BoxMenu {
                BoundedScroll(288) {
                    MenuRows(
                        actions: (canApproach ? [MenuAction("approach", words("map.approach"), .zoomIn) { withAnimation { camera = Self.camera(pin.rows, factor: 1.8) } }] : [])
                            + pin.rows.map { row in MenuAction(row.id, words.name(of: row.page), .mapPin) { view.onRowOpen(row.id) } })
                }
            } label: { _ in
                face(isDark: true, fill: .ink, line: .ink) { Text(verbatim: words("map.gathered", ["count": .count(pin.rows.count)])).monospacedDigit() }
            }
        }
    }

    private var canApproach: Bool { (region?.span.latitudeDelta ?? 1) > Self.closest }

    private func face(isDark: Bool, fill: Tone, line: Tone, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) { content() }.text(.xxs, .medium).foregroundStyle(isDark ? Tone.background : .ink).padding(.horizontal, 8).frame(maxWidth: 160).frame(height: 28)
                .fixedSize(horizontal: true, vertical: false).background(fill).overlay { Rectangle().strokeBorder(line) }
            Rectangle().fill(line == .border ? Tone.mutedInk : line).frame(width: 1, height: 6)
        }
    }
}
