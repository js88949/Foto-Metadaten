import SwiftUI

struct FolderBrowserView: View {
    @ObservedObject var store: PhotoStore
    let clear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Dateibrowser").font(.headline)
                Spacer()
                Button { store.chooseFiles(folder: true) } label: { Image(systemName: "folder.badge.plus") }
                    .buttonStyle(.borderless).help("Ordner öffnen")
                Button(action: clear) { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Geladene Fotoliste leeren")
            }.padding(12).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Button { store.showLoadedPhotos() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle")
                            Text("Alle geladenen Fotos").lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(store.photos.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(8).contentShape(Rectangle())
                        .background(store.activeFolder == nil ? Color.accentColor.opacity(0.17) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                    if !store.folderRoots.isEmpty {
                        Text("Ordner").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.top, 14).padding(.leading, 8)
                    }
                    ForEach(store.folderRoots, id: \.path) { folder in
                        FolderRow(store: store, folder: folder, depth: 0)
                    }
                }.padding(.horizontal, 7).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minHeight: 150, maxHeight: .infinity, alignment: .topLeading)
            .layoutPriority(1)
            Divider()
            if store.activeFolder != nil {
                HStack {
                    Button("Neuer Ordner …") { if let folder = store.activeFolder { store.newFolder(in: folder) } }
                    Button("Einfügen") { if let folder = store.activeFolder { store.pasteFiles(into: folder) } }
                }.font(.caption).padding([.top, .horizontal], 10)
                Toggle("Unterordner einbeziehen", isOn: Binding(get: { store.includeSubfolders }, set: { store.setIncludeSubfolders($0) }))
                    .toggleStyle(.checkbox).font(.caption).padding(10)
                Button { store.refreshFolder() } label: { Label("Ordner aktualisieren", systemImage: "arrow.clockwise") }
                    .buttonStyle(.borderless).font(.caption).padding([.horizontal, .bottom], 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.bar)
    }
}

private struct FolderRow: View {
    @ObservedObject var store: PhotoStore
    let folder: URL
    let depth: Int
    @UIState private var expanded = false

    private var children: [URL] { store.folderChildren[folder.path] ?? [] }
    private var selected: Bool { store.activeFolder?.path == folder.path }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    expanded.toggle()
                    if expanded { store.readChildren(of: folder) }
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 15, height: 22)
                }.buttonStyle(.plain).help(expanded ? "Unterordner einklappen" : "Unterordner anzeigen")
                Button {
                    store.browseFolder(folder)
                    expanded = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: expanded ? "folder.fill" : "folder").foregroundStyle(Color.accentColor)
                        Text(folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent).lineLimit(1)
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain).help(folder.path)
                .contextMenu {
                    Button("Neuer Unterordner …") { store.newFolder(in: folder) }
                    Button("Fotos hier einfügen") { store.pasteFiles(into: folder) }
                    Divider()
                    Button("Auswahl hierher kopieren") { store.transferSelection(into: folder, move: false) }
                        .disabled(store.selectedIDs.isEmpty)
                    Button("Auswahl hierher verschieben") { store.transferSelection(into: folder, move: true) }
                        .disabled(store.selectedIDs.isEmpty)
                }
            }
            .padding(.leading, CGFloat(depth) * 11)
            .padding(.horizontal, 5)
            .background(selected ? Color.accentColor.opacity(0.17) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            if expanded {
                ForEach(children, id: \.path) { child in
                    FolderRow(store: store, folder: child, depth: depth + 1)
                }
            }
        }
        .onAppear {
            if selected { expanded = true; store.readChildren(of: folder) }
        }
    }
}
