import InstaDuckCore
import MapKit
import PondCore
import SwiftUI

/// The places tab: everywhere the couple has photos, as pins on a map or as a plain list.
struct PlacesView: View {
    @Environment(InstaDuckModel.self) private var model
    @Environment(Router.self) private var router
    @State private var position: MapCameraPosition = .automatic
    /// The opening view is chosen once; after that the camera belongs to the reader.
    @State private var hasFramed = false
    /// How far out the camera sits, so that centring on a pin keeps the zoom the reader chose.
    @State private var cameraDistance: Double?
    /// The degrees of longitude the map shows across its width. With the width in points it
    /// says how close two places are on screen.
    @State private var longitudeSpan: Double?
    @State private var mapWidth: CGFloat = 0
    /// How much of the bottom of the screen this view is told to keep clear.
    @State private var bottomInset: CGFloat = 0
    @State private var selected: PlaceSummary.ID?
    @State private var showsList = false

    /// The height of the app's tab bar (see `MainTabView`), which lies over the bottom of every tab.
    private static let tabBarHeight: CGFloat = 49

    var body: some View {
        // Most photographed first, which is also the order of the list.
        let places = model.library.places
        let pins = uncluttered(places.compactMap { Pin($0) })
        ZStack {
            if pins.isEmpty {
                placeholder
            } else {
                // The map stays mounted under the list so its camera survives a look at the list.
                map(pins)
                    .accessibilityHidden(showsList)
            }
            if showsList && !places.isEmpty {
                list(places)
                    .background { Color(.systemBackground).ignoresSafeArea() }
                    .transition(.opacity)
                    // Without this a ZStack drops the leaving list behind the map, and the
                    // way back to the map cuts instead of fading.
                    .zIndex(1)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            mapWidth = width
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.bottom
        } action: { inset in
            bottomInset = inset
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            header(showsToggle: !places.isEmpty)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: places.isEmpty, initial: true) {
            guard !hasFramed, let frame = MapFrame.opening(on: places) else { return }
            hasFramed = true
            // The map reports its own span once it has settled; until then this is the best guess.
            longitudeSpan = frame.longitudeSpan
            position = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: frame.center.latitude, longitude: frame.center.longitude),
                span: MKCoordinateSpan(latitudeDelta: frame.latitudeSpan, longitudeDelta: frame.longitudeSpan)
            ))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("places")
    }

    // MARK: Header

    private func header(showsToggle: Bool) -> some View {
        HStack {
            // The capsule keeps its height, so the title grows only as far as still fits in it.
            Text("Places")
                .scaledFont(size: 17, weight: .bold, upTo: .xxxLarge)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.regularMaterial, in: Capsule())
                .accessibilityAddTraits(.isHeader)
            Spacer()
            HStack(spacing: 8) {
                if showsToggle {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showsList.toggle() }
                    } label: {
                        Image(systemName: showsList ? "map" : "list.bullet")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 46, height: 36)
                            .background(.regularMaterial, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PlainPressStyle())
                    .accessibilityLabel(showsList ? "Show map" : "Show list")
                    .accessibilityIdentifier("places.toggle")
                }
                // In a capsule of its own, like the toggle: a bare glyph is lost over a map.
                PondButton(placement: .capsule)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background {
            // Over the map the header floats; over the list it needs something to scroll under.
            if showsList {
                Color(.systemBackground).ignoresSafeArea(edges: .top)
            }
        }
    }

    // MARK: Map

    private func map(_ pins: [Pin]) -> some View {
        // Rotation and pitch are off: north stays up and no compass competes with the header.
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(pins) { pin in
                Annotation(pin.place.name, coordinate: pin.coordinate) {
                    PlacePin(place: pin.place, hiddenPlaces: pin.hiddenPlaces, isSelected: pin.id == selected) {
                        select(pin)
                    }
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .onMapCameraChange { context in
            cameraDistance = context.camera.distance
            // Sorting the pins again when a move ends, not during it, keeps them still under the finger.
            longitudeSpan = context.region.span.longitudeDelta
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let place = selectedPlace {
                    PlaceCard(
                        place: place,
                        photos: model.library.glimpse(ofPlace: place.name, limit: 12),
                        open: { router.push($0) },
                        close: { withAnimation(.spring(duration: 0.35)) { selected = nil } }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
            // With or without a card, the map keeps its logo and legal link above what this clears.
            .padding(.bottom, tabBarOverlap)
        }
        .ignoresSafeArea(edges: .top)
    }

    /// How much of the bottom of the map the tab bar covers. Inside a tab's navigation stack
    /// the tab bar is not always counted in the space to keep clear: when that space is too
    /// thin to hold the bar it is only the home indicator's, and the bar lies just above it.
    private var tabBarOverlap: CGFloat {
        bottomInset < Self.tabBarHeight ? Self.tabBarHeight : 0
    }

    /// One pin for each pin's width of map. Where places crowd each other at this zoom the
    /// most photographed one is drawn and the rest appear on zooming in.
    private func uncluttered(_ pins: [Pin]) -> [Pin] {
        guard let longitudeSpan, longitudeSpan > 0, mapWidth > 0 else { return pins }
        // The selected place goes first, so it keeps its pin whatever is around it.
        let ordered = pins.filter { $0.id == selected } + pins.filter { $0.id != selected }
        let piles = MapFrame.piles(
            of: ordered.map(\.centroid),
            pointsPerDegree: Double(mapWidth) / longitudeSpan,
            gap: Double(PlacePin.diameter) + 2
        )
        return piles.compactMap { pile -> Pin? in
            guard let top = pile.first else { return nil }
            var pin = ordered[top]
            pin.hiddenPlaces = pile.count - 1
            return pin
        }
    }

    private var selectedPlace: PlaceSummary? {
        selected.flatMap { name in model.library.places.first { $0.name == name } }
    }

    /// Tapping a pin opens its card and brings it to the middle; tapping it again closes the card.
    private func select(_ pin: Pin) {
        Haptics.tap()
        withAnimation(.spring(duration: 0.35)) {
            if selected == pin.id {
                selected = nil
            } else {
                selected = pin.id
                if let cameraDistance {
                    position = .camera(MapCamera(centerCoordinate: pin.coordinate, distance: cameraDistance))
                }
            }
        }
    }

    // MARK: List

    private func list(_ places: [PlaceSummary]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(places) { place in
                    Button {
                        router.push(.collection(.place(place.name)))
                    } label: {
                        HStack(spacing: 12) {
                            PhotoImage(photo: place.cover, size: .cropped(points: 56, aspect: 1))
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                    .scaledFont(size: 15, weight: .semibold)
                                    .foregroundStyle(.primary)
                                Text(Format.plural(place.photoCount, "photo"))
                                    .scaledFont(size: 13)
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainPressStyle())
                    .accessibilityIdentifier("places.row")
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Empty

    @ViewBuilder private var placeholder: some View {
        if model.isLoadingLibrary {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "map")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.secondary)
                Text("No places yet")
                    .scaledFont(size: 19, weight: .semibold)
                Text("Photos with a location will appear on this map.")
                    .scaledFont(size: 14)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("places.empty")
        }
    }
}

/// A place that can go on the map: one whose photos say where they were taken.
private struct Pin: Identifiable {
    let place: PlaceSummary
    let centroid: InstaDuckCore.Coordinate
    /// How many other places are too close to draw at this zoom and wait under this pin.
    var hiddenPlaces = 0

    var id: PlaceSummary.ID { place.id }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: centroid.latitude, longitude: centroid.longitude)
    }

    init?(_ place: PlaceSummary) {
        guard let centroid = place.centroid else { return nil }
        self.place = place
        self.centroid = centroid
    }
}

/// A place's cover in a white ring, with how many photos were taken there.
/// It is handed everything it shows: the map hosts annotations apart from the screen around
/// them, so they cannot count on the screen's environment objects.
private struct PlacePin: View {
    static let diameter: CGFloat = 46

    let place: PlaceSummary
    /// How many other places wait under this pin until the map is zoomed in.
    let hiddenPlaces: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PhotoImage(photo: place.cover, size: .cropped(points: Self.diameter, aspect: 1))
                .frame(width: Self.diameter, height: Self.diameter)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
                .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                .background {
                    // The edge of a second pin under this one says there is more here than it shows.
                    if hiddenPlaces > 0 {
                        Circle()
                            .fill(.white)
                            .frame(width: Self.diameter - 6, height: Self.diameter - 6)
                            .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                            .offset(y: 8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Text(Format.count(place.photoCount))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(Theme.link, in: Capsule())
                        .offset(x: 7, y: -5)
                }
                .contentShape(Circle())
                .scaleEffect(isSelected ? 1.15 : 1)
                .animation(.spring(duration: 0.3, bounce: 0.4), value: isSelected)
                // The map sizes an annotation by its layout, which the badge, the shadow and
                // the selected scale all overflow; the padding keeps them from being cut off.
                .padding(12)
        }
        .buttonStyle(PlainPressStyle())
        .accessibilityLabel("\(place.name), \(Format.plural(place.photoCount, "photo"))")
        .accessibilityHint(hint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("places.pin")
    }

    private var hint: String {
        hiddenPlaces > 0 ? "\(Format.plural(hiddenPlaces, "more place")) close by. Zoom in to see them." : ""
    }
}

/// What the map shows about the selected place: its name, its size, a handful of its photos and the way in.
private struct PlaceCard: View {
    let place: PlaceSummary
    /// Newest first, and not all of them: see `PhotoLibrary.glimpse(ofPlace:limit:)`.
    let photos: [Photo]
    let open: (Route) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .scaledFont(size: 17, weight: .semibold)
                    Text("\(Format.plural(place.photoCount, "photo")) · \(Format.plural(place.dayCount, "day"))")
                        .scaledFont(size: 13)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    open(.collection(.place(place.name)))
                } label: {
                    Text("See all")
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.link)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityIdentifier("places.seeAll")
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color(.tertiarySystemFill), in: Circle())
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("places.card.close")
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)

            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(photos) { photo in
                        Button {
                            open(.posts(.place(place.name), start: photo.key))
                        } label: {
                            PhotoImage(photo: photo, size: .cropped(points: 72, aspect: 1))
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainPressStyle())
                        .accessibilityLabel("Photo, \(photo.localDay.title)")
                        .accessibilityIdentifier("places.photo")
                    }
                }
                .padding(.horizontal, 14)
            }
            .scrollIndicators(.hidden)
            // A new place starts its strip from the newest photo again.
            .id(place.name)
        }
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("places.card")
    }
}
