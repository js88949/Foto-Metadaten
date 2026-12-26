import AppKit
import SwiftUI

enum GalleryMode: String, CaseIterable, Identifiable {
    case grid = "Raster", single = "Einzelbild"
    var id: String { rawValue }
    var icon: String { self == .grid ? "square.grid.2x2" : "photo" }
}

struct RatingButtons: View {
    let rating: Int
    let favorite: Bool
    var compact = false
    var final = false
    var onRate: (Int) -> Void
    var onFavorite: () -> Void

    var body: some View {
        HStack(spacing: compact ? 3 : 6) {
            ForEach(1...5, id: \.self) { value in
                Button { onRate(rating == value ? 0 : value) } label: {
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .foregroundStyle(value <= rating ? (final ? Color.orange : Color.yellow) : Color.secondary)
                        .font(compact ? .caption : .body)
                        .frame(minWidth: compact ? 13 : 20, minHeight: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(value) Sterne")
                .help(rating == value ? "Bewertung entfernen" : "\(value) Sterne vergeben")
            }
            if !final {
                Button(action: onFavorite) {
                    Image(systemName: favorite ? "heart.fill" : "heart")
                        .foregroundStyle(favorite ? Color.red : Color.secondary)
                        .font(compact ? .caption : .body)
                        .frame(minWidth: compact ? 20 : 26, minHeight: 20)
                }.buttonStyle(.plain).accessibilityLabel(favorite ? "Favorit entfernen" : "Als Favorit markieren")
            }
        }
    }
}

/// Give feedback on mouse-down, while keeping normal button activation on release.
private struct PhotoButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(configuration.isPressed ? Color.accentColor : Color.clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
    }
}

struct GalleryView: View {
    @ObservedObject var store: PhotoStore
    let gallery: GallerySnapshot
    @Binding var mode: GalleryMode
    var resetFilters: (() -> Void)? = nil
    @UIState private var showRaw = false
    @UIState private var zoom = 1.0
    @UIState private var pan = CGSize.zero
    @UIState private var thumbnailSize = 155.0
    @UIState private var clickedID: UUID?
    @UIState private var selectionOnLeavingGrid: UUID?
    @FocusState private var galleryFocused: Bool
    @Environment(\.displayScale) private var displayScale
    @Environment(\.photoImageRevision) private var revision

    private var photos: [Photo] { gallery.photos }
    private var order: [UUID] { gallery.order }
    private var active: Photo? { store.current }

    private func select(_ id: UUID) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        clickedID = id
        store.selectPhoto(id, order: order, extending: flags.contains(.shift), toggling: flags.contains(.command))
        galleryFocused = true
    }

    private func revealSelection(_ id: UUID?, in reader: ScrollViewProxy, anchor: UnitPoint? = nil) {
        defer { clickedID = nil }
        // A clicked photo is already visible. Only navigation should move the viewport.
        if let id, id != clickedID { reader.scrollTo(id, anchor: anchor) }
    }

    private func keyAction(_ key: KeyPress, columns: Int) -> KeyPress.Result {
        if key.modifiers == [.command, .option], key.characters.lowercased() == "v" {
            guard let folder = store.activeFolder else { return .ignored }
            store.pasteFiles(into: folder, move: true)
            return .handled
        }
        if key.modifiers == .command {
            switch key.characters.lowercased() {
            case "c":
                store.copyFiles(photos.filter { store.selectedIDs.contains($0.id) }.map(\.url))
                return .handled
            case "v":
                guard let folder = store.activeFolder else { return .ignored }
                store.pasteFiles(into: folder)
                return .handled
            default: break
            }
        }
        if key.modifiers.contains(.command), key.characters.lowercased() == "a" {
            store.selectAll(order: order)
            return .handled
        }
        if key.modifiers.isEmpty {
            if let rating = Int(key.characters), (0...5).contains(rating) {
                store.rate(rating, for: store.selectedIDs)
                return .handled
            }
            if key.characters.lowercased() == "f", store.finalRound == nil {
                store.toggleFavorites(for: store.selectedIDs)
                return .handled
            }
            if key.characters.lowercased() == "r", mode == .single, active?.rawPartner != nil {
                showRaw.toggle()
                return .handled
            }
            if key.key == .space {
                mode = mode == .grid ? .single : .grid
                return .handled
            }
        }
        let offset: Int
        switch key.key {
        case .leftArrow: offset = -1
        case .rightArrow: offset = 1
        case .upArrow: offset = -columns
        case .downArrow: offset = columns
        default: return .ignored
        }
        guard !order.isEmpty else { return .ignored }
        let index = active.flatMap { gallery.positions[$0.id] } ?? 0
        let next = max(0, min(order.count - 1, index + offset))
        clickedID = nil
        store.selectPhoto(order[next], order: order, extending: key.modifiers.contains(.shift), toggling: key.modifiers.contains(.command))
        return .handled
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if photos.isEmpty {
                    emptyGallery
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Keep the scroll view mounted so returning restores the exact viewport.
                    ZStack {
                        grid
                            .opacity(mode == .grid ? 1 : 0)
                            .allowsHitTesting(mode == .grid)
                            .accessibilityHidden(mode != .grid)
                            .disabled(mode != .grid)
                        if mode == .single { singleView }
                    }
                }
                Divider()
                HStack(spacing: 12) {
                    Text("\(photos.count) Fotos · \(store.selectedIDs.count) ausgewählt").font(.caption.monospacedDigit())
                    Spacer()
                    if mode == .grid {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                        Slider(value: $thumbnailSize, in: 110...260).frame(width: 100).help("Größe der Vorschaubilder")
                        Image(systemName: "photo.fill").foregroundStyle(.secondary)
                    }
                    Button("Alle auswählen") { store.selectAll(order: order); galleryFocused = true }.buttonStyle(.borderless).font(.caption).disabled(photos.isEmpty)
                }.padding(9).background(.bar)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .focusable()
            .onChange(of: store.selection) { _, _ in resetView() }
            .onChange(of: mode) { _, _ in resetView() }
            .focused($galleryFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { key in
                let columns = mode == .grid ? max(1, Int((geometry.size.width - 16) / (thumbnailSize + 10))) : 1
                return keyAction(key, columns: columns)
            }
        }
    }

    private var emptyGallery: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder").font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
            if store.busy {
                Text("Fotos werden gelesen …").font(.headline)
            } else if let folder = store.activeFolder, store.folderPhotos.isEmpty {
                Text("Keine Fotos in diesem Ordner").font(.headline)
                if store.folderChildren[folder.path]?.isEmpty == false && !store.includeSubfolders {
                    Text("Wähle links im Dateibrowser einen Unterordner.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("Fotos aus allen Unterordnern anzeigen") { store.setIncludeSubfolders(true) }
                } else {
                    Text("Wähle im Dateibrowser einen anderen Ordner.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
            } else {
                Text("Keine Fotos gefunden").font(.headline)
                if let resetFilters, store.finalRound == nil {
                    Button("Suche und Filter zurücksetzen", action: resetFilters)
                }
            }
        }.padding(20)
    }

    private var grid: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbnailSize), spacing: 10)], spacing: 10) {
                    ForEach(photos) { photo in
                        GalleryTile(store: store, photo: photo, score: store.finalRound == nil ? nil : store.displayedRating(photo),
                                    thumbnailSize: thumbnailSize, selected: store.selectedIDs.contains(photo.id),
                                    active: store.selection == photo.id, select: { select(photo.id) }) {
                            store.selectPhoto(photo.id, order: order)
                            mode = .single
                            galleryFocused = true
                        }
                        .id(photo.id)
                    }
                }.padding(12)
            }
            .onChange(of: store.selection) { _, id in
                if mode == .grid { revealSelection(id, in: reader) }
            }
            .onChange(of: mode) { _, mode in
                if mode == .single {
                    selectionOnLeavingGrid = store.selection
                } else if let id = store.selection, id != selectionOnLeavingGrid {
                    // The filmstrip may have moved to another part of the folder.
                    reader.scrollTo(id)
                }
            }
        }
    }

    private func resetView() {
        showRaw = false
        zoom = 1
        pan = .zero
    }

    private var singleView: some View {
        VStack(spacing: 0) {
            if let active {
                let url = showRaw ? active.rawPartner ?? active.url : active.url
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(active.draft[.filename] + "." + url.pathExtension).font(.headline).lineLimit(1)
                        Text(active.draft[.date]).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if active.rawPartner != nil {
                        PairFormatPicker(showRaw: $showRaw).help("JPEG und RAF wechseln (R). Bewertungen gelten für das JPEG.")
                    }
                    if store.finalRound != nil { Label("\(active.draft.rating)", systemImage: "star.fill").foregroundStyle(.yellow) }
                    RatingButtons(rating: store.displayedRating(active), favorite: active.draft.isFavorite, final: store.finalRound != nil,
                        onRate: { store.rate($0, for: [active.id]) }, onFavorite: { store.toggleFavorites(for: [active.id]) })
                }.padding(12)
                GeometryReader { preview in
                    let size = max(preview.size.width, preview.size.height)
                    let request = PhotoImageRequest(url: url, points: size, scale: displayScale, revision: revision, decodeRaw: PhotoFiles.isRaw(url))
                    SynchronizedPhoto(url: url, zoom: $zoom, pan: $pan)
                        .help("Doppelklick zum Zoomen, ziehen zum Verschieben")
                        .frame(width: preview.size.width, height: preview.size.height)
                        .simultaneousGesture(TapGesture().onEnded { galleryFocused = true })
                        .task(id: request, priority: .utility) {
                            // Once the user pauses, prepare the neighboring images.
                            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                            guard let index = gallery.positions[active.id] else { return }
                            for neighbor in [index + 1, index - 1] where photos.indices.contains(neighbor) {
                                guard !Task.isCancelled else { return }
                                _ = await PhotoImageLoader.shared.load(PhotoImageRequest(url: photos[neighbor].url, points: size, scale: displayScale, revision: revision))
                            }
                        }
                }.padding(.horizontal, 10)
                HStack {
                    Spacer()
                    Button { navigate(-1) } label: { Image(systemName: "chevron.left") }.disabled(order.first == active.id)
                    Text("\((gallery.positions[active.id] ?? 0) + 1) / \(order.count)").font(.caption.monospacedDigit())
                    Button { navigate(1) } label: { Image(systemName: "chevron.right") }.disabled(order.last == active.id)
                    Spacer()
                    Button("Einpassen") { zoom = 1; pan = .zero }.disabled(zoom == 1)
                    Slider(value: $zoom, in: 1...4).frame(width: 110).help("Zoom")
                    Text("\(Int(zoom * 100)) %").font(.caption.monospacedDigit()).frame(width: 46)
                }.padding(8)
            } else {
                ContentUnavailableView("Foto auswählen", systemImage: "photo").frame(maxHeight: .infinity)
            }
            Divider()
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 7) {
                        ForEach(photos) { photo in
                            Button { select(photo.id) } label: {
                                VStack(spacing: 3) {
                                    PhotoThumbnail(url: photo.url, size: 105).frame(width: 104, height: 74)
                                    Text(photo.url.deletingPathExtension().lastPathComponent).font(.caption2).lineLimit(1)
                                    HStack(spacing: 3) {
                                        if store.finalRound != nil {
                                            Label("\(store.displayedRating(photo))", systemImage: "star.fill").foregroundStyle(.orange)
                                        } else if photo.draft.rating > 0 { Label("\(photo.draft.rating)", systemImage: "star.fill").foregroundStyle(.yellow) }
                                        if photo.draft.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.red) }
                                        if store.hasUnsavedChanges(photo) { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
                                    }.font(.caption2).frame(height: 12)
                                }.padding(4).frame(width: 112).background(store.selectedIDs.contains(photo.id) ? Color.accentColor.opacity(0.17) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(store.selection == photo.id ? Color.accentColor : Color.clear, lineWidth: 2))
                            }.buttonStyle(PhotoButtonStyle()).id(photo.id)
                        }
                    }.padding(8)
                }.frame(height: 128)
                .onChange(of: store.selection) { _, id in revealSelection(id, in: reader, anchor: .center) }
                .onAppear { if let id = store.selection { reader.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private func navigate(_ offset: Int) {
        guard let id = active?.id, let index = gallery.positions[id], order.indices.contains(index + offset) else { return }
        clickedID = nil
        store.selectPhoto(order[index + offset], order: order)
        galleryFocused = true
    }
}

private struct GalleryTile: View {
    let store: PhotoStore
    let photo: Photo
    let score: Int?
    let thumbnailSize: Double
    let selected: Bool
    let active: Bool
    let select: () -> Void
    let open: () -> Void
    @UIState private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The grid border encloses the rating controls as well as the photo button.
    private struct GridButtonStyle: ButtonStyle {
        @Binding var pressed: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .onChange(of: configuration.isPressed) { _, value in pressed = value }
        }
    }

    private var borderColor: Color {
        if pressed || active { return .accentColor }
        return selected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16)
    }

    private var selectionAnimation: Animation? {
        reduceMotion || pressed ? nil : .easeOut(duration: 0.06)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: select) {
                VStack(alignment: .leading, spacing: 5) {
                    ZStack(alignment: .topTrailing) {
                        PhotoThumbnail(url: photo.url, size: CGFloat(thumbnailSize)).frame(height: thumbnailSize * 0.79)
                        if score != nil {
                            Label("\(photo.draft.rating)", systemImage: "star.fill").font(.caption.bold()).foregroundStyle(.yellow)
                                .padding(5).background(.black.opacity(0.7), in: Capsule())
                                .frame(maxWidth: .infinity, alignment: .leading).padding(5)
                        }
                        if photo.rawPartner != nil {
                            Text("JPEG + RAF").font(.caption2.bold()).foregroundStyle(.white)
                                .padding(4).background(.black.opacity(0.75), in: Capsule())
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(5)
                        }
                        if selected {
                            Image(systemName: "checkmark.circle.fill").font(.title3)
                                .foregroundStyle(Color.accentColor).background(.regularMaterial, in: Circle()).padding(5)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                    }
                    .animation(selectionAnimation, value: selected)
                    HStack(spacing: 4) {
                        Text(photo.draft[.filename] + "." + photo.url.pathExtension).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 2)
                        if photo.error != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(photo.error ?? "") }
                        else if store.hasUnsavedChanges(photo) { Circle().fill(Color.accentColor).frame(width: 6, height: 6).help("Ungespeichert") }
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(GridButtonStyle(pressed: $pressed))
            .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
            .help(photo.url.path)
            .contextMenu {
                let targets = selected ? store.selectedPhotos.map(\.url) : [photo.url]
                Button("Kopieren") { store.copyFiles(targets) }
                Button("In Ordner kopieren …") { store.chooseDestination(targets) }
                Button("In Ordner verschieben …") { store.chooseDestination(targets, move: true) }
            }
            RatingButtons(rating: score ?? photo.draft.rating, favorite: photo.draft.isFavorite, compact: true, final: score != nil,
                onRate: { store.rate($0, for: [photo.id]) }, onFavorite: { store.toggleFavorites(for: [photo.id]) })
        }
        .padding(7)
        .background {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.accentColor.opacity(0.15))
                .opacity(pressed || selected ? 1 : 0)
                .animation(selectionAnimation, value: pressed || selected)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(borderColor, lineWidth: pressed || active ? 2 : 1)
                .allowsHitTesting(false)
                .animation(selectionAnimation, value: borderColor)
        }
    }
}


struct PairFormatPicker: View {
    @Binding var showRaw: Bool

    var body: some View {
        Picker("Bildformat", selection: $showRaw) {
            Text("JPEG").tag(false)
            Text("RAF").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}
