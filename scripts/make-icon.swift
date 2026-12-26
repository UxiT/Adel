import AppKit

let args = CommandLine.arguments
let output = URL(fileURLWithPath: args.count > 1 ? args[1] : "icon.png")
let size = args.count > 2 ? Int(args[2])! : 1024
let small = size <= 32
let scale = CGFloat(size) / 1024

let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let ctx = NSGraphicsContext.current!.cgContext
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: scale, y: -scale)

typealias Path = NSBezierPath
typealias Point = NSPoint

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func clipped(_ path: Path, _ draw: () -> Void) {
    ctx.saveGState()
    path.addClip()
    draw()
    ctx.restoreGState()
}

func gradient(_ path: Path, _ colors: [Int]) {
    let b = path.bounds
    clipped(path) {
        NSGradient(colors: colors.map { color($0) })!.draw(from: Point(x: b.midX, y: b.minY),
            to: Point(x: b.midX, y: b.maxY), options: [])
    }
}

func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ tint: NSColor) {
    NSGradient(starting: tint, ending: tint.withAlphaComponent(0))!
        .draw(fromCenter: Point(x: x, y: y), radius: 0, toCenter: Point(x: x, y: y), radius: radius, options: [])
}

func shadow(_ mask: Path, y: CGFloat, blur: CGFloat, tint: NSColor, inner: Bool = false) {
    ctx.saveGState()
    let shape = mask.copy() as! Path
    if inner {
        mask.addClip()
        shape.windingRule = .evenOdd
        shape.appendRect(NSRect(x: -256, y: -256, width: 1536, height: 1536))
    }
    ctx.translateBy(x: -1600, y: 0)
    ctx.setShadow(offset: CGSize(width: 1600 * scale, height: -y * scale), blur: blur * scale, color: tint.cgColor)
    NSColor.black.setFill()
    shape.fill()
    ctx.restoreGState()
}

func base() -> Path {
    let p = Path()
    p.move(to: Point(x: 624, y: 100))
    var rotation = AffineTransform.identity
    let quarter = AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 1024, tY: 0)
    func pt(_ x: CGFloat, _ y: CGFloat) -> Point { rotation.transform(Point(x: x, y: y)) }
    for _ in 0..<4 {
        p.curve(to: pt(828, 127), controlPoint1: pt(726, 100), controlPoint2: pt(778, 100))
        p.curve(to: pt(897, 196), controlPoint1: pt(857, 142), controlPoint2: pt(882, 167))
        p.curve(to: pt(924, 400), controlPoint1: pt(924, 246), controlPoint2: pt(924, 298))
        p.line(to: pt(924, 624))
        rotation.append(quarter)
    }
    p.close()
    return p
}

extension NSBezierPath {
    func move(_ x: CGFloat, _ y: CGFloat) { move(to: Point(x: x, y: y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        curve(to: Point(x: x, y: y), controlPoint1: Point(x: a, y: b), controlPoint2: Point(x: c, y: d))
    }
}

func rose() -> Path {
    let outer = Path()
    outer.move(-65, -225)
    outer.curve(-7, -238, 35, -285, 92, -246)
    outer.curve(130, -220, 129, -194, 178, -177)
    outer.curve(230, -158, 210, -110, 244, -66)
    outer.curve(284, -13, 252, 11, 241, 51)
    outer.curve(231, 90, 248, 122, 207, 150)
    outer.curve(181, 168, 164, 168, 144, 204)
    outer.curve(112, 258, 64, 226, 16, 246)
    outer.curve(-41, 271, -75, 251, -113, 214)
    outer.curve(-144, 188, -203, 202, -212, 143)
    outer.curve(-222, 86, -269, 79, -252, 22)
    outer.curve(-242, -10, -229, -29, -242, -69)
    outer.curve(-257, -116, -211, -126, -183, -155)
    outer.curve(-157, -185, -158, -228, -114, -231)
    outer.curve(-94, -233, -81, -222, -65, -225)
    outer.close()

    let seams = Path()
    seams.move(-105, -241)
    seams.curve(-7, -211, -21, -165, 62, -159)
    seams.curve(168, -151, 150, -62, 169, 6)
    seams.move(225, -143)
    seams.curve(178, -128, 157, -61, 169, 6)
    seams.curve(188, 82, 96, 98, 31, 151)
    seams.move(190, 189)
    seams.curve(132, 96, 75, 117, 31, 151)
    seams.curve(-51, 213, -92, 127, -113, 56)
    seams.move(-112, 229)
    seams.curve(-117, 166, -193, 121, -152, 56)
    seams.curve(-109, -9, -163, -93, -65, -132)
    seams.curve(-26, -150, -2, -138, 26, -166)
    seams.move(-255, -52)
    seams.curve(-225, 4, -177, 10, -152, 56)

    if small {
        seams.move(-134, 15)
        seams.curve(-96, 94, -68, 72, 8, 91)
        seams.curve(104, 115, 53, 43, 99, -12)
        seams.curve(163, -89, 38, -80, 10, -152)
        seams.move(110, -41)
        seams.curve(30, -58, 7, -90, -49, -44)
        seams.curve(-100, 0, -38, 30, 8, 91)
    } else {
        seams.move(-135, 10)
        seams.curve(-98, 108, -75, 79, 9, 92)
        seams.curve(87, 104, 75, 42, 99, -12)
        seams.curve(147, -118, 52, -80, 10, -152)
        seams.move(111, -48)
        seams.curve(52, -80, 44, -49, 0, -68)
        seams.curve(-54, -91, -84, -42, -72, 9)
        seams.curve(-61, 56, -17, 48, 9, 92)
        seams.move(-102.5, -109)
        seams.curve(-99, -76, -85, -47, -74, -23)
        seams.move(86, 28)
        seams.curve(120, 12, 134, 59, 169.5, 41)
        seams.move(-72, 9)
        seams.curve(-54, -26, -10, -37, 24, -19)
        seams.curve(64, 2, 9, 61, -15, 29)
        seams.curve(-20, 22, -18, 11, -11, 9)
        seams.move(24, -19)
        seams.curve(43, -5, 85, -35, 47, -61)
    }

    var halfTurn = CGAffineTransform(scaleX: -1, y: -1)
    let branch = vine().cgPath
    let outline = outer.cgPath.union(branch).union(branch.copy(using: &halfTurn)!)
    let width: CGFloat = switch size {
    case ...16: 45
    case ...32: 32
    case ...64: 22
    default: 18
    }
    let cut = seams.cgPath.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 2)
    if small { return Path(cgPath: outline.subtracting(cut)) }
    let curl = Path(ovalIn: NSRect(x: -11 - width / 2, y: 9 - width / 2, width: width, height: width))
    return Path(cgPath: outline.subtracting(cut.union(curl.cgPath)))
}

func vine() -> Path {
    let p = Path()
    if small {
        p.move(-190, -152)
        p.curve(-274, -130, -325, -62, -319, 13)
        p.curve(-316, 52, -340, 64, -364, 73)
        p.curve(-289, 76, -299, 192, -158, 266)
        p.curve(-297, 119, -315, -31, -204, -70)
        p.close()
        return p
    }
    p.move(-183, -155)
    p.curve(-229, -114, -263, -135, -300, -160)
    p.curve(-295, -141, -282, -132, -260, -123)
    p.curve(-290, -103, -316, -59, -308, 16)
    p.curve(-305, 49, -315, 61, -348, 72)
    p.curve(-316, 73, -299, 85, -292, 105)
    p.curve(-262, 189, -220, 229, -159, 267)
    p.curve(-224, 209, -253, 165, -277, 93)
    p.curve(-285, 68, -291, 48, -272, 18)
    p.curve(-292, 29, -292, 17, -289, -9)
    p.curve(-282, -63, -252, -86, -208, -88)
    p.close()
    return p
}

let tile = base()
shadow(tile, y: 12, blur: 24, tint: color(0x000000, 0.30))
gradient(tile, [0x38393C, 0x252629, 0x1C1D1F])
if !small {
    clipped(tile) {
        glow(328, 135, 572, color(0xFFFFFF, 0.05))
    }
    shadow(tile, y: -10, blur: 15, tint: color(0x000000, 0.36), inner: true)
    shadow(tile, y: 12, blur: 18, tint: color(0xFFFFFF, 0.06), inner: true)
    shadow(tile, y: 4, blur: 4, tint: color(0xFFFFFF, 0.24), inner: true)
}
ctx.translateBy(x: 512, y: 512)
NSColor.white.setFill()
rose().fill()
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: output, options: .atomic)
