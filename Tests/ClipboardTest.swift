import Foundation
import SwiftUI

typealias UIState<Value> = SwiftUI.State<Value>

@main struct ClipboardTest {
    @MainActor static func main() throws {
        let store = PhotoStore()
        let root = URL(fileURLWithPath: "/tmp")
        let first = Photo(url: root.appendingPathComponent("first.jpg"), metadata: Metadata(values: [.filename: "first", .model: "OM-1", .iso: "100"]))
        let second = Photo(url: root.appendingPathComponent("second.jpg"), metadata: Metadata(values: [.filename: "second", .model: "X-T3", .iso: "200"]))
        let third = Photo(url: root.appendingPathComponent("third.jpg"), metadata: Metadata(values: [.filename: "third", .model: "OM-10", .iso: "400"]))
        store.photos = [first, second, third]
        let order = store.photos.map(\.id)
        store.selectPhoto(first.id, order: order)
        store.selectPhoto(third.id, order: order, extending: true)
        precondition(store.selectedIDs == Set(order), "Shift selects a contiguous range in display order")
        store.selectPhoto(second.id, order: order, toggling: true)
        precondition(store.selectedIDs == [first.id, third.id], "Cmd toggles one item")
        store.editSelected = true
        store.updateFromInspector(third.id, values: [.city: "Bonn"])
        precondition(store.photos[0].draft[.city] == "Bonn" && store.photos[1].draft[.city].isEmpty && store.photos[2].draft[.city] == "Bonn")
        store.resetAll()
        store.selection = first.id
        store.update(first.id, .model, "OM-20")
        store.copyFields(from: first.id, fields: [.model, .filename])
        precondition(store.photos[1].draft == second.original && store.photos[2].draft == third.original, "Copy must never change another photo")
        precondition(store.dirtyCount == 1, "Copy must leave original draft count unchanged")
        precondition(store.clipboard?.values[.filename] == nil, "Clipboard must exclude filename")
        store.selection = second.id
        store.pasteFields(to: [second.id])
        precondition(store.photos[1].draft[.model] == "OM-20" && store.photos[1].draft[.iso] == "200")
        precondition(store.photos[2].draft == third.original, "Paste only touches selected targets")
        store.update(second.id, .iso, "800")
        store.undoPaste()
        precondition(store.photos[1].draft[.model] == "X-T3" && store.photos[1].draft[.iso] == "800", "Undo preserves later independent changes")
        store.pasteFields(to: [second.id, third.id])
        precondition(store.photos[1].draft[.model] == "OM-20" && store.photos[2].draft[.model] == "OM-20")
        store.requestSaveAll()
        precondition(store.confirmSaveAll && !store.busy, "Multi-photo save first asks for confirmation")
        store.resetAll()
        precondition(store.dirtyCount == 0)
        store.reconcileSelection(order: [])
        precondition(store.current == nil && store.selectedIDs.isEmpty && store.gallerySelection.anchor == nil)
        store.reconcileSelection(order: [third.id])
        precondition(store.selection == third.id && store.selectedIDs == [third.id])
        print("OK: Kopieren bleibt ohne Dateiänderung; Einfügen nur auf Zielfotos; Rückgängig; Mehrfachbestätigung")
    }
}
