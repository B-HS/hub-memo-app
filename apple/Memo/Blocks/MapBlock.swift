import MapKit
import MemoKit
import SwiftUI

extension MapPosition {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// Asks Apple where a place is that is known by its name there. The answers stay in memory only, since Apple lets nobody keep them.
@Observable final class PlaceFinder {
    static let shared = PlaceFinder()
    private var found: [String: MKMapItem] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func item(_ id: String) -> MKMapItem? { found[id] }

    func look(up id: String) async {
        guard found[id] == nil, !asked.contains(id), let identifier = MKMapItem.Identifier(rawValue: id) else { return }
        asked.insert(id)
        do { found[id] = try await MKMapItemRequest(mapItemIdentifier: identifier).mapItem } catch { asked.remove(id) }
    }

    func remember(_ item: MKMapItem) { if let id = item.identifier?.rawValue { found[id] = item } }

    func position(of spot: MapPlace.Spot) -> MapPosition? {
        switch spot {
        case .position(let position): position
        case .known(let id): found[id].flatMap { MapPosition(latitude: $0.placemark.coordinate.latitude, longitude: $0.placemark.coordinate.longitude) }
        }
    }
}

/// A place in the text. A new one asks where it is by itself. Maps are for administrators only, and others see the name.
struct MapBlock: View {
    let model: BlockModel
    @State private var draft: PlaceDraft?
    @Environment(MemoSession.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        let place = MapPlace(model.attributes)
        Group {
            if let place {
                VStack(spacing: 0) {
                    if session.account.isAdmin {
                        PlaceMap(spot: place.spot, name: place.label, zoom: place.zoom).frame(height: place.height ?? 280)
                        Hairline()
                    }
                    foot(place)
                }
                .background(.card)
                .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
            } else if model.isEditable, session.account.isAdmin {
                BoxButton(words("map.choosePlace"), icon: .mapPin, look: .outline, size: .sm) { open(nil) }.form(self, alignsEnd: false)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: model.isNew, initial: true) { if model.takeNew(), session.account.isAdmin { open(place) } }
    }

    private func foot(_ place: MapPlace) -> some View {
        HStack(spacing: 0) {
            Button { if let url = URL(string: place.address) { openURL(url) } } label: {
                HStack(spacing: 6) {
                    Text(verbatim: place.label).text(.xxs).lineLimit(1)
                    Icon(.externalLink, size: 12)
                }
                .foregroundStyle(.mutedInk)
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words("map.openNamed", ["name": .text(place.label)]))
            Spacer(minLength: 0)
            if model.isEditable, session.account.isAdmin {
                BarIconButton(words("map.edit"), .pencil, line: .none, width: 28) { open(place) }.form(self, alignsEnd: true)
            }
        }
        .frame(height: 27)
    }

    private func open(_ place: MapPlace?) { draft = PlaceDraft(place) }

    /// A map without a place shows nothing, so it goes again.
    private func close() {
        guard let draft else { return }
        self.draft = nil
        if let spot = draft.spot {
            model.set(MapPlace(spot: spot, name: draft.savedName).attributes)
        } else if MapPlace(model.attributes) == nil {
            model.remove()
        }
    }

    fileprivate var isOpen: Binding<Bool> { Binding(get: { draft != nil }, set: { if !$0 { close() } }) }

    @ViewBuilder fileprivate var form: some View {
        if let draft {
            ThinScroll {
                VStack(alignment: .leading, spacing: 12) {
                    PlaceFields(draft: Binding(get: { self.draft ?? draft }, set: { self.draft = $0 }))
                    BoxButton(words("map.done"), size: .sm) {
                        close()
                        model.leave()
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(12)
            }
            .frame(width: 320)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("map.choosePlace"))
        }
    }
}

extension View {
    fileprivate func form(_ block: MapBlock, alignsEnd: Bool) -> some View { box(isPresented: block.isOpen, alignsEnd: alignsEnd) { block.form } }
}

/// A place that may still miss where it is.
struct PlaceDraft: Equatable {
    var name = ""
    var spot: MapPlace.Spot?
    /// What the user looked for when a place was found by its name. Apple's own names may not be kept.
    var searched = ""

    init(_ place: MapPlace?) {
        name = place?.name ?? ""
        spot = place?.spot
        searched = name
    }

    var savedName: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .known = spot { return name.isEmpty ? searched : name }
        return name
    }
}

/// One place on a map of Apple.
struct PlaceMap: View {
    let spot: MapPlace.Spot?
    let name: String
    var zoom: Double?
    var onPress: ((MapPosition) -> Void)?
    @State private var camera = MapCameraPosition.automatic
    @State private var region: MKCoordinateRegion?
    @Environment(\.words) private var words

    var body: some View {
        let position = spot.flatMap(PlaceFinder.shared.position)
        MapReader { reader in
            Map(position: $camera, interactionModes: [.pan, .zoom]) {
                if let position {
                    Annotation(name, coordinate: position.coordinate, anchor: .bottom) { MapPinMark() }.annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted))
            .mapControlVisibility(.hidden)
            .onMapCameraChange { region = $0.region }
            .onTapGesture { point in
                guard let onPress, let place = reader.convert(point, from: .local) else { return }
                if let position = MapPosition(latitude: place.latitude, longitude: place.longitude) { onPress(position.rounded) }
            }
        }
        .accessibilityLabel(name.isEmpty ? words("map.role") : name)
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 0) {
                IconButton(words("map.closer"), .plus) { move(by: 0.5) }
                IconButton(words("map.farther"), .minus) { move(by: 2) }
                IconButton(words("map.fit"), .maximize) { withAnimation { camera = Self.camera(position, zoom) } }
            }
            .background(.card)
            .overlay { Rectangle().strokeBorder(.border) }
            .padding(8)
        }
        .task(id: spot) { if case .known(let id) = spot { await PlaceFinder.shared.look(up: id) } }
        .onChange(of: position, initial: true) { old, new in
            // The map stays as it is after a press on it.
            if onPress == nil || region == nil || new.map({ !isShown($0) }) == true { camera = Self.camera(new, zoom) }
        }
    }

    private static func camera(_ position: MapPosition?, _ zoom: Double?) -> MapCameraPosition {
        guard let position else { return .automatic }
        let span = zoom.map { 360 / pow(2, $0) * 2 } ?? 0.01
        return .region(MKCoordinateRegion(center: position.coordinate, span: MKCoordinateSpan(latitudeDelta: min(span, 90), longitudeDelta: min(span, 180))))
    }

    private func isShown(_ position: MapPosition) -> Bool {
        guard let region else { return false }
        return abs(position.latitude - region.center.latitude) < region.span.latitudeDelta / 2
            && abs(position.longitude - region.center.longitude) < region.span.longitudeDelta / 2
    }

    private func move(by factor: Double) {
        guard var next = region else { return }
        next.span.latitudeDelta = min(max(next.span.latitudeDelta * factor, 0.0005), 150)
        next.span.longitudeDelta = min(max(next.span.longitudeDelta * factor, 0.0005), 300)
        withAnimation { camera = .region(next) }
    }
}

private struct MapPinMark: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.signal).frame(width: 12, height: 12).overlay { Rectangle().fill(.onSignal).frame(width: 4, height: 4) }
            Rectangle().fill(.signal).frame(width: 2, height: 8)
        }
    }
}

/// What a place is called and where it is. The user looks for its name, presses the map, or pastes the address of a map that they have found it on.
struct PlaceFields: View {
    @Binding var draft: PlaceDraft
    @State private var written = ""
    @State private var found: [MKMapItem]?
    @State private var isSearching = false
    @State private var isFailed = false
    @Environment(\.words) private var words

    var body: some View {
        let isWrong = !written.trimmingCharacters(in: .whitespaces).isEmpty && MapPosition.read(written) == nil
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                label(words("map.name"))
                HStack(spacing: 8) {
                    TextBox(label: words("map.name"), text: $draft.name, onSubmit: search)
                    BoxButton(words("map.search"), icon: .search, look: .outline, isBusy: isSearching, action: search)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if isFailed { note(words("map.searchFailed"), .destructive) } else { note(words("app.mapSearchHint")) }
                if let found { results(found) }
            }
            VStack(alignment: .leading, spacing: 6) {
                label(words("map.position"))
                TextBox(label: words("map.position"), text: $written, placeholder: "37.5665, 126.9780", hasError: isWrong)
                note(isWrong ? words("map.positionWrong") : words("map.positionHint"), isWrong ? .destructive : .mutedInk)
            }
            PlaceMap(spot: draft.spot, name: draft.name) { position in
                written = position.text
                draft.spot = .position(position)
            }
            .frame(height: 192)
            .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        }
        .onAppear { if case .position(let position) = draft.spot { written = position.text } }
        .onChange(of: written) { _, text in
            if let position = MapPosition.read(text)?.rounded {
                draft.spot = .position(position)
            } else if case .position = draft.spot, text.trimmingCharacters(in: .whitespaces).isEmpty {
                draft.spot = nil
            }
        }
    }

    private func label(_ text: String) -> some View { Text(verbatim: text).text(.xs, .medium).foregroundStyle(.ink) }
    private func note(_ text: String, _ tone: Tone = .mutedInk) -> some View { Text(verbatim: text).text(.xxs, lineHeight: 16).foregroundStyle(tone) }

    private func results(_ items: [MKMapItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty { note(words("map.foundNothing")).padding(.horizontal, 12).padding(.vertical, 8) }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Hairline() }
                Button { choose(item) } label: {
                    Hovering { isHovered in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.name ?? "").text(.xs).foregroundStyle(.ink).lineLimit(1)
                            Text(verbatim: item.placemark.title ?? "").text(.xs).foregroundStyle(.mutedInk).lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isHovered ? Tone.muted : .clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("map.found"))
    }

    private func search() {
        let wanted = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !isSearching else { return }
        (isSearching, isFailed) = (true, false)
        Task {
            defer { isSearching = false }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = wanted
            do {
                found = Array(try await MKLocalSearch(request: request).start().mapItems.prefix(8))
            } catch let error as MKError where error.code == .placemarkNotFound {
                found = []
            } catch {
                (found, isFailed) = (nil, true)
            }
        }
    }

    /// Only the name that the user looked for and Apple's sign for the place are kept.
    private func choose(_ item: MKMapItem) {
        PlaceFinder.shared.remember(item)
        draft.searched = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        (found, written) = (nil, "")
        if let id = item.identifier?.rawValue {
            draft.spot = .known(id)
        } else if let position = MapPosition(latitude: item.placemark.coordinate.latitude, longitude: item.placemark.coordinate.longitude) {
            written = position.rounded.text
            draft.spot = .position(position.rounded)
        }
    }
}
