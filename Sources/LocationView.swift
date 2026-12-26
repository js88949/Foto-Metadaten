import SwiftUI
import MapKit
import CoreLocation

struct SearchPlace: Identifiable {
    let id = UUID()
    let item: MKMapItem
    var coordinate: CLLocationCoordinate2D { item.placemark.coordinate }
    var title: String { item.name ?? item.placemark.name ?? "Unbenannter Ort" }
    var subtitle: String {
        let address = item.placemark
        return [address.thoroughfare, address.locality, address.administrativeArea, address.country].compactMap { $0 }.joined(separator: ", ")
    }
}

@MainActor final class PlaceSearch: ObservableObject {
    @Published var query = ""
    @Published var results: [SearchPlace] = []
    @Published var searching = false
    @Published var message = ""
    private var active: MKLocalSearch?
    private var token = UUID()

    func search() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        active?.cancel()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = term
        request.resultTypes = [.pointOfInterest, .address]
        let search = MKLocalSearch(request: request)
        active = search
        let current = UUID()
        token = current
        searching = true
        message = ""
        Task {
            do {
                let response = try await search.start()
                guard token == current else { return }
                let matches = response.mapItems.map { SearchPlace(item: $0) }
                if matches.isEmpty {
                    message = "Keine Treffer. Du kannst den Suchbegriff ändern."
                } else {
                    results = matches
                    message = "\(matches.count) Treffer"
                }
            } catch {
                guard token == current else { return }
                message = "Keine Ergebnisse verfügbar. Suche erneut oder setze einen Pin."
            }
            searching = false
            active = nil
        }
    }
}

struct LocationView: View {
    @ObservedObject var store: PhotoStore
    @ObservedObject var search: PlaceSearch
    let photo: Photo
    @UIState private var mapPosition: MapCameraPosition = .region(Self.initialRegion)
    @UIState private var picking = false
    @UIState private var selectedPlace: UUID?

    private static let initialRegion = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.1, longitude: 10.1), span: MKCoordinateSpan(latitudeDelta: 7, longitudeDelta: 10))

    private var coordinate: CLLocationCoordinate2D? {
        photo.draft.coordinates.map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
    }

    private func binding(_ field: Field) -> Binding<String> {
        Binding(get: { store.inspectorValue(photo.id, field) }, set: { store.updateFromInspector(photo.id, values: [field: $0]) })
    }

    private func center(_ coordinate: CLLocationCoordinate2D) {
        mapPosition = .region(MKCoordinateRegion(center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)))
    }

    private func pin(_ coordinate: CLLocationCoordinate2D) {
        let lat = String(format: "%.7f", locale: Locale(identifier: "en_US_POSIX"), coordinate.latitude)
        let lon = String(format: "%.7f", locale: Locale(identifier: "en_US_POSIX"), coordinate.longitude)
        store.updateFromInspector(photo.id, values: [.latitude: lat, .longitude: lon])
    }

    private func choose(_ result: SearchPlace) {
        let address = result.item.placemark
        selectedPlace = result.id
        pin(result.coordinate)
        store.updateFromInspector(photo.id, values: [.place: result.title, .city: address.locality ?? "", .region: address.administrativeArea ?? "", .country: address.country ?? ""])
        center(result.coordinate)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("Standort", systemImage: "mappin.and.ellipse").font(.title2.weight(.semibold))
                    Spacer()
                    if coordinate != nil {
                        Button { if let coordinate { center(coordinate) } } label: { Image(systemName: "location.viewfinder") }
                            .help("Gespeicherten Pin anzeigen")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Ort, Straße oder Sehenswürdigkeit", text: $search.query)
                            .modifier(InspectorField())
                            .onSubmit { search.search() }
                        Button { search.search() } label: { Image(systemName: "magnifyingglass") }
                            .keyboardShortcut(.return, modifiers: [.command, .shift])
                            .disabled(search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .help("Ort suchen")
                    }
                    if search.searching {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Suche läuft …") }
                            .font(.caption).foregroundStyle(.secondary)
                    } else if !search.message.isEmpty {
                        Text(search.message).font(.caption).foregroundStyle(.secondary)
                    }
                    if !search.results.isEmpty {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(search.results) { result in
                                    Button { choose(result) } label: {
                                        HStack(alignment: .top, spacing: 9) {
                                            Image(systemName: selectedPlace == result.id ? "checkmark.circle.fill" : "mappin.circle")
                                                .font(.title3).foregroundStyle(selectedPlace == result.id ? Color.accentColor : Color.secondary)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(result.title).font(.callout.weight(.medium)).lineLimit(2)
                                                Text(result.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .background(selectedPlace == result.id ? Color.accentColor.opacity(0.10) : Color.clear)
                                    Divider()
                                }
                            }
                        }
                        .frame(maxHeight: 160)
                        .background(.background, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                    }
                }
                MapReader { proxy in
                    Map(position: $mapPosition) {
                        if let coordinate {
                            Marker("Fotostandort", coordinate: coordinate).tint(.red)
                        }
                    }
                    .mapStyle(.standard(elevation: .flat))
                    .mapControls { MapCompass(); MapScaleView(); MapZoomStepper() }
                    .onTapGesture { location in
                        guard picking, let coordinate = proxy.convert(location, from: .local) else { return }
                        pin(coordinate)
                        selectedPlace = nil
                        picking = false
                    }
                }
                .frame(height: 265)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if picking {
                        Text("Klicke auf die Position des Fotos.")
                            .font(.caption.weight(.medium)).padding(8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)).padding(8)
                            .allowsHitTesting(false)
                    }
                }
                HStack {
                    Button { picking.toggle() } label: {
                        Label(picking ? "Auswahl abbrechen" : "Pin setzen", systemImage: picking ? "xmark" : "mappin")
                    }
                    .buttonStyle(.borderedProminent).tint(picking ? .secondary : .accentColor)
                    Spacer()
                    Button("Standort löschen") {
                        store.updateFromInspector(photo.id, values: [.latitude: "", .longitude: "", .place: "", .city: "", .region: "", .country: ""])
                        selectedPlace = nil
                    }
                    .disabled(!store.editSelected && [Field.latitude, .longitude, .place, .city, .region, .country].allSatisfy { photo.draft[$0].isEmpty })
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Breitengrad").font(.caption).foregroundStyle(.secondary)
                        TextField(store.isMixed(.latitude) ? "Verschiedene Werte" : "50.7753", text: binding(.latitude))
                            .modifier(InspectorField()).accessibilityLabel(Field.latitude.label)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Längengrad").font(.caption).foregroundStyle(.secondary)
                        TextField(store.isMixed(.longitude) ? "Verschiedene Werte" : "7.1867", text: binding(.longitude))
                            .modifier(InspectorField()).accessibilityLabel(Field.longitude.label)
                    }
                }
                if coordinate == nil && (!photo.draft[.latitude].isEmpty || !photo.draft[.longitude].isEmpty) {
                    Text("Bitte beide Koordinaten gültig eingeben.").font(.caption).foregroundStyle(.orange)
                }
                Button("Koordinaten auf Karte anzeigen") { if let coordinate { center(coordinate) } }.disabled(coordinate == nil)
                    .font(.caption)
                Divider()
                ForEach([Field.place, .city, .region, .country]) { field in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(field.label).font(.caption).foregroundStyle(.secondary)
                        TextField(store.isMixed(field) ? "Verschiedene Werte" : field.label, text: binding(field))
                            .modifier(InspectorField()).accessibilityLabel(field.label)
                    }
                }
            }
            .padding(18)
        }
        .onAppear { if let coordinate { center(coordinate) } }
        .onChange(of: photo.id) { _, _ in
            selectedPlace = nil
            picking = false
            if let coordinate { center(coordinate) }
        }
    }
}
