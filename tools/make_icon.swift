import AppKit

// 生成 1024x1024 应用图标：蓝紫渐变圆角方块 + 白色手柄 + 下载速度线
// 运行: swift tools/make_icon.swift

let S: CGFloat = 1024
let image = NSImage(size: NSSize(width: S, height: S))
image.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else { fatalError("no graphics context") }
ctx.clear(CGRect(x: 0, y: 0, width: S, height: S))

// 背景：圆角矩形 + 线性渐变
let bg = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896),
                      xRadius: 200, yRadius: 200)
bg.addClip()
let colors = [
    NSColor(calibratedRed: 0.30, green: 0.56, blue: 1.00, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.59, green: 0.36, blue: 0.96, alpha: 1).cgColor,
]
if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                         colors: colors as CFArray, locations: [0, 1]) {
    ctx.drawLinearGradient(grad,
                           start: CGPoint(x: 120, y: 940),
                           end: CGPoint(x: 940, y: 100),
                           options: [])
}

// 手柄主体（白色）
NSColor.white.setFill()
NSBezierPath(roundedRect: NSRect(x: 232, y: 400, width: 560, height: 250),
             xRadius: 122, yRadius: 122).fill()
NSBezierPath(ovalIn: NSRect(x: 208, y: 342, width: 216, height: 216)).fill()
NSBezierPath(ovalIn: NSRect(x: 600, y: 342, width: 216, height: 216)).fill()

// 按键（半透明深色）
NSColor(calibratedWhite: 0.12, alpha: 0.30).setFill()
NSBezierPath(roundedRect: NSRect(x: 330, y: 488, width: 30, height: 112),
             xRadius: 10, yRadius: 10).fill()
NSBezierPath(roundedRect: NSRect(x: 289, y: 529, width: 112, height: 30),
             xRadius: 10, yRadius: 10).fill()
for (x, y) in [(672, 578), (732, 518), (672, 458), (612, 518)] {
    NSBezierPath(ovalIn: NSRect(x: x - 25, y: y - 25, width: 50, height: 50)).fill()
}
NSBezierPath(ovalIn: NSRect(x: 500, y: 508, width: 48, height: 48)).fill()

// 下载速度线
NSColor(calibratedWhite: 1, alpha: 0.62).setFill()
NSBezierPath(roundedRect: NSRect(x: 372, y: 292, width: 280, height: 24),
             xRadius: 12, yRadius: 12).fill()
NSBezierPath(roundedRect: NSRect(x: 416, y: 240, width: 192, height: 24),
             xRadius: 12, yRadius: 12).fill()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("png export failed")
}
let out = URL(fileURLWithPath: "tools/icon_1024.png")
try png.write(to: out)
print("已生成 \(out.path)")

// 菜单栏模板图标（纯黑剪影，交给 macOS 自动着色）
let M: CGFloat = 44
let menu = NSImage(size: NSSize(width: M, height: M))
menu.lockFocus()
NSGraphicsContext.current?.cgContext.clear(CGRect(x: 0, y: 0, width: M, height: M))
NSColor.black.setFill()
let scale = NSAffineTransform()
scale.scale(by: M / S)
scale.concat()
NSBezierPath(roundedRect: NSRect(x: 232, y: 400, width: 560, height: 250),
             xRadius: 122, yRadius: 122).fill()
NSBezierPath(ovalIn: NSRect(x: 208, y: 342, width: 216, height: 216)).fill()
NSBezierPath(ovalIn: NSRect(x: 600, y: 342, width: 216, height: 216)).fill()
menu.unlockFocus()
if let mtiff = menu.tiffRepresentation,
   let mrep = NSBitmapImageRep(data: mtiff),
   let mpng = mrep.representation(using: .png, properties: [:]) {
    try mpng.write(to: URL(fileURLWithPath: "tools/MenuIcon.png"))
    print("已生成 tools/MenuIcon.png")
}
