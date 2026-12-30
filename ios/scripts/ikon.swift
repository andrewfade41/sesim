// Android simgesiyle aynı tasarımı 1024x1024 (saydamlıksız) çizer: swift ios/scripts/ikon.swift <çıktı.png>
import AppKit
let s: CGFloat = 2  // 512 tasarım -> 1024
let size = 1024
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: 1, y: -1)  // üstten alta koordinat
ctx.setFillColor(NSColor(red: 0x2E/255, green: 0x6B/255, blue: 0x5E/255, alpha: 1).cgColor)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
ctx.setFillColor(NSColor.white.cgColor)
ctx.addPath(CGPath(roundedRect: CGRect(x: 114*s, y: 160*s, width: 284*s, height: 172*s), cornerWidth: 30*s, cornerHeight: 30*s, transform: nil))
ctx.fillPath()
ctx.move(to: CGPoint(x: 180*s, y: 320*s)); ctx.addLine(to: CGPoint(x: 180*s, y: 380*s)); ctx.addLine(to: CGPoint(x: 236*s, y: 330*s)); ctx.closePath(); ctx.fillPath()
ctx.setFillColor(NSColor(red: 0x2E/255, green: 0x6B/255, blue: 0x5E/255, alpha: 1).cgColor)
for (x, y0, y1) in [(200.0, 223.0, 271.0), (237.0, 204.0, 290.0), (274.0, 212.0, 280.0), (313.0, 231.0, 263.0)] {
  let w: CGFloat = 18
  ctx.addPath(CGPath(roundedRect: CGRect(x: (x - 9)*s, y: y0*s, width: w*s, height: (y1 - y0)*s), cornerWidth: 9*s, cornerHeight: 9*s, transform: nil))
  ctx.fillPath()
}
let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
