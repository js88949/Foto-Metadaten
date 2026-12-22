import AppKit
import SwiftUI

enum GalleryMode: String, CaseIterable, Identifiable {
    case grid = "Raster", single = "Einzelbild"
    var id: String { rawValue }
    var icon: String { self == .grid ? "square.grid.2x2" : "photo" }
}

enum GallerySort: String, CaseIterable, Identifiable {
    case filename = "Dateiname", date = "Aufnahmedatum", rating = "Bewertung"
    var id: String { rawValue }
}

struct RatingButtons: View {
    let rating: Int
    let favorite: Bool
    var compact = false
    var onRate: (Int) -> Void
    var onFavorite: () -> Void

    var body: some View {
        HStack(spacing: compact ? 3 : 6) {
            ForEach(1...5, id: \.self) { value in
                Button { onRate(rating == value ? 0 : value) } label: {
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .foregroundStyle(value <= rating ? Color.yellow : Color.secondary)
                        .font(compact ? .caption : .body)
                        .frame(minWidth: compact ? 13 : 20, minHeight: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(value) Sterne")
                .help(rating == value ? "Bewertung entfernen" : "\(value) Sterne vergeben")
            }
            Button(action: onFavorite) {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .foregroundStyle(favorite ? Color.red : Color.secondary)
                    .font(compact ? .caption : .body)
                    .frame(minWidth: compact ? 20 : 26, minHeight: 20)
            }.buttonStyle(.plain).accessibilityLabel(favorite ? "Favorit entfernen" : "Als Favorit markieren")
        }
    }
}

struct GalleryView: View {
    @ObservedObject var store: PhotoStore
    let photos: [Photo]
    @Binding var mode: GalleryMode
    @UIState private var thumbnailSize = 155.0
    @FocusState private var galleryFocused: Bool
    @Environment(\.displayScale) private var displayScale
    @Environment(\.photoImageRevision) private var revision

    private var order: [UUID] { photos.map(\.id) }
    private var active: Photo? { store.current }

    private func select(_ id: UUID) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        store.selectPhoto(id, order: order, extending: flags.contains(.shift), toggling: flags.contains(.command))
        galleryFocused = true
    }

    private func keyAction(_ key: KeyPress, columns: Int) -> KeyPress.Result {
        if key.modifiers.contains(.command), key.characters.lowercased() == "a" {
            store.selectAll(order: order)
            return .handled
        }
        if key.modifiers.isEmpty {
            if let rating = Int(key.characters), (0...5).contains(rating) {
                store.setRating(rating, for: store.selectedIDs)
                return .handled
            }
            if key.characters.lowercased() == "f" {
                store.toggleFavorites(for: store.selectedIDs)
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
        let index = active.flatMap { order.firstIndex(of: $0.id) } ?? 0
        let next = max(0, min(order.count - 1, index + offset))
        store.selectPhoto(order[next], order: order, extending: key.modifiers.contains(.shift), toggling: key.modifiers.contains(.command))
        return .handled
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if photos.isEmpty {
                    emptyGallery
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if mode == .grid {
                    grid
                } else { singleView }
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
                Text("Wähle einen Bildordner oder ändere den Filter.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
        }.padding(20)
    }

    private var grid: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbnailSize), spacing: 10)], spacing: 10) {
                    ForEach(photos) { photo in
                        GalleryTile(store: store, photo: photo, thumbnailSize: thumbnailSize, selected: store.selectedIDs.contains(photo.id), active: store.selection == photo.id, select: { select(photo.id) })
                            .onTapGesture(count: 2) { store.selectPhoto(photo.id, order: order); mode = .single; galleryFocused = true }
                            .id(photo.id)
                    }
                }.padding(12)
            }
            .onChange(of: store.selection) { _, id in if let id { reader.scrollTo(id) } }
        }
    }

    private var singleView: some View {
        VStack(spacing: 0) {
            if let active {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(active.draft[.filename] + "." + active.url.pathExtension).font(.headline).lineLimit(1)
                        Text(active.draft[.date]).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    RatingButtons(rating: active.draft.rating, favorite: active.draft.isFavorite,
                        onRate: { store.setRating($0, for: [active.id]) }, onFavorite: { store.toggleFavorites(for: [active.id]) })
                }.padding(12)
                GeometryReader { preview in
                    let size = max(preview.size.width, preview.size.height)
                    let request = PhotoImageRequest(url: active.url, points: size, scale: displayScale, revision: revision)
                    PhotoThumbnail(url: active.url, size: size)
                        .frame(width: preview.size.width, height: preview.size.height)
                        .onTapGesture { galleryFocused = true }
                        .task(id: request, priority: .utility) {
                            // Once the user pauses, prepare the neighboring images.
                            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                            guard let index = photos.firstIndex(where: { $0.id == active.id }) else { return }
                            for neighbor in [index + 1, index - 1] where photos.indices.contains(neighbor) {
                                guard !Task.isCancelled else { return }
                                _ = await PhotoImageLoader.shared.load(PhotoImageRequest(url: photos[neighbor].url, points: size, scale: displayScale, revision: revision))
                            }
                        }
                }.padding(.horizontal, 10)
                HStack {
                    Button { navigate(-1) } label: { Image(systemName: "chevron.left") }.disabled(order.first == active.id)
                    Text("\((order.firstIndex(of: active.id) ?? 0) + 1) / \(order.count)").font(.caption.monospacedDigit())
                    Button { navigate(1) } label: { Image(systemName: "chevron.right") }.disabled(order.last == active.id)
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
                                        if photo.draft.rating > 0 { Label("\(photo.draft.rating)", systemImage: "star.fill").foregroundStyle(.yellow) }
                                        if photo.draft.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.red) }
                                        if photo.dirty { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
                                    }.font(.caption2).frame(height: 12)
                                }.padding(4).frame(width: 112).background(store.selectedIDs.contains(photo.id) ? Color.accentColor.opacity(0.17) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(store.selection == photo.id ? Color.accentColor : Color.clear, lineWidth: 2))
                            }.buttonStyle(.plain).id(photo.id)
                        }
                    }.padding(8)
                }.frame(height: 128)
                .onChange(of: store.selection) { _, id in if let id { reader.scrollTo(id, anchor: .center) } }
                .onAppear { if let id = store.selection { reader.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private func navigate(_ offset: Int) {
        guard let id = active?.id, let index = order.firstIndex(of: id), order.indices.contains(index + offset) else { return }
        store.selectPhoto(order[index + offset], order: order)
        galleryFocused = true
    }
}

private struct GalleryTile: View {
    let store: PhotoStore
    let photo: Photo
    let thumbnailSize: Double
    let selected: Bool
    let active: Bool
    let select: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: select) {
                VStack(alignment: .leading, spacing: 5) {
                    ZStack(alignment: .topTrailing) {
                        PhotoThumbnail(url: photo.url, size: CGFloat(thumbnailSize)).frame(height: thumbnailSize * 0.79)
                        if selected {
                            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.accentColor).background(.regularMaterial, in: Circle()).padding(5)
                        }
                    }
                    HStack(spacing: 4) {
                        Text(photo.draft[.filename] + "." + photo.url.pathExtension).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 2)
                        if photo.error != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(photo.error ?? "") }
                        else if photo.dirty { Circle().fill(Color.accentColor).frame(width: 6, height: 6).help("Ungespeichert") }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(photo.url.path)
            RatingButtons(rating: photo.draft.rating, favorite: photo.draft.isFavorite, compact: true,
                onRate: { store.setRating($0, for: [photo.id]) }, onFavorite: { store.toggleFavorites(for: [photo.id]) })
        }
        .padding(7)
        .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Color.accentColor : selected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16), lineWidth: active ? 2 : 1))
    }
}
