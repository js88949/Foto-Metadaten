import Foundation
import AppKit

func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw MetadataError("Testfehler: \(message)") }
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let tool = ExifTool(script: root.appendingPathComponent("exiftool"), library: root.appendingPathComponent("lib"))
let folder = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
let jpeg = folder.appendingPathComponent("Analog Ö.jpg")
let context = CGContext(data: nil, width: 35, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(red: 0.1, green: 0.3, blue: 0.6, alpha: 1)
context.fill(CGRect(x: 0, y: 0, width: 35, height: 24))
let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
try bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: jpeg)
let (_, seedError, seedStatus) = try tool.run(["-overwrite_original", "-XMP-dc:Subject=Street", "-XMP-dc:Subject+=Film: HP5+", "-EXIF:Orientation#=1", jpeg.path])
try require(seedStatus == 0 && seedError.isEmpty, "Testmetadaten: \(seedError)")
let originalBytes = try Data(contentsOf: jpeg)
let originalHash = try tool.run(["-api", "RequestAll=3", "-s3", "-ImageDataHash", jpeg.path]).0
var photo = try tool.read([jpeg])[0]
try require(photo.draft[.film] == "HP5+", "Film lesen")
photo.draft[.filename] = "2026-12-22_Königswinter_001"
photo.draft[.date] = "2026-12-22 14:30:00"
photo.draft[.make] = "Olympus"
photo.draft[.model] = "OM-1"
photo.draft[.lens] = "Zuiko 50 mm f/1.8"
photo.draft[.film] = "Kodak Gold 200"
photo.draft[.iso] = "200"
photo.draft[.aperture] = "2,8"
photo.draft[.shutter] = "1/125"
photo.draft[.focalLength] = "50"
photo.draft[.latitude] = "-33.9249"
photo.draft[.longitude] = "-18.4241"
photo.draft[.city] = "Kapstadt"
photo.draft[.region] = "Westkap"
photo.draft[.country] = "Südafrika"
photo.draft[.place] = "Hafen"
photo.draft[.title] = "Winterlicht"
photo.draft[.description] = "Aufnahme auf Film"
photo.draft[.artist] = "Testfotograf"
photo.draft[.rating] = "4"
photo.draft[.favorite] = "1"
let saved = try tool.save(photo, backup: true)
try require(saved.error == nil && !saved.dirty, "Status nach Speichern")
try require(saved.url.lastPathComponent == "2026-12-22_Königswinter_001.jpg", "Umbenennung")
try require(!FileManager.default.fileExists(atPath: jpeg.path), "Alter Dateiname entfernt")
try require(FileManager.default.fileExists(atPath: saved.url.deletingPathExtension().appendingPathExtension("xmp").path), "XMP wird mit dem Foto umbenannt")
try require(!FileManager.default.fileExists(atPath: jpeg.deletingPathExtension().appendingPathExtension("xmp").path), "Keine verwaiste XMP-Datei")
let backup = try Data(contentsOf: URL(fileURLWithPath: jpeg.path + "_original"))
try require(backup == originalBytes, "Original ist bytegleich")
for field in [Field.date, .make, .model, .lens, .film, .iso, .shutter, .focalLength, .city, .region, .country, .place, .title, .description, .artist, .rating, .favorite] {
    try require(saved.draft[field] == photo.draft[field], "\(field.label): \(saved.draft[field]) != \(photo.draft[field])")
}
try require(decimal(saved.draft[.aperture]) == 2.8, "Blende")
let coords = saved.draft.coordinates!
try require(abs(coords.0 + 33.9249) < 0.000001 && abs(coords.1 + 18.4241) < 0.000001, "GPS Vorzeichen")
let editedHash = try tool.run(["-api", "RequestAll=3", "-s3", "-ImageDataHash", saved.url.path]).0
try require(!originalHash.isEmpty && originalHash == editedHash, "Bilddaten unverändert")
let subjects = String(decoding: try tool.run(["-s3", "-XMP-dc:Subject", saved.url.path]).0, as: UTF8.self)
try require(subjects.contains("Street") && subjects.contains("Favorit") && subjects.contains("Film: Kodak Gold 200") && !subjects.contains("HP5+"), "Bestehende Stichwörter erhalten")
var invalid = saved
invalid.draft[.date] = "2026-02-31"
let before = try Data(contentsOf: saved.url)
do { _ = try tool.save(invalid, backup: false); throw MetadataError("Ungültiges Datum wurde gespeichert") } catch let error as MetadataError { try require(error.message.contains("Ungültiges Aufnahmedatum"), error.message) }
let unchanged = try Data(contentsOf: saved.url)
try require(before == unchanged, "Fehlversuch ändert Original nicht")
var updated = saved
updated.draft[.latitude] = ""
updated.draft[.longitude] = ""
updated.draft[.film] = ""
updated.draft[.favorite] = ""
updated.draft[.rating] = "0"
let cleared = try tool.save(updated, backup: false)
try require(cleared.draft.coordinates == nil && cleared.draft[.film].isEmpty && !cleared.draft.isFavorite && cleared.draft.rating == 0, "GPS und Film löschen")
let remainingSubjects = String(decoding: try tool.run(["-s3", "-XMP-dc:Subject", cleared.url.path]).0, as: UTF8.self)
try require(remainingSubjects.contains("Street") && !remainingSubjects.contains("Film:") && !remainingSubjects.contains("Favorit"), "Unbeteiligtes Stichwort bleibt erhalten")
let occupied = folder.appendingPathComponent("Belegt.jpg")
try FileManager.default.copyItem(at: cleared.url, to: occupied)
var collision = cleared
collision.draft[.filename] = "Belegt"
do { _ = try tool.save(collision, backup: false); throw MetadataError("Kollision wurde nicht blockiert") } catch let error as MetadataError { try require(error.message.contains("bereits vorhanden"), error.message) }
print("OK: Metadaten, GPS, Film, Dateiname, Sicherung, unveränderte JPEG-Bilddaten und Kollisionsschutz")
