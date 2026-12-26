import SwiftUI

struct ComparisonView: View {
    @ObservedObject var store: PhotoStore
    let ids: [UUID]
    let onClose: () -> Void
    @UIState private var rawIDs = Set<UUID>()
    @UIState private var zoom = 1.0
    @UIState private var pan = CGSize.zero
    @UIState private var allInRow = false

    private var photos: [Photo] { ids.compactMap { id in store.photos.first { $0.id == id } } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onClose) { Label("Zur Galerie", systemImage: "chevron.left") }
                    .keyboardShortcut(.cancelAction)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.finalRound == nil ? "Bilder vergleichen" : "Finalrunde · Vergleich").font(.title2.weight(.semibold))
                    Text("\(photos.count) Bilder · Zoom und Position synchronisiert").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                if photos.count > 2 {
                    Picker("Anordnung", selection: $allInRow) {
                        Label("Raster", systemImage: "square.grid.2x2").tag(false)
                        Label("Reihe", systemImage: "rectangle.split.3x1").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Button("Einpassen") { zoom = 1; pan = .zero }
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $zoom, in: 1...4).frame(width: 135).help("Alle Bilder gemeinsam zoomen")
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                Text("\(Int(zoom * 100)) %").font(.callout.monospacedDigit()).frame(width: 54)
                Button { store.requestSavePhotos(Set(ids)) } label: { Label("Auswahl speichern", systemImage: "checkmark") }
                    .buttonStyle(.borderedProminent).disabled(!photos.contains { store.hasUnsavedChanges($0) } || store.busy)
            }.padding(12).background(.bar)
            Divider()
            GeometryReader { geometry in
                let columns = allInRow ? max(1, photos.count) : min(2, max(1, photos.count))
                let rows = max(1, Int(ceil(Double(photos.count) / Double(columns))))
                let spacing: CGFloat = 8
                let padding: CGFloat = 8
                let cardHeight = max(100, (geometry.size.height - 2 * padding - CGFloat(rows - 1) * spacing) / CGFloat(rows))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
                    ForEach(photos) { photo in
                        let url = rawIDs.contains(photo.id) ? photo.rawPartner ?? photo.url : photo.url
                        VStack(spacing: 6) {
                            HStack {
                                Text(url.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1)
                                Spacer()
                                if photo.rawPartner != nil {
                                    PairFormatPicker(showRaw: Binding(
                                        get: { rawIDs.contains(photo.id) },
                                        set: { enabled in
                                            if enabled { rawIDs.insert(photo.id) }
                                            else { rawIDs.remove(photo.id) }
                                        }
                                    )).help("Bewertungen gelten für das JPEG.")
                                }
                                if store.hasUnsavedChanges(photo) { Circle().fill(Color.accentColor).frame(width: 6, height: 6).help("Ungespeicherte Änderung") }
                            }
                            SynchronizedPhoto(url: url, zoom: $zoom, pan: $pan)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            HStack {
                                Text([photo.draft[.shutter], photo.draft[.aperture].isEmpty ? "" : "f/\(photo.draft[.aperture])", photo.draft[.iso].isEmpty ? "" : "ISO \(photo.draft[.iso])"].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 4)
                                if store.finalRound != nil {
                                    Label("\(photo.draft.rating)", systemImage: "star.fill").foregroundStyle(.yellow)
                                }
                                RatingButtons(rating: store.displayedRating(photo), favorite: photo.draft.isFavorite, compact: true, final: store.finalRound != nil,
                                    onRate: { store.rate($0, for: [photo.id]) }, onFavorite: { store.toggleFavorites(for: [photo.id]) })
                                    .disabled(store.busy)
                            }
                        }
                        .padding(8)
                        .frame(height: cardHeight)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                    }
                }.padding(padding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)

    }
}

struct SynchronizedPhoto: View {
    let url: URL
    @Binding var zoom: Double
    @Binding var pan: CGSize
    @UIState private var dragStart: CGSize?
    @UIState private var zoomStart: Double?

    var body: some View {
        GeometryReader { geometry in
            PhotoThumbnail(url: url, size: max(geometry.size.width, geometry.size.height) * zoom,
                           decodeRaw: PhotoFiles.isRaw(url), crossfade: true)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(zoom)
                .offset(x: pan.width * geometry.size.width, y: pan.height * geometry.size.height)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { point in
                    guard geometry.size.width > 0, geometry.size.height > 0 else { return }
                    if zoom > 1 {
                        zoom = 1
                        pan = .zero
                    } else {
                        zoom = 2
                        pan = CGSize(width: 0.5 - point.x / geometry.size.width,
                                     height: 0.5 - point.y / geometry.size.height)
                    }
                }
                .gesture(DragGesture().onChanged { value in
                    if dragStart == nil { dragStart = pan }
                    guard let dragStart, geometry.size.width > 0, geometry.size.height > 0 else { return }
                    let limit = (zoom - 1) / 2
                    pan = CGSize(width: min(limit, max(-limit, dragStart.width + value.translation.width / geometry.size.width)),
                                 height: min(limit, max(-limit, dragStart.height + value.translation.height / geometry.size.height)))
                }.onEnded { _ in dragStart = nil })
                .simultaneousGesture(MagnifyGesture().onChanged { value in
                    if zoomStart == nil { zoomStart = zoom }
                    zoom = min(4, max(1, (zoomStart ?? zoom) * value.magnification))
                }.onEnded { _ in zoomStart = nil })
        }.clipShape(RoundedRectangle(cornerRadius: 7))
        .onChange(of: url) { _, _ in
            dragStart = nil
            zoomStart = nil
        }
        .onChange(of: zoom) { _, value in
            let limit = (value - 1) / 2
            pan = CGSize(width: min(limit, max(-limit, pan.width)), height: min(limit, max(-limit, pan.height)))
        }
    }
}
