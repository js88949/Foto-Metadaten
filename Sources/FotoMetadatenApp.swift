import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Use the property wrapper with the standalone macOS command line toolchain.
typealias UIState<Value> = SwiftUI.State<Value>

@MainActor final class PhotoAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: PhotoStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        if store.busy {
            store.alert = "Bitte warte, bis der laufende Vorgang abgeschlossen ist."
            return .terminateCancel
        }
        guard store.reviewSaving else { return .terminateNow }
        Task { sender.reply(toApplicationShouldTerminate: await store.waitForReviews()) }
        return .terminateLater
    }
}

@main
struct FotoMetadatenApp: App {
    @NSApplicationDelegateAdaptor(PhotoAppDelegate.self) private var appDelegate
    @StateObject private var store = PhotoStore()

    var body: some Scene {
        WindowGroup("Foto-Metadaten") {
            ContentView(store: store)
                .onAppear { appDelegate.store = store }
                .frame(minWidth: 1050, minHeight: 640)
        }
        .defaultSize(width: 1450, height: 850)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Fotos hinzufügen …") { store.chooseFiles() }.keyboardShortcut("o")
                Button("Ordner hinzufügen …") { store.chooseFiles(folder: true) }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Ordner aktualisieren") { store.refreshFolder() }
                    .keyboardShortcut("r")
                    .disabled(!store.canRefreshFolder)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Auswahl speichern") { store.requestSaveSelection() }
                    .keyboardShortcut("s").disabled(store.selectedDirtyCount == 0 || store.busy)
                Button("Alle Änderungen speichern") { store.requestSaveAll() }
                    .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(store.dirtyCount == 0 || store.busy)
            }
        }
    }
}

private enum InspectorMode: String, CaseIterable, Identifiable {
    case metadata = "Metadaten", map = "Karte", both = "Beide"
    var id: String { rawValue }
}

struct ContentView: View {
    @ObservedObject var store: PhotoStore
    @StateObject private var search = PlaceSearch()
    @UIState private var showCopy = false
    @UIState private var showPaste = false
    @UIState private var showResetAll = false
    @UIState private var showRename = false
    @UIState private var showClear = false
    @UIState private var showCompare = false
    @UIState private var dropTarget = false
    @UIState private var mode = GalleryMode.grid
    @UIState private var inspectorMode = InspectorMode.metadata
    @UIState private var inspectorVisible = true
    @UIState private var query = ""
    @UIState private var sort = GallerySort.filename
    @UIState private var descending = false
    @UIState private var filters = GalleryFilters()
    @UIState private var targetIDs: [UUID] = []
    @UIState private var galleryCache = GalleryCache()
    @UIState private var rankOrder = false

    private var gallery: GallerySnapshot {
        let key = GalleryQuery(folder: store.activeFolder?.path, recursive: store.includeSubfolders,
                               term: query.trimmingCharacters(in: .whitespacesAndNewlines), sort: sort,
                               descending: descending, filters: filters, finalists: store.finalRound?.members,
                               rankings: rankOrder ? store.finalRound?.scores : nil)
        return galleryCache.snapshot(for: key, revision: store.photoRevision, source: store.photos)
    }

    private var visiblePhotos: [Photo] { gallery.photos }
    private var selectedInOrder: [Photo] { gallery.selected(store.selectedIDs) }
    private func selectionRating(_ photos: [Photo]) -> Int {
        guard let first = photos.first else { return 0 }
        let rating = store.displayedRating(first)
        return photos.allSatisfy { store.displayedRating($0) == rating } ? rating : 0
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 0) {
                    if store.photos.isEmpty && store.folderRoots.isEmpty {
                        emptyState
                    } else {
                        actionBar.fixedSize(horizontal: false, vertical: true)
                        Divider()
                        // HSplitView bridges AppKit's NSSplitView. Give every pane the
                        // actual available height, even when its content is empty.
                        GeometryReader { workspace in
                            HSplitView {
                                FolderBrowserView(store: store) {
                                    if store.dirtyCount > 0 { showClear = true } else { store.clear() }
                                }
                                .frame(minWidth: 170, idealWidth: 205, maxWidth: 300)
                                .frame(height: workspace.size.height, alignment: .top)
                                VStack(spacing: 0) {
                                    galleryHeader.fixedSize(horizontal: false, vertical: true)
                                    Divider()
                                    GalleryView(store: store, gallery: gallery, mode: $mode,
                                                resetFilters: resetFilters)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                                .frame(minWidth: 365, idealWidth: 640)
                                .frame(height: workspace.size.height, alignment: .top)
                                if inspectorVisible, let id = store.selection, gallery.positions[id] != nil {
                                    inspector
                                        .frame(minWidth: 335, idealWidth: 420, maxWidth: 680)
                                        .frame(height: workspace.size.height, alignment: .top)
                                }
                            }
                            .frame(width: workspace.size.width, height: workspace.size.height, alignment: .topLeading)
                            .disabled(store.busy)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(showCompare ? 0 : 1)
                .allowsHitTesting(!showCompare)
                .disabled(showCompare)
                .accessibilityHidden(showCompare)
                if showCompare {
                    ComparisonView(store: store, ids: targetIDs) {
                        showCompare = false
                        store.reconcileSelection(order: gallery.order)
                    }
                    .background(.background)
                }
            }
            Divider()
            statusBar.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !showCompare {
                    Button { store.chooseFiles(folder: true) } label: { Label("Ordner öffnen", systemImage: "folder") }
                        .help("Ordner im Dateibrowser öffnen").disabled(store.busy)
                    Button { store.chooseFiles() } label: { Label("Fotos hinzufügen", systemImage: "plus.rectangle.on.rectangle") }
                        .help("Einzelne Fotos hinzufügen (⌘O)").disabled(store.busy)
                    Divider()
                    Button { inspectorVisible.toggle() } label: { Label("Informationen", systemImage: "sidebar.right") }
                        .help("Metadaten und Karte ein- oder ausblenden")
                }
                Button { store.requestSaveAll() } label: { Label("Alle speichern", systemImage: "checkmark.circle.fill") }
                    .buttonStyle(.borderedProminent).help("Alle geänderten Fotos speichern (⌘⇧S)")
                    .disabled(store.busy || store.dirtyCount == 0)
            }
        }
        .environment(\.photoImageRevision, store.imageRevision)
        .toolbarRole(.editor)
        .onChange(of: gallery.order, initial: true) { _, order in
            if !showCompare { store.reconcileSelection(order: order) }
        }
        .onChange(of: store.gallerySelection) { _, selection in
            // Folder refreshes can select a photo even when the filtered order is unchanged.
            guard !showCompare, selection.ids.contains(where: { gallery.positions[$0] == nil }) else { return }
            store.reconcileSelection(order: gallery.order)
        }
        .onChange(of: store.finalRound?.members) { _, _ in
            rankOrder = false
            store.reconcileSelection(order: gallery.order)
        }
        .onChange(of: store.activeFolder) { _, _ in
            query = ""
            filters.values.removeAll()
            showCompare = false
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTarget) { providers in
            guard !store.busy, !showCompare else { return false }
            let group = DispatchGroup()
            let lock = NSLock()
            var urls: [URL] = []
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { lock.lock(); urls.append(url); lock.unlock() }
                    group.leave()
                }
            }
            group.notify(queue: .main) { store.load(urls) }
            return true
        }
        .overlay {
            if dropTarget { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(5).allowsHitTesting(false) }
        }
        .sheet(isPresented: $showCopy) { if let photo = store.current { CopySheet(store: store, photo: photo) } }
        .sheet(isPresented: $showPaste) { PasteSheet(store: store, ids: targetIDs) }
        .sheet(isPresented: $showRename) { RenameSheet(store: store, ids: targetIDs) }
        .alert("Foto-Metadaten", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
            Button("OK") { store.alert = nil }
        } message: { Text(store.alert ?? "") }
        .confirmationDialog("Fotoliste leeren?", isPresented: $showClear, titleVisibility: .visible) {
            Button("Liste leeren", role: .destructive) { store.clear() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Noch nicht gespeicherte Änderungen gehen verloren. Die Dateien bleiben erhalten.") }
        .confirmationDialog("Alle ungespeicherten Änderungen verwerfen?", isPresented: $showResetAll, titleVisibility: .visible) {
            Button("\(store.dirtyCount) Fotos zurücksetzen", role: .destructive) { store.resetAll() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die Fotos werden auf den zuletzt gespeicherten Stand zurückgesetzt.") }
        .confirmationDialog("Änderungen speichern?", isPresented: $store.confirmSaveAll, titleVisibility: .visible) {
            Button("\(store.pendingSaveCount) Fotos speichern") { store.confirmSave() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Metadaten und Dateinamen von \(store.pendingSaveCount) Fotos werden auf die Festplatte geschrieben.") }
    }

    private var actionBar: some View {
        let selected = selectedInOrder
        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text("\(store.selectedIDs.count) ausgewählt").font(.callout.weight(.medium).monospacedDigit())
                RatingButtons(rating: selectionRating(selected), favorite: !selected.isEmpty && selected.allSatisfy { $0.draft.isFavorite },
                    final: store.finalRound != nil, onRate: { store.rate($0, for: store.selectedIDs) }, onFavorite: { store.toggleFavorites(for: store.selectedIDs) })
                    .disabled(store.selectedIDs.isEmpty || store.busy)
                    .help("Bewertung und Favorit für die ausgewählten Fotos")
                if store.finalRound == nil {
                    Menu {
                        Button("Bewertungen für Auswahl synchronisieren") { store.synchronizeReviews(store.selectedIDs) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .disabled(store.selectedIDs.isEmpty || store.busy)
                }
                Divider().frame(height: 20)
                Button { targetIDs = selectedInOrder.map(\.id); showCompare = true } label: { Label("Vergleichen", systemImage: "rectangle.split.2x1") }
                    .disabled(!(2...4).contains(store.selectedIDs.count) || store.busy).help("2 bis 4 Bilder auswählen und vergleichen")
                Menu {
                    Button("Fotos kopieren") { store.copyFiles(selectedInOrder.map(\.url)) }
                    Button("In Ordner kopieren …") { store.chooseDestination(selectedInOrder.map(\.url)) }
                    Button("In Ordner verschieben …") { store.chooseDestination(selectedInOrder.map(\.url), move: true) }
                    Divider()
                    Button("Hier einfügen") { if let folder = store.activeFolder { store.pasteFiles(into: folder) } }
                        .disabled(store.activeFolder == nil)
                    Button("Hierher bewegen (⌘⌥V)") { if let folder = store.activeFolder { store.pasteFiles(into: folder, move: true) } }
                        .disabled(store.activeFolder == nil)
                } label: { Label("Dateien", systemImage: "folder") }
                    .fixedSize().disabled(store.busy)
                Button { targetIDs = selectedInOrder.map(\.id); showRename = true } label: { Label("Umbenennen", systemImage: "textformat.123") }
                    .disabled(store.selectedIDs.isEmpty || store.busy || selected.contains { !$0.canRename })
                Spacer(minLength: 4)
                Button { store.requestSaveSelection() } label: { Label("Auswahl speichern", systemImage: "checkmark") }
                    .buttonStyle(.borderedProminent).disabled(store.selectedDirtyCount == 0 || store.busy)
            }
            HStack(spacing: 10) {
                if let round = store.finalRound {
                    Button("Zur Galerie") { store.endFinal() }.disabled(store.busy)
                    Label("Finalrunde · \(round.scores.count) von \(round.members.count) bewertet", systemImage: "trophy")
                        .foregroundStyle(Color.orange).font(.callout.weight(.medium))
                    Spacer(minLength: 4)
                    Toggle("Rangliste", isOn: $rankOrder).toggleStyle(.checkbox)
                    Button("Beste markieren") {
                        store.selectAll(order: visiblePhotos.filter { round.winners.contains($0.id) }.map(\.id))
                    }.disabled(round.winners.isEmpty || store.busy)
                    Button("Beste kopieren (\(round.winners.count)) …") {
                        store.chooseDestination(visiblePhotos.filter { round.winners.contains($0.id) }.map(\.url))
                    }.disabled(round.winners.isEmpty || store.busy)
                } else {
                    Menu {
                        Button("Höchste Sterne der aktuellen Ansicht") { store.startFinal(visiblePhotos, highestOnly: true) }
                            .disabled(!visiblePhotos.contains { $0.draft.rating > 0 })
                        Button("Nur markierte Fotos (\(store.selectedIDs.count))") { store.startFinal(selectedInOrder, highestOnly: false) }
                            .disabled(store.selectedIDs.isEmpty)
                    } label: { Label("Finalrunde", systemImage: "trophy") }
                        .fixedSize().disabled(store.busy || visiblePhotos.isEmpty)
                    Button { showCopy = true } label: { Label("Metadaten kopieren …", systemImage: "document.on.document") }
                        .disabled(store.busy || store.current == nil)
                    Button {
                        targetIDs = selectedInOrder.map(\.id)
                        showPaste = true
                    } label: { Label("In \(store.selectedIDs.count) einfügen …", systemImage: "clipboard") }
                        .disabled(store.busy || store.clipboard == nil || store.selectedIDs.isEmpty)
                    if let clipboard = store.clipboard {
                        Text("Kopiert aus \(clipboard.sourceName)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .help(Field.allCases.filter { clipboard.values[$0] != nil }.map(\.label).joined(separator: ", "))
                    }
                    Spacer(minLength: 4)
                    if store.canUndoPaste {
                        Button { store.undoPaste() } label: { Label("Einfügen rückgängig", systemImage: "arrow.uturn.backward") }.disabled(store.busy)
                    }
                }
            }
        }.padding(.horizontal, 12).padding(.vertical, 9).background(.bar)
    }

    private var galleryHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(store.activeFolder?.lastPathComponent ?? "Alle geladenen Fotos", systemImage: store.activeFolder == nil ? "photo.on.rectangle" : "folder")
                    .font(.headline).lineLimit(1)
                if store.activeFolder != nil && store.finalRound == nil {
                    Button { store.refreshFolder() } label: {
                        Label("Aktualisieren", systemImage: "arrow.clockwise")
                    }
                    .fixedSize()
                    .help("Ordner neu einlesen und neue Fotos hinzufügen (⌘R)")
                    .disabled(!store.canRefreshFolder)
                }
                Spacer()
                Picker("Ansicht", selection: $mode) {
                    ForEach(GalleryMode.allCases) { mode in Label(mode.rawValue, systemImage: mode.icon).tag(mode) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if store.finalRound != nil {
                Text("Orange Sterne gelten nur für die Finalrunde. Die ursprüngliche Wertung steht am Bild.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 7) {
                    TextField("Dateiname suchen", text: $query).textFieldStyle(.roundedBorder)
                    Menu {
                        Picker("Sortieren", selection: $sort) {
                            ForEach(GallerySort.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Text(sort.rawValue)
                    }.fixedSize()
                    .onChange(of: sort) { _, sort in descending = sort == .rating }
                    Button { descending.toggle() } label: {
                        Image(systemName: descending ? "arrow.down" : "arrow.up")
                    }
                    .help(descending ? "Absteigend sortiert. Aufsteigend sortieren" : "Aufsteigend sortiert. Absteigend sortieren")
                    .accessibilityLabel(descending ? "Absteigend sortiert" : "Aufsteigend sortiert")
                    filterMenu
                    if filters != GalleryFilters() {
                        Button { filters = GalleryFilters() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).help("Filter zurücksetzen")
                    }
                }
            }
        }.padding(11).background(.bar)
    }

    private func resetFilters() {
        filters = GalleryFilters()
        query = ""
    }

    private var filterMenu: some View {
        Menu {
            Picker("Bewertung", selection: $filters.rating) {
                Text("Alle Bewertungen").tag(GalleryRating.all)
                Text("Ohne Sterne").tag(GalleryRating.unrated)
                ForEach(1...5, id: \.self) { stars in
                    Text("Genau \(stars) Sterne").tag(GalleryRating.exact(stars))
                }
                ForEach(1...4, id: \.self) { stars in
                    Text("Mindestens \(stars) Sterne").tag(GalleryRating.minimum(stars))
                }
            }
            Toggle("Nur Favoriten", isOn: $filters.favoritesOnly)
            Divider()
            Picker("Dateiformat", selection: $filters.format) {
                ForEach(GalleryFormat.allCases) { format in
                    Text("\(format.rawValue) (\(galleryCache.count(for: format)))").tag(format)
                }
            }
            ForEach(GalleryFilters.equipment) { field in
                let options = galleryCache.options(for: field)
                Picker(field.label, selection: equipmentFilter(field)) {
                    Text("Alle").tag("")
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }.disabled(options.isEmpty && filters.values[field] == nil)
            }
            Divider()
            Toggle("Ohne Standort", isOn: $filters.missingLocation)
            Toggle("Ohne Aufnahmedatum", isOn: $filters.missingDate)
        } label: {
            Label("Filter", systemImage: filters == GalleryFilters() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }.fixedSize()
    }

    private func equipmentFilter(_ field: Field) -> Binding<String> {
        Binding(get: { filters.values[field] ?? "" }, set: { filters.values[field] = $0.isEmpty ? nil : $0 })
    }

    private var inspector: some View {
        VStack(spacing: 0) {
            if let photo = store.current {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("Aktiv: \(photo.url.lastPathComponent)").font(.caption.weight(.medium)).lineLimit(1)
                        Spacer()
                    }
                    if store.selectedIDs.count > 1 {
                        Toggle("Alle \(store.selectedIDs.count) ausgewählten Fotos bearbeiten", isOn: $store.editSelected)
                            .toggleStyle(.checkbox).font(.caption)
                        Text(store.editSelected ? "Geänderte Felder und neue Kartenposition gelten für die Auswahl." : "Metadaten und Karte bearbeiten das aktive Foto.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Picker("Inspektor", selection: $inspectorMode) {
                        ForEach(InspectorMode.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                }.padding(10).background(.bar)
                Divider()
                if photo.isRaw {
                    Text("RAF · Sterne und Likes werden in XMP gespeichert.").font(.caption).padding(8)
                } else if photo.rawPartner != nil {
                    Text("JPEG + RAF · Metadaten gelten für das JPEG.").font(.caption).padding(8)
                }
                switch inspectorMode {
                case .metadata: MetadataEditor(store: store, photo: photo, showPreview: false).disabled(photo.isRaw)
                case .map: LocationView(store: store, search: search, photo: photo).disabled(photo.isRaw)
                case .both:
                    VSplitView {
                        MetadataEditor(store: store, photo: photo, showPreview: false).disabled(photo.isRaw).frame(minHeight: 180)
                        LocationView(store: store, search: search, photo: photo).disabled(photo.isRaw).frame(minHeight: 220)
                    }
                }
            } else {
                ContentUnavailableView("Foto auswählen", systemImage: "info.circle")
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            if store.busy { ProgressView().controlSize(.small) }
            Text(store.status).foregroundStyle(.secondary).font(.caption).lineLimit(1)
            Spacer()
            if !store.photos.isEmpty {
                Toggle("Original sichern", isOn: $store.backup).toggleStyle(.checkbox).font(.caption)
                    .help("Legt bei Metadatenänderungen eine Sicherung des ursprünglichen Bildes neben der Datei an. Bereits vorhandene Sicherungen bleiben erhalten.")
                    .disabled(store.busy)
                Divider().frame(height: 15)
                Text("\(store.dirtyCount) ungespeichert").font(.caption).monospacedDigit()
                Button("Änderungen verwerfen …") { showResetAll = true }.buttonStyle(.borderless).font(.caption).disabled(store.busy || store.dirtyCount == 0)
            }
        }.padding(.horizontal, 16).padding(.vertical, 9).background(.bar)
    }

    private var emptyState: some View {
        VStack(spacing: 24) {
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(Color.accentColor.opacity(0.10)).frame(width: 100, height: 100)
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48, weight: .light)).foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 7) {
                Text("Foto-Metadaten").font(.system(size: 28, weight: .semibold))
                Text("Fotos sichten, vergleichen und Metadaten bearbeiten.").foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button { store.chooseFiles(folder: true) } label: { Label("Ordner öffnen", systemImage: "folder") }.buttonStyle(.borderedProminent).controlSize(.large)
                Button { store.chooseFiles() } label: { Label("Fotos auswählen", systemImage: "photo") }.controlSize(.large)
            }.disabled(store.busy)
            Text("Oder ziehe einen Fotoordner hierher.").font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

/// Keep the outline inside the field so focus never changes the layout.
struct InspectorField: ViewModifier {
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let highlighted = focused && enabled
        content
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .focused($focused)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: shape)
            .overlay {
                shape.strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                    .overlay {
                        shape.strokeBorder(Color.accentColor, lineWidth: 1.5)
                            .opacity(highlighted ? 1 : 0)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted)
                    }
                    .allowsHitTesting(false)
            }
    }
}

struct MetadataEditor: View {
    @ObservedObject var store: PhotoStore
    let photo: Photo
    var showPreview = true

    private func binding(_ field: Field) -> Binding<String> {
        Binding(get: { store.inspectorValue(photo.id, field) }, set: { store.updateFromInspector(photo.id, values: [field: $0]) })
    }

    private func field(_ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(field.label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                if photo.draft.changed(from: photo.original, field) { Circle().fill(Color.accentColor).frame(width: 5, height: 5) }
            }
            TextField(store.isMixed(field) ? "Verschiedene Werte" : field.placeholder, text: binding(field))
                .modifier(InspectorField())
                .accessibilityLabel(field.label)
                .disabled(store.editSelected && field == .filename)
        }
    }

    private func section(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.headline).padding(.top, 4)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Metadaten").font(.title2.weight(.semibold))
                        Text(photo.url.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if store.hasUnsavedChanges(photo) {
                        Button { store.reset(photo.id) } label: { Image(systemName: "arrow.uturn.backward") }
                            .help("Änderungen für dieses Foto zurücksetzen")
                    }
                }
                HStack {
                    if store.hasUnsavedChanges(photo) { Label("Ungespeichert", systemImage: "circle.fill").font(.caption).foregroundStyle(Color.accentColor) }
                    else { Text("Gespeichert").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button { if store.editSelected { store.requestSaveSelection() } else { store.save(only: photo.id) } } label: { Label(store.editSelected ? "Auswahl speichern" : "Dieses Foto speichern", systemImage: "checkmark") }
                        .buttonStyle(.borderedProminent).disabled((store.editSelected ? store.selectedDirtyCount == 0 : !store.hasUnsavedChanges(photo)) || store.busy)
                }
                if showPreview { PhotoThumbnail(url: photo.url, size: 700).frame(height: 200) }
                if let error = photo.error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                section("Datei", icon: "doc")
                HStack(alignment: .bottom, spacing: 8) {
                    field(.filename).disabled(!photo.canRename)
                    Text(".\(photo.url.pathExtension)").font(.callout.monospaced()).foregroundStyle(.secondary).padding(.bottom, 4)
                }
                field(.date)
                Text("Datum ohne Uhrzeit wird als 00:00:00 gespeichert.").font(.caption2).foregroundStyle(.secondary)
                Divider()
                section("Kamera & Film", icon: "camera")
                HStack(spacing: 12) { field(.make); field(.model) }
                field(.lens)
                field(.film)
                HStack(spacing: 12) { field(.iso); field(.aperture) }
                HStack(spacing: 12) { field(.shutter); field(.focalLength) }
                Divider()
                section("Beschreibung", icon: "text.alignleft")
                field(.title)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Beschreibung").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    TextEditor(text: binding(.description)).font(.body).frame(minHeight: 68, maxHeight: 120)
                        .scrollContentBackground(.hidden)
                        .modifier(InspectorField())
                        .accessibilityLabel("Beschreibung")
                }
                HStack(spacing: 12) { field(.artist); field(.copyright) }
            }
            .padding(18)
        }
    }
}

struct CopySheet: View {
    @ObservedObject var store: PhotoStore
    let photo: Photo
    @Environment(\.dismiss) private var dismiss
    @UIState private var fields: Set<Field> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Metadaten kopieren").font(.title2.weight(.semibold))
            Text("Wähle die Werte von \(photo.url.lastPathComponent), die du später in andere Fotos einfügen möchtest.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Field.allCases.filter { $0 != .filename && $0 != .longitude && $0 != .rating && $0 != .favorite }) { field in
                        let isGPS = field == .latitude
                        let value = isGPS ? [photo.draft[.latitude], photo.draft[.longitude]].filter { !$0.isEmpty }.joined(separator: ", ") : photo.draft[field]
                        Toggle(isOn: Binding(get: { fields.contains(field) }, set: { selected in
                            if selected { fields.insert(field) } else { fields.remove(field) }
                            if isGPS { if selected { fields.insert(.longitude) } else { fields.remove(.longitude) } }
                        })) {
                            HStack {
                                Text(isGPS ? "GPS-Koordinaten" : field.label)
                                Spacer()
                                Text(value.isEmpty ? "Leer (beim Einfügen löschen)" : value).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }.toggleStyle(.checkbox)
                    }
                }
            }
            .frame(maxHeight: 400)
            HStack {
                Button("Vorhandene Werte auswählen") {
                    fields = Set(Field.allCases.filter { $0 != .filename && $0 != .rating && $0 != .favorite && !photo.draft[$0].isEmpty })
                    if fields.contains(.latitude) || fields.contains(.longitude) { fields.formUnion([.latitude, .longitude]) }
                }
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button("Kopieren") { store.copyFields(from: photo.id, fields: fields); dismiss() }
                    .buttonStyle(.borderedProminent).disabled(fields.isEmpty)
            }
        }
        .padding(22).frame(width: 510)
        .onAppear {
            fields = Set(Field.allCases.filter { $0 != .filename && $0 != .rating && $0 != .favorite && photo.draft.changed(from: photo.original, $0) })
            if fields.contains(.latitude) || fields.contains(.longitude) { fields.formUnion([.latitude, .longitude]) }
        }
    }
}

struct PasteSheet: View {
    @ObservedObject var store: PhotoStore
    let ids: [UUID]
    @Environment(\.dismiss) private var dismiss
    private var targets: [Photo] { ids.compactMap { id in store.photos.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Metadaten in \(targets.count) ausgewählte Fotos einfügen").font(.title2.weight(.semibold))
            if let clipboard = store.clipboard {
                Text("Kopiert aus \(clipboard.sourceName)").font(.callout.weight(.medium))
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Field.allCases.filter { clipboard.values[$0] != nil }) { field in
                            HStack(alignment: .top) {
                                Text(field.label).foregroundStyle(.secondary)
                                Spacer()
                                Text(clipboard.values[field]?.isEmpty == true ? "Löschen" : clipboard.values[field] ?? "").lineLimit(2)
                            }.font(.callout)
                        }
                    }
                }.frame(maxHeight: 150)
            }
            Divider()
            Text("Zielfotos").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(targets) { photo in
                        HStack(spacing: 10) {
                            PhotoThumbnail(url: photo.url, size: 38).frame(width: 38, height: 30)
                            Text(photo.url.lastPathComponent).lineLimit(1)
                            Spacer()
                            Text(photo.url.deletingLastPathComponent().lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }.frame(maxHeight: 220)
            HStack {
                Text("Einfügen erstellt ungespeicherte Änderungen.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button("In \(targets.count) einfügen") { store.pasteFields(to: Set(targets.map(\.id))); dismiss() }
                    .buttonStyle(.borderedProminent).disabled(targets.isEmpty)
            }
        }.padding(22).frame(width: 570)
    }
}

struct RenameSheet: View {
    @ObservedObject var store: PhotoStore
    let ids: [UUID]
    private var targets: [Photo] { ids.compactMap { id in store.photos.first { $0.id == id } } }
    @Environment(\.dismiss) private var dismiss
    @UIState private var prefix = "Foto"
    @UIState private var start = "1"
    @UIState private var digits = 3
    @UIState private var includeDate = false

    private var names: [UUID: String] {
        guard let number = Int(start), number >= 0, number <= Int.max - targets.count else { return [:] }
        return Dictionary(uniqueKeysWithValues: targets.enumerated().map { index, photo in
            let date = photo.draft[.date].prefix(10)
            let datePart = includeDate && !date.isEmpty ? "\(date)_" : ""
            let counter = String(number + index)
            let padded = String(repeating: "0", count: max(0, digits - counter.count)) + counter
            return (photo.id, datePart + (prefix.isEmpty ? "" : prefix + "_") + padded)
        })
    }

    private var issue: String? {
        if names.isEmpty { return "Bitte eine gültige Startnummer eingeben." }
        var proposed: Set<String> = []
        for photo in targets {
            guard let name = names[photo.id] else { continue }
            var candidate = photo
            candidate.draft[.filename] = name
            guard let target = try? ExifTool.bundled.destination(for: candidate) else { return "Bitte einen gültigen Dateinamen eingeben." }
            if !proposed.insert(target.path.lowercased()).inserted { return "Mehrere Fotos würden denselben Dateinamen erhalten." }
            if target.path != photo.url.path && FileManager.default.fileExists(atPath: target.path) {
                return "Dieser Dateiname ist bereits vorhanden: \(target.lastPathComponent)"
            }
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Fotos umbenennen").font(.title2.weight(.semibold))
            Text("\(targets.count) ausgewählte Fotos erhalten fortlaufende Dateinamen in der Reihenfolge des Bildrasters.").foregroundStyle(.secondary)
            LabeledContent("Präfix") { TextField("Foto", text: $prefix).textFieldStyle(.roundedBorder) }
            LabeledContent("Startnummer") { TextField("1", text: $start).textFieldStyle(.roundedBorder).frame(width: 100) }
            LabeledContent("Stellen") { Stepper("\(digits)", value: $digits, in: 1...8).fixedSize() }
            Toggle("Aufnahmedatum voranstellen, falls vorhanden", isOn: $includeDate)
            Divider()
            Text("Vorschau").font(.headline)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(targets) { photo in
                        HStack {
                            Text(photo.url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                            Text((names[photo.id] ?? "…") + "." + photo.url.pathExtension).lineLimit(1)
                        }.font(.callout)
                    }
                }
            }.frame(maxHeight: 180)
            if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                Button("Übernehmen") { store.renameBatch(names); dismiss() }.buttonStyle(.borderedProminent).disabled(issue != nil)
            }
        }
        .padding(22).frame(width: 550)
    }
}
