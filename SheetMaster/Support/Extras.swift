import Foundation
import UIKit
import SwiftUI

// v5.0.64: 販売前の仕上げ(動きの部分)。画面は Views/ExtrasViews.swift
//  1. DXFの自動チェック(DXFCheck)… AIを使わない・無料
//  3. 見本の図面(SampleDrawing)… AIを使わない・無料
//  4. データの丸ごとバックアップと復元(Backup)
//  5. まとめて読み取る順番待ち(ReadQueue)
//  6. 直した所をお手本として使う(Lessons)
//  8. 問い合わせ(SupportMail)

// MARK: - v5.0.101 角の点検(AIが外形の角を1つ落とした間違いを見つける)

/// 図面の角の指示(2-R10・8-C3 など。Claude の答えの corner_callouts)と、今の外形の角の数を比べる。
/// 角を1つ落とすと、切り欠きが消えて斜めの線になる。そのときは指示より角が少なくなるか、寸法の無い斜めの線が残る。
/// 直したあとの外形で毎回数えるので、直せば出なくなる。AIは使わない
enum CornerCheck {
    struct Callout: Hashable {
        var type: CornerType
        var size: Double
        var count: Int
    }

    /// "2-R10" → R10が2、"C10" → C10が1、"2×4-R5" → R5が8。角の指示でなければ nil
    static func parse(_ text: String) -> Callout? {
        let t = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text)
            .replacingOccurrences(of: " ", with: "").uppercased()
        let pattern = "^(?:([0-9]+)[×X*])?(?:([0-9]+)[-−‐ー])?([CR])([0-9]+(?:\\.[0-9]+)?)"
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func group(_ i: Int) -> String? {
            guard let r = Range(m.range(at: i), in: t) else { return nil }
            return String(t[r])
        }
        guard let kind = group(3), let size = Double(group(4) ?? ""), size > 0 else { return nil }
        let a = Int(group(1) ?? "") ?? 1
        let b = Int(group(2) ?? "") ?? 1
        return Callout(type: kind == "C" ? .chamfer : .radius, size: size, count: max(1, a * b))
    }

    /// 外形にある、その大きさの角の数(C面取りを斜めの辺で、Rを円弧の辺で書いた分も数える)
    static func count(_ type: CornerType, _ size: Double, in outline: [OutlineVertex]) -> Int {
        var n = 0
        for (i, v) in outline.enumerated() {
            let next = outline[(i + 1) % outline.count]
            if v.cornerType == type && abs(v.cornerSize - size) < 0.06 { n += 1 }
            if type == .radius, let arc = v.arcToNext {
                let dx = v.x - arc.cx
                let dy = v.y - arc.cy
                if abs((dx * dx + dy * dy).squareRoot() - size) < 0.1 { n += 1 }
            }
            if type == .chamfer, v.arcToNext == nil {
                let dx = abs(next.x - v.x)
                let dy = abs(next.y - v.y)
                if abs(dx - size) < 0.1 && abs(dy - size) < 0.1 { n += 1 }
            }
        }
        return n
    }

    /// 答えの中の corner_callouts(無い答えでは空)
    static func callouts(rawJSON: String?) -> [Callout] {
        guard let data = rawJSON?.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = o["corner_callouts"] as? [Any] else { return [] }
        var out: [Callout] = []
        for item in list {
            guard let s = item as? String, let c = parse(s) else { continue }
            if let i = out.firstIndex(where: { $0.type == c.type && abs($0.size - c.size) < 0.01 }) {
                out[i].count += c.count
            } else {
                out.append(c)
            }
        }
        return out
    }

    static func issues(_ part: Part) -> [DXFCheck.Issue] {
        guard let f = part.flat else { return [] }
        return issues(f)
    }

    static func issues(_ f: FlatPattern) -> [DXFCheck.Issue] {
        // 面・前板+側壁で書いた部品は、外形をアプリが組み立てるので対象にしない
        guard f.faces == nil, f.plate == nil, f.outline.count >= 3 else { return [] }
        var out: [DXFCheck.Issue] = []
        for c in callouts(rawJSON: f.rawJSON) {
            let n = count(c.type, c.size, in: f.outline)
            guard n < c.count else { continue }
            let name = (c.type == .chamfer ? "C" : "R") + Fmt.num(c.size)
            out.append(DXFCheck.Issue(level: .error,
                                      text: "\(name) の角が足りません(図面の指示は\(c.count)か所、読み取った形は\(n)か所)。切り欠きの角が抜けていないか、図面と見比べてください"))
        }
        // 寸法の無い斜めの線(45°は面取りや斜めの辺でよく使うので外す)
        for (i, v) in f.outline.enumerated() where v.arcToNext == nil {
            let w = f.outline[(i + 1) % f.outline.count]
            let dx = abs(w.x - v.x)
            let dy = abs(w.y - v.y)
            guard dx > 0.5, dy > 0.5, abs(dx - dy) > 0.5 else { continue }
            let from = "(\(Fmt.num(v.x)), \(Fmt.num(v.y)))"
            let to = "(\(Fmt.num(w.x)), \(Fmt.num(w.y)))"
            out.append(DXFCheck.Issue(level: .warn,
                                      text: "\(from) から \(to) が斜めの線になっています。図面が斜めでなければ、角が1つ抜けています",
                                      stop: true))
        }
        return out
    }
}

// MARK: - 1. DXFの自動チェック

enum DXFCheck {
    enum Level { case error, warn }

    struct Issue: Hashable {
        var level: Level
        var text: String
        /// v5.0.101: 注意でも、DXFを作る前に必ず見せる
        var stop = false
    }

    /// 1つの部品の形(DXFに書く線)を機械的に点検する
    static func check(_ b: BuiltPart, thickness: Double?) -> [Issue] {
        var out: [Issue] = []
        guard !b.outline.isEmpty else {
            return [Issue(level: .error, text: "外形の線がありません")]
        }

        // 1) 外形が閉じているか
        let oc = DXFWriter.chain(b.outline)
        let openOutline = oc.rest.filter { if case .circle = $0 { return false }; return true }
        if oc.loops.isEmpty {
            out.append(Issue(level: .error, text: "外形の線がつながっていません(閉じた形になっていません)"))
            return out
        }
        if !openOutline.isEmpty {
            out.append(Issue(level: .error, text: "外形の線が閉じていない所があります(すき間・はみ出し \(openOutline.count)本)"))
        }
        // いちばん大きい輪郭を板の外形とする
        let loopPts = oc.loops.map { sampleLoop($0) }
        guard let mainIndex = loopPts.indices.max(by: { area(loopPts[$0]) < area(loopPts[$1]) }) else { return out }
        let outline = loopPts[mainIndex]
        // 2) 穴の形を集める(円はそのまま、長穴・角穴などは線をつないで1つの形にする)
        var shapes: [HoleShape] = []
        // 外形の中にある別の輪郭は穴(取り込んだDXFは、穴の線も外形の線に入っている)
        var separate = 0
        for (i, pts) in loopPts.enumerated() where i != mainIndex {
            if pts.allSatisfy({ Geometry.pointInPolygon($0, outline) }) {
                shapes.append(HoleShape(points: pts, circle: nil))
            } else {
                separate += 1
            }
        }
        if separate > 0 {
            out.append(Issue(level: .warn, text: "外形の輪郭が\(separate + 1)つあります(板が離れている、または線が二重になっていないか確認)"))
        }
        let hc = DXFWriter.chain(b.holes)
        for loop in hc.loops {
            let pts = sampleLoop(loop)
            shapes.append(HoleShape(points: pts, circle: nil))
        }
        var openHoleLines = 0
        for s in hc.rest {
            switch s {
            case .circle(let c, let r):
                shapes.append(HoleShape(points: circlePoints(c, r), circle: (c, r)))
            default:
                openHoleLines += 1
            }
        }
        if openHoleLines > 0 {
            out.append(Issue(level: .error, text: "穴の線が閉じていない所があります(\(openHoleLines)本)"))
        }

        // 3) 穴が板からはみ出していないか・縁に近すぎないか
        let t = thickness ?? 0
        for s in shapes {
            let c = s.center
            let pos = "(\(Fmt.num(round1(c.x))), \(Fmt.num(round1(c.y))))付近"
            let outside = s.points.contains { !Geometry.pointInPolygon($0, outline) }
            let gap = s.points.map { distToPolyline($0, outline) }.min() ?? .infinity
            if outside || gap < 0.05 {
                out.append(Issue(level: .error, text: "\(pos)の穴が板からはみ出しているか、縁にかかっています"))
            } else if t > 0 && gap < t {
                out.append(Issue(level: .warn, text: "\(pos)の穴と板の縁の間が \(Fmt.num(round1(gap)))mm で、板厚(t\(Fmt.num(t)))より狭くなっています"))
            }
            if let circle = s.circle, t > 0, circle.1 * 2 < t - 0.001 {
                let r = circle.1
                out.append(Issue(level: .warn, text: "\(pos)の穴(φ\(Fmt.num(r * 2)))が板厚(t\(Fmt.num(t)))より小さく、レーザーで抜きにくい大きさです"))
            }
        }

        // 4) 穴同士が重なっていないか
        var overlapCount = 0
        var overlapText: [String] = []
        for i in shapes.indices {
            for j in shapes.indices where j > i {
                if overlaps(shapes[i], shapes[j]) {
                    overlapCount += 1
                    if overlapText.count < 3 {
                        let a = shapes[i].center, c = shapes[j].center
                        overlapText.append("(\(Fmt.num(round1(a.x))), \(Fmt.num(round1(a.y))))と(\(Fmt.num(round1(c.x))), \(Fmt.num(round1(c.y))))")
                    }
                }
            }
        }
        if overlapCount > 0 {
            out.append(Issue(level: .error, text: "穴同士が重なっています(\(overlapCount)か所: \(overlapText.joined(separator: "、"))\(overlapCount > 3 ? " ほか" : ""))"))
        }

        // 5) 同じ線が二重に入っていないか(二度切りになる)
        var seen = Set<String>()
        var dup = 0
        for s in b.outline + b.holes {
            let k = key(s)
            if seen.contains(k) { dup += 1 } else { seen.insert(k) }
        }
        if dup > 0 {
            out.append(Issue(level: .error, text: "同じ線が二重に入っています(\(dup)本。そのまま切ると二度切りになります)"))
        }

        // 6) とても短い線
        let tiny = (b.outline + b.holes).filter {
            if case .line(let p, let q) = $0 { return Geometry.dist(p, q) < 0.05 && Geometry.dist(p, q) > 1e-9 }
            return false
        }.count
        if tiny > 0 {
            out.append(Issue(level: .warn, text: "とても短い線(0.05mm未満)が\(tiny)本あります"))
        }
        return out
    }

    struct PartIssues: Identifiable {
        var part: Part
        var issues: [Issue]
        var id: UUID { part.id }
    }

    /// 部品ごとの点検結果(ResultView の「DXFファイルを作る」の前に使う)
    static func checkParts(_ parts: [Part], settings: AppSettings) -> [PartIssues] {
        parts.compactMap { p in
            let b = Geometry.build(part: p, settings: settings)
            guard b.blocking.isEmpty else { return nil }   // 作れない部品は、もともとDXFにならない
            let i = CornerCheck.issues(p) + check(b, thickness: p.thickness)   // v5.0.101: 角の点検
            return i.isEmpty ? nil : PartIssues(part: p, issues: i)
        }
    }

    // MARK: 補助

    private struct HoleShape {
        var points: [P2]
        var circle: (P2, Double)?
        var center: P2 {
            if let c = circle { return c.0 }
            let b = Geometry.bbox(of: points)
            return P2(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        }
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    private static func circlePoints(_ c: P2, _ r: Double) -> [P2] {
        (0..<36).map { k in
            let a = Double(k) * 10 * .pi / 180
            return P2(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
    }

    /// 頂点とふくらみ(bulge)の列を、細かい点の列にする
    private static func sampleLoop(_ verts: [(P2, Double)]) -> [P2] {
        var pts: [P2] = []
        let n = verts.count
        for i in 0..<n {
            let (a, bulge) = verts[i]
            let b = verts[(i + 1) % n].0
            pts.append(a)
            guard abs(bulge) > 1e-9 else { continue }
            let theta = 4 * atan(bulge)                    // 中心角(正 = 反時計回り)
            let chord = Geometry.dist(a, b)
            guard chord > 1e-9 else { continue }
            let r = chord / (2 * sin(abs(theta) / 2))
            let mid = P2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let h = sqrt(max(0, r * r - chord * chord / 4))
            let dir = P2(x: (b.x - a.x) / chord, y: (b.y - a.y) / chord)
            // 反時計回りの小さい円弧なら中心は左側
            var side: Double = theta > 0 ? 1 : -1
            if abs(theta) > .pi { side = -side }
            let c = P2(x: mid.x - dir.y * h * side, y: mid.y + dir.x * h * side)
            let a0 = atan2(a.y - c.y, a.x - c.x)
            let steps = max(4, Int(abs(theta) / (10 * .pi / 180)))
            for k in 1..<steps {
                let ang = a0 + theta * Double(k) / Double(steps)
                pts.append(P2(x: c.x + r * cos(ang), y: c.y + r * sin(ang)))
            }
        }
        return pts
    }

    private static func area(_ pts: [P2]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var s = 0.0
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            s += a.x * b.y - b.x * a.y
        }
        return abs(s) / 2
    }

    private static func distToSegment(_ p: P2, _ a: P2, _ b: P2) -> Double {
        let ab = Geometry.sub(b, a)
        let l2 = Geometry.dot(ab, ab)
        guard l2 > 1e-12 else { return Geometry.dist(p, a) }
        let t = max(0, min(1, Geometry.dot(Geometry.sub(p, a), ab) / l2))
        return Geometry.dist(p, Geometry.add(a, Geometry.mul(ab, t)))
    }

    private static func distToPolyline(_ p: P2, _ poly: [P2]) -> Double {
        var m = Double.infinity
        for i in poly.indices {
            m = min(m, distToSegment(p, poly[i], poly[(i + 1) % poly.count]))
        }
        return m
    }

    private static func overlaps(_ a: HoleShape, _ b: HoleShape) -> Bool {
        if let ca = a.circle, let cb = b.circle {
            return Geometry.dist(ca.0, cb.0) < ca.1 + cb.1 - 0.01
        }
        let ba = Geometry.bbox(of: a.points), bb = Geometry.bbox(of: b.points)
        if ba.maxX < bb.minX || bb.maxX < ba.minX || ba.maxY < bb.minY || bb.maxY < ba.minY { return false }
        if a.points.contains(where: { Geometry.pointInPolygon($0, b.points) }) { return true }
        if b.points.contains(where: { Geometry.pointInPolygon($0, a.points) }) { return true }
        return false
    }

    /// 線の目印(向き違い・0.01mm未満の違いは同じとみなす)
    private static func key(_ s: Seg) -> String {
        func r(_ v: Double) -> String { String(format: "%.2f", (v * 100).rounded() / 100 + 0) }
        func p(_ q: P2) -> String { r(q.x) + "," + r(q.y) }
        switch s {
        case .line(let a, let b):
            let pa = p(a), pb = p(b)
            return "L" + (pa < pb ? pa + "|" + pb : pb + "|" + pa)
        case .arc(let c, let rad, let s0, let e0):
            return "A" + p(c) + "|" + r(rad) + "|" + r(DXFWriter.normDeg(s0)) + "|" + r(DXFWriter.normDeg(e0))
        case .circle(let c, let rad):
            return "C" + p(c) + "|" + r(rad)
        }
    }
}

// MARK: - 6. 直した所をお手本として使う

/// AIが読んだときの部品の要点(あとで作業者が直した所と見比べる)
struct PartSummary: Codable, Hashable {
    var name: String
    var material: String
    var thickness: Double?
    var quantity: Int
    var width: Double
    var height: Double
    /// 穴の名前(φ9、長穴10×40 など)を並べたもの
    var holes: [String]
}

enum Lessons {
    static let storeKey = "readLessons"
    static let onKey = "lessonsOn"
    static let maxLessons = 30
    static let promptCount = 10

    struct Lesson: Codable, Identifiable, Hashable {
        var drawingID: UUID
        var date: Date
        var company: String
        var drawing: String
        var lines: [String]
        var id: UUID { drawingID }
    }

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: onKey) as? Bool ?? true
    }

    static var all: [Lesson] {
        guard let d = UserDefaults.standard.data(forKey: storeKey),
              let v = try? JSONDecoder().decode([Lesson].self, from: d) else { return [] }
        return v
    }

    static func save(_ v: [Lesson]) {
        if let d = try? JSONEncoder().encode(Array(v.prefix(maxLessons))) {
            UserDefaults.standard.set(d, forKey: storeKey)
        }
    }

    static func remove(_ id: UUID) { save(all.filter { $0.drawingID != id }) }
    static func clear() { UserDefaults.standard.removeObject(forKey: storeKey) }

    static func summary(_ p: Part, settings: AppSettings) -> PartSummary {
        let b = Geometry.build(part: p, settings: settings)
        return PartSummary(name: p.name, material: p.material, thickness: p.thickness, quantity: p.quantity,
                           width: b.width, height: b.height, holes: b.holeLabels.map(\.text).sorted())
    }

    /// 読み取った直後の部品の要点(部品の記号ごと)
    static func snapshot(_ rec: DrawingRecord, settings: AppSettings) -> [String: PartSummary] {
        var out: [String: PartSummary] = [:]
        for p in rec.parts where p.process == .laser && p.importedDXF == nil {
            out[p.partKey] = summary(p, settings: settings)
        }
        return out
    }

    /// DXFを作ったときに、AIの読み取りと今(作業者が直したあと)を比べて、直した所を記録する
    static func collect(_ d: DrawingRecord, settings: AppSettings) {
        guard isOn, let ai = d.aiSummary, !ai.isEmpty else { return }
        var lines: [String] = []
        let laser = d.parts.filter { $0.process == .laser && $0.include }
        for p in laser {
            if p.importedDXF != nil { continue }
            guard let a = ai[p.partKey] else {
                if p.addedBy == "user" || p.shapeKind != nil {
                    lines.append("板「\(p.name)」を読み落としていた(作業者が追加)")
                }
                continue
            }
            let now = summary(p, settings: settings)
            let label = p.name.isEmpty ? p.partKey : p.name
            var diffs: [String] = []
            if !a.material.isEmpty && !now.material.isEmpty && a.material != now.material {
                diffs.append("材質を「\(a.material)」と読んだが正しくは「\(now.material)」")
            }
            if let t1 = a.thickness, let t2 = now.thickness, abs(t1 - t2) > 0.001 {
                diffs.append("板厚を t\(Fmt.num(t1)) と読んだが正しくは t\(Fmt.num(t2))")
            }
            if a.quantity != now.quantity {
                diffs.append("数量を\(a.quantity)と読んだが正しくは\(now.quantity)")
            }
            if abs(a.width - now.width) > 0.5 || abs(a.height - now.height) > 0.5 {
                diffs.append("展開の外形を \(Fmt.num(a.width))×\(Fmt.num(a.height)) と読んだが正しくは \(Fmt.num(now.width))×\(Fmt.num(now.height))")
            }
            let missing = multisetMinus(now.holes, a.holes)
            let extra = multisetMinus(a.holes, now.holes)
            if !missing.isEmpty { diffs.append("穴の読み落とし: " + grouped(missing)) }
            if !extra.isEmpty { diffs.append("余分に読んだ・大きさ違いの穴: " + grouped(extra)) }
            if !diffs.isEmpty { lines.append("「\(label)」: " + diffs.joined(separator: "、")) }
        }
        let nowKeys = Set(laser.map(\.partKey))
        for (k, a) in ai where !nowKeys.contains(k) && !d.parts.contains(where: { $0.partKey == k && $0.process == .laser }) {
            lines.append("板「\(a.name.isEmpty ? k : a.name)」は不要だった(作業者が削除)")
        }
        var list = all.filter { $0.drawingID != d.id }
        if !lines.isEmpty {
            let num = [d.drawingNumber, d.title].first { !$0.isEmpty } ?? "図面"
            list.insert(Lesson(drawingID: d.id, date: Date(), company: d.company ?? "", drawing: num, lines: lines), at: 0)
        }
        save(list)
    }

    /// AIへの指示に足す文(お手本が無い・オフなら空)
    static func promptBlock() -> String {
        guard isOn else { return "" }
        let recent = all.prefix(promptCount)
        guard !recent.isEmpty else { return "" }
        var s = "【参考: これまでの読み取りで作業者が直した所。同じ読み間違いをしないよう、似た所は特に注意して読む。この図面に関係しなければ無視する】"
        for l in recent {
            let head = l.company.isEmpty ? l.drawing : "\(l.company) \(l.drawing)"
            for line in l.lines.prefix(4) { s += "\n- \(head): \(line)" }
        }
        return s
    }

    private static func multisetMinus(_ a: [String], _ b: [String]) -> [String] {
        var rest = b
        var out: [String] = []
        for x in a {
            if let i = rest.firstIndex(of: x) { rest.remove(at: i) } else { out.append(x) }
        }
        return out
    }

    private static func grouped(_ v: [String]) -> String {
        var order: [String] = []
        var count: [String: Int] = [:]
        for x in v {
            if count[x] == nil { order.append(x) }
            count[x, default: 0] += 1
        }
        return order.map { count[$0]! > 1 ? "\($0)×\(count[$0]!)" : $0 }.joined(separator: "、")
    }
}

// MARK: - 3. 見本の図面(AIを使わない)

enum SampleDrawing {
    static let drawingNumber = "SAMPLE-001"

    /// 見本の答え(チャットの答えを貼り付けたときと同じ形)
    static let json = """
    {
     "format": "sheetmaster-1",
     "drawing_number": "SAMPLE-001",
     "title": "見本 取付プレート",
     "company": "見本工業",
     "product_number": "S-01",
     "notes": ["これは見本の図面です。オレンジの穴は「要確認」の見本です"],
     "questions": [],
     "parts": [{
      "part_name": "取付プレート",
      "material": "SPCC",
      "thickness_mm": 2.3,
      "quantity": 2,
      "developed_by": "flat",
      "outline": [
       {"x": 0, "y": 0, "corner_type": "radius", "corner_size": 5},
       {"x": 200, "y": 0, "corner_type": "radius", "corner_size": 5},
       {"x": 200, "y": 120, "corner_type": "radius", "corner_size": 5},
       {"x": 0, "y": 120, "corner_type": "radius", "corner_size": 5}
      ],
      "holes": [
       {"type": "circle", "cx": 15, "cy": 15, "d": 9},
       {"type": "circle", "cx": 185, "cy": 15, "d": 9},
       {"type": "circle", "cx": 15, "cy": 105, "d": 9},
       {"type": "circle", "cx": 185, "cy": 105, "d": 9},
       {"type": "slot", "x1": 85, "y1": 60, "x2": 115, "y2": 60, "width": 10},
       {"type": "circle", "cx": 100, "cy": 95, "d": 6.6, "check": "図面の文字がかすれていて、φ6.6 か φ6 か読みにくい所です(見本のための要確認)"}
      ],
      "hole_callouts": ["4-φ9", "長穴10×40", "φ6.6"],
      "confidence": 0.9
     }]
    }
    """

    /// 見本の図面の結果を作る(写真付き。無料の件数は使わない)
    @MainActor static func makeRecord(store: AppStore) -> DrawingRecord? {
        guard var rec = try? DrawingReader.importPasted(json) else { return nil }
        if let name = store.storeImage(image()) { rec.imageFiles = [name] }
        rec.analysis = analysisMark
        rec.aiSummary = nil   // 見本はお手本に入れない
        // v5.0.83: 見本の絵はアプリが描いているので、データとの重なり方は計算で正確に分かる。
        //  自動で探させると文字や表題欄に合ってしまうことがあったため、決まった位置で重ねる
        for i in rec.parts.indices { rec.parts[i].manualAlign = exactAlign }
        return rec
    }

    static let analysisMark = "見本の図面(AIは使っていません)"

    /// v5.0.83: 見本の絵の「1mm = 4.5px・左下の原点 (230, 760)」をそのまま使った重ね方
    ///  [写真番号, ar, ai, br, bi, 写真の幅, 裏返し](PhotoAlignment.saved と同じ形)
    static let exactAlign: [Double] = [1, Double(scale), 0, Double(originX), Double(originY), Double(canvas.width), 0]

    /// v5.0.83: この図面が見本なら、決まった重ね方を返す(以前に作った見本にも効くように)
    static func align(for d: DrawingRecord) -> [Double]? {
        d.drawingNumber == drawingNumber && d.analysis == analysisMark ? exactAlign : nil
    }

    static let canvas = CGSize(width: 1600, height: 1130)
    static let scale: CGFloat = 4.5
    static let originX: CGFloat = 230, originY: CGFloat = 760

    /// 見本の図面の絵(写真の代わり。アプリの中で描く)
    static func image() -> UIImage {
        let size = canvas
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let g = ctx.cgContext
            UIColor.white.setFill()
            g.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setStroke()
            g.setLineWidth(3)
            g.stroke(CGRect(x: 30, y: 30, width: size.width - 60, height: size.height - 60))

            // 正面図(1mm = 4.5px、左下が原点)
            let s: CGFloat = scale
            let ox: CGFloat = originX, oy: CGFloat = originY
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy - y * s) }
            g.setLineWidth(3)
            let plate = UIBezierPath(roundedRect: CGRect(x: ox, y: oy - 120 * s, width: 200 * s, height: 120 * s), cornerRadius: 5 * s)
            plate.stroke()
            g.setLineWidth(2.5)
            for (x, y) in [(15, 15), (185, 15), (15, 105), (185, 105)] {
                let c = pt(CGFloat(x), CGFloat(y))
                g.strokeEllipse(in: CGRect(x: c.x - 4.5 * s, y: c.y - 4.5 * s, width: 9 * s, height: 9 * s))
            }
            let slot = UIBezierPath(roundedRect: CGRect(x: pt(80, 0).x, y: pt(0, 65).y, width: 40 * s, height: 10 * s), cornerRadius: 5 * s)
            slot.stroke()
            let c6 = pt(100, 95)
            g.strokeEllipse(in: CGRect(x: c6.x - 3.3 * s, y: c6.y - 3.3 * s, width: 6.6 * s, height: 6.6 * s))

            // 寸法線
            let font = UIFont.systemFont(ofSize: 30, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
            func text(_ t: String, _ p: CGPoint, center: Bool = true) {
                let ns = t as NSString
                let w = ns.size(withAttributes: attrs)
                ns.draw(at: CGPoint(x: center ? p.x - w.width / 2 : p.x, y: p.y - w.height / 2), withAttributes: attrs)
            }
            g.setLineWidth(1.5)
            func hdim(_ x1: CGFloat, _ x2: CGFloat, _ y: CGFloat, _ label: String) {
                g.move(to: CGPoint(x: pt(x1, 0).x, y: y)); g.addLine(to: CGPoint(x: pt(x2, 0).x, y: y)); g.strokePath()
                for x in [x1, x2] { g.move(to: CGPoint(x: pt(x, 0).x, y: y - 12)); g.addLine(to: CGPoint(x: pt(x, 0).x, y: y + 12)); g.strokePath() }
                text(label, CGPoint(x: (pt(x1, 0).x + pt(x2, 0).x) / 2, y: y - 24))
            }
            func vdim(_ y1: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ label: String) {
                g.move(to: CGPoint(x: x, y: pt(0, y1).y)); g.addLine(to: CGPoint(x: x, y: pt(0, y2).y)); g.strokePath()
                for y in [y1, y2] { g.move(to: CGPoint(x: x - 12, y: pt(0, y).y)); g.addLine(to: CGPoint(x: x + 12, y: pt(0, y).y)); g.strokePath() }
                text(label, CGPoint(x: x - 45, y: (pt(0, y1).y + pt(0, y2).y) / 2))
            }
            hdim(0, 200, oy + 110, "200")
            hdim(0, 15, oy + 55, "15")
            hdim(85, 115, oy + 55, "30")
            vdim(0, 120, ox - 110, "120")
            vdim(0, 15, ox - 40, "15")
            text("4-φ9", CGPoint(x: pt(15, 105).x + 70, y: pt(15, 105).y - 45))
            text("長穴10×40", CGPoint(x: pt(100, 60).x, y: pt(100, 60).y + 50))
            text("φ6.6", CGPoint(x: c6.x + 70, y: c6.y - 30))
            text("R5(4か所)", CGPoint(x: pt(200, 120).x - 20, y: pt(200, 120).y - 40))
            text("縦の寸法 60(長穴の中心)・95(φ6.6の中心)は下端から", CGPoint(x: 80, y: 90), center: false)

            // 表題欄
            let tx: CGFloat = 1180, ty: CGFloat = 800
            g.setLineWidth(2.5)
            g.stroke(CGRect(x: tx, y: ty, width: 380, height: 290))
            let rows = ["会社名  見本工業", "図番  SAMPLE-001", "品名  見本 取付プレート", "材質  SPCC   板厚 t2.3", "数量  2   製番 S-01"]
            for (i, r) in rows.enumerated() {
                let y = ty + CGFloat(i) * 58
                if i > 0 { g.move(to: CGPoint(x: tx, y: y)); g.addLine(to: CGPoint(x: tx + 380, y: y)); g.strokePath() }
                text(r, CGPoint(x: tx + 14, y: y + 29), center: false)
            }
        }
    }
}

// MARK: - 4. データの丸ごとバックアップと復元

enum Backup {
    static let markerName = "SHEETMASTER_バックアップ.json"
    /// 一緒に保存する設定(無料体験の回数などは入れない)
    static let prefKeys = ["doneChimeOn", "readKind", "yenPerDollar", "dxfMailOn", "dxfMailRecipients",
                           "savedPhrases", "readLessons", "lessonsOn", "moveRangeDays", "dxfDailySentDays"]

    struct Marker: Codable {
        var app = "SHEET MASTER"
        var version: String
        var createdAt: Date
        var drawings: Int
    }

    private static var dataDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SheetMasterData", isDirectory: true)
    }

    /// 書き出す中身を一時フォルダに作る(写真は「ハードリンク」なので、空きが少なくても容量をほとんど使わない)
    @MainActor static func makeFolder(store: AppStore) throws -> URL {
        let fm = FileManager.default
        store.save()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmm"
        let root = fm.temporaryDirectory.appendingPathComponent("SHEETMASTER_バックアップ_\(f.string(from: Date()))", isDirectory: true)
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try linkTree(dataDir, to: root.appendingPathComponent("data", isDirectory: true))
        if fm.fileExists(atPath: Exporter.dxfRoot.path) {
            try linkTree(Exporter.dxfRoot, to: root.appendingPathComponent("DXF", isDirectory: true))
        }
        var prefs: [String: Any] = [:]
        for k in prefKeys { if let v = UserDefaults.standard.object(forKey: k) { prefs[k] = v } }
        let pdata = try PropertyListSerialization.data(fromPropertyList: prefs, format: .xml, options: 0)
        try pdata.write(to: root.appendingPathComponent("prefs.plist"))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(Marker(version: AppInfo.version, createdAt: Date(), drawings: store.drawings.count))
            .write(to: root.appendingPathComponent(markerName))
        return root
    }

    struct RestoreResult {
        var added = 0
        var skipped = 0
        var files = 0
        var settings = false
        var error: String?

        var summary: String {
            if let e = error { return e }
            var s = "\(added)件の図面を戻しました。"
            if skipped > 0 { s += "\nすでにある図面 \(skipped)件は、そのままにしました。" }
            if files > 0 { s += "\n写真・DXFなど \(files)個のファイルを戻しました。" }
            if settings { s += "\n設定(控除表・下穴表・メールの送り先など)もバックアップの内容に戻しました。" }
            s += "\nAPIキーは安全のためバックアップに入れていません。必要なら設定で入れ直してください。"
            return s
        }
    }

    /// 選んだバックアップのフォルダから戻す。図面は「足す」だけ(今ある図面は消さない・上書きしない)
    @MainActor static func restore(from picked: URL, store: AppStore, settingsToo: Bool) -> RestoreResult {
        let fm = FileManager.default
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        var r = RestoreResult()
        guard fm.fileExists(atPath: picked.appendingPathComponent(markerName).path) else {
            r.error = "バックアップのフォルダではありません。「SHEETMASTER_バックアップ_日付」のフォルダを選んでください。"
            return r
        }
        let src = picked.appendingPathComponent("data", isDirectory: true)
        let dec = JSONDecoder()
        guard let d = try? Data(contentsOf: src.appendingPathComponent("drawings_v24.json")),
              let drawings = try? dec.decode([DrawingRecord].self, from: d) else {
            r.error = "バックアップの図面の記録を読めませんでした。"
            return r
        }
        // 写真・取り込んだDXF(無いものだけコピー)
        r.files += copyMissing(src.appendingPathComponent("images", isDirectory: true), to: store.imagesDir)
        r.files += copyMissing(src.appendingPathComponent("imported_dxf", isDirectory: true), to: ImportedDXF.dir)
        r.files += copyMissing(picked.appendingPathComponent("DXF", isDirectory: true), to: Exporter.dxfRoot)
        let have = Set(store.drawings.map(\.id))
        for rec in drawings {
            if have.contains(rec.id) { r.skipped += 1; continue }
            store.drawings.append(rec)
            r.added += 1
        }
        store.drawings.sort { $0.createdAt > $1.createdAt }
        store.save()
        if settingsToo {
            if let s = try? Data(contentsOf: src.appendingPathComponent("settings_v24.json")),
               let v = try? dec.decode(AppSettings.self, from: s) {
                store.settings = v
                r.settings = true
            }
            if let p = try? Data(contentsOf: picked.appendingPathComponent("prefs.plist")),
               let dict = try? PropertyListSerialization.propertyList(from: p, format: nil) as? [String: Any] {
                for k in prefKeys { if let v = dict[k] { UserDefaults.standard.set(v, forKey: k) } }
            }
        }
        return r
    }

    /// フォルダの中身を(ハードリンクで)写す。できなければコピー
    private static func linkTree(_ src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        guard let en = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        let base = src.standardizedFileURL.path
        for case let u as URL in en {
            let rel = String(u.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !rel.isEmpty else { continue }
            let target = dst.appendingPathComponent(rel)
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                if (try? fm.linkItem(at: u, to: target)) == nil { try fm.copyItem(at: u, to: target) }
            }
        }
    }

    /// まだ無いファイルだけコピーする(フォルダの形はそのまま)。コピーした数を返す
    private static func copyMissing(_ src: URL, to dst: URL) -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path), let en = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        let base = src.standardizedFileURL.path
        var n = 0
        for case let u as URL in en {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let rel = String(u.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !rel.isEmpty else { continue }
            let target = dst.appendingPathComponent(rel)
            if fm.fileExists(atPath: target.path) { continue }
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.copyItem(at: u, to: target)) != nil { n += 1 }
        }
        return n
    }
}

// MARK: - 5. まとめて読み取る順番待ち

@MainActor
@Observable
final class ReadQueue {
    static let shared = ReadQueue()

    enum Status { case waiting, running, done, failed }

    struct Job: Identifiable {
        let id = UUID()
        var images: [UIImage]
        var kind: ReadKind
        var hints: String
        var status: Status = .waiting
        var progress = ""
        var resultID: UUID?
        var title = ""
        var error: String?
        var addedAt = Date()
        /// v5.0.67: 一覧に出す小さな写真と、結果を開いたかどうか
        var thumb: UIImage?
        var opened = false
    }

    var jobs: [Job] = []
    private(set) var isRunning = false
    /// v5.0.66: 「読み取る」ですぐ読んでいる間は、順番待ちを始めずに待つ(1件ずつ読むため)
    var directBusy = false

    var waitingCount: Int { jobs.filter { $0.status == .waiting }.count }
    var activeCount: Int { jobs.filter { $0.status == .waiting || $0.status == .running }.count }

    func add(images: [UIImage], kind: ReadKind, hints: String, store: AppStore) {
        var j = Job(images: images, kind: kind, hints: hints)
        j.thumb = images.first.flatMap(Self.thumbnail)
        jobs.append(j)
        start(store: store)
    }

    /// v5.0.67: 一覧用の小さな写真(長い辺 160px)
    static func thumbnail(_ img: UIImage) -> UIImage? {
        let w = img.size.width, h = img.size.height
        guard w > 0, h > 0 else { return nil }
        let k = 160 / max(w, h)
        return img.preparingThumbnail(of: CGSize(width: max(1, w * k), height: max(1, h * k)))
    }

    var doneCount: Int { jobs.filter { $0.status == .done }.count }
    var failedCount: Int { jobs.filter { $0.status == .failed }.count }

    /// v5.0.67: まだ読み始めていない図面の、種類と前提を変える
    func edit(_ id: UUID, kind: ReadKind, hints: String) {
        update(id) { j in
            guard j.status == .waiting else { return }
            j.kind = kind
            j.hints = hints
        }
    }

    /// v5.0.67: 結果を開いた印
    func markOpened(_ id: UUID) { update(id) { $0.opened = true } }

    /// v5.0.67: 読み取れなかった図面を、もう一度順番待ちに入れる(一番後ろに回す)
    func retry(_ id: UUID, store: AppStore) {
        guard let i = jobs.firstIndex(where: { $0.id == id && $0.status == .failed }), !jobs[i].images.isEmpty else { return }
        var j = jobs.remove(at: i)
        j.status = .waiting
        j.error = nil
        j.progress = ""
        jobs.append(j)
        start(store: store)
    }

    /// v5.0.66: 「読み取る」ですぐ読んだ分も、次の図面を撮っている間に終わったら一覧に載せる
    func addFinished(resultID: UUID, drawingNumber: String, title: String) {
        var j = Job(images: [], kind: .flat, hints: "")
        j.status = .done
        j.resultID = resultID
        let t = [drawingNumber, title].filter { !$0.isEmpty }.joined(separator: " ")
        j.title = t.isEmpty ? "(品名なし)" : t
        jobs.insert(j, at: 0)
    }

    func removeFinished() { jobs.removeAll { $0.status == .done || $0.status == .failed } }
    func remove(_ id: UUID) { jobs.removeAll { $0.id == id && $0.status != .running } }

    /// v5.0.88: Claudeのアプリに送った図面(まとめて読む)の印
    func markSentToClaude(_ ids: [UUID]) {
        for id in ids { update(id) { j in j.status = .running; j.progress = "Claudeに送りました(答えを貼ると、できます)"; j.error = nil } }
    }
    /// v5.0.88: Claudeの答えから図面ができた
    func finishFromClaude(_ id: UUID, resultID: UUID, drawingNumber: String, title: String) {
        update(id) { j in
            j.status = .done
            j.resultID = resultID
            let t = [drawingNumber, title].filter { !$0.isEmpty }.joined(separator: " ")
            j.title = t.isEmpty ? "(品名なし)" : t
            j.progress = ""
        }
    }
    /// v5.0.88: 送ったのに答えに入っていなかった・やめた図面を、待ちに戻す
    func backToWaiting(_ ids: [UUID], note: String?) {
        for id in ids { update(id) { j in if j.status == .running { j.status = .waiting; j.progress = ""; j.error = note } } }
    }

    private func start(store: AppStore) {
        // v5.0.88: アプリ内のAIを使わない(初期値)ときは自動で読まない。「Claudeでまとめて読む」で読む
        guard InAppAI.isOn else { return }
        guard !isRunning else { return }
        isRunning = true
        Task { @MainActor [self] in
            let keep = KeepAwake()
            keep.begin()
            while directBusy { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            while let i = jobs.firstIndex(where: { $0.status == .waiting }) {
                if directBusy { try? await Task.sleep(nanoseconds: 1_000_000_000); continue }
                await process(jobID: jobs[i].id, store: store)
            }
            keep.end()
            isRunning = false
        }
    }

    private func update(_ id: UUID, _ f: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { f(&jobs[i]) }
    }

    private func process(jobID: UUID, store: AppStore) async {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        update(jobID) { $0.status = .running; $0.progress = "読み取りを始めます…" }
        guard PlanStore.shared.canCreateDrawing else {
            update(jobID) { $0.status = .failed; $0.error = AIAccessError.needPlan.localizedDescription }
            return
        }
        let key: String
        do {
            key = try await AIAccess.claudeKey(store)
        } catch {
            update(jobID) { $0.status = .failed; $0.error = error.localizedDescription }
            DoneChime.shared.done(success: false)
            return
        }
        var rec = DrawingRecord()
        rec.imageFiles = job.images.compactMap { store.storeImage($0) }
        let started = Date()
        let reader = DrawingReader(apiKey: key, settings: store.settings)
        do {
            let result = try await reader.readChatStyle(kind: job.kind, images: job.images, into: rec, hints: job.hints,
                                                        fast: job.kind == .flat, previous: store.drawings) { [weak self] text in
                self?.update(jobID) { $0.progress = text }
            }
            store.upsert(result)
            CostLedger.shared.addSeconds(Date().timeIntervalSince(started), for: result.id)
            PlanStore.shared.countNewDrawing()
            let title = [result.drawingNumber, result.title].filter { !$0.isEmpty }.joined(separator: " ")
            update(jobID) {
                $0.status = .done
                $0.resultID = result.id
                $0.title = title.isEmpty ? "(品名なし)" : title
                $0.images = []   // 写真は記録に保存済み。メモリを空ける
            }
            DoneChime.shared.done(success: true, title: result.title)
        } catch {
            for f in rec.imageFiles { try? FileManager.default.removeItem(at: store.imagesDir.appendingPathComponent(f)) }
            update(jobID) { $0.status = .failed; $0.error = error.localizedDescription }
            DoneChime.shared.done(success: false)
        }
    }
}

// MARK: - 8. 問い合わせ

enum SupportConfig {
    /// 問い合わせの宛先(空なら、メール画面で宛先を入れてもらう)
    static let email = "agora39@outlook.jp"   // v5.0.82: 作者の受付アドレス
}

enum SupportMail {
    struct Draft: Identifiable {
        let id = UUID()   // v5.0.81: sheet(item:) で開くため
        var subject: String
        var body: String
        var attachments: [URL]
    }

    /// 問い合わせのメールの中身(図面を渡すと、その図面の写真と読み取りの記録を付ける)
    @MainActor static func make(drawing: DrawingRecord?, store: AppStore) -> Draft {
        let dev = UIDevice.current
        var lines: [String] = []
        lines.append("(ここに、困っていること・どうなってほしいかを書いてください)")
        lines.append("")
        lines.append("")
        lines.append("---- 以下はアプリが自動で入れた情報です(消さずに送ってください) ----")
        lines.append("アプリ: SHEET MASTER \(AppInfo.label)")
        lines.append("端末: \(deviceModel())・\(dev.systemName) \(dev.systemVersion)")
        lines.append("プラン: \(PlanStore.shared.statusText)")
        lines.append("保存している図面: \(store.drawings.count)件")
        var files: [URL] = []
        var subject = "SHEET MASTER 問い合わせ"
        if let d = drawing {
            let num = [d.drawingNumber, d.title].filter { !$0.isEmpty }.joined(separator: " ")
            subject += "(\(num.isEmpty ? "図面" : num))"
            lines.append("")
            lines.append("図面: \(num)")
            lines.append("会社: \(d.company ?? "")")
            lines.append("種類: \(d.kind.label)・部品 \(d.parts.count)件")
            if let e = CostLedger.shared.entry(d.id) {
                lines.append("AIに\(e.calls)回")   // v5.0.99: 金額は書かない
            }
            if let h = d.hints, !h.isEmpty { lines.append("前提: \(h)") }
            if !d.analysis.isEmpty { lines.append("読み方: \(d.analysis)") }
            for n in d.notes.prefix(10) { lines.append("注記: \(n)") }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("support_" + UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, f) in d.imageFiles.prefix(4).enumerated() {
                guard let img = store.loadImage(f), let data = shrink(img).jpegData(compressionQuality: 0.7) else { continue }
                let u = dir.appendingPathComponent("図面写真\(i + 1).jpg")
                if (try? data.write(to: u)) != nil { files.append(u) }
            }
            var raw = ""
            if let r = d.rawInventory { raw += "【部品一覧の返答】\n\(r)\n\n" }
            for p in d.parts {
                raw += "【\(p.partKey) \(p.name)】 材質 \(p.material)・板厚 \(p.thickness.map { Fmt.num($0) } ?? "未確定")・数量 \(p.quantity)\n"
                if let j = p.flat?.rawJSON { raw += j + "\n" }
                if let e = p.readError { raw += "読み取りエラー: \(e)\n" }
                raw += "\n"
            }
            if !raw.isEmpty {
                let u = dir.appendingPathComponent("読み取りの記録.txt")
                if (try? raw.data(using: .utf8)?.write(to: u)) != nil { files.append(u) }
            }
        }
        return Draft(subject: subject, body: lines.joined(separator: "\n"), attachments: files)
    }

    private static func shrink(_ img: UIImage) -> UIImage {
        let maxSide: CGFloat = 1800
        let s = max(img.size.width, img.size.height)
        guard s > maxSide else { return img }
        let k = maxSide / s
        let size = CGSize(width: img.size.width * k, height: img.size.height * k)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    private static func deviceModel() -> String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        return mirror.children.reduce("") { s, e in
            guard let v = e.value as? Int8, v != 0 else { return s }
            return s + String(UnicodeScalar(UInt8(v)))
        }
    }
}


// MARK: - v5.0.88 アプリ内のAI(API)で読むか

/// 初期値はオフ。オフのときは、すべて Claude のアプリ(利用者の月額プラン)で読む。AI代はかからない。
/// オンのときだけ、今までどおり APIキー・中継サーバーで読む(費用がかかる)。設定の画面で切り替える
enum InAppAI {
    static let key = "inAppAIOn"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
}

// MARK: - v5.0.96 ペーストの確認(iPhoneの「ペーストを許可」)をなくす設定の案内

/// コピーした文字を読む。iPhoneの「ペーストを許可」の確認が出たかどうかを、読むのにかかった時間で見分ける
/// (確認が出ている間は読み取りが止まるので、0.35秒以上かかったら確認が出たとみなす)。
/// 確認が出たときだけ、設定で「許可」にすれば確認が出なくなることを案内する。
/// 設定を「許可」にした人は確認が出ないので、案内も出なくなる。「今後は表示しない」を押した人にも出さない。
@MainActor
@Observable
final class PasteGuide {
    static let shared = PasteGuide()
    static let neverKey = "pasteGuideNever"
    var showGuide = false

    /// UIPasteboard.general.string の代わりに使う
    func readClipboard() -> String? {
        let start = Date()
        let text = UIPasteboard.general.string
        let waited = Date().timeIntervalSince(start)
        if waited > 0.35 && !UserDefaults.standard.bool(forKey: Self.neverKey) {
            // 取り込みのあとの画面の切り替えと重ならないよう、少し待ってから出す
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                self.showGuide = true
            }
        }
        return text
    }

    func neverShow() {
        UserDefaults.standard.set(true, forKey: Self.neverKey)
        showGuide = false
    }
}

/// 案内の表示(アプリ全体に1つだけ付ける)
struct PasteGuideHost: ViewModifier {
    @State private var guide = PasteGuide.shared
    func body(content: Content) -> some View {
        content.alert("ペーストの確認をなくせます", isPresented: $guide.showGuide) {
            Button("設定を開く") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("今後は表示しない", role: .destructive) { guide.neverShow() }
            Button("あとで", role: .cancel) {}
        } message: {
            Text("次の順に開いて「許可」を選ぶと、次から確認が出なくなります。\n\n①「設定」\n②「アプリ」(一番下の方)\n③「SHEET MASTER」\n④「ほかのAppからペースト」→「許可」\n\n「設定を開く」を押すと、③の画面がすぐ開きます。")
        }
    }
}

// MARK: - v5.0.96 Claudeの答えが途中までしかコピーされていないかを見分ける

/// Claudeの答えが出ている途中で上のコピーのボタンを押すと、データの途中までしかコピーされない。
/// 最初の { から数えて、括弧が閉じきっていなければ「途中まで」とみなし、分かりやすい案内を出す。
enum PasteCheck {
    static let cutMessage = "答えが途中までしかコピーされていません。Claudeの答えが最後まで出終わってから(データの終わりの「```」が出てから)、答えの一番下にあるコピーのボタンを押して、もう一度「ペースト」を押してください。"

    static func isCut(_ text: String) -> Bool {
        guard let start = text.firstIndex(of: "{") else { return false }
        var depth = 0
        var inString = false
        var escaped = false
        for ch in text[start...] {
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            switch ch {
            case "\"": inString = true
            case "{", "[": depth += 1
            case "}", "]":
                depth -= 1
                if depth == 0 { return false }   // 最初のデータが閉じた = 最後まである
            default: break
            }
        }
        return true
    }
}

// MARK: - v5.0.99 共有の画面(Claudeへ送る)を、いちばん上の画面から直接開く
/// 開いている画面(シート)の上に、さらに SwiftUI のシートで共有の画面を重ねると、
/// 1回目に別の画面がはさまって出ることがあったため、UIKit で直接出す。
enum SharePresenter {
    @MainActor
    static func present(_ items: [Any], onFinish: @escaping (Bool) -> Void) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController else {
            onFinish(false)
            return
        }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in onFinish(completed) }
        }
        // iPad では吹き出しの出る場所が要る
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }
}
