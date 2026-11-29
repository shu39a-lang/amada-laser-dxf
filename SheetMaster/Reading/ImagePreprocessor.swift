import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// v2.2 で読めなかった主な原因への対策:
///  1. iPhoneの写真(4032×3024)を丸ごと送ると、APIの内部で約1568pxに縮小され、小さい寸法数字が潰れる
///  2. 画像が大きすぎる(5MB超)とAPIエラーになる
/// → 「全体1枚 + 拡大タイル(2×2 or 3×3、重なり付き)」に分け、各画像を1568px以内・JPEGで送る
struct PreparedImage {
    let label: String
    let jpeg: Data
    /// v2.9: 何枚目の写真か(1〜)。「全体」画像だけ fullSize(ピクセル)を持つ
    var photoNo: Int = 0
    var fullSize: CGSize? = nil
    /// v4.2: 「全体」画像が写真の一部(紙の部分)を切り出したものなら、その範囲(写真の幅・高さに対する割合)
    var crop: CGRect? = nil
}

enum ImagePreprocessor {
    static let maxEdge: CGFloat = 1568
    private static let ctx = CIContext()

    static func prepare(_ images: [UIImage], grid: Int) -> [PreparedImage] {
        var out: [PreparedImage] = []
        // 1リクエストの画像上限(20枚)を超えないように、写真が多いときはタイルを減らす
        let perPhoto = 1 + grid * grid
        let effectiveGrid = images.count * perPhoto > 20 ? 2 : grid
        for (pi, raw) in images.enumerated() {
            let img = normalized(raw)
            let photoNo = pi + 1
            let fullImg = resized(img, maxEdge: maxEdge)
            if let full = jpeg(fullImg, quality: 0.85) {
                // v2.9: 穴の位置を写真上のピクセルで答えてもらうため、全体画像の大きさを伝える
                let pw = Int((fullImg.size.width * fullImg.scale).rounded())
                let ph = Int((fullImg.size.height * fullImg.scale).rounded())
                out.append(PreparedImage(label: "写真\(photoNo)・全体(幅\(pw)×高さ\(ph)ピクセル)", jpeg: full,
                                         photoNo: photoNo, fullSize: CGSize(width: pw, height: ph)))
            }
            if images.count * (1 + effectiveGrid * effectiveGrid) > 20 { continue } // それでも多いときは全体のみ
            let enhanced = enhance(img) ?? img
            for t in tiles(enhanced, grid: effectiveGrid) {
                if let d = jpeg(resized(t.image, maxEdge: maxEdge), quality: 0.85) {
                    out.append(PreparedImage(label: "写真\(photoNo)・拡大\(t.name)", jpeg: d, photoNo: photoNo))
                }
            }
        }
        return out
    }

    /// v4.2: 平板・曲げ板用。写真から紙の部分だけを切り出し、「全体 + 2×2拡大」の5枚にする。
    ///  机・床などの余白を送らないので、同じ画像サイズでも図面の文字が大きく写り、枚数も少なくて済む(速く・安く)
    /// - grid: v4.4.0 で追加。1 なら全体の画像だけ(拡大の切り分けをしない。速く安い)
    static func prepareSimple(_ images: [UIImage], grid forcedGrid: Int? = nil) -> [PreparedImage] {
        var out: [PreparedImage] = []
        let grid = forcedGrid ?? (images.count > 3 ? 1 : 2)   // 写真が多いときは全体だけ(1リクエスト20枚まで)
        for (pi, raw) in images.enumerated() {
            let img0 = normalized(raw)
            let photoNo = pi + 1
            var img = img0
            var cropRect: CGRect? = nil
            if let r = paperRect(img0), let cg = img0.cgImage {
                let W = CGFloat(cg.width), H = CGFloat(cg.height)
                let px = CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H).integral
                if let c = cg.cropping(to: px) {
                    img = UIImage(cgImage: c)
                    cropRect = CGRect(x: px.minX / W, y: px.minY / H, width: px.width / W, height: px.height / H)
                }
            }
            let fullImg = resized(img, maxEdge: maxEdge)
            if let full = jpeg(fullImg, quality: 0.85) {
                let pw = Int((fullImg.size.width * fullImg.scale).rounded())
                let ph = Int((fullImg.size.height * fullImg.scale).rounded())
                var p = PreparedImage(label: "写真\(photoNo)・全体(幅\(pw)×高さ\(ph)ピクセル)", jpeg: full,
                                      photoNo: photoNo, fullSize: CGSize(width: pw, height: ph))
                p.crop = cropRect
                out.append(p)
            }
            if grid < 2 { continue }
            let enhanced = enhance(img) ?? img
            for t in tiles(enhanced, grid: grid) {
                if let d = jpeg(resized(t.image, maxEdge: maxEdge), quality: 0.85) {
                    out.append(PreparedImage(label: "写真\(photoNo)・拡大\(t.name)", jpeg: d, photoNo: photoNo))
                }
            }
        }
        return out
    }

    /// v4.2: 写真の中の紙(明るい部分)の範囲を、写真の幅・高さに対する割合で返す。
    ///  見つからない・ほぼ写真いっぱいのときは nil(切り出さない)
    static func paperRect(_ img: UIImage) -> CGRect? {
        guard let cg = img.cgImage, cg.width > 0, cg.height > 0 else { return nil }
        let W = 160
        let H = max(1, Int((Double(cg.height) / Double(cg.width) * Double(W)).rounded()))
        var px = [UInt8](repeating: 0, count: W * H)
        let drawn: Bool = px.withUnsafeMutableBytes { buf -> Bool in
            guard let c = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8,
                                    bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .low
            c.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
            return true
        }
        guard drawn else { return nil }
        let sorted = px.sorted()
        let bright = Double(sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))])
        guard bright > 80 else { return nil }
        let th = UInt8(max(0, min(255, bright * 0.75)))
        var rowOK: [Int] = []
        for y in 0..<H {
            var n = 0
            for x in 0..<W where px[y * W + x] >= th { n += 1 }
            if Double(n) >= Double(W) * 0.35 { rowOK.append(y) }
        }
        var colOK: [Int] = []
        for x in 0..<W {
            var n = 0
            for y in 0..<H where px[y * W + x] >= th { n += 1 }
            if Double(n) >= Double(H) * 0.35 { colOK.append(x) }
        }
        guard let y0 = rowOK.first, let y1 = rowOK.last, let x0 = colOK.first, let x1 = colOK.last,
              y1 > y0, x1 > x0 else { return nil }
        let m = 0.03
        let minX = max(0, Double(x0) / Double(W) - m)
        let minY = max(0, Double(y0) / Double(H) - m)
        let maxX = min(1, Double(x1 + 1) / Double(W) + m)
        let maxY = min(1, Double(y1 + 1) / Double(H) + m)
        let area = (maxX - minX) * (maxY - minY)
        // 小さすぎる(紙を見失った)・ほぼ全体(切る意味が無い)ときは切り出さない
        if area < 0.2 || area > 0.95 { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 向きを正す(EXIFの回転を反映)
    static func normalized(_ img: UIImage) -> UIImage {
        if img.imageOrientation == .up { return img }
        let r = UIGraphicsImageRenderer(size: img.size, format: fmt(scale: img.scale))
        return r.image { _ in img.draw(in: CGRect(origin: .zero, size: img.size)) }
    }

    static func resized(_ img: UIImage, maxEdge: CGFloat) -> UIImage {
        let w = img.size.width * img.scale, h = img.size.height * img.scale
        let s = min(1, maxEdge / max(w, h))
        if s >= 1 { return img }
        let size = CGSize(width: floor(w * s), height: floor(h * s))
        let r = UIGraphicsImageRenderer(size: size, format: fmt(scale: 1))
        return r.image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// 白黒化+コントラスト強調(細い線・薄い数字を読みやすく)
    static func enhance(_ img: UIImage) -> UIImage? {
        guard let ci = CIImage(image: img) else { return nil }
        let f = CIFilter.colorControls()
        f.inputImage = ci
        f.saturation = 0
        f.contrast = 1.35
        f.brightness = 0.02
        let s = CIFilter.sharpenLuminance()
        s.inputImage = f.outputImage
        s.sharpness = 0.6
        guard let o = s.outputImage, let cg = ctx.createCGImage(o, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    struct Tile { let name: String; let image: UIImage }

    static func tiles(_ img: UIImage, grid: Int) -> [Tile] {
        guard let cg = img.cgImage else { return [] }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let overlap: CGFloat = 0.12
        let tw = W / CGFloat(grid) * (1 + overlap), th = H / CGFloat(grid) * (1 + overlap)
        let rowNames = grid == 2 ? ["上", "下"] : ["上", "中", "下"]
        let colNames = grid == 2 ? ["左", "右"] : ["左", "中", "右"]
        var out: [Tile] = []
        for r in 0..<grid {
            for c in 0..<grid {
                let cxc = W * (CGFloat(c) + 0.5) / CGFloat(grid)
                let cyc = H * (CGFloat(r) + 0.5) / CGFloat(grid)
                var rect = CGRect(x: cxc - tw / 2, y: cyc - th / 2, width: tw, height: th)
                rect = rect.intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
                if let crop = cg.cropping(to: rect) {
                    out.append(Tile(name: "(\(rowNames[r])\(colNames[c]))", image: UIImage(cgImage: crop)))
                }
            }
        }
        return out
    }

    static func jpeg(_ img: UIImage, quality: CGFloat) -> Data? {
        var q = quality
        var d = img.jpegData(compressionQuality: q)
        // 念のため 3.5MB 以下に抑える(base64で5MB制限)
        while let dd = d, dd.count > 3_500_000, q > 0.3 {
            q -= 0.15
            d = img.jpegData(compressionQuality: q)
        }
        return d
    }

    private static func fmt(scale: CGFloat) -> UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat()
        f.scale = scale
        f.opaque = true
        return f
    }
}
