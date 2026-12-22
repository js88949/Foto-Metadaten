import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for (name, size) in [("icon_16x16",16), ("icon_16x16@2x",32), ("icon_32x32",32), ("icon_32x32@2x",64), ("icon_128x128",128), ("icon_128x128@2x",256), ("icon_256x256",256), ("icon_256x256@2x",512), ("icon_512x512",512), ("icon_512x512@2x",1024)] {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        let scale = rect.width / 1024
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.setShadow(offset: CGSize(width: 0, height: -12), blur: 20, color: NSColor.black.withAlphaComponent(0.23).cgColor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 86, y: 86, width: 852, height: 852), xRadius: 185, yRadius: 185)
        NSGradient(starting: NSColor(srgbRed: 0.12, green: 0.38, blue: 0.45, alpha: 1), ending: NSColor(srgbRed: 0.07, green: 0.21, blue: 0.29, alpha: 1))!.draw(in: tile, angle: -45)
        context.setShadow(offset: .zero, blur: 0)
        let photo = NSBezierPath(roundedRect: NSRect(x: 212, y: 252, width: 600, height: 500), xRadius: 58, yRadius: 58)
        NSColor(srgbRed: 0.92, green: 0.96, blue: 0.95, alpha: 1).setFill(); photo.fill()
        context.saveGState(); photo.addClip()
        let mountain = NSBezierPath(); mountain.move(to: NSPoint(x: 200, y: 257)); mountain.line(to: NSPoint(x: 200, y: 381)); mountain.line(to: NSPoint(x: 407, y: 573)); mountain.line(to: NSPoint(x: 535, y: 419)); mountain.line(to: NSPoint(x: 635, y: 514)); mountain.line(to: NSPoint(x: 826, y: 328)); mountain.line(to: NSPoint(x: 826, y: 250)); mountain.close()
        NSColor(srgbRed: 0.30, green: 0.58, blue: 0.57, alpha: 1).setFill(); mountain.fill()
        NSColor(srgbRed: 0.95, green: 0.75, blue: 0.38, alpha: 1).setFill(); NSBezierPath(ovalIn: NSRect(x: 565, y: 557, width: 117, height: 117)).fill()
        context.restoreGState()
        let pin = NSBezierPath(); pin.move(to: NSPoint(x: 672, y: 175)); pin.curve(to: NSPoint(x: 530, y: 414), controlPoint1: NSPoint(x: 623, y: 251), controlPoint2: NSPoint(x: 530, y: 330)); pin.curve(to: NSPoint(x: 672, y: 556), controlPoint1: NSPoint(x: 530, y: 493), controlPoint2: NSPoint(x: 593, y: 556)); pin.curve(to: NSPoint(x: 814, y: 414), controlPoint1: NSPoint(x: 751, y: 556), controlPoint2: NSPoint(x: 814, y: 493)); pin.curve(to: NSPoint(x: 672, y: 175), controlPoint1: NSPoint(x: 814, y: 330), controlPoint2: NSPoint(x: 721, y: 251)); pin.close()
        NSColor(srgbRed: 0.97, green: 0.45, blue: 0.29, alpha: 1).setFill(); pin.fill()
        NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 615, y: 359, width: 114, height: 114)).fill()
        context.restoreGState()
        return true
    }
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + ".png"))
}
