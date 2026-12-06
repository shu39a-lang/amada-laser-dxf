import Foundation
import UniformTypeIdentifiers
import Compression

/// v5.0.6: DXFの出し方(読み込むソフトに合わせた設定)。
///  どちらも R12 形式(AC1009・古いソフトでも読める)・単位mm・寸法や文字は入れない。違うのは「線のまとめ方」と「レイヤー名」だけ。
enum DXFStyle: String, Codable, CaseIterable, Identifiable {
    /// 国内大手(アマダ・三菱電機・トルンプ・マザック・村田機械など): 線と円弧をそのまま・切断線は CUT レイヤー(今までと同じ)
    case standard
    /// 海外製・その他のソフト: 1つの形を「閉じたポリライン」1本にまとめる・レイヤーは 0
    case generic
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: return "国内大手(アマダ・三菱・トルンプ・マザックなど)"
        case .generic: return "海外製・その他のソフト"
        }
    }
    var detail: String {
        switch self {
        case .standard: return "線と円弧のまま・切断線はCUTレイヤー(今までと同じ形)"
        case .generic: return "1つの形を閉じた線(ポリライン)1本にまとめる・レイヤー0"
        }
    }
    var cutLayer: String { self == .standard ? "CUT" : "0" }
    var usePolylines: Bool { self == .generic }
}

/// AutoCAD R12 形式(AC1009)のASCII DXF。LINE / ARC / CIRCLE(+ v5.0.6 の「その他」では POLYLINE)だけを使う(古いCAM・アマダ系ソフトでも読める形)
enum DXFWriter {
    static func dxf(_ b: BuiltPart, includeBendLayer: Bool, style: DXFStyle = .standard) -> String {
        var e: [String] = []
        func g(_ code: Int, _ v: String) { e.append(String(code)); e.append(v) }
        func n(_ v: Double) -> String { String(format: "%.4f", v) }

        // HEADER
        g(0, "SECTION"); g(2, "HEADER")
        g(9, "$ACADVER"); g(1, "AC1009")
        g(9, "$EXTMIN"); g(10, n(0)); g(20, n(0)); g(30, n(0))
        g(9, "$EXTMAX"); g(10, n(b.width)); g(20, n(b.height)); g(30, n(0))
        g(0, "ENDSEC")

        // TABLES
        g(0, "SECTION"); g(2, "TABLES")
        g(0, "TABLE"); g(2, "LTYPE"); g(70, "1")
        g(0, "LTYPE"); g(2, "CONTINUOUS"); g(70, "0"); g(3, "Solid line"); g(72, "65"); g(73, "0"); g(40, n(0))
        g(0, "ENDTAB")
        var layers: [(String, Int)] = [("0", 7)]
        if style.cutLayer != "0" { layers.append((style.cutLayer, 7)) }
        if includeBendLayer { layers.append(("BEND", 1)) }
        g(0, "TABLE"); g(2, "LAYER"); g(70, String(layers.count))
        for (name, color) in layers {
            g(0, "LAYER"); g(2, name); g(70, "0"); g(62, String(color)); g(6, "CONTINUOUS")
        }
        g(0, "ENDTAB")
        g(0, "ENDSEC")

        // ENTITIES
        g(0, "SECTION"); g(2, "ENTITIES")
        func put(_ s: Seg, layer: String) {
            switch s {
            case .line(let a, let c):
                g(0, "LINE"); g(8, layer)
                g(10, n(a.x)); g(20, n(a.y)); g(30, n(0))
                g(11, n(c.x)); g(21, n(c.y)); g(31, n(0))
            case .arc(let c, let r, let s0, let e0):
                g(0, "ARC"); g(8, layer)
                g(10, n(c.x)); g(20, n(c.y)); g(30, n(0)); g(40, n(r))
                g(50, n(normDeg(s0))); g(51, n(normDeg(e0)))
            case .circle(let c, let r):
                g(0, "CIRCLE"); g(8, layer)
                g(10, n(c.x)); g(20, n(c.y)); g(30, n(0)); g(40, n(r))
            }
        }
        // v5.0.6: 閉じたポリライン(R12 の POLYLINE + VERTEX。円弧は bulge で表す)
        func putPoly(_ verts: [(P2, Double)], layer: String) {
            g(0, "POLYLINE"); g(8, layer); g(66, "1")
            g(10, n(0)); g(20, n(0)); g(30, n(0)); g(70, "1")
            for (p, bulge) in verts {
                g(0, "VERTEX"); g(8, layer)
                g(10, n(p.x)); g(20, n(p.y)); g(30, n(0))
                if abs(bulge) > 1e-12 { g(42, String(format: "%.10f", bulge)) }
            }
            g(0, "SEQEND"); g(8, layer)
        }
        let cut = style.cutLayer
        for group in [b.outline, b.holes] {
            if style.usePolylines {
                // つながる線はポリライン1本に。円とつながらなかった線は、今まで通り線・円弧のまま出す(形は欠けない)
                let r = chain(group)
                for loop in r.loops { putPoly(loop, layer: cut) }
                for s in r.rest { put(s, layer: cut) }
            } else {
                for s in group { put(s, layer: cut) }
            }
        }
        if includeBendLayer { for s in b.bendLines { put(s, layer: "BEND") } }
        g(0, "ENDSEC")
        g(0, "EOF")
        return e.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: v5.0.6 線をつないで閉じた形にする

    /// 1本の辺(始点・終点・ふくらみ)。bulge = tan(中心角/4)、正なら反時計回り
    private struct Edge { var a: P2; var b: P2; var bulge: Double; var seg: Seg }

    /// 線・円弧を端点でつないで、閉じた形(頂点とふくらみの列)にする。
    ///  円はそのまま rest に入れる。閉じなかった線も rest に戻す(そのまま LINE / ARC で出す)
    static func chain(_ segs: [Seg], tol: Double = 0.01) -> (loops: [[(P2, Double)]], rest: [Seg]) {
        var edges: [Edge] = []
        var rest: [Seg] = []
        for s in segs {
            switch s {
            case .line(let a, let b):
                if hypot(b.x - a.x, b.y - a.y) < 1e-9 { continue }   // 長さ0の線は捨てる
                edges.append(Edge(a: a, b: b, bulge: 0, seg: s))
            case .arc(let c, let r, let s0, let e0):
                let sweep = normDeg(e0 - s0)
                if sweep < 1e-9 || r < 1e-9 { rest.append(s); continue }
                let a = P2(x: c.x + r * cos(s0 * .pi / 180), y: c.y + r * sin(s0 * .pi / 180))
                let b = P2(x: c.x + r * cos(e0 * .pi / 180), y: c.y + r * sin(e0 * .pi / 180))
                edges.append(Edge(a: a, b: b, bulge: tan(sweep * .pi / 180 / 4), seg: s))
            case .circle:
                rest.append(s)
            }
        }
        func same(_ p: P2, _ q: P2) -> Bool { abs(p.x - q.x) <= tol && abs(p.y - q.y) <= tol }
        var used = Array(repeating: false, count: edges.count)
        var loops: [[(P2, Double)]] = []
        for i in edges.indices where !used[i] {
            used[i] = true
            var members = [i]
            var verts: [(P2, Double)] = [(edges[i].a, edges[i].bulge)]
            let start = edges[i].a
            var cur = edges[i].b
            var closed = same(cur, start)
            while !closed {
                var found = false
                for j in edges.indices where !used[j] {
                    if same(edges[j].a, cur) {
                        verts.append((edges[j].a, edges[j].bulge)); cur = edges[j].b
                    } else if same(edges[j].b, cur) {
                        verts.append((edges[j].b, -edges[j].bulge)); cur = edges[j].a   // 逆向きにたどる
                    } else { continue }
                    used[j] = true; members.append(j); found = true
                    break
                }
                if !found { break }
                closed = same(cur, start)
            }
            if closed && (verts.count >= 2 || abs(verts[0].1) > 1e-12) {
                loops.append(verts)
            } else {
                rest.append(contentsOf: members.map { edges[$0].seg })   // 閉じなかった線は、元のまま出す
            }
        }
        return (loops, rest)
    }

    static func normDeg(_ d: Double) -> Double {
        var x = d.truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x
    }
}

/// 板厚・材質ごとのまとめ書き出し
enum Exporter {
    struct Item: Identifiable {
        let drawing: DrawingRecord
        let part: Part
        var id: UUID { part.id }
    }

    struct ExportGroup: Identifiable {
        let key: String
        let items: [Item]
        var id: String { key }
    }

    /// v4.0: 抜く枚数の合計(勝手違いは2倍)
    static func sheetCount(_ items: [Item]) -> Int {
        items.reduce(0) { $0 + $1.part.sheetCount }
    }

    static func groups(_ drawings: [DrawingRecord]) -> [ExportGroup] {
        var dict: [String: [Item]] = [:]
        for d in drawings {
            for p in d.parts where p.process == .laser {
                dict[p.groupKey, default: []].append(Item(drawing: d, part: p))
            }
        }
        return dict.keys.sorted().map { ExportGroup(key: $0, items: dict[$0] ?? []) }
    }

    struct ExportedFile: Identifiable {
        let id = UUID()
        let url: URL
        let title: String
        let quantity: Int
        let built: BuiltPart
        /// v3.5: 「ファイル」アプリに保存した場所(DXF/会社/素材/板厚)。失敗したら nil
        var savedFolder: String? = nil
        /// v5.0.64: 自動チェック(縁に近すぎる穴など)に使う板厚
        var thickness: Double? = nil
    }

    // MARK: v3.5 「ファイル」アプリ(このiPhone内 > SHEET MASTER > DXF)への自動保存

    static var dxfRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DXF", isDirectory: true)
    }

    /// 会社名(「株式会社」などを除いて短くする)
    static func companyFolder(_ c: String?) -> String {
        var s = (c ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for w in ["株式会社", "(株)", "（株）", "㈱", "有限会社", "(有)", "（有）", "㈲"] {
            s = s.replacingOccurrences(of: w, with: "")
        }
        s = safe(s.trimmingCharacters(in: .whitespacesAndNewlines))
        return s.isEmpty ? "会社名未確定" : s
    }

    /// 素材(鉄・ステンレス・アルミ)+材質名。例: 「鉄(SPCC)」「ステンレス(SUS304)」
    static func materialFolder(_ material: String) -> String {
        let m = material.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty else { return "材質未確定" }
        let kind: String
        switch materialGroup(m) {
        case "SUS": kind = "ステンレス"
        case "AL": kind = "アルミ"
        default: kind = "鉄"
        }
        return safe("\(kind)(\(m))")
    }

    static func thicknessFolder(_ t: Double?) -> String {
        guard let t else { return "板厚未確定" }
        return "t" + Fmt.num(t)
    }

    /// 一時フォルダのファイルを DXF/会社/素材/板厚/ にコピーする(同じ名前は上書き)。保存した場所を返す
    static func saveToFiles(_ src: URL, drawing: DrawingRecord, part: Part) -> String? {
        let fm = FileManager.default
        let comp = companyFolder(drawing.company), mat = materialFolder(part.material), th = thicknessFolder(part.thickness)
        let dir = dxfRoot.appendingPathComponent(comp, isDirectory: true)
            .appendingPathComponent(mat, isDirectory: true)
            .appendingPathComponent(th, isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dst = dir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: src, to: dst)
            return "DXF/\(comp)/\(mat)/\(th)"
        } catch {
            return nil
        }
    }

    // MARK: v4.5.2 日付ごとのフォルダ(「ファイル」アプリ → SHEET MASTER → 日付ごとのDXF → 2026-12-02)

    /// 作った日ごとのフォルダの親(会社・素材・板厚のフォルダとは別に、同じDXFをもう1つ入れる)
    static var dailyRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("日付ごとのDXF", isDirectory: true)
    }

    /// その日のフォルダ名(例: 2026-12-02)
    static func dayFolderName(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// 今日のフォルダにコピーする(同じ名前は上書き)。保存した場所を返す
    @discardableResult
    static func saveToDailyFolder(_ src: URL) -> String? {
        let fm = FileManager.default
        let day = dayFolderName()
        let dir = dailyRoot.appendingPathComponent(day, isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dst = dir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: src, to: dst)
            return "日付ごとのDXF/\(day)"
        } catch {
            return nil
        }
    }

    /// DXFファイルを一時フォルダに書き出す。失敗した部品は理由を返す
    static func export(items: [Item], settings: AppSettings) -> (urls: [URL], skipped: [String]) {
        let r = exportFiles(items: items, settings: settings)
        return (r.files.map(\.url), r.skipped)
    }

    static func exportFiles(items: [Item], settings: AppSettings) -> (files: [ExportedFile], skipped: [String]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dxf_" + stamp(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files: [ExportedFile] = []
        var skipped: [String] = []
        for it in items where it.part.include {
            // v4.0: 取り込んだDXFは、そのファイルをそのまま送る(勝手違いは作らない)
            let imported = it.part.importedDXF
            let variants: [(Bool, String)] = (it.part.mirrorPair && imported == nil) ? [(false, ""), (true, "_MIRROR")] : [(false, "")]
            for (mir, suffix) in variants {
                let built = Geometry.build(part: it.part, settings: settings, mirrored: mir)
                if !built.blocking.isEmpty {
                    skipped.append("\(it.drawing.drawingNumber) \(it.part.partKey) \(it.part.name): \(built.blocking.joined(separator: "、"))")
                    break
                }
                let name = fileName(it, suffix: suffix, ascii: settings.asciiFileNames)
                let url = dir.appendingPathComponent(name)
                let data: Data?
                if let n = imported {
                    data = try? Data(contentsOf: ImportedDXF.url(n))
                } else {
                    data = DXFWriter.dxf(built, includeBendLayer: settings.includeBendLayer, style: settings.dxfStyleValue)
                        .data(using: .ascii, allowLossyConversion: true)
                }
                if let d = data, (try? d.write(to: url)) != nil {
                    let title = "\(it.part.partKey) \(it.part.name)" + (mir ? "(勝手違い)" : "")
                    var ef = ExportedFile(url: url, title: title, quantity: it.part.quantity, built: built)
                    ef.savedFolder = saveToFiles(url, drawing: it.drawing, part: it.part)
                    ef.thickness = it.part.thickness
                    // v4.5.2: 元のフォルダに加えて、今日の日付のフォルダにも入れる
                    saveToDailyFolder(url)
                    files.append(ef)
                }
            }
        }
        return (files, skipped)
    }

    static func fileName(_ it: Item, suffix: String, ascii: Bool) -> String {
        let p = it.part
        let mat = asciiOnly(p.material.isEmpty ? "MAT" : p.material)
        let t = p.thickness.map { "t" + Fmt.num($0) } ?? "t-"
        let dwg = asciiOnly(it.drawing.drawingNumber.isEmpty ? "DWG" : it.drawing.drawingNumber)
        var base = "\(mat)_\(t)_\(dwg)_\(p.partKey)\(suffix)_x\(p.quantity)"
        if !ascii { base += "_" + safe(p.name) }
        return base + ".dxf"
    }

    static func asciiOnly(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-.")
        let mapped = s.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
        return mapped.isEmpty ? "X" : mapped
    }

    static func safe(_ s: String) -> String {
        s.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>| ")).joined(separator: "-")
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: Date())
    }
}


// MARK: - v4.0 パソコンで作ったDXFの取り込み

enum ImportedDXF {
    /// アプリの中の保存場所(「ファイル」アプリには見えない場所)
    static var dir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SheetMasterData", isDirectory: true)
            .appendingPathComponent("imported_dxf", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        }
        return u
    }

    static func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

    /// 取り込むファイルの種類(.dxf。種類が登録されていない端末でも選べるよう、そのときはデータ全般)
    static var contentType: UTType { UTType(filenameExtension: "dxf") ?? .data }

    /// 選んだファイルをアプリの中にコピーし、保存した名前を返す
    static func copyIn(_ src: URL) -> String? {
        let access = src.startAccessingSecurityScopedResource()
        defer { if access { src.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: src) else { return nil }
        let name = UUID().uuidString + ".dxf"
        do {
            try data.write(to: url(name))
            return name
        } catch {
            return nil
        }
    }

    static func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    /// ファイル名から材質・板厚・枚数を推し量る(例: SUS304_t1.5_xxx_x2.dxf)。分からなければ nil
    static func guess(from fileName: String) -> (material: String?, thickness: Double?, quantity: Int?) {
        func first(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            let ns = fileName as NSString
            guard let m = re.firstMatch(in: fileName, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
            let r = m.range(at: 1)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        let mat = first("(SUS[0-9]+[A-Z]*|SPCC|SPHC|SECC|SS400|A[0-9]{4}|JFE[0-9A-Z]+)")?.uppercased()
        let t = first("(?:^|[_ -])t([0-9]+(?:\\.[0-9]+)?)").flatMap { Double($0) }
        let q = first("_x([0-9]+)").flatMap { Int($0) }
        return (mat, t, q)
    }
}


// MARK: - v5.0.35 ZIPの中のDXFを取り出す(パソコンでまとめたZIPを1回で取り込む)
//
// iPhone には ZIP を開く部品が標準で無いので、ここで読む。
// 対応: 普通のZIP(無圧縮・Deflate)。パスワード付き・ZIP64(4GB超)は対象外。
// ファイル名: UTF-8 の印があれば UTF-8、無ければ UTF-8 → Shift_JIS(Windows 10 の「圧縮(zip形式)フォルダー」)の順に試す。

enum ZipDXF {
    static var contentType: UTType { .zip }

    static func isZip(_ url: URL) -> Bool { url.pathExtension.lowercased() == "zip" }

    /// ZIPの中のDXFを一時フォルダに取り出して、その場所を返す。うまくいかなかったときは理由も返す
    static func extractDXF(from zipURL: URL) -> (urls: [URL], note: String?) {
        let access = zipURL.startAccessingSecurityScopedResource()
        defer { if access { zipURL.stopAccessingSecurityScopedResource() } }
        let zipName = zipURL.lastPathComponent
        guard let data = try? Data(contentsOf: zipURL) else { return ([], "\(zipName) を開けませんでした") }
        let b = [UInt8](data)

        func u16(_ i: Int) -> Int? { i >= 0 && i + 2 <= b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : nil }
        func u32(_ i: Int) -> Int? {
            guard i >= 0, i + 4 <= b.count else { return nil }
            return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
        }

        // 終わりの目印(End of central directory)を後ろから探す
        guard b.count >= 22 else { return ([], "\(zipName) はZIPではありません") }
        var eocd = -1
        var i = b.count - 22
        let lowest = max(0, b.count - 22 - 65_535)
        while i >= lowest {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0, let count = u16(eocd + 10), let cdOffset = u32(eocd + 16) else {
            return ([], "\(zipName) はZIPではないか、壊れています")
        }
        if cdOffset == 0xFFFF_FFFF { return ([], "\(zipName) は大きすぎるZIP(ZIP64)のため読めません") }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zip_" + Exporter.stamp() + "_" + UUID().uuidString.prefix(6), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var out: [URL] = []
        var used = Set<String>()
        var skippedLocked = 0
        var broken: [String] = []
        var p = cdOffset
        for _ in 0..<count {
            guard u32(p) == 0x0201_4b50,
                  let flags = u16(p + 8), let method = u16(p + 10),
                  let csize = u32(p + 20), let usize = u32(p + 24),
                  let nlen = u16(p + 28), let elen = u16(p + 30), let clen = u16(p + 32),
                  let lho = u32(p + 42), p + 46 + nlen <= b.count else { break }
            let nameBytes = Array(b[(p + 46)..<(p + 46 + nlen)])
            p += 46 + nlen + elen + clen

            let full = decodeName(nameBytes, utf8Flag: flags & 0x0800 != 0)
            let last = (full as NSString).lastPathComponent
            // DXFだけ(フォルダ・Macの管理ファイルは飛ばす)
            guard !full.hasSuffix("/"), last.lowercased().hasSuffix(".dxf"),
                  !full.hasPrefix("__MACOSX"), !last.hasPrefix("._") else { continue }
            if flags & 0x0001 != 0 { skippedLocked += 1; continue }

            guard u32(lho) == 0x0403_4b50, let ln = u16(lho + 26), let le = u16(lho + 28) else { broken.append(last); continue }
            let start = lho + 30 + ln + le
            guard start + csize <= b.count else { broken.append(last); continue }
            let comp = Array(b[start..<(start + csize)])
            let file: Data?
            switch method {
            case 0: file = Data(comp)
            case 8: file = inflate(comp, size: usize)
            default: file = nil
            }
            guard let file else { broken.append(last); continue }

            // 同じ名前が2つあれば _2 を付ける
            var name = last
            var k = 2
            while used.contains(name.lowercased()) {
                name = (last as NSString).deletingPathExtension + "_\(k)." + (last as NSString).pathExtension
                k += 1
            }
            used.insert(name.lowercased())
            let dst = dir.appendingPathComponent(name)
            if (try? file.write(to: dst)) != nil { out.append(dst) } else { broken.append(last) }
        }

        var notes: [String] = []
        if out.isEmpty && broken.isEmpty && skippedLocked == 0 { notes.append("\(zipName) の中にDXFがありませんでした") }
        if skippedLocked > 0 { notes.append("\(zipName): パスワード付きのファイル\(skippedLocked)個は読めません") }
        if !broken.isEmpty { notes.append("\(zipName) の中で読めなかったファイル: " + broken.joined(separator: "、")) }
        return (out, notes.isEmpty ? nil : notes.joined(separator: "\n"))
    }

    /// Deflate を元に戻す(Apple の COMPRESSION_ZLIB は ZIP と同じ素の Deflate)
    static func inflate(_ src: [UInt8], size: Int) -> Data? {
        guard size > 0 else { return Data() }
        guard size < 200_000_000 else { return nil }
        var dst = [UInt8](repeating: 0, count: size)
        let n = src.withUnsafeBufferPointer { s in
            dst.withUnsafeMutableBufferPointer { d in
                compression_decode_buffer(d.baseAddress!, size, s.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? Data(dst) : nil
    }

    static func decodeName(_ bytes: [UInt8], utf8Flag: Bool) -> String {
        if utf8Flag, let s = String(bytes: bytes, encoding: .utf8) { return s }
        if let s = String(bytes: bytes, encoding: .utf8) { return s }
        if let s = String(bytes: bytes, encoding: .shiftJIS) { return s }
        return "file.dxf"
    }

    /// 選んだファイルのうち ZIP は中のDXFに広げる(DXFはそのまま)
    static func expand(_ urls: [URL]) -> (urls: [URL], note: String?) {
        var out: [URL] = []
        var notes: [String] = []
        for u in urls {
            if isZip(u) {
                let r = extractDXF(from: u)
                out += r.urls
                if let n = r.note { notes.append(n) }
            } else {
                out.append(u)
            }
        }
        return (out, notes.isEmpty ? nil : notes.joined(separator: "\n"))
    }
}
