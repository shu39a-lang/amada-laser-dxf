import SwiftUI

/// 認識した形のプレビュー
/// 白 = 外形、赤 = 穴・切り抜き、水色 = 曲げ線(切らない)
struct PartPreview: View {
    let built: BuiltPart
    var showLabels: Bool = true
    var showPositions: Bool = false
    var lineScale: CGFloat = 1

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = showLabels ? 30 : 4
            let w = max(built.width, 1), h = max(built.height, 1)
            let s = min((size.width - pad * 2) / w, (size.height - pad * 2) / h)
            let ox = (size.width - w * s) / 2, oy = (size.height + h * s) / 2
            func pt(_ p: P2) -> CGPoint { CGPoint(x: ox + p.x * s, y: oy - p.y * s) }
            func path(_ segs: [Seg]) -> Path { PartPreview.segPath(segs, s: s, pt: pt) }
            ctx.stroke(path(built.bendLines), with: .color(.cyan), style: StrokeStyle(lineWidth: 1 * lineScale, dash: [5, 4]))
            ctx.stroke(path(built.outline), with: .color(.white), lineWidth: 1.6 * lineScale)
            ctx.stroke(path(built.holes), with: .color(.red), lineWidth: 1.3 * lineScale)
            // v3.0: 推定した所はオレンジ(穴はオレンジで重ね描き、頂点は丸で囲む)
            if !built.checkHoles.isEmpty {
                ctx.stroke(path(built.checkHoles), with: .color(.orange), lineWidth: 2 * lineScale)
            }
            for m in built.checkMarks {
                let c = pt(m.pos)
                let r: CGFloat = 7 * max(1, lineScale * 0.8)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .color(.orange), lineWidth: 1.8)
            }

            if showLabels {
                // 全体寸法
                let yb = oy + 14
                var dim = Path()
                dim.move(to: CGPoint(x: ox, y: yb)); dim.addLine(to: CGPoint(x: ox + w * s, y: yb))
                let xl = ox - 14
                dim.move(to: CGPoint(x: xl, y: oy)); dim.addLine(to: CGPoint(x: xl, y: oy - h * s))
                ctx.stroke(dim, with: .color(.yellow.opacity(0.7)), lineWidth: 0.8)
                ctx.draw(Text(Fmt.num(built.width)).font(.caption.bold()).foregroundStyle(.yellow),
                         at: CGPoint(x: ox + w * s / 2, y: yb + 9))
                var c2 = ctx
                c2.translateBy(x: xl - 9, y: oy - h * s / 2)
                c2.rotate(by: .degrees(-90))
                c2.draw(Text(Fmt.num(built.height)).font(.caption.bold()).foregroundStyle(.yellow), at: .zero)
                // 穴の径・位置
                for l in built.holeLabels {
                    let p = pt(l.pos)
                    ctx.draw(Text(l.text).font(.system(size: 9 * max(1, lineScale * 0.8)))
                                .foregroundStyle(l.check == nil ? Color.red : Color.orange),
                             at: CGPoint(x: p.x, y: p.y - 10))
                    if showPositions {
                        ctx.draw(Text(l.position).font(.system(size: 8 * max(1, lineScale * 0.8))).foregroundStyle(.orange),
                                 at: CGPoint(x: p.x, y: p.y + 10))
                    }
                }
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

extension PartPreview {
    /// 線分 → 画面のパス(プレビューと見比べ画面で共通)
    static func segPath(_ segs: [Seg], s: CGFloat, pt: (P2) -> CGPoint) -> Path {
        var path = Path()
        for seg in segs {
            switch seg {
            case .line(let a, let b):
                path.move(to: pt(a)); path.addLine(to: pt(b))
            case .arc(let c, let r, let s0, let e0):
                // 画面はY下向きなので角度の符号を反転
                var sub = Path()
                sub.addArc(center: pt(c), radius: r * s,
                           startAngle: .degrees(-s0), endAngle: .degrees(-e0), clockwise: true)
                path.addPath(sub)
            case .circle(let c, let r):
                let cc = pt(c)
                path.addEllipse(in: CGRect(x: cc.x - r * s, y: cc.y - r * s, width: r * 2 * s, height: r * 2 * s))
            }
        }
        return path
    }

    static func segPath(_ segs: [Seg], _ m: PaneMap) -> Path {
        segPath(segs, s: m.s, pt: m.pt)
    }
}

struct PreviewLegend: View {
    /// v3.0: 推定した所があるときは「要確認」も出す
    var showCheck: Bool = false
    var body: some View {
        HStack(spacing: 12) {
            legend(.white, "外形")
            legend(.red, "穴・切り抜き")
            legend(.cyan, "曲げ線(切らない)")
            if showCheck { legend(.orange, "要確認") }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Rectangle().fill(c).frame(width: 14, height: 3); Text(t) }
    }
}

/// 拡大表示(ピンチで拡大、ドラッグで移動)
struct FullPreviewView: View {
    let title: String
    let built: BuiltPart
    /// v2.9: 元の図面の写真を読み込む(渡されたときだけ「図面と見比べる」ボタンを出す)
    var loadImages: (() -> [UIImage])? = nil
    /// v3.1: 手で合わせた写真の位置(部品ごとに保存)
    var savedAlign: [Double]? = nil
    var onSaveAlign: (([Double]?) -> Void)? = nil
    /// v5.0.73: 図面の尺度の分母(見比べで図の大きさを探す範囲を絞る)
    var drawingScale: Double? = nil
    /// v5.0.76: AIが答えた図の場所
    var viewHint: [Double]? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showCompare = false
    @State private var showPositions = true
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                PartPreview(built: built, showLabels: true, showPositions: showPositions)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { v in scale = max(1, min(8, lastScale * v.magnification)) }
                            .onEnded { _ in lastScale = scale }
                            .simultaneously(with: DragGesture()
                                .onChanged { v in
                                    offset = CGSize(width: lastOffset.width + v.translation.width,
                                                    height: lastOffset.height + v.translation.height)
                                }
                                .onEnded { _ in lastOffset = offset })
                    )
                    .clipped()
                PreviewLegend(showCheck: !built.checkMarks.isEmpty)
                Toggle("穴の位置(X, Y)を表示", isOn: $showPositions).padding(.horizontal)
                Text("展開寸法 \(Fmt.num(built.width)) × \(Fmt.num(built.height)) mm ・ 穴 \(built.holeLabels.count)個 ・ 原点は左下")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("拡大を戻す") { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero }
                    .font(.footnote)
                if loadImages != nil {
                    Button {
                        showCompare = true
                    } label: {
                        Label("図面と見比べる", systemImage: "rectangle.split.2x1")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.smRaisedProminent)
                    .foregroundStyle(Theme.red)
                    .padding(.horizontal)
                }
            }
            .padding(.vertical)
            .navigationDestination(isPresented: $showCompare) {
                CompareView(title: title, built: built, loadImages: loadImages ?? { [] },
                            savedAlign: savedAlign, onSaveAlign: onSaveAlign, drawingScale: drawingScale,
                            viewHint: viewHint)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if loadImages != nil {
                    // v2.9: 画面の上にも「見比べる」(下のボタンが画面外に隠れる機種でも押せるように)
                    ToolbarItem(placement: .topBarLeading) { Button("見比べる") { showCompare = true } }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } }
            }
        }
    }
}

/// v2.9: 部品カードから直接開く見比べ画面(閉じるボタン付き)
struct CompareSheet: View {
    let title: String
    let built: BuiltPart
    let loadImages: () -> [UIImage]
    var savedAlign: [Double]? = nil
    var onSaveAlign: (([Double]?) -> Void)? = nil
    /// v5.0.2: 確認済みか と「確認しました」を押したときの処理(nil なら確認のボタンを出さない)
    var confirmed: Bool = false
    var onConfirm: (() -> Void)? = nil
    /// v5.0.73: 図面の尺度の分母
    var drawingScale: Double? = nil
    /// v5.0.76: AIが答えた図の場所
    var viewHint: [Double]? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CompareView(title: title, built: built, loadImages: loadImages,
                        savedAlign: savedAlign, onSaveAlign: onSaveAlign, drawingScale: drawingScale,
                        viewHint: viewHint)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    if let onConfirm {
                        VStack(spacing: 6) {
                            Button {
                                onConfirm()
                                dismiss()
                            } label: {
                                Label(confirmed ? "確認済み(もう一度押しても同じです)" : "図面と合っている ― 確認しました",
                                      systemImage: "checkmark.seal.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.smRaisedProminent)
                            .tint(.green)
                            Text("違う所があれば「閉じる」で戻り、「確認・変更」で直してから、もう一度見比べてください。")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                    }
                }
        }
    }
}

// MARK: - v2.9 図面の写真と見比べる / v3.1 手で合わせる

/// 部品の座標(mm)→ 画面の座標
struct PaneMap {
    let s: CGFloat
    let ox: CGFloat
    let oy: CGFloat

    init(size: CGSize, w: Double, h: Double, pad: CGFloat) {
        let ww = max(w, 1), hh = max(h, 1)
        s = max(0.0001, min((size.width - pad * 2) / ww, (size.height - pad * 2) / hh))
        ox = (size.width - ww * s) / 2
        oy = (size.height + hh * s) / 2
    }

    /// v5.0.16: 決めた範囲(mm)を枠に収める(図面全体を見るとき)
    init(size: CGSize, rect r: CGRect, pad: CGFloat) {
        let ww = max(r.width, 1), hh = max(r.height, 1)
        s = max(0.0001, min((size.width - pad * 2) / ww, (size.height - pad * 2) / hh))
        ox = (size.width - ww * s) / 2 - r.minX * s
        oy = (size.height + hh * s) / 2 + r.minY * s
    }

    func pt(_ p: P2) -> CGPoint { CGPoint(x: ox + p.x * s, y: oy - p.y * s) }
}

/// 写真(ピクセル・Y下向き)と部品の座標(mm・Y上向き)の位置合わせ。
///  複素数で 写真の点 w = a·z + b(z = x − i·y)
///  自動: AIが答えた「写真の中の穴の位置」から最小二乗で求める
///  手動(v3.1): 作業者が写真の上で A・B の2点をタップして求める
struct PhotoAlignment {
    let image: UIImage
    let photoNo: Int
    let ar: Double, ai: Double, br: Double, bi: Double
    /// 穴ごとの「写真の位置」と「データの位置」のずれ(mm)。キー = holeLabels の番号
    var residual: [Int: Double] = [:]
    /// 合わせに使った穴の数(手動は0)
    var used: Int = 0
    /// v4.0: 別の図(側面図・平面図など)に描かれていた穴と、その図のずれ(写真のピクセル)。
    ///  第三角法では同じ縮尺・同じ向きで並ぶので、図ごとの平行移動だけで合わせ直して比べる
    var otherView: [Int: CGPoint] = [:]
    var manual: Bool = false
    /// v5.0.16: 図が裏側から描かれている(データと左右または上下が逆)とき。
    ///  写真の点 w = a·z + b の z を x + i·y にする(ふだんは x − i·y)
    var flip: Bool = false

    /// 写真のピクセル → mm
    func toMM(_ w: CGPoint) -> P2 {
        let dx = Double(w.x) - br, dy = Double(w.y) - bi
        let den = ar * ar + ai * ai
        let zr = (dx * ar + dy * ai) / den
        let zi = (dy * ar - dx * ai) / den
        return P2(x: zr, y: flip ? zi : -zi)
    }

    /// 写真を画面に描くための変換(写真のピクセル → 画面)
    func screenTransform(_ m: PaneMap) -> CGAffineTransform {
        let den = ar * ar + ai * ai
        let cr = Double(m.s) * ar / den, ci = -Double(m.s) * ai / den
        // v5.0.16: 裏から描かれた図(flip)は上下を返す
        let sg: Double = flip ? -1 : 1
        let tr = Double(m.ox) - (cr * br - ci * bi)
        let ti = Double(m.oy) - sg * (cr * bi + ci * br)
        return CGAffineTransform(a: cr, b: sg * ci, c: -ci, d: sg * cr, tx: tr, ty: ti)
    }

    func photoPixel(_ l: HoleLabel) -> CGPoint? {
        guard !manual, l.photoNo == photoNo, let p = l.photo else { return nil }
        return CGPoint(x: p.x * Double(image.size.width), y: p.y * Double(image.size.height))
    }

    /// v4.0: 重ねて描く位置(別の図の穴は、その図のずれを戻してデータの近くに出す)
    func photoPixel(_ l: HoleLabel, index i: Int) -> CGPoint? {
        guard let p = photoPixel(l) else { return nil }
        guard let o = otherView[i] else { return p }
        return CGPoint(x: p.x - o.x, y: p.y - o.y)
    }

    /// 保存用: [写真番号, ar, ai, br, bi, 写真の幅(ピクセル), 裏返し(v5.0.16)]
    var saved: [Double] { [Double(photoNo), ar, ai, br, bi, Double(image.size.width), flip ? 1 : 0] }

    static func fromSaved(_ v: [Double]?, images: [UIImage]) -> PhotoAlignment? {
        guard let v, v.count == 6 || v.count == 7, v[5] > 0 else { return nil }
        let no = Int(v[0])
        guard no >= 1, no <= images.count else { return nil }
        let img = images[no - 1]
        let f = Double(img.size.width) / v[5]
        guard hypot(v[1], v[2]) > 1e-9 else { return nil }
        return PhotoAlignment(image: img, photoNo: no, ar: v[1] * f, ai: v[2] * f, br: v[3] * f, bi: v[4] * f, manual: true,
                              flip: v.count == 7 && v[6] > 0.5)
    }

    /// 点の組(z = mm を x − i·y にしたもの、w = 写真のピクセル)から a, b を求める
    static func solve(_ z: [(Double, Double)], _ w: [(Double, Double)]) -> (Double, Double, Double, Double)? {
        guard z.count >= 2, z.count == w.count else { return nil }
        let n = Double(z.count)
        let mzr = z.map { $0.0 }.reduce(0, +) / n, mzi = z.map { $0.1 }.reduce(0, +) / n
        let mwr = w.map { $0.0 }.reduce(0, +) / n, mwi = w.map { $0.1 }.reduce(0, +) / n
        var sr = 0.0, si = 0.0, sz = 0.0
        for k in 0..<z.count {
            let zr = z[k].0 - mzr, zi = z[k].1 - mzi
            let wr = w[k].0 - mwr, wi = w[k].1 - mwi
            sr += wr * zr + wi * zi
            si += wi * zr - wr * zi
            sz += zr * zr + zi * zi
        }
        guard sz > 1 else { return nil }
        let ar = sr / sz, ai = si / sz
        guard hypot(ar, ai) > 1e-6 else { return nil }
        let br = mwr - (ar * mzr - ai * mzi)
        let bi = mwi - (ar * mzi + ai * mzr)
        return (ar, ai, br, bi)
    }

    /// 手動: データの2点と、写真上でタップした2点から
    static func manual(image: UIImage, photoNo: Int, data: [P2], photo: [CGPoint]) -> PhotoAlignment? {
        guard data.count == 2, photo.count == 2 else { return nil }
        guard let r = solve(data.map { ($0.x, -$0.y) }, photo.map { (Double($0.x), Double($0.y)) }) else { return nil }
        return PhotoAlignment(image: image, photoNo: photoNo, ar: r.0, ai: r.1, br: r.2, bi: r.3, manual: true)
    }

    /// 自動: 穴の位置から
    static func make(built: BuiltPart, images: [UIImage]) -> PhotoAlignment? {
        var count: [Int: Int] = [:]
        for l in built.holeLabels {
            if let n = l.photoNo, n >= 1, n <= images.count, l.photo != nil { count[n, default: 0] += 1 }
        }
        guard let no = count.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }).first?.key
        else { return nil }
        let img = images[no - 1]
        var idx: [Int] = []
        var z: [(Double, Double)] = []
        var w: [(Double, Double)] = []
        for (i, l) in built.holeLabels.enumerated() where l.photoNo == no {
            guard let p = l.photo else { continue }
            idx.append(i)
            z.append((l.pos.x, -l.pos.y))
            w.append((p.x * Double(img.size.width), p.y * Double(img.size.height)))
        }
        guard let r = robustSolve(z, w, partSize: max(built.width, built.height)) else { return nil }
        let (ar, ai, br, bi) = r.fit
        let k = hypot(ar, ai)
        var res: [Int: Double] = [:]
        for j in 0..<z.count {
            let pr = ar * z[j].0 - ai * z[j].1 + br
            let pi = ar * z[j].1 + ai * z[j].0 + bi
            res[idx[j]] = hypot(pr - w[j].0, pi - w[j].1) / k
        }
        // v4.0: 合わなかった穴を、図(ビュー)ごとのまとまりに分けて比べ直す。
        //  例: 正面図の穴で合わせたあと、フランジのM3が側面図に描かれていて全部「ずれ約170mm」と出ていた。
        //  第三角法の図は同じ縮尺・同じ向きなので、同じ図の穴は「ずれの向きと大きさ」がほぼそろう
        let size = max(built.width, built.height)
        let limit = max(5, size * 0.02)
        let groupTol = max(20, size * 0.15)
        var other: [Int: CGPoint] = [:]
        var rest = (0..<z.count).filter { (res[idx[$0]] ?? 0) > limit }
        func offset(_ j: Int) -> (Double, Double) {
            let pr = ar * z[j].0 - ai * z[j].1 + br
            let pi = ar * z[j].1 + ai * z[j].0 + bi
            return (w[j].0 - pr, w[j].1 - pi)
        }
        while rest.count >= 2 {
            var bestGroup: [Int] = []
            for j in rest {
                let oj = offset(j)
                let g = rest.filter { hypot(offset($0).0 - oj.0, offset($0).1 - oj.1) / k <= groupTol }
                if g.count > bestGroup.count { bestGroup = g }
            }
            guard bestGroup.count >= 2 else { break }
            let ox = bestGroup.map { offset($0).0 }.reduce(0, +) / Double(bestGroup.count)
            let oy = bestGroup.map { offset($0).1 }.reduce(0, +) / Double(bestGroup.count)
            for j in bestGroup {
                let o = offset(j)
                res[idx[j]] = hypot(o.0 - ox, o.1 - oy) / k
                other[idx[j]] = CGPoint(x: ox, y: oy)
            }
            rest.removeAll { bestGroup.contains($0) }
        }
        return PhotoAlignment(image: img, photoNo: no, ar: ar, ai: ai, br: br, bi: bi,
                              residual: res, used: r.inliers, otherView: other, manual: false)
    }

    /// v4.0: 外れた穴に引っぱられない合わせ方。
    ///  v3.9までは全部の穴で最小二乗をしていたため、フランジの穴(側面図など別のビューに描かれた穴)が
    ///  混ざると全体が数十mmずれ、正しい穴まで「ずれ約60〜70mm」と出ていた(例: 取り出し口フタ L-5012-00004-002)。
    ///  2つの穴の組をすべて試し、ずれが許容内に収まる穴がいちばん多い合わせ方を選んで、その穴だけで合わせ直す
    static func robustSolve(_ z: [(Double, Double)], _ w: [(Double, Double)],
                            partSize: Double) -> (fit: (Double, Double, Double, Double), inliers: Int)? {
        let n = z.count
        guard n >= 2, n == w.count else { return nil }
        if n == 2 {
            guard let f = solve(z, w) else { return nil }
            return (fit: f, inliers: 2)
        }
        let tol = max(3.0, partSize * 0.02)   // mm
        func residuals(_ f: (Double, Double, Double, Double)) -> [Double] {
            let k = hypot(f.0, f.1)
            return (0..<n).map { j in
                let pr = f.0 * z[j].0 - f.1 * z[j].1 + f.2
                let pi = f.0 * z[j].1 + f.1 * z[j].0 + f.3
                return hypot(pr - w[j].0, pi - w[j].1) / k
            }
        }
        var best: [Int] = []
        var bestErr = Double.infinity
        for i in 0..<n {
            for j in (i + 1)..<n {
                // 近すぎる2点は縮尺・傾きが不安定なので使わない
                guard hypot(z[i].0 - z[j].0, z[i].1 - z[j].1) > tol * 2,
                      let f = solve([z[i], z[j]], [w[i], w[j]]) else { continue }
                let r = residuals(f)
                let ins = (0..<n).filter { r[$0] <= tol }
                let err = ins.map { r[$0] }.reduce(0, +)
                if ins.count > best.count || (ins.count == best.count && err < bestErr) {
                    best = ins; bestErr = err
                }
            }
        }
        // 3か所以上が合う合わせ方が無ければ、今までどおり全部の穴で合わせる
        guard best.count >= 3, let f = solve(best.map { z[$0] }, best.map { w[$0] }) else {
            guard let all = solve(z, w) else { return nil }
            return (fit: all, inliers: n)
        }
        return (fit: f, inliers: best.count)
    }
}

enum CompareColors {
    static let list: [Color] = [.yellow, .green, .cyan, .orange, .pink, .mint, .purple, .teal, .indigo, .brown]
    static func color(_ i: Int) -> Color { list[i % list.count] }
}

/// 位置合わせ前の写真の表示範囲(枠に収める+タップした所を中心に拡大)
struct PhotoFit {
    let rect: CGRect
    let k: CGFloat

    init(size: CGSize, image: UIImage, focus: CGPoint?, zoom: CGFloat) {
        let base = min(size.width / image.size.width, size.height / image.size.height)
        if let f = focus {
            k = base * zoom
            rect = CGRect(x: size.width / 2 - f.x * k, y: size.height / 2 - f.y * k,
                          width: image.size.width * k, height: image.size.height * k)
        } else {
            k = base
            rect = CGRect(x: (size.width - image.size.width * k) / 2, y: (size.height - image.size.height * k) / 2,
                          width: image.size.width * k, height: image.size.height * k)
        }
    }

    func toPixel(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - rect.minX) / k, y: (p.y - rect.minY) / k) }
    func toScreen(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * k, y: rect.minY + p.y * k) }
}

/// 見比べ画面の1枚(写真 / データ / 重ね)
struct ComparePane: View {
    enum Kind { case photo, data, overlay }
    let kind: Kind
    let built: BuiltPart
    let image: UIImage?
    let align: PhotoAlignment?
    let selected: Int?
    var photoOpacity: Double = 1
    // v3.1 手で合わせる
    var focus: CGPoint? = nil
    var focusZoom: CGFloat = 1
    var pickPoints: [P2] = []
    var activePick: Int? = nil
    var tapped: [CGPoint] = []
    var onTapPhoto: ((CGPoint) -> Void)? = nil
    /// v3.2: 指でなぞって四角で囲んだ範囲(写真のピクセル)
    var onDragBox: ((CGRect) -> Void)? = nil
    @State private var dragStart: CGPoint?
    @State private var dragNow: CGPoint?
    /// v3.4: 合わせる間の写真の拡大・移動(2本指で拡大、1本指で移動)。boxMode のときは1本指で四角を描く
    var boxMode: Bool = false
    var onViewChange: ((CGPoint, CGFloat) -> Void)? = nil
    /// v5.0.16: 写真の上に穴の四角を出すか(面ごとに合わせる見比べ画面では出さない)
    var showPhotoBoxes: Bool = true
    /// v5.0.16: データの上で色を付ける面(面の形の画像・その範囲(mm)・色)
    var highlight: (image: CGImage, rect: CGRect, color: Color)? = nil
    /// v5.0.16: 表示する範囲(mm)。nil ならデータの大きさに合わせる
    var viewRect: CGRect? = nil
    /// v5.0.18: 図面の黒い線を濃くした画像(写真と同じ範囲に重ねる)と、図面と重ならないデータの点(赤で出す)
    var emphasis: CGImage? = nil
    var badPoints: [P2] = []
    /// v5.0.53: 画面全体を左右に返して描く(裏から描かれた図に合わせたとき、写真の文字を読める向きにする)
    var mirrorScreen: Bool = false
    @State private var panStart: CGPoint?
    @State private var zoomStart: CGFloat?

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx0, size in
                // v5.0.53: 裏から描かれた図に合わせたときは、写真ではなくデータが左右逆に見えるように、画面全体を返す。
                //  文字(穴の番号など)だけは返さずに描く(label)
                var ctx = ctx0
                if mirrorScreen {
                    ctx.translateBy(x: size.width, y: 0)
                    ctx.scaleBy(x: -1, y: 1)
                }
                func label(_ t: Text, at p: CGPoint, anchor: UnitPoint = .center) {
                    if mirrorScreen {
                        ctx0.draw(t, at: CGPoint(x: size.width - p.x, y: p.y),
                                  anchor: UnitPoint(x: 1 - anchor.x, y: anchor.y))
                    } else {
                        ctx.draw(t, at: p, anchor: anchor)
                    }
                }
                let m = viewRect.map { PaneMap(size: size, rect: $0, pad: 16) }
                    ?? PaneMap(size: size, w: built.width, h: built.height, pad: 16)

                // 写真
                if kind != .data, let img = image {
                    var g = ctx
                    if kind == .overlay { g.opacity = photoOpacity }
                    if let al = align {
                        g.concatenate(al.screenTransform(m))
                        g.draw(Image(uiImage: img), in: CGRect(origin: .zero, size: img.size))
                        // v5.0.18: データの形のまわりの図面の線だけを濃い黒で
                        if let em = emphasis {
                            var g2 = g
                            g2.opacity = 1
                            g2.draw(Image(decorative: em, scale: 1), in: CGRect(origin: .zero, size: img.size))
                        }
                    } else {
                        let fit = PhotoFit(size: size, image: img, focus: focus, zoom: focusZoom)
                        g.draw(Image(uiImage: img), in: fit.rect)
                        // なぞっている四角
                        if let a = dragStart, let b = dragNow {
                            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                            ctx.fill(Path(r), with: .color(.orange.opacity(0.15)))
                            ctx.stroke(Path(r), with: .color(.orange), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        }
                        // タップした点(A, B)
                        for (i, p) in tapped.enumerated() {
                            let c = fit.toScreen(p)
                            var cross = Path()
                            cross.move(to: CGPoint(x: c.x - 12, y: c.y)); cross.addLine(to: CGPoint(x: c.x + 12, y: c.y))
                            cross.move(to: CGPoint(x: c.x, y: c.y - 12)); cross.addLine(to: CGPoint(x: c.x, y: c.y + 12))
                            ctx.stroke(cross, with: .color(.orange), lineWidth: 2)
                            label(Text(i == 0 ? "A" : "B").font(.caption.bold()).foregroundStyle(.orange),
                                  at: CGPoint(x: c.x + 14, y: c.y - 12))
                        }
                    }
                }

                // データ
                if kind != .photo {
                    // v5.0.16: 今合わせている面に色を付ける
                    if let hl = highlight {
                        let tl = m.pt(P2(x: Double(hl.rect.minX), y: Double(hl.rect.maxY)))
                        let r = CGRect(x: tl.x, y: tl.y, width: hl.rect.width * m.s, height: hl.rect.height * m.s)
                        var g = ctx
                        g.opacity = 0.32
                        g.addFilter(.colorMultiply(hl.color))
                        g.draw(Image(decorative: hl.image, scale: 1), in: r)
                    }
                    ctx.stroke(PartPreview.segPath(built.bendLines, m), with: .color(.cyan),
                               style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    if let hl = highlight {
                        // v5.0.53: 今見ている面の線だけ太く、ほかの面の線は薄く(関係ない図の上に乗った線が気にならないように)
                        ctx.stroke(PartPreview.segPath(built.outline, m), with: .color(.white.opacity(0.3)), lineWidth: 1.2)
                        ctx.stroke(PartPreview.segPath(built.holes, m), with: .color(.red.opacity(0.35)), lineWidth: 1.1)
                        let tl = m.pt(P2(x: Double(hl.rect.minX), y: Double(hl.rect.maxY)))
                        let r = CGRect(x: tl.x, y: tl.y, width: hl.rect.width * m.s, height: hl.rect.height * m.s)
                        var g = ctx
                        g.clipToLayer { c in c.draw(Image(decorative: hl.image, scale: 1), in: r) }
                        g.stroke(PartPreview.segPath(built.outline, m), with: .color(.white), lineWidth: 3)
                        g.stroke(PartPreview.segPath(built.holes, m), with: .color(.red), lineWidth: 2)
                    } else {
                        ctx.stroke(PartPreview.segPath(built.outline, m), with: .color(.white), lineWidth: 1.6)
                        ctx.stroke(PartPreview.segPath(built.holes, m), with: .color(.red), lineWidth: 1.3)
                    }
                    // v5.0.18: 図面の線と重ならない所を赤く光らせる
                    if !badPoints.isEmpty {
                        var bad = Path()
                        for p in badPoints {
                            let c = m.pt(p)
                            bad.addEllipse(in: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6))
                        }
                        ctx.fill(bad, with: .color(Color.red.opacity(0.85)))
                    }
                    // 合わせる点 A・B
                    for (i, p) in pickPoints.enumerated() {
                        let c = m.pt(p)
                        let r: CGFloat = activePick == i ? 11 : 8
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                   with: .color(.orange), lineWidth: activePick == i ? 3 : 1.5)
                        label(Text(i == 0 ? "A" : "B").font(.caption.bold()).foregroundStyle(.orange),
                              at: CGPoint(x: c.x, y: c.y - r - 9))
                    }
                }

                // 穴を囲む四角(写真とデータで同じ色・同じ番号)
                for (i, l) in built.holeLabels.enumerated() {
                    let color = CompareColors.color(i)
                    let lw: CGFloat = selected == i ? 3.2 : 1.4
                    let bw = l.boxW * m.s + 10, bh = l.boxH * m.s + 10
                    if kind != .photo {
                        let c = m.pt(l.pos)
                        let r = CGRect(x: c.x - bw / 2, y: c.y - bh / 2, width: bw, height: bh)
                        ctx.stroke(Path(r), with: .color(color), lineWidth: lw)
                        label(Text("\(i + 1)").font(.caption2.bold()).foregroundStyle(color),
                              at: CGPoint(x: r.minX + 1, y: r.minY - 7), anchor: .leading)
                    }
                    if kind != .data, showPhotoBoxes, let al = align {
                        // 自動合わせは写真上の位置、手動合わせはデータと同じ位置に四角を出す
                        let c: CGPoint
                        if let px = al.photoPixel(l, index: i) { c = m.pt(al.toMM(px)) } else if al.manual { c = m.pt(l.pos) } else { continue }
                        let r = CGRect(x: c.x - bw / 2, y: c.y - bh / 2, width: bw, height: bh)
                        let style = kind == .overlay ? StrokeStyle(lineWidth: lw, dash: [4, 3]) : StrokeStyle(lineWidth: lw)
                        ctx.stroke(Path(r), with: .color(color), style: style)
                        if kind == .photo {
                            label(Text("\(i + 1)").font(.caption2.bold()).foregroundStyle(color),
                                  at: CGPoint(x: r.minX + 1, y: r.minY - 7), anchor: .leading)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        guard let img = image else { return }
                        if boxMode && onDragBox != nil {
                            dragStart = v.startLocation
                            dragNow = v.location
                        } else if let cb = onViewChange {
                            // 1本指で写真を動かす
                            let fit = PhotoFit(size: geo.size, image: img, focus: focus, zoom: focusZoom)
                            let center = focus ?? CGPoint(x: img.size.width / 2, y: img.size.height / 2)
                            if panStart == nil { panStart = center }
                            let p0 = panStart ?? center
                            let nx = min(max(p0.x - v.translation.width / fit.k, 0), img.size.width)
                            let ny = min(max(p0.y - v.translation.height / fit.k, 0), img.size.height)
                            cb(CGPoint(x: nx, y: ny), focusZoom)
                        }
                    }
                    .onEnded { v in
                        panStart = nil
                        defer { dragStart = nil; dragNow = nil }
                        guard boxMode, let cb = onDragBox, let img = image else { return }
                        let fit = PhotoFit(size: geo.size, image: img, focus: focus, zoom: focusZoom)
                        let a = fit.toPixel(v.startLocation), b = fit.toPixel(v.location)
                        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                        if r.width > 8 || r.height > 8 { cb(r) }
                    },
                including: (kind == .photo && align == nil && (onDragBox != nil || onViewChange != nil)) ? .all : .none
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { v in
                        guard let cb = onViewChange, let img = image else { return }
                        if zoomStart == nil { zoomStart = focusZoom }
                        let z = min(max((zoomStart ?? 1) * v.magnification, 1), 25)
                        cb(focus ?? CGPoint(x: img.size.width / 2, y: img.size.height / 2), z)
                    }
                    .onEnded { _ in zoomStart = nil },
                including: (kind == .photo && align == nil && onViewChange != nil) ? .all : .none
            )
            .onTapGesture { loc in
                guard let cb = onTapPhoto, kind == .photo, align == nil, let img = image else { return }
                let fit = PhotoFit(size: geo.size, image: img, focus: focus, zoom: focusZoom)
                let px = fit.toPixel(loc)
                guard px.x >= 0, px.y >= 0, px.x <= img.size.width, px.y <= img.size.height else { return }
                cb(px)
            }
        }
        .background(kind == .data ? Color.black : Color(white: 0.12))
    }
}

/// 図面の写真と出したデータを、同じ縮尺・同じ向きで重ねて(または左右に並べて)見比べる
///  v5.0.16: 手で合わせる操作(四角で囲む・A・Bの2点・AIで探す)と、下の穴の一覧を外した。
///   曲げ線で区切った面ごとに、図面の写真の中からその面が描かれた図を自動で探し、
///   向き(0・90・180・270°・裏返し)と大きさをそろえて重ねる。AIは使わず端末の中だけで行う(無料)
struct CompareView: View {
    let title: String
    let built: BuiltPart
    let loadImages: () -> [UIImage]
    var savedAlign: [Double]? = nil
    var onSaveAlign: (([Double]?) -> Void)? = nil
    /// v5.0.73: 図面の尺度の分母(1:8 → 8)。nil = 分からない
    var drawingScale: Double? = nil
    /// v5.0.76: AIが答えた、この部品の一番大きい面が描かれた図の場所 [写真番号(1から), x(0〜1), y(0〜1)]
    var viewHint: [Double]? = nil

    @State private var images: [UIImage] = []
    @State private var loaded = false
    @State private var split: FaceSplit?
    @State private var matches: [FaceMatch] = []
    @State private var working = false
    @State private var faceIndex = 0
    @State private var overlay = true
    @State private var photoOpacity = 0.55
    /// 「図をタップして選び直す」の最中
    @State private var picking = false
    @State private var photoIndex = 0
    @State private var pickNote: String?
    /// v5.0.16: 重ねたまま図面全体を見る
    @State private var wholeView = false
    /// v5.0.18: 面ごとの判定(OK・要確認・ずれあり)と、濃くした線
    @State private var checks: [Int: FaceCheck] = [:]
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    /// v5.0.62: 自動で合わせられない部品は、図面全体と出したデータを上下に並べるだけにする
    @State private var simpleMode = false
    /// 作業者が自分で切り替えたら、自動では切り替えない
    @State private var userChoseMode = false

    private var faces: [DataFace] { split?.faces ?? [] }

    private var current: FaceMatch? {
        matches.indices.contains(faceIndex) ? matches[faceIndex] : nil
    }

    private var align: PhotoAlignment? { picking || simpleMode ? nil : current?.align }

    private var shownImage: UIImage? {
        if let al = align { return al.image }
        return images.indices.contains(photoIndex) ? images[photoIndex] : images.first
    }

    private var faceName: String {
        faces.count > 1 && faces.indices.contains(faceIndex) ? faces[faceIndex].name : "この部品"
    }

    private var highlight: (image: CGImage, rect: CGRect, color: Color)? {
        guard !simpleMode, faces.count > 1, let sp = split, faces.indices.contains(faceIndex),
              let t = faces[faceIndex].tint else { return nil }
        return (image: t, rect: sp.maskRect, color: levelColor(current?.level))
    }

    /// 図面全体を見るときの範囲(mm): 写真の四すみとデータを含む範囲
    private var viewRect: CGRect? {
        guard wholeView, let al = align else { return nil }
        let w = Double(al.image.size.width), h = Double(al.image.size.height)
        var xs = [0.0, built.width], ys = [0.0, built.height]
        for c in [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h)] {
            let p = al.toMM(c)
            xs.append(p.x); ys.append(p.y)
        }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private var canPick: Bool {
        split != nil && faces.indices.contains(faceIndex) && !faces[faceIndex].small && !images.isEmpty
    }

    var body: some View {
        VStack(spacing: 8) {
            if faces.count > 1 && loaded && !working && !simpleMode { faceChips }

            if align != nil {
                Picker("表示", selection: $overlay) {
                    Text("重ねる").tag(true)
                    Text("左右に並べる").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
            } else if (picking || simpleMode) && images.count > 1 {
                Picker("写真", selection: $photoIndex) {
                    ForEach(images.indices, id: \.self) { Text("写真\($0 + 1)").tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
            }

            Group {
                if !loaded || working {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(loaded ? "図面の中から、データと同じ形の図を探しています…" : "写真を準備中…")
                            .font(.caption.bold())
                        Text("AIは使いません(無料)").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if images.isEmpty {
                    Text("元の図面の写真がありません").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if picking {
                    pane(.photo).padding(.horizontal, 4)
                } else if align != nil && overlay {
                    pane(.overlay)
                } else if simpleMode {
                    // v5.0.62: 図面全体と出したデータ(全体)を上下に並べる
                    VStack(spacing: 4) {
                        Text("図面の写真(全体)").font(.caption2).foregroundStyle(.secondary)
                        pane(.photo)
                        Text("出したデータ(全体)").font(.caption2).foregroundStyle(.secondary)
                        pane(.data)
                    }
                    .padding(.horizontal, 4)
                } else {
                    HStack(spacing: 4) {
                        VStack(spacing: 2) {
                            Text("図面の写真").font(.caption2).foregroundStyle(.secondary)
                            pane(.photo)
                        }
                        VStack(spacing: 2) {
                            Text("出したデータ").font(.caption2).foregroundStyle(.secondary)
                            pane(.data)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            .frame(maxHeight: .infinity)
            .gesture(
                MagnifyGesture()
                    .onChanged { v in scale = max(1, min(8, lastScale * v.magnification)) }
                    .onEnded { _ in lastScale = scale }
                    .simultaneously(with: DragGesture(minimumDistance: 12)
                        .onChanged { v in
                            offset = CGSize(width: lastOffset.width + v.translation.width,
                                            height: lastOffset.height + v.translation.height)
                        }
                        .onEnded { _ in lastOffset = offset })
            )

            if align != nil, let ck = checks[faceIndex] {
                verdictBadge(ck, placeSure: current?.level == .good)
            }

            if align != nil && overlay {
                HStack {
                    Text("写真の濃さ").font(.caption)
                    Slider(value: $photoOpacity, in: 0.1...1)
                }
                .padding(.horizontal)
            }

            if loaded && !working && !images.isEmpty {
                guide
            }

            // v5.0.16: 重ねたまま図面全体を見る ⇔ 面に合わせて見る。指で広げたときは「拡大を戻す」
            HStack(spacing: 18) {
                if align != nil && !picking {
                    Button(wholeView ? "面に合わせて見る" : "図面全体を見る") {
                        wholeView.toggle()
                        resetZoom()
                    }
                }
                if scale != 1 || offset != .zero {
                    Button("拡大を戻す") { resetZoom() }
                }
            }
            .font(.footnote.bold())
        }
        .padding(.vertical, 8)
        .navigationTitle("見比べる")
        .navigationBarTitleDisplayMode(.inline)
        .task { await start() }
        // v5.0.76: 図を合わせ直すときは、全画面で写真を拡大し、真ん中の十字を図に合わせて「ここで合わせる」を押す
        //  (今までの「タップ」は、写真が小さいと正確に押せず、拡大した状態ではタップが効かなかった)
        .fullScreenCover(isPresented: $picking) {
            PhotoPickView(images: images, startIndex: photoIndex,
                          title: "\(faceName)が描かれている図の真ん中に、赤い十字を合わせてください",
                          note: pickNote, working: working,
                          onPick: { idx, px in
                              photoIndex = idx
                              rematch(at: px)
                          },
                          onCancel: { picking = false; pickNote = nil })
        }
    }

    // MARK: 面ごとに自動で合わせる

    @MainActor private func start() async {
        guard !loaded else { return }
        // 大きな写真は描画が重いので縮める(向きもここで正す)
        let imgs = loadImages().map { ImagePreprocessor.resized(ImagePreprocessor.normalized($0), maxEdge: 2400) }
        images = imgs
        loaded = true
        guard !imgs.isEmpty else { return }
        working = true
        let b = built
        let ds = drawingScale
        let vh = viewHint
        // v5.0.83: 見本の図面は、探さずに決まった位置で重ねる(絵をアプリが描いているので位置が正確に分かる)
        let fixed = savedAlign == SampleDrawing.exactAlign ? PhotoAlignment.fromSaved(savedAlign, images: imgs) : nil
        let result: (FaceSplit?, [FaceMatch]) = await Task.detached(priority: .userInitiated) { () -> (FaceSplit?, [FaceMatch]) in
            guard let sp = FaceMatcher.split(b) else { return (nil, []) }
            if let fixed, sp.faces.count <= 1 { return (sp, [FaceMatch(level: .good, align: fixed)]) }
            return (sp, FaceMatcher.matchAll(sp, images: imgs, drawingScale: ds, viewHint: vh))
        }.value
        split = result.0
        var ms = result.1
        // 1枚の板で形から見つからなかったときは、AIが答えた穴の位置での合わせ方(今まで通り)を使う
        if ms.count <= 1, ms.first?.align == nil, let al = PhotoAlignment.make(built: built, images: imgs) {
            ms = [FaceMatch(level: .unsure, align: al)]
        }
        matches = ms
        runChecks(Array(ms.indices))
        working = false
        decideSimpleMode()
        // 最初は自動で合った面から見せる
        if let i = ms.firstIndex(where: { $0.level == .good }) { faceIndex = i }
        if let al = current?.align, let i = images.firstIndex(of: al.image) { photoIndex = i }
    }

    /// 「図をタップして選び直す」: タップした所の近くで、この面と同じ形を探し直す(AIなし)
    private func rematch(at px: CGPoint) {
        guard let sp = split, faces.indices.contains(faceIndex), let img = shownImage, !working else { return }
        let no = (images.firstIndex(of: img) ?? photoIndex) + 1
        let fi = faceIndex
        let ds = drawingScale
        working = true
        pickNote = nil
        Task { @MainActor in
            let m = await Task.detached(priority: .userInitiated) {
                FaceMatcher.rematch(sp, face: fi, image: img, photoNo: no, tap: px, radiusFrac: 0.08, drawingScale: ds)
            }.value
            working = false
            if let m, m.align != nil {
                while matches.count < faces.count { matches.append(FaceMatch(level: .notFound, align: nil)) }
                matches[fi] = m
                checks[fi] = nil
                runChecks([fi])
                picking = false
                overlay = true
                resetZoom()
            } else {
                pickNote = "十字の近くで、この面と同じ形が見つかりませんでした。図の真ん中に十字を合わせ直してください"
            }
        }
    }

    private func resetZoom() { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero }

    /// v5.0.62: どの面も自動で合わなかった(または合う所が無い)ときは、図面全体とデータを並べるだけにする。
    ///  板が1面だけで、穴の位置で合わせられているときは今まで通り重ねる
    private func decideSimpleMode() {
        guard !userChoseMode, loaded, !images.isEmpty else { return }
        let anyGood = matches.contains { $0.level == .good }
        let anyAlign = matches.contains { $0.align != nil }
        let next = !anyAlign || (!anyGood && faces.count > 1)
        if next != simpleMode {
            simpleMode = next
            if next, let al = matches.first(where: { $0.align != nil })?.align, let i = images.firstIndex(of: al.image) { photoIndex = i }
            resetZoom()
        }
    }

    /// v5.0.18: 合わせた面ごとに、図面の線と重なっているかを測る(AIなし)
    private func runChecks(_ idx: [Int]) {
        guard let sp = split else { return }
        var jobs: [(Int, DataFace, PhotoAlignment)] = []
        for i in idx where sp.faces.indices.contains(i) && matches.indices.contains(i) {
            if let al = matches[i].align, !sp.faces[i].small { jobs.append((i, sp.faces[i], al)) }
        }
        guard !jobs.isEmpty else { return }
        Task { @MainActor in
            let res: [(Int, FaceCheck)] = await Task.detached(priority: .userInitiated) { () -> [(Int, FaceCheck)] in
                jobs.compactMap { j in FaceMatcher.check(face: j.1, align: j.2).map { (j.0, $0) } }
            }.value
            for (i, c) in res where matches.indices.contains(i) && matches[i].align?.image === c.image {
                checks[i] = c
                // v5.0.62: 文字・線の多い所に重なった面は「自動で合った」にしない
                if c.cluttered, matches[i].level == .good { matches[i].level = .unsure }
            }
            decideSimpleMode()
        }
    }

    private func verdictBadge(_ c: FaceCheck, placeSure: Bool) -> some View {
        let color: Color
        let word: String
        let note: String
        switch c.verdict {
        case _ where c.cluttered:
            // v5.0.62: 表題欄・注記・寸法の多い所に重なった
            color = .yellow; word = "要確認"
            note = "図面の文字や線が多い所(表題欄など)に重なっています。場所が違う可能性が高いです"
        case .ok where !placeSure:
            // v5.0.49: 合わせた場所に自信が無いときは、線が重なっていても OK にしない
            //  (表題欄・注記・寸法線のように線の多い所では、どこに置いても線が近くにあり 100% と出てしまう)
            color = .yellow; word = "要確認"
            note = "線は重なっていますが、合わせた場所が正しいか分かりません"
        case .ok:
            color = .green; word = "OK"
            note = "形が図面と重なっています"
        case .check:
            color = .yellow; word = "要確認"
            note = "一部が図面と重なっていません(赤い所)"
        case .off:
            color = .red; word = "ずれあり"
            note = "赤い所が図面と重なっていません"
        }
        return HStack(spacing: 10) {
            Text(word)
                .font(.headline.bold())
                .foregroundStyle(Color.black)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(Capsule().fill(color))
            VStack(alignment: .leading, spacing: 1) {
                Text("\(note)(\(Int((c.ratio * 100).rounded()))%)").font(.caption.bold()).foregroundStyle(color)
                Text("形の判定です。寸法の数字は「確認・変更」で確かめてください")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
    }

    private func levelColor(_ l: FaceMatch.Level?) -> Color {
        switch l {
        case .good: return .green
        case .unsure: return .yellow
        case .notFound: return .red
        case .small, nil: return .gray
        }
    }

    private var faceChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(faces) { f in
                    let lv: FaceMatch.Level? = matches.indices.contains(f.id) ? matches[f.id].level : nil
                    Button {
                        faceIndex = f.id
                        picking = false
                        pickNote = nil
                        if let al = matches.indices.contains(f.id) ? matches[f.id].align : nil,
                           let i = images.firstIndex(of: al.image) { photoIndex = i }
                        resetZoom()
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(levelColor(lv)).frame(width: 9, height: 9)
                            Text(f.name).font(.subheadline.bold())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(faceIndex == f.id ? Color.white.opacity(0.18) : Color.white.opacity(0.06)))
                        .overlay(Capsule().stroke(faceIndex == f.id ? levelColor(lv) : Color.clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.smPress)
                    .foregroundStyle(Color.white)
                }
            }
            .padding(.horizontal)
        }
    }

    private var statusText: String {
        let photo = images.count > 1 ? "写真\(current?.align?.photoNo ?? 1)の" : ""
        switch current?.level {
        case .good:
            return "\(faceName)を、\(photo)図面の中の同じ形の図に自動で合わせました(色の付いた所)。白い線・赤い穴と図面の線を見比べてください"
        case .unsure:
            return "\(faceName)を合わせた図に自信がありません(黄色)。違う図に重なっていたら「図をタップして選び直す」を押してください"
        case .small:
            return "\(faceName)は小さい面(ツバなど)なので、図面との重ね合わせは省いています。ほかの面で確かめてください"
        case .notFound, nil:
            if split == nil { return "データの形を読み取れなかったので、左右に並べています" }
            return "\(faceName)と同じ形の図が見つかりませんでした。「図をタップして選び直す」で、この面が描かれている図をタップしてください"
        }
    }

    @ViewBuilder
    private var guide: some View {
        VStack(spacing: 6) {
            if picking {
                Text("\(faceName)が描かれている図を、写真の中でタップしてください(無料)")
                    .font(.subheadline.bold()).foregroundStyle(.orange)
                    .multilineTextAlignment(.center).padding(.horizontal)
                if let n = pickNote {
                    Text(n).font(.caption).foregroundStyle(.red)
                        .multilineTextAlignment(.center).padding(.horizontal)
                }
                Button("やめる") { picking = false; pickNote = nil; resetZoom() }
                    .font(.caption).buttonStyle(.smRaised)
            } else if simpleMode {
                Text("この部品は、図面の中に同じ形の図が見つからない(組立品の部品など)ため、自動で重ねていません。図面全体と出したデータを上下に並べています。寸法の数字は「確認・変更」で、図面と1つずつ確かめてください")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
                    .fixedSize(horizontal: false, vertical: true)
                if matches.contains(where: { $0.align != nil }) {
                    Button {
                        userChoseMode = true
                        simpleMode = false
                        resetZoom()
                    } label: {
                        Label("自動で重ねた結果を見る(参考)", systemImage: "square.on.square")
                    }
                    .font(.caption).buttonStyle(.smRaised)
                }
            } else {
                Text(statusText).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    userChoseMode = true
                    simpleMode = true
                    picking = false
                    resetZoom()
                } label: {
                    Label("図面全体とデータを並べて見る", systemImage: "rectangle.split.1x2")
                }
                .font(.caption)
                if canPick {
                    Button {
                        if let al = current?.align, let i = images.firstIndex(of: al.image) { photoIndex = i }
                        pickNote = nil
                        picking = true
                        resetZoom()
                    } label: {
                        // v5.0.76: 自信の無い面では、これが一番の手順になるので目立たせる
                        Label("図を拡大して合わせる", systemImage: "scope")
                            .font(current?.level == .good ? .caption : .headline)
                    }
                    .buttonStyle(.smRaised)
                }
            }
        }
    }

    private func pane(_ k: ComparePane.Kind) -> some View {
        ComparePane(kind: k, built: built, image: shownImage, align: align,
                    selected: nil, photoOpacity: k == .overlay ? photoOpacity : 1,
                    onTapPhoto: picking ? { rematch(at: $0) } : nil,
                    showPhotoBoxes: false,
                    highlight: highlight,
                    viewRect: k == .photo && !picking && align == nil ? nil : viewRect,
                    emphasis: picking ? nil : checks[faceIndex]?.emphasis,
                    badPoints: picking ? [] : (checks[faceIndex]?.bad ?? []),
                    mirrorScreen: !picking && align?.flip == true && !(k == .photo && align == nil))
            .scaleEffect(scale)
            .offset(offset)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - v5.0.16 面ごとに図面の写真の中の図を探す(AIなし・端末の中だけ・無料)
//
//  1) データ側: 展開した形を小さな画像に描き、曲げ線で切り分けて「面」にする。
//     面ごとに 外形の線・穴の線・内側(線が無いはずの所)の点を作る。曲げ線の辺は
//     図面(曲げた状態の外寸)と展開(曲げの分だけ短い)で長さが違うので、比べる点に入れない
//  2) 写真側: 白黒にして線(暗い所)を取り出し、各点から「いちばん近い線までの距離」の表を作る
//  3) 小さく縮めた写真で、向き(0・90・180・270°・裏返し)×大きさ×位置を総当たりし、
//     面の点が線の上に乗り、内側に線が少ない所を候補にする。大きな写真で少しずつ動かして詰める
//  4) 2番目に良い別の場所と比べて差がはっきりしていれば「自動で合った(緑)」、
//     はっきりしなければ「自信なし(黄)」。合う所が無ければ「見つからない」

/// 展開データの1つの面(曲げ線で区切った範囲)
struct DataFace: Identifiable {
    let id: Int
    var name: String { "面\(id + 1)" }
    /// 面の外接四角の中心(mm)と大きさ(mm)
    let center: P2
    let size: CGSize
    /// 面の中心からの位置(mm)。外形の線(曲げ線の辺を除く)・穴の線・内側
    let edge: [SIMD2<Float>]
    let holeEdge: [SIMD2<Float>]
    /// v5.0.16: 曲げ線の辺(x, y, 外向きの向き nx, ny)。図面は外寸なので、外へずらしながら比べる
    let bendEdge: [SIMD4<Float>]
    /// v5.0.16: 外形の角の丸み(R)の真ん中あたりの点。丸い角と四角い角の見分け(向きの決め手)に使う
    let arcPts: [SIMD2<Float>]
    /// 内側の点(ふちから15%以上離れた所。合わせの点数に使う)
    let inner: [SIMD2<Float>]
    /// v5.0.47: ふちの近く(3%)まで広げた内側の点。粗く探すときだけ、inner と両方で候補を出す
    ///  (文字の多い所に合うのを防ぐには近い方、先端の返しが内側に一回り描かれる箱の図には遠い方が強い)
    var innerNear: [SIMD2<Float>] = []
    /// 小さい面(ツバなど)は図面と合わせない
    let small: Bool
    /// データの上で面に色を付けるための画像(白=面)
    let tint: CGImage?
}

struct FaceSplit {
    let faces: [DataFace]
    /// tint の画像が描く範囲(mm)
    let maskRect: CGRect
}

struct FaceMatch {
    enum Level { case good, unsure, notFound, small }
    var level: Level
    var align: PhotoAlignment?
    /// 写真の1mmあたりの大きさ(写真のポイント)。面どうしで縮尺がそろっているかを見る
    var scale: Double = 0
    /// v5.0.49: 合わせた面の中心(写真のポイント)と、何枚目の写真か(0から)。ほかの面をこの近くで探し直すのに使う
    var center: CGPoint = .zero
    var imageIndex: Int = 0
}

/// 白黒にした写真と「いちばん近い線までの距離」
struct PhotoField {
    let w: Int
    let h: Int
    /// 写真(UIImage のポイント)1つあたりのこの画像のピクセル数
    let k: Double
    let dist: [Float]
    let dark: [UInt8]
    /// v5.0.39: 写真の中の図面の傾き(ラジアン、-45〜45度)。図面の線のいちばん多い向き。0 なら測っていない
    var tilt: Float = 0

    init?(image: UIImage, maxEdge: CGFloat, window: Int, c: Int, findTilt: Bool = false) {
        let sz = image.size
        guard sz.width >= 4, sz.height >= 4, let cg = FaceMatcher.cgImage(image) else { return nil }
        let kk = maxEdge / max(sz.width, sz.height)
        let w = max(16, Int((sz.width * kk).rounded()))
        let h = max(16, Int((sz.height * kk).rounded()))
        // v5.0.40: 色付きで読む(赤い印・蛍光ペン・青い手書きを図面の線から外すため)
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let ok: Bool = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var g = [UInt8](repeating: 255, count: w * h)
        // 色の濃さ(いちばん明るい色 − いちばん暗い色)。図面の線(黒)は小さく、赤い印・蛍光ペン・青ペンは大きい
        var colored = [Bool](repeating: false, count: w * h)
        for i in 0..<(w * h) {
            let r = Int(rgba[i * 4]), gg = Int(rgba[i * 4 + 1]), b = Int(rgba[i * 4 + 2])
            g[i] = UInt8((r * 299 + gg * 587 + b * 114) / 1000)
            colored[i] = max(r, gg, b) - min(r, gg, b) >= 40
        }

        // まわりより暗い所を線とする(影・紙の色むらに強い)
        let W1 = w + 1
        var integ = [Int](repeating: 0, count: W1 * (h + 1))
        for y in 0..<h {
            var row = 0
            for x in 0..<w {
                row += Int(g[y * w + x])
                integ[(y + 1) * W1 + x + 1] = integ[y * W1 + x + 1] + row
            }
        }
        let r = window / 2
        var dark = [UInt8](repeating: 0, count: w * h)
        var zero = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            let y0 = max(0, y - r), y1 = min(h, y + r + 1)
            for x in 0..<w {
                let x0 = max(0, x - r), x1 = min(w, x + r + 1)
                let area = (x1 - x0) * (y1 - y0)
                let sum = integ[y1 * W1 + x1] - integ[y0 * W1 + x1] - integ[y1 * W1 + x0] + integ[y0 * W1 + x0]
                // v5.0.40: 色の付いた所(赤い印の枠・蛍光ペン・青い手書き)は図面の線にしない
                if Int(g[y * w + x]) * area < sum - c * area && !colored[y * w + x] {
                    dark[y * w + x] = 1
                    zero[y * w + x] = true
                }
            }
        }
        self.w = w
        self.h = h
        self.k = Double(kk)
        self.dark = dark
        self.dist = FaceMatcher.chamfer(zero, w, h)
        if findTilt { self.tilt = PhotoField.measureTilt(g, w, h) }
    }

    /// v5.0.39: 細かい写真の線を、太らせたまま小さくする(粗く探す用)。
    ///  今までは写真を小さくしてから線を探していたので、細い線(板の外形)が消えて、文字の多い表題欄に合ってしまっていた
    init(pooled f: PhotoField, factor n: Int) {
        let w = max(1, f.w / n), h = max(1, f.h / n)
        var dark = [UInt8](repeating: 0, count: w * h)
        var zero = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var on = false
                for dy in 0..<n where !on {
                    let row = (y * n + dy) * f.w + x * n
                    for dx in 0..<n where f.dark[row + dx] != 0 { on = true; break }
                }
                if on { dark[y * w + x] = 1; zero[y * w + x] = true }
            }
        }
        self.w = w
        self.h = h
        self.k = f.k / Double(n)
        self.dark = dark
        self.dist = FaceMatcher.chamfer(zero, w, h)
        self.tilt = f.tilt
    }

    /// v5.0.39: 図面の線の向き(写真の傾き)を測る。ぼかし → 明るさの変わる向き → 90度ごとに重ねた山の頂点
    static func measureTilt(_ g: [UInt8], _ w: Int, _ h: Int) -> Float {
        guard w > 20, h > 20 else { return 0 }
        // ぼかし(σ1.5 ほど、9タップ)
        let ker: [Float] = (-4...4).map { Float(exp(-Double($0 * $0) / (2 * 1.5 * 1.5))) }
        let ks = ker.reduce(0, +)
        var tmp = [Float](repeating: 0, count: w * h)
        var bl = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var v: Float = 0
                for (j, kv) in ker.enumerated() { v += kv * Float(g[y * w + min(w - 1, max(0, x + j - 4))]) }
                tmp[y * w + x] = v / ks
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var v: Float = 0
                for (j, kv) in ker.enumerated() { v += kv * tmp[min(h - 1, max(0, y + j - 4)) * w + x] }
                bl[y * w + x] = v / ks
            }
        }
        // ソーベル
        var mags: [Float] = []
        var angs: [Float] = []
        mags.reserveCapacity((w - 2) * (h - 2))
        angs.reserveCapacity((w - 2) * (h - 2))
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let gx = (bl[i - w + 1] + 2 * bl[i + 1] + bl[i + w + 1]) - (bl[i - w - 1] + 2 * bl[i - 1] + bl[i + w - 1])
                let gy = (bl[i + w - 1] + 2 * bl[i + w] + bl[i + w + 1]) - (bl[i - w - 1] + 2 * bl[i - w] + bl[i - w + 1])
                let m = (gx * gx + gy * gy).squareRoot()
                mags.append(m)
                var a = atan2(gy, gx) * 180 / Float.pi
                a = a.truncatingRemainder(dividingBy: 90)
                if a < 0 { a += 90 }
                angs.append(a)
            }
        }
        guard !mags.isEmpty else { return 0 }
        // 強い所(上位1割)だけ使う
        var sample: [Float] = stride(from: 0, to: mags.count, by: 7).map { mags[$0] }
        sample.sort()
        let thr = sample[min(sample.count - 1, Int(Double(sample.count) * 0.9))]
        var hist = [Float](repeating: 0, count: 90)
        for i in mags.indices where mags[i] > thr { hist[Int(angs[i]) % 90] += mags[i] }
        let wts: [Float] = [1, 2, 3, 2, 1]
        var sm = [Float](repeating: 0, count: 90)
        for i in 0..<90 {
            var v: Float = 0
            for (j, wt) in wts.enumerated() { v += wt * hist[(i + j - 2 + 90) % 90] }
            sm[i] = v
        }
        guard let p = sm.indices.max(by: { sm[$0] < sm[$1] }), sm[p] > 0 else { return 0 }
        let a = sm[(p + 89) % 90], b = sm[p], c = sm[(p + 1) % 90]
        let den = a - 2 * b + c
        var t = Float(p) + (den != 0 ? 0.5 * (a - c) / den : 0)
        // 山のまわり(±3度)の重み付き平均で細かく
        var sw: Float = 0, sd: Float = 0
        for i in mags.indices where mags[i] > thr {
            var d = (angs[i] - t + 45).truncatingRemainder(dividingBy: 90)
            if d < 0 { d += 90 }
            d -= 45
            if abs(d) <= 3 { sw += mags[i]; sd += mags[i] * d }
        }
        if sw > 0 { t += sd / sw }
        if t >= 45 { t -= 90 }
        return t * Float.pi / 180
    }
}

enum FaceMatcher {

    /// 候補(位置・向き・大きさ)。cx, cy は面の中心が来る写真の位置(この画像のピクセル)
    struct Cand {
        var score: Float
        var s: Float
        var th: Float
        var flip: Bool
        var cx: Float
        var cy: Float
    }

    static func cgImage(_ img: UIImage) -> CGImage? {
        if let c = img.cgImage { return c }
        let r = UIGraphicsImageRenderer(size: img.size)
        return r.image { _ in img.draw(in: CGRect(origin: .zero, size: img.size)) }.cgImage
    }

    // MARK: データを面に分ける

    static func split(_ b: BuiltPart) -> FaceSplit? {
        guard !b.outline.isEmpty else { return nil }
        let W0 = max(b.width, 1), H0 = max(b.height, 1)
        let step = max(W0, H0) / 300          // 1ピクセル = step mm
        let pad = 4
        let w = Int(ceil(W0 / step)) + pad * 2
        let h = Int(ceil(H0 / step)) + pad * 2
        let n = w * h
        func toPx(_ p: P2) -> CGPoint {
            CGPoint(x: p.x / step + Double(pad), y: p.y / step + Double(pad))
        }
        let outline = raster(w, h) { ctx in
            addSegs(b.outline, ctx, map: toPx, step: step)
            ctx.setLineWidth(2.5)
            ctx.strokePath()
        }
        let holeLines = raster(w, h) { ctx in
            addSegs(b.holes, ctx, map: toPx, step: step)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }
        let bends = extended(b.bendLines, by: 3)
        // v5.0.52: 曲げ線で面を切る幅を、少なくとも 3ピクセル、最大 4mm(部品の大きさの2%まで)にした。
        //  ツバの曲げ線が、ツバの付け根の外形の段から 1.5mm ほどずれたデータで、ツバと本体が切れずに1つの面になり、合わなかった
        let cutW = max(3, min(4, 0.02 * max(W0, H0)) / step)
        let bendCut = raster(w, h) { ctx in
            addSegs(bends, ctx, map: toPx, step: step)
            ctx.setLineWidth(cutW)
            ctx.strokePath()
        }
        let bendNear = raster(w, h) { ctx in
            addSegs(bends, ctx, map: toPx, step: step)
            ctx.setLineWidth(cutW + 4)
            ctx.strokePath()
        }
        let outside = floodOutside(outline, w, h)
        let notHole = floodOutside(holeLines, w, h)

        var material = [Bool](repeating: false, count: n)
        var total = 0
        for i in 0..<n where !outside[i] && notHole[i] && bendCut[i] < 128 {
            material[i] = true
            total += 1
        }
        guard total > 50 else { return nil }

        // つながった所ごとに番号を付ける
        var label = [Int32](repeating: -1, count: n)
        var comps: [[Int]] = []
        for start in 0..<n where material[start] && label[start] < 0 {
            let id = Int32(comps.count)
            var pix: [Int] = []
            var stack = [start]
            label[start] = id
            while let i = stack.popLast() {
                pix.append(i)
                let x = i % w, y = i / w
                if x > 0, material[i - 1], label[i - 1] < 0 { label[i - 1] = id; stack.append(i - 1) }
                if x < w - 1, material[i + 1], label[i + 1] < 0 { label[i + 1] = id; stack.append(i + 1) }
                if y > 0, material[i - w], label[i - w] < 0 { label[i - w] = id; stack.append(i - w) }
                if y < h - 1, material[i + w], label[i + w] < 0 { label[i + w] = id; stack.append(i + w) }
            }
            comps.append(pix)
        }
        // 線のすき間などの小さなかけらは面にしない
        let minPix = max(20, total / 100)
        let kept = comps.enumerated().filter { $0.element.count >= minPix }
        guard !kept.isEmpty else { return nil }

        func mm(_ i: Int) -> (Double, Double) {
            let x = i % w, y = i / w
            return ((Double(x) + 0.5 - Double(pad)) * step, (Double(h - y) - 0.5 - Double(pad)) * step)
        }

        struct Raw {
            let label: Int32
            let pix: [Int]
            let minX: Double, maxX: Double, minY: Double, maxY: Double
        }
        var raws: [Raw] = []
        for (li, pix) in kept {
            var a = Double.infinity, bx = -Double.infinity, c = Double.infinity, d = -Double.infinity
            for i in pix {
                let p = mm(i)
                a = min(a, p.0); bx = max(bx, p.0); c = min(c, p.1); d = max(d, p.1)
            }
            raws.append(Raw(label: Int32(li), pix: pix, minX: a, maxX: bx, minY: c, maxY: d))
        }
        // 上の面から順に(同じ高さなら左から)
        raws.sort {
            let ay = ($0.minY + $0.maxY) / 2, by = ($1.minY + $1.maxY) / 2
            if abs(ay - by) > step * 3 { return ay > by }
            return ($0.minX + $0.maxX) / 2 < ($1.minX + $1.maxX) / 2
        }
        let totalArea = Double(raws.map { $0.pix.count }.reduce(0, +))

        // v5.0.16: 外形の円弧(角のR)の真ん中あたりの点と、それがどの面のものか
        var arcSamples: [(Int32, Double, Double)] = []
        for sg in b.outline {
            guard case .arc(let c, let r, let s0, let e0) = sg, r >= 1, r <= 40 else { continue }
            var sweep = e0 - s0
            while sweep <= 0 { sweep += 360 }
            guard sweep >= 30, sweep <= 180 else { continue }
            for t in [0.2, 0.35, 0.5, 0.65, 0.8] {
                let a = (s0 + sweep * t) * .pi / 180
                let x = c.x + r * cos(a), y = c.y + r * sin(a)
                let px = Int(x / step + Double(pad)), py = h - 1 - Int(y / step + Double(pad))
                var lab: Int32 = -1
                for dy in -1...1 where lab < 0 {
                    for dx in -1...1 {
                        let xx = px + dx, yy = py + dy
                        if xx >= 0, yy >= 0, xx < w, yy < h, label[yy * w + xx] >= 0 { lab = label[yy * w + xx]; break }
                    }
                }
                if lab >= 0 { arcSamples.append((lab, x, y)) }
            }
        }

        // v5.0.39: 曲げ線からの距離(内側の点を曲げ線の近くに置かないため)
        let dBend = chamfer(bendCut.map { $0 >= 128 }, w, h)

        var faces: [DataFace] = []
        for (fi, r) in raws.enumerated() {
            let cx = (r.minX + r.maxX) / 2, cy = (r.minY + r.maxY) / 2
            var edge: [SIMD2<Float>] = []
            var holeEdge: [SIMD2<Float>] = []
            var bendEdge: [SIMD4<Float>] = []
            var zero = [Bool](repeating: true, count: n)
            for i in r.pix { zero[i] = false }
            func rel(_ i: Int) -> SIMD2<Float> {
                let p = mm(i)
                return SIMD2<Float>(Float(p.0 - cx), Float(p.1 - cy))
            }
            for i in r.pix {
                let x = i % w, y = i / w
                let boundary = x == 0 || y == 0 || x == w - 1 || y == h - 1
                    || label[i - 1] != r.label || label[i + 1] != r.label
                    || label[i - w] != r.label || label[i + w] != r.label
                guard boundary else { continue }
                if bendNear[i] >= 128 {
                    // v5.0.16: 曲げ線の辺も比べる(片側が丸く反対が四角い面の向きを決めるのに効く)。
                    //  図面の図は外寸、展開は曲げの分だけ短いので、外向きの向きを覚えておき、ずらして比べる
                    let p = mm(i)
                    var bestD = Double.infinity
                    var nrm = (0.0, 0.0)
                    for sg in bends {
                        guard case .line(let a, let b) = sg else { continue }
                        let vx = b.x - a.x, vy = b.y - a.y
                        let l2 = vx * vx + vy * vy
                        guard l2 > 1e-9 else { continue }
                        let t = max(0, min(1, ((p.0 - a.x) * vx + (p.1 - a.y) * vy) / l2))
                        let qx = a.x + vx * t, qy = a.y + vy * t
                        let d = hypot(p.0 - qx, p.1 - qy)
                        if d < bestD {
                            bestD = d
                            let l = l2.squareRoot()
                            var nx = -vy / l, ny = vx / l
                            if nx * (qx - cx) + ny * (qy - cy) < 0 { nx = -nx; ny = -ny }
                            nrm = (nx, ny)
                        }
                    }
                    if bestD.isFinite {
                        bendEdge.append(SIMD4<Float>(Float(p.0 - cx), Float(p.1 - cy), Float(nrm.0), Float(nrm.1)))
                    }
                    continue
                }
                var nearHole = false
                for dy in -2...2 where !nearHole {
                    for dx in -2...2 {
                        let xx = x + dx, yy = y + dy
                        if xx >= 0, yy >= 0, xx < w, yy < h, !notHole[yy * w + xx] { nearHole = true; break }
                    }
                }
                if nearHole { holeEdge.append(rel(i)) } else { edge.append(rel(i)) }
            }
            // 内側: 面のふちから少し離れた所(線が無いはずの所)
            let dIn = chamfer(zero, w, h)
            let bw = (r.maxX - r.minX) / step, bh = (r.maxY - r.minY) / step
            // v5.0.39: 外形のふちの近く(3%)まで「線が無いはずの所」に入れる。
            //  板の内側は外形の近くも白いが、文字や表の多い所(表題欄など)はふちの近くにも線があるので、間違った場所に合いにくくなる。
            //  曲げ線の近くは今まで通り離す(図面は外寸で、曲げ側の線が少し外に描かれるため)
            //  v5.0.47: 合わせの点数は今まで通り15%(innerFar)。3%(innerNear)は粗く探す候補を増やすのに使う
            let inset = Float(max(2, 0.03 * min(bw, bh)))
            let bendInset = Float(max(2, 0.15 * min(bw, bh)))
            var inner: [SIMD2<Float>] = []
            var innerFar: [SIMD2<Float>] = []
            for i in r.pix where dIn[i] > inset && dBend[i] > bendInset {
                inner.append(rel(i))
                if dIn[i] > bendInset { innerFar.append(rel(i)) }
            }

            let sizeMM = CGSize(width: r.maxX - r.minX + step, height: r.maxY - r.minY + step)
            let area = Double(r.pix.count)
            let small = raws.count > 1
                && (min(sizeMM.width, sizeMM.height) < 6 || area < totalArea * 0.04 || edge.count + holeEdge.count + bendEdge.count < 12)
            faces.append(DataFace(id: fi, center: P2(x: cx, y: cy), size: sizeMM,
                                  edge: pick(edge, 600), holeEdge: pick(holeEdge, 400),
                                  bendEdge: pick(bendEdge, 200),
                                  arcPts: arcSamples.filter { $0.0 == r.label }
                                      .map { SIMD2<Float>(Float($0.1 - cx), Float($0.2 - cy)) },
                                  inner: pick(innerFar.isEmpty ? inner : innerFar, 400),
                                  innerNear: pick(inner, 400),
                                  small: small, tint: tintImage(r.pix, w, h)))
        }
        let rect = CGRect(x: -Double(pad) * step, y: -Double(pad) * step, width: Double(w) * step, height: Double(h) * step)
        return FaceSplit(faces: faces, maskRect: rect)
    }

    /// 曲げ線を両はしで少し伸ばす(外形の線にきちんと届かせて、面を確実に切り分ける)
    static func extended(_ segs: [Seg], by e: Double) -> [Seg] {
        segs.map { sg in
            guard case .line(let a, let b) = sg else { return sg }
            let l = Geometry.dist(a, b)
            guard l > 1e-6 else { return sg }
            let ux = (b.x - a.x) / l, uy = (b.y - a.y) / l
            return .line(P2(x: a.x - ux * e, y: a.y - uy * e), P2(x: b.x + ux * e, y: b.y + uy * e))
        }
    }

    static func raster(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.setShouldAntialias(false)
            ctx.setStrokeColor(gray: 1, alpha: 1)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            draw(ctx)
        }
        return px
    }

    static func addSegs(_ segs: [Seg], _ ctx: CGContext, map: (P2) -> CGPoint, step: Double) {
        for sg in segs {
            switch sg {
            case .line(let a, let b):
                ctx.move(to: map(a))
                ctx.addLine(to: map(b))
            case .arc(let c, let r, let s0, let e0):
                let cc = map(c)
                let rr = CGFloat(r / step)
                let st = CGFloat(s0 * .pi / 180)
                var en = CGFloat(e0 * .pi / 180)
                while en <= st { en += 2 * .pi }
                ctx.move(to: CGPoint(x: cc.x + rr * cos(st), y: cc.y + rr * sin(st)))
                ctx.addArc(center: cc, radius: rr, startAngle: st, endAngle: en, clockwise: false)
            case .circle(let c, let r):
                let cc = map(c)
                let rr = CGFloat(r / step)
                ctx.addEllipse(in: CGRect(x: cc.x - rr, y: cc.y - rr, width: rr * 2, height: rr * 2))
            }
        }
    }

    /// 線(壁)の外側から塗っていき、届いた所を true にする
    static func floodOutside(_ wall: [UInt8], _ w: Int, _ h: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        func push(_ i: Int) {
            if !out[i] && wall[i] < 128 {
                out[i] = true
                stack.append(i)
            }
        }
        for x in 0..<w { push(x); push((h - 1) * w + x) }
        for y in 0..<h { push(y * w); push(y * w + w - 1) }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0 { push(i - 1) }
            if x < w - 1 { push(i + 1) }
            if y > 0 { push(i - w) }
            if y < h - 1 { push(i + w) }
        }
        return out
    }

    /// zero が true の所からの距離(ピクセル、3-4 の近似)
    static func chamfer(_ zero: [Bool], _ w: Int, _ h: Int) -> [Float] {
        let big: Float = 1e7
        var d = zero.map { $0 ? Float(0) : big }
        d.withUnsafeMutableBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    let i = y * w + x
                    var v = p[i]
                    if v == 0 { continue }
                    if x > 0 { v = min(v, p[i - 1] + 3) }
                    if y > 0 {
                        v = min(v, p[i - w] + 3)
                        if x > 0 { v = min(v, p[i - w - 1] + 4) }
                        if x < w - 1 { v = min(v, p[i - w + 1] + 4) }
                    }
                    p[i] = v
                }
            }
            for y in stride(from: h - 1, through: 0, by: -1) {
                for x in stride(from: w - 1, through: 0, by: -1) {
                    let i = y * w + x
                    var v = p[i]
                    if v == 0 { continue }
                    if x < w - 1 { v = min(v, p[i + 1] + 3) }
                    if y < h - 1 {
                        v = min(v, p[i + w] + 3)
                        if x < w - 1 { v = min(v, p[i + w + 1] + 4) }
                        if x > 0 { v = min(v, p[i + w - 1] + 4) }
                    }
                    p[i] = v
                }
            }
        }
        return d.map { $0 / 3 }
    }

    static func tintImage(_ pix: [Int], _ w: Int, _ h: Int) -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for i in pix {
            rgba[i * 4] = 255; rgba[i * 4 + 1] = 255; rgba[i * 4 + 2] = 255; rgba[i * 4 + 3] = 255
        }
        return rgba.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
    }

    static func pick<T>(_ a: [T], _ n: Int) -> [T] {
        guard a.count > n, n > 0 else { return a }
        let st = Double(a.count) / Double(n)
        return (0..<n).map { a[min(a.count - 1, Int(Double($0) * st))] }
    }

    /// 比べる線の点(穴があれば半分を穴に。穴は形の見分けに効く)
    static func edgeSample(_ f: DataFace, _ n: Int) -> [SIMD2<Float>] {
        if f.holeEdge.isEmpty { return pick(f.edge, n) }
        if f.edge.isEmpty { return pick(f.holeEdge, n) }
        return pick(f.edge, n / 2) + pick(f.holeEdge, n / 2)
    }

    // MARK: 写真の中を探す

    static func coarseSearch(_ f: DataFace, _ fd: PhotoField, near: SIMD3<Float>?,
                             scaleRange: ClosedRange<Float>? = nil, innerWeight: Float = 1) -> [Cand] {
        let edge = edgeSample(f, 80)
        let inner = pick(f.inner, 40)
        // v5.0.47: ふちの近くまでの内側の点でも点数を出し、両方の良い候補を残す
        let innerB = pick(f.innerNear.isEmpty ? f.inner : f.innerNear, 40)
        guard edge.count >= 8 else { return [] }
        let dims = Float(max(f.size.width, f.size.height))
        guard dims > 0 else { return [] }
        let W = fd.w, H = fd.h
        // v5.0.49: 0.12 → 0.04(面が写真の長い辺の4%まで)。紙1枚に小さい部品(長さ29mm)が1/1で描かれた図面では、
        //  正しい大きさが探す範囲より小さく、正しい図を一度も試していなかった。ただし粗い写真で12ピクセル未満にはしない
        var sMin = max(0.04 * Float(max(W, H)) / dims, 12 / dims)
        var sMax = 0.8 * Float(min(W, H)) / dims
        // v5.0.44: ほかの面で決まった縮尺の近くだけを探す(同じ図面の図は同じ縮尺)
        if let r = scaleRange { sMin = max(sMin * 0.5, r.lowerBound); sMax = min(sMax * 1.5, r.upperBound) }
        guard sMax > sMin else { return [] }
        let cap: Float = 4
        var all: [Cand] = []
        var allB: [Cand] = []
        // v5.0.39: 写真が傾いていれば、その傾きでも探す(今までは 0・90・180・270度だけ)
        let tilts: [Float] = abs(fd.tilt) < 1.5 * Float.pi / 180 ? [fd.tilt] : [fd.tilt, 0]
        var s = sMin
        fd.dist.withUnsafeBufferPointer { D in
            fd.dark.withUnsafeBufferPointer { K in
                while s <= sMax {
                    for rot in 0..<4 {
                        for tl in tilts {
                        for flip in [false, true] {
                            let th = Float(rot) * Float.pi / 2 + tl
                            let cs = Float(cos(Double(th))), sn = Float(sin(Double(th)))
                            func place(_ p: SIMD2<Float>) -> (Int, Int) {
                                let zr = p.x, zi = flip ? p.y : -p.y
                                return (Int((s * (cs * zr - sn * zi)).rounded()), Int((s * (sn * zr + cs * zi)).rounded()))
                            }
                            let eo = edge.map(place)
                            let io = inner.map(place)
                            let ioB = innerB.map(place)
                            let xs = eo.map { $0.0 } + io.map { $0.0 } + ioB.map { $0.0 }
                            let ys = eo.map { $0.1 } + io.map { $0.1 } + ioB.map { $0.1 }
                            guard let mnX = xs.min(), let mxX = xs.max(), let mnY = ys.min(), let mxY = ys.max() else { continue }
                            let tx0 = -mnX, tx1 = W - 1 - mxX, ty0 = -mnY, ty1 = H - 1 - mxY
                            if tx1 < tx0 || ty1 < ty0 { continue }
                            let eoff = eo.map { $0.1 * W + $0.0 }
                            let ioff = io.map { $0.1 * W + $0.0 }
                            let ioffB = ioB.map { $0.1 * W + $0.0 }
                            let eDen = Float(eoff.count) * cap
                            let iDen = Float(max(ioff.count, 1))
                            let iDenB = Float(max(ioffB.count, 1))
                            var top: [Cand] = []
                            var topB: [Cand] = []
                            eoff.withUnsafeBufferPointer { E in
                                ioff.withUnsafeBufferPointer { I in
                                ioffB.withUnsafeBufferPointer { IB in
                                    var ty = ty0
                                    while ty <= ty1 {
                                        var tx = tx0
                                        while tx <= tx1 {
                                            var ok = true
                                            if let nr = near {
                                                let dx = Float(tx) - nr.x, dy = Float(ty) - nr.y
                                                if dx * dx + dy * dy > nr.z * nr.z { ok = false }
                                            }
                                            if ok {
                                                let base = ty * W + tx
                                                var e: Float = 0
                                                for o in E { e += min(D[base + o], cap) }
                                                var kk = 0
                                                for o in I { kk += Int(K[base + o]) }
                                                let sc = e / eDen + (I.isEmpty ? 0 : innerWeight * Float(kk) / iDen)
                                                keep(&top, Cand(score: sc, s: s, th: th, flip: flip, cx: Float(tx), cy: Float(ty)), 3, sep: 6)
                                                var kb = 0
                                                for o in IB { kb += Int(K[base + o]) }
                                                let scB = e / eDen + (IB.isEmpty ? 0 : innerWeight * Float(kb) / iDenB)
                                                keep(&topB, Cand(score: scB, s: s, th: th, flip: flip, cx: Float(tx), cy: Float(ty)), 3, sep: 6)
                                            }
                                            tx += 2
                                        }
                                        ty += 2
                                    }
                                }
                                }
                            }
                            all += top
                            allB += topB
                        }
                        }
                    }
                    // v5.0.39: 大きさの刻みを細かく(1.08 → 1.06。刻みが粗いと正しい場所の点数が落ちて見落とす)
                    s *= 1.06
                }
            }
        }
        all.sort { $0.score < $1.score }
        allB.sort { $0.score < $1.score }
        // v5.0.40: 詰める候補を 25 → 40 に(正しい場所を候補から落とさないように)
        // v5.0.47: 内側の点の取り方2通りの良い候補を合わせる(同じ候補は1つに)
        var out = Array(all.prefix(40))
        for c in allB.prefix(40) where !out.contains(where: {
            $0.s == c.s && $0.th == c.th && $0.flip == c.flip && abs($0.cx - c.cx) <= 2 && abs($0.cy - c.cy) <= 2
        }) { out.append(c) }
        return out
    }

    /// 良い候補を n 個まで残す(近すぎる所は良い方だけ)
    static func keep(_ top: inout [Cand], _ c: Cand, _ n: Int, sep: Float) {
        var worst = -1
        var worstScore: Float = -1
        for j in top.indices {
            if abs(top[j].cx - c.cx) <= sep && abs(top[j].cy - c.cy) <= sep {
                if c.score < top[j].score { top[j] = c }
                return
            }
            if top[j].score > worstScore { worstScore = top[j].score; worst = j }
        }
        if top.count < n { top.append(c); return }
        if worst >= 0 && c.score < worstScore { top[worst] = c }
    }

    static func fullScore(_ c: Cand, _ edge: [SIMD2<Float>], _ inner: [SIMD2<Float>], _ fd: PhotoField,
                          bend: [SIMD4<Float>] = [], arcs: [SIMD2<Float>] = []) -> Float {
        let cap: Float = 6
        let cs = Float(cos(Double(c.th))), sn = Float(sin(Double(c.th)))
        let W = fd.w, H = fd.h
        var e: Float = 0
        for p in edge {
            let zr = p.x, zi = c.flip ? p.y : -p.y
            let x = Int((c.cx + c.s * (cs * zr - sn * zi)).rounded())
            let y = Int((c.cy + c.s * (sn * zr + cs * zi)).rounded())
            if x < 0 || y < 0 || x >= W || y >= H { e += cap } else { e += min(fd.dist[y * W + x], cap) }
        }
        // v5.0.16: 曲げ線の辺は 0〜8mm 外へずらして、いちばん合う所で数える(図面は外寸のため)
        if !bend.isEmpty {
            var bestB = Float.infinity
            for di in 0...8 {
                let d = Float(di)
                var sum: Float = 0
                for q in bend {
                    let zr = q.x + q.z * d
                    let yy = q.y + q.w * d
                    let zi = c.flip ? yy : -yy
                    let x = Int((c.cx + c.s * (cs * zr - sn * zi)).rounded())
                    let y = Int((c.cy + c.s * (sn * zr + cs * zi)).rounded())
                    if x < 0 || y < 0 || x >= W || y >= H { sum += cap } else { sum += min(fd.dist[y * W + x], cap) }
                }
                bestB = min(bestB, sum)
            }
            e += bestB
        }
        // v5.0.16: 角の丸みの点が図の線に乗っているか(丸い角を四角い角に重ねると離れる)。向きの決め手なので重く見る
        var arcPenalty: Float = 0
        if !arcs.isEmpty {
            var a: Float = 0
            for p in arcs {
                let zr = p.x, zi = c.flip ? p.y : -p.y
                let x = Int((c.cx + c.s * (cs * zr - sn * zi)).rounded())
                let y = Int((c.cy + c.s * (sn * zr + cs * zi)).rounded())
                if x < 0 || y < 0 || x >= W || y >= H { a += cap } else { a += min(fd.dist[y * W + x], cap) }
            }
            arcPenalty = 0.3 * a / (Float(arcs.count) * cap)
        }
        var k = 0
        for p in inner {
            let zr = p.x, zi = c.flip ? p.y : -p.y
            let x = Int((c.cx + c.s * (cs * zr - sn * zi)).rounded())
            let y = Int((c.cy + c.s * (sn * zr + cs * zi)).rounded())
            if x >= 0, y >= 0, x < W, y < H { k += Int(fd.dark[y * W + x]) }
        }
        return e / (Float(max(edge.count + bend.count, 1)) * cap) + (inner.isEmpty ? 0 : Float(k) / Float(inner.count)) + arcPenalty
    }

    /// 大きな写真で、大きさ・傾き・位置を少しずつ動かして詰める
    static func refine(_ c0: Cand, _ edge: [SIMD2<Float>], _ inner: [SIMD2<Float>], _ fd: PhotoField, ratio: Float,
                       bend: [SIMD4<Float>] = [], arcs: [SIMD2<Float>] = []) -> Cand {
        var b = Cand(score: 0, s: c0.s * ratio, th: c0.th, flip: c0.flip, cx: c0.cx * ratio, cy: c0.cy * ratio)
        b.score = fullScore(b, edge, inner, fd, bend: bend, arcs: arcs)
        let steps: [(Float, Float, Float)] = [(0.03, 0.035, 3), (0.03, 0.035, 3), (0.03, 0.035, 3), (0.01, 0.012, 1), (0.01, 0.012, 1)]
        for (ds, dt, dp) in steps {
            let cur = b
            for a in -1...1 {
                for t in -1...1 {
                    for x in -1...1 {
                        for y in -1...1 {
                            if a == 0 && t == 0 && x == 0 && y == 0 { continue }
                            var c = cur
                            c.s *= 1 + Float(a) * ds
                            c.th += Float(t) * dt
                            c.cx += Float(x) * dp
                            c.cy += Float(y) * dp
                            c.score = fullScore(c, edge, inner, fd, bend: bend, arcs: arcs)
                            if c.score < b.score { b = c }
                        }
                    }
                }
            }
        }
        return b
    }

    /// 候補 → 写真の位置合わせ(写真の点 w = a·z + b)
    static func alignment(_ c: Cand, face f: DataFace, image: UIImage, photoNo: Int, k: Double) -> PhotoAlignment {
        let s = Double(c.s) / k, th = Double(c.th)
        let ar = s * cos(th), ai = s * sin(th)
        let tx = Double(c.cx) / k, ty = Double(c.cy) / k
        let zcr = f.center.x, zci = c.flip ? f.center.y : -f.center.y
        let br = tx - (ar * zcr - ai * zci)
        let bi = ty - (ar * zci + ai * zcr)
        return PhotoAlignment(image: image, photoNo: photoNo, ar: ar, ai: ai, br: br, bi: bi, manual: true, flip: c.flip)
    }

    private static func fields(_ img: UIImage) -> (full: PhotoField, coarse: PhotoField)? {
        // v5.0.39: 粗く探す写真は、細かい写真の線を太らせたまま 1/3 にしたもの(細い外形線が消えないように)。傾きも測る
        guard let a = PhotoField(image: img, maxEdge: 960, window: 31, c: 12, findTilt: true) else { return nil }
        return (full: a, coarse: PhotoField(pooled: a, factor: 3))
    }

    /// 1つの面を写真の中から探す。scale を渡すと、その縮尺(写真のポイント/mm)の ±8% だけで探す
    ///  v5.0.49: near(写真の番号・中心(ポイント)・半径(ポイント))を渡すと、その写真のその近くだけを探す。
    ///  そのときは粗く探す段階で内側の線の重みを半分にする(図の中の隠れ線・中心線・引出線で正しい場所が落ちないように)
    private static func searchFace(_ f: DataFace, _ fs: [(full: PhotoField, coarse: PhotoField)?], _ imgs: [UIImage],
                                   scale: Double?, near: (image: Int, center: CGPoint, radius: Double)? = nil,
                                   avoid: [(image: Int, center: CGPoint, radius: Double)] = [],
                                   drawingScale: Double? = nil) -> FaceMatch {
        let edge = edgeSample(f, 200), inner = pick(f.inner, 120), bend = pick(f.bendEdge, 60)
        var best: Cand?
        var bestRef: [Cand] = []
        var bestImg = 0
        var second = Float.infinity
        for (i, pair) in fs.enumerated() {
            guard let pair else { continue }
            if let nr = near, nr.image != i { continue }
            let ratio = Float(pair.full.k / pair.coarse.k)
            var range: ClosedRange<Float>?
            var fullRange: ClosedRange<Float>?
            if let sc = scale, sc > 0 {
                range = Float(sc * pair.coarse.k * 0.92)...Float(sc * pair.coarse.k * 1.08)
                fullRange = Float(sc * pair.full.k * 0.9)...Float(sc * pair.full.k * 1.1)
            }
            // v5.0.73: 図面の尺度が分かれば、写真の中の図の大きさはおよそ決まる。
            //  紙は A4(297)〜A2(594)、写真の長い辺に紙の長い辺の 0.55〜2倍(紙の半分だけ撮ったときも)が写っているとして、
            //  写真のポイント/部品のmm の範囲を出し、その範囲だけを探す(L字の板が表題欄・寸法の数字に大きく拡大して合っていた)
            if let n = drawingScale, n > 0 {
                let P = Double(max(imgs[i].size.width, imgs[i].size.height))
                let lo = P * 0.55 / 594 / n, hi = P * 2.0 / 297 / n
                let cr = Float(lo * pair.coarse.k)...Float(hi * pair.coarse.k)
                let fr = Float(lo * pair.full.k * 0.95)...Float(hi * pair.full.k * 1.05)
                if let r = range {
                    guard let x = Self.intersect(r, cr) else { continue }
                    range = x
                } else { range = cr }
                if let r = fullRange {
                    guard let x = Self.intersect(r, fr) else { continue }
                    fullRange = x
                } else { fullRange = fr }
            }
            var nearC: SIMD3<Float>?
            if let nr = near {
                let ck = pair.coarse.k
                nearC = SIMD3<Float>(Float(nr.center.x * ck), Float(nr.center.y * ck), Float(nr.radius * ck))
            }
            var ref = coarseSearch(f, pair.coarse, near: nearC, scaleRange: range, innerWeight: near == nil ? 1 : 0.5)
                .map { refine($0, edge, inner, pair.full, ratio: ratio, bend: bend, arcs: f.arcPts) }
            if let fr = fullRange { ref = ref.filter { fr.contains($0.s) } }
            // v5.0.72: 表題欄・改訂欄・注記のように文字や線の多い所には置かない(判定でも「要確認」になる所)。
            //  2面のL字の板で、正しい図が見つからず、改訂欄の△の列に大きく拡大して合っていた
            let fullField = pair.full
            ref = ref.filter { clutterFraction($0, f.inner, fullField) <= 0.45 }
            // v5.0.51: ほかの面が自信を持って合った場所には置かない(左右同じ形のツバが、裏返して反対側のツバに合っていた)
            if !avoid.isEmpty {
                let fk = pair.full.k
                ref = ref.filter { c in
                    !occupied(image: i, center: CGPoint(x: Double(c.cx) / fk, y: Double(c.cy) / fk), avoid)
                }
            }
            ref.sort { $0.score < $1.score }
            guard let b = ref.first else { continue }
            if best == nil || b.score < (best?.score ?? .infinity) {
                best = b
                bestRef = ref
                bestImg = i
                // 2番目に良い「別の場所」(同じ所の向き違いは数えない)
                let sep = 0.35 * b.s * Float(max(f.size.width, f.size.height))
                second = ref.first(where: {
                    let dx = $0.cx - b.cx, dy = $0.cy - b.cy
                    return (dx * dx + dy * dy).squareRoot() > sep
                })?.score ?? Float.infinity
            }
        }
        guard let b = best, let pair = fs[bestImg] else { return FaceMatch(level: .notFound, align: nil) }
        if b.score > 0.3 { return FaceMatch(level: .notFound, align: nil) }
        var level: FaceMatch.Level = (b.score < 0.17 && second - b.score > 0.04) ? .good : .unsure
        if level == .good && sameSpotOtherTurn(b, bestRef, f) { level = .unsure }
        // v5.0.49: 穴も角の丸みも無い面(ただの長方形・L形)は、寸法線や表題欄の枠にも同じように合うので「自信あり」にしない。
        //  プーリーブラケット(4D-40787-1)で、穴の無い面だけが寸法線の所に「自信あり」で合い、その縮尺でほかの面を探し直して全部ずれた
        if level == .good && isPlain(f) { level = .unsure }
        return FaceMatch(level: level,
                         align: alignment(b, face: f, image: imgs[bestImg], photoNo: bestImg + 1, k: pair.full.k),
                         scale: Double(b.s) / pair.full.k,
                         center: CGPoint(x: Double(b.cx) / pair.full.k, y: Double(b.cy) / pair.full.k),
                         imageIndex: bestImg)
    }

    static func intersect(_ a: ClosedRange<Float>, _ b: ClosedRange<Float>) -> ClosedRange<Float>? {
        let lo = max(a.lowerBound, b.lowerBound), hi = min(a.upperBound, b.upperBound)
        return lo <= hi ? lo...hi : nil
    }

    /// すべての面を、写真(最大3枚)の中から探す
    static func matchAll(_ sp: FaceSplit, images: [UIImage], drawingScale: Double? = nil, viewHint: [Double]? = nil) -> [FaceMatch] {
        let imgs = Array(images.prefix(3))
        let fs = imgs.map { fields($0) }
        let ds = drawingScale
        // v5.0.76: AIが答えた「一番大きい面が描かれた図の場所」があれば、その面はまずそこだけで探す
        var hinted: Int? = nil
        var hintMatch: FaceMatch? = nil
        if let vh = viewHint, vh.count >= 3 {
            let ii = Int(vh[0].rounded()) - 1
            if imgs.indices.contains(ii) {
                let big = sp.faces.indices.filter { !sp.faces[$0].small }
                    .max { a, b in sp.faces[a].size.width * sp.faces[a].size.height < sp.faces[b].size.width * sp.faces[b].size.height }
                if let bi = big {
                    let sz = imgs[ii].size
                    let c = CGPoint(x: min(max(vh[1], 0), 1) * Double(sz.width), y: min(max(vh[2], 0), 1) * Double(sz.height))
                    let near = (image: ii, center: c, radius: 0.15 * Double(max(sz.width, sz.height)))
                    var m = searchFace(sp.faces[bi], fs, imgs, scale: nil, near: near, drawingScale: ds)
                    if m.align != nil, m.imageIndex == ii, hypot(m.center.x - c.x, m.center.y - c.y) < near.radius {
                        // 形と、AIが答えた図の場所の両方が合った
                        if m.level == .unsure { m.level = .good }
                        hinted = bi
                        hintMatch = m
                    }
                }
            }
        }
        var out: [FaceMatch] = sp.faces.enumerated().map { (i, f) -> FaceMatch in
            if i == hinted, let hm = hintMatch { return hm }
            return f.small ? FaceMatch(level: .small, align: nil) : searchFace(f, fs, imgs, scale: nil, drawingScale: ds)
        }
        // 同じ図面の図は同じ縮尺。縮尺が大きく違う面は「自信なし」にする
        let goods = out.filter { $0.level == .good }.map { $0.scale }.sorted()
        if !goods.isEmpty {
            let med = goods[goods.count / 2]
            for i in out.indices where out[i].level == .good && med > 0 && abs(out[i].scale / med - 1) > 0.15 {
                out[i].level = .unsure
            }
            // v5.0.44: 自信のない面・見つからなかった面は、自信のある面の縮尺(±8%)だけで探し直す。
            //  ただの長方形の面は、表題欄の枠や別の縮尺の図にも同じくらい合うので、縮尺をそろえると迷いが減る
            if med > 0 {
                // v5.0.49: 同じ部品の図は、自信のある面の図の近く(部品の大きさの4倍以内)に描かれている。
                //  プーリーブラケットでは、ほかの面が表題欄・注記に合っていた
                let anchor = out.filter { $0.level == .good }.min { abs($0.scale - med) < abs($1.scale - med) }
                let partMM = Double(max(sp.maskRect.width, sp.maskRect.height))
                let near: (image: Int, center: CGPoint, radius: Double)? = anchor.map {
                    (image: $0.imageIndex, center: $0.center, radius: 4 * partMM * med)
                }
                // v5.0.51: 自信のある面が合った場所(面の大きさの4割以内)には、ほかの面を置かない
                let avoid: [(image: Int, center: CGPoint, radius: Double)] = out.indices.compactMap { j in
                    guard out[j].level == .good else { return nil }
                    let sz = sp.faces[j].size
                    return (image: out[j].imageIndex, center: out[j].center,
                            radius: 0.4 * Double(max(sz.width, sz.height)) * out[j].scale)
                }
                for i in out.indices where out[i].level == .unsure || out[i].level == .notFound {
                    let m = searchFace(sp.faces[i], fs, imgs, scale: med, near: near, avoid: avoid, drawingScale: ds)
                    var farAway = false
                    if let nr = near, out[i].align != nil {
                        let dx = out[i].center.x - nr.center.x, dy = out[i].center.y - nr.center.y
                        farAway = out[i].imageIndex != nr.image || (dx * dx + dy * dy).squareRoot() > nr.radius
                    }
                    let onOther = out[i].align != nil && occupied(image: out[i].imageIndex, center: out[i].center, avoid)
                    if m.align != nil, m.level == .good || out[i].align == nil || abs(out[i].scale / med - 1) > 0.15 || farAway || onOther {
                        out[i] = m
                    }
                }
            }
        }
        placeBesideAnchors(sp, &out, fs, imgs)
        return out
    }

    /// v5.0.71: 自信のある面(図面と重なった面)の正面図には、その面と平行な面(ハット形・Z形のツバ)が、
    ///  間の直角の面(立ち上がり)をつぶした位置に並んで描かれる。そこをまず探す。
    ///  インバータボックス取付板(ハット形)で、中央の面は OK なのに、左のツバが断面図の所に合っていた。
    ///  並び: 自信のある面 → 直角の面 → 平行な面 → 直角の面 → … (間の面の数が奇数なら平行)
    static func placeBesideAnchors(_ sp: FaceSplit, _ out: inout [FaceMatch],
                                   _ fs: [(full: PhotoField, coarse: PhotoField)?], _ imgs: [UIImage]) {
        let faces = sp.faces
        guard faces.count >= 3 else { return }
        func lo(_ f: DataFace, _ ax: Int) -> Double { (ax == 0 ? f.center.x : f.center.y) - Double(ax == 0 ? f.size.width : f.size.height) / 2 }
        func hi(_ f: DataFace, _ ax: Int) -> Double { (ax == 0 ? f.center.x : f.center.y) + Double(ax == 0 ? f.size.width : f.size.height) / 2 }
        func len(_ f: DataFace, _ ax: Int) -> Double { Double(ax == 0 ? f.size.width : f.size.height) }
        func mid(_ f: DataFace, _ ax: Int) -> Double { ax == 0 ? f.center.x : f.center.y }
        /// 直角の向き(ax と反対の向き)で、2つの面がどれだけ重なっているか(0〜1)
        func sideOverlap(_ a: DataFace, _ b: DataFace, _ ax: Int) -> Double {
            let o = 1 - ax
            let ov = min(hi(a, o), hi(b, o)) - max(lo(a, o), lo(b, o))
            return ov / max(1e-6, min(len(a, o), len(b, o)))
        }
        let anchors = out.indices.filter { out[$0].level == .good && out[$0].align != nil }
        guard !anchors.isEmpty else { return }
        for j in out.indices where out[j].level != .good && out[j].level != .small {
            let fj = faces[j]
            var bestPlan: (g: Int, center: P2, dist: Double)?
            for g in anchors {
                let fg = faces[g]
                for ax in 0...1 where sideOverlap(fg, fj, ax) > 0.8 {
                    let sgn: Double = mid(fj, ax) > mid(fg, ax) ? 1 : -1
                    // 間にある面(同じ列で、中心が2つの面の間)
                    let between = faces.indices.filter { k in
                        k != g && k != j && sideOverlap(fg, faces[k], ax) > 0.5
                            && (mid(faces[k], ax) - mid(fg, ax)) * sgn > 0
                            && (mid(fj, ax) - mid(faces[k], ax)) * sgn > 0
                    }.sorted { abs(mid(faces[$0], ax) - mid(fg, ax)) < abs(mid(faces[$1], ax) - mid(fg, ax)) }
                    guard between.count % 2 == 1 else { continue }
                    // 自信のある面の端から、平行な面の長さだけ進める(直角の面はつぶれて線になる)
                    var cursor = sgn > 0 ? hi(fg, ax) : lo(fg, ax)
                    for (n, k) in between.enumerated() where n % 2 == 1 { cursor += sgn * len(faces[k], ax) }
                    let c = cursor + sgn * len(fj, ax) / 2
                    let center = ax == 0 ? P2(x: c, y: fj.center.y) : P2(x: fj.center.x, y: c)
                    let d = Double(between.count)
                    if bestPlan == nil || d < bestPlan!.dist { bestPlan = (g, center, d) }
                }
            }
            guard let plan = bestPlan, let al = out[plan.g].align else { continue }
            // データの mm → 写真のポイント(PhotoAlignment: w = a·z + b、z = x ∓ i·y)
            let zr = plan.center.x, zi = al.flip ? plan.center.y : -plan.center.y
            let px = al.ar * zr - al.ai * zi + al.br
            let py = al.ar * zi + al.ai * zr + al.bi
            let scale = out[plan.g].scale
            guard scale > 0 else { continue }
            let radius = 0.35 * Double(max(fj.size.width, fj.size.height)) * scale + 12
            let near = (image: out[plan.g].imageIndex, center: CGPoint(x: px, y: py), radius: radius)
            var m = searchFace(fj, fs, imgs, scale: scale, near: near, drawingScale: nil)
            guard m.align != nil, m.imageIndex == near.image,
                  hypot(m.center.x - px, m.center.y - py) < radius else { continue }
            // 形と、隣の面からの位置の両方が合ったので「自信あり」にする
            m.level = .good
            out[j] = m
        }
    }

    /// v5.0.72: 候補の場所で、面の内側の点のうち、すぐ近く(約1.2mm)に図面の線・文字がある割合(0〜1)。
    ///  正しい図なら内側はほとんど白い。FaceCheck.check の「文字や線が多い所」と同じ考え方
    static func clutterFraction(_ c: Cand, _ inner: [SIMD2<Float>], _ fd: PhotoField) -> Double {
        let pts = pick(inner, 80)
        guard pts.count >= 10 else { return 0 }
        let cs = Float(cos(Double(c.th))), sn = Float(sin(Double(c.th)))
        let rr = max(2, Int((1.2 * c.s).rounded()))
        let W = fd.w, H = fd.h
        var hit = 0, tot = 0
        fd.dark.withUnsafeBufferPointer { K in
            for p in pts {
                let zr = p.x, zi = c.flip ? p.y : -p.y
                let xi = Int((c.cx + c.s * (cs * zr - sn * zi)).rounded())
                let yi = Int((c.cy + c.s * (sn * zr + cs * zi)).rounded())
                guard xi >= 0, yi >= 0, xi < W, yi < H else { continue }
                tot += 1
                var found = false
                outer: for yy in max(0, yi - rr)...min(H - 1, yi + rr) {
                    for xx in max(0, xi - rr)...min(W - 1, xi + rr) where K[yy * W + xx] != 0 {
                        found = true; break outer
                    }
                }
                if found { hit += 1 }
            }
        }
        return tot >= 10 ? Double(hit) / Double(tot) : 0
    }

    /// v5.0.51: その場所(写真のポイント)に、ほかの面が自信を持って合っているか
    static func occupied(image: Int, center: CGPoint, _ avoid: [(image: Int, center: CGPoint, radius: Double)]) -> Bool {
        avoid.contains { a in
            a.image == image && hypot(center.x - a.center.x, center.y - a.center.y) < a.radius
        }
    }

    /// v5.0.49: 穴も角の丸みも無い面(形だけでは場所を決めにくい)
    static func isPlain(_ f: DataFace) -> Bool { f.holeEdge.isEmpty && f.arcPts.isEmpty }

    /// v5.0.16: 同じ場所で向き(回転・裏返し)だけ違う候補が、ほとんど同じ点数なら true(向きに自信がない)
    static func sameSpotOtherTurn(_ b: Cand, _ ref: [Cand], _ f: DataFace) -> Bool {
        let sep = 0.2 * b.s * Float(max(f.size.width, f.size.height))
        for c in ref {
            let dx = c.cx - b.cx, dy = c.cy - b.cy
            guard (dx * dx + dy * dy).squareRoot() <= sep else { continue }
            var dth = abs(c.th - b.th).truncatingRemainder(dividingBy: 2 * Float.pi)
            if dth > Float.pi { dth = 2 * Float.pi - dth }
            let turned = dth > 0.5 || c.flip != b.flip
            if turned && c.score - b.score < 0.012 { return true }
        }
        return false
    }

    /// タップした所の近くで、1つの面を探し直す
    static func rematch(_ sp: FaceSplit, face fi: Int, image: UIImage, photoNo: Int, tap: CGPoint,
                        radiusFrac: Float = 0.2, drawingScale: Double? = nil) -> FaceMatch? {
        guard sp.faces.indices.contains(fi), let pair = fields(image) else { return nil }
        let f = sp.faces[fi]
        let co = pair.coarse
        // v5.0.76: 十字で合わせたときは、十字の近く(写真の長い辺の8%)だけを探す
        let near = SIMD3<Float>(Float(Double(tap.x) * co.k), Float(Double(tap.y) * co.k), radiusFrac * Float(max(co.w, co.h)))
        let ratio = Float(pair.full.k / co.k)
        let edge = edgeSample(f, 200), inner = pick(f.inner, 120), bend = pick(f.bendEdge, 60)
        var sr: ClosedRange<Float>? = nil
        if let n = drawingScale, n > 0 {
            let P = Double(max(image.size.width, image.size.height))
            sr = Float(P * 0.55 / 594 / n * co.k)...Float(P * 2.0 / 297 / n * co.k)
        }
        let ref = coarseSearch(f, co, near: near, scaleRange: sr)
            .map { refine($0, edge, inner, pair.full, ratio: ratio, bend: bend, arcs: f.arcPts) }
            .sorted { $0.score < $1.score }
        guard let b = ref.first, b.score < 0.32 else { return nil }
        return FaceMatch(level: b.score < 0.2 && !sameSpotOtherTurn(b, ref, f) ? .good : .unsure,
                         align: alignment(b, face: f, image: image, photoNo: photoNo, k: pair.full.k),
                         scale: Double(b.s) / pair.full.k,
                         center: CGPoint(x: Double(b.cx) / pair.full.k, y: Double(b.cy) / pair.full.k),
                         imageIndex: max(0, photoNo - 1))
    }
}

// MARK: - v5.0.18 重なりの判定(OK・要確認・ずれあり)と図面の線の強調

struct FaceCheck {
    enum Verdict { case ok, check, off }
    let verdict: Verdict
    /// 図面の線と重なっていたデータの点の割合(0〜1)
    let ratio: Double
    /// データの形のまわりの図面の線だけを黒くした画像(写真全体と同じ範囲)
    let emphasis: CGImage?
    /// 図面の線と重ならなかったデータの点(mm)
    let bad: [P2]
    /// どの写真で測ったか(合わせ直したあとに古い結果を使わないため)
    let image: UIImage
    /// v5.0.62: 面の内側(線が無いはずの所)にも図面の線・文字が多い(表題欄・注記・寸法の多い所に重なった)
    var cluttered: Bool = false
}

extension FaceMatcher {
    /// 合わせた面の外形・穴・角の丸みの点が、図面の線(黒い所)の近くにあるかを数える。
    ///  曲げ線の辺は図面(外寸)と展開で長さが違うので判定に入れない(線の強調には使う)
    static func check(face f: DataFace, align al: PhotoAlignment) -> FaceCheck? {
        guard let fd = PhotoField(image: al.image, maxEdge: 1400, window: 45, c: 12) else { return nil }
        let k = fd.k
        let W = fd.w, H = fd.h
        let sMM = hypot(al.ar, al.ai) * k            // この画像で 1mm が何ピクセルか
        guard sMM > 0 else { return nil }
        func toField(_ x: Double, _ y: Double) -> (Double, Double) {
            let zr = x, zi = al.flip ? y : -y
            let wx = al.ar * zr - al.ai * zi + al.br
            let wy = al.ar * zi + al.ai * zr + al.bi
            return (wx * k, wy * k)
        }
        let cx = f.center.x, cy = f.center.y
        let judgePts: [(Double, Double)] = (f.edge + f.holeEdge + f.arcPts).map { (cx + Double($0.x), cy + Double($0.y)) }
        let bendPts: [(Double, Double)] = f.bendEdge.map { (cx + Double($0.x), cy + Double($0.y)) }
        guard judgePts.count >= 8 else { return nil }

        // 判定: 約1.2mm(少なくとも2.5ピクセル)以内に図面の線があれば「重なっている」
        //  v5.0.42: 写真の台形のゆがみ(斜めから撮った・紙が反っている)で、データ全体が少しずつずれる分は許す。
        //  点ごとに一番近い図面の線への向きを測り、まわり(面の大きさの15%以内)の点のずれの真ん中の値(最大2mm)を引いてから判定する。
        //  なめらかなずれ(ゆがみ)は引かれて消え、切り欠きの位置違いのような1か所だけのずれは残る
        let tol = Float(max(2.5, 1.2 * sMM))
        let qs: [(Double, Double)] = judgePts.map { toField($0.0, $0.1) }
        let reach = max(4, Int((3.5 * sMM).rounded()))
        var vec: [SIMD2<Float>?] = []
        vec.reserveCapacity(qs.count)
        fd.dark.withUnsafeBufferPointer { K in
            for q in qs {
                let xi = Int(q.0.rounded()), yi = Int(q.1.rounded())
                var best: SIMD2<Float>?
                var bd = Float.infinity
                if xi > -reach, yi > -reach, xi < W + reach, yi < H + reach {
                    for yy in max(0, yi - reach)...min(H - 1, max(0, yi + reach)) {
                        for xx in max(0, xi - reach)...min(W - 1, max(0, xi + reach)) where K[yy * W + xx] != 0 {
                            let dx = Float(Double(xx) - q.0), dy = Float(Double(yy) - q.1)
                            let d = dx * dx + dy * dy
                            if d < bd { bd = d; best = SIMD2<Float>(dx, dy) }
                        }
                    }
                }
                vec.append(best)
            }
        }
        let xs = qs.map { $0.0 }, ys = qs.map { $0.1 }
        let ext = max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
        let rho2 = pow(0.15 * ext, 2)
        let cap = Float(2.0 * sMM)
        var okPt = [Bool](repeating: false, count: qs.count)
        for i in qs.indices {
            guard let v = vec[i] else { continue }
            var nx: [Float] = [], ny: [Float] = []
            for j in qs.indices {
                guard let u = vec[j] else { continue }
                let dx = qs[j].0 - qs[i].0, dy = qs[j].1 - qs[i].1
                if dx * dx + dy * dy <= rho2 { nx.append(u.x); ny.append(u.y) }
            }
            var sh = SIMD2<Float>(0, 0)
            if !nx.isEmpty {
                nx.sort(); ny.sort()
                sh = SIMD2<Float>(nx[nx.count / 2], ny[ny.count / 2])
                let n = (sh.x * sh.x + sh.y * sh.y).squareRoot()
                if n > cap { sh *= cap / n }
            }
            let r = v - sh
            okPt[i] = (r.x * r.x + r.y * r.y).squareRoot() <= tol
        }
        var good = 0
        var bad: [P2] = []
        for i in judgePts.indices {
            if okPt[i] { good += 1 } else { bad.append(P2(x: judgePts[i].0, y: judgePts[i].1)) }
        }
        let ratio = Double(good) / Double(judgePts.count)
        // v5.0.42: 全体の割合が良くても、穴1つ・角の丸み1つがはっきり外れていれば「要確認」(1か所だけの間違いを見逃さない)
        var featureOff = false
        let nE = f.edge.count, nH = f.holeEdge.count
        // 角の丸み(5点ずつ)で3点以上外れている
        var a0 = nE + nH
        while a0 < judgePts.count {
            let a1 = min(judgePts.count, a0 + 5)
            if (a0..<a1).filter({ !okPt[$0] }).count >= 3 { featureOff = true }
            a0 = a1
        }
        // 穴ごと(3.5mm以内でつながった点)に6割以上外れている
        if nH > 0 {
            var lab = [Int](repeating: -1, count: nH)
            var groups: [[Int]] = []
            for i0 in 0..<nH where lab[i0] < 0 {
                var st = [i0]
                lab[i0] = groups.count
                var g: [Int] = []
                while let j = st.popLast() {
                    g.append(j)
                    let pj = f.holeEdge[j]
                    for m in 0..<nH where lab[m] < 0 {
                        let d = f.holeEdge[m] - pj
                        if d.x * d.x + d.y * d.y <= 12.25 { lab[m] = groups.count; st.append(m) }
                    }
                }
                groups.append(g)
            }
            for g in groups where g.count >= 4 {
                if Double(g.filter { !okPt[nE + $0] }.count) / Double(g.count) >= 0.6 { featureOff = true }
            }
        }
        // v5.0.62: 面の内側の点のうち、すぐ近くに図面の線・文字がある割合。
        //  正しい図に合っていれば内側はほとんど白い。表題欄・注記・寸法の多い所では、どこに置いても線が近くにあり、外形も穴も「重なった」と出てしまうので、OK にしない
        var cluttered = false
        let innerPts: [(Double, Double)] = f.inner.map { toField(cx + Double($0.x), cy + Double($0.y)) }
        if innerPts.count >= 10 {
            let rr = max(2, Int(Float(tol).rounded()))
            var hit = 0, tot = 0
            fd.dark.withUnsafeBufferPointer { K in
                for q in innerPts {
                    let xi = Int(q.0.rounded()), yi = Int(q.1.rounded())
                    guard xi >= 0, yi >= 0, xi < W, yi < H else { continue }
                    tot += 1
                    var found = false
                    outer: for yy in max(0, yi - rr)...min(H - 1, yi + rr) {
                        for xx in max(0, xi - rr)...min(W - 1, xi + rr) where K[yy * W + xx] != 0 {
                            found = true; break outer
                        }
                    }
                    if found { hit += 1 }
                }
            }
            if tot >= 10, Double(hit) / Double(tot) > 0.4 { cluttered = true }
        }
        let verdict: FaceCheck.Verdict = (ratio >= 0.9 && !featureOff && !cluttered) ? .ok : (ratio >= 0.7 ? .check : .off)

        // 強調: データの線から約3mm以内にある図面の線(黒い所)を、1ピクセル太らせて黒く
        let r = max(3, Int((3 * sMM).rounded()))
        var near = [Bool](repeating: false, count: W * H)
        for p in judgePts + bendPts {
            let q = toField(p.0, p.1)
            let x0 = Int(q.0.rounded()), y0 = Int(q.1.rounded())
            if x0 < -r || y0 < -r || x0 >= W + r || y0 >= H + r { continue }
            for yy in max(0, y0 - r)...min(H - 1, max(0, y0 + r)) {
                for xx in max(0, x0 - r)...min(W - 1, max(0, x0 + r)) {
                    near[yy * W + xx] = true
                }
            }
        }
        var rgba = [UInt8](repeating: 0, count: W * H * 4)
        for y in 0..<H {
            for x in 0..<W {
                let i = y * W + x
                guard near[i], fd.dark[i] == 1 else { continue }
                for dy in -1...1 {
                    for dx in -1...1 {
                        let xx = x + dx, yy = y + dy
                        guard xx >= 0, yy >= 0, xx < W, yy < H else { continue }
                        rgba[(yy * W + xx) * 4 + 3] = 255     // 黒(色は0のまま)・不透明
                    }
                }
            }
        }
        let img: CGImage? = rgba.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
        return FaceCheck(verdict: verdict, ratio: ratio, emphasis: img, bad: bad, image: al.image, cluttered: cluttered)
    }
}


// MARK: - v5.0.76 十字で図を合わせる画面

/// 写真を指で広げて動かし、画面の真ん中の赤い十字を図の真ん中に合わせて「ここで合わせる」を押す。
///  拡大した状態で正確に場所を決められる(タップの位置ずれ・拡大中にタップが効かない、の対策)
struct PhotoPickView: View {
    let images: [UIImage]
    let startIndex: Int
    let title: String
    var note: String?
    var working: Bool
    let onPick: (Int, CGPoint) -> Void
    let onCancel: () -> Void

    @State private var index = 0
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var started = false

    private var image: UIImage? { images.indices.contains(index) ? images[index] : images.first }

    var body: some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.headline).foregroundStyle(.orange)
                .multilineTextAlignment(.center).padding(.horizontal).padding(.top, 8)
            if images.count > 1 {
                Picker("写真", selection: $index) {
                    ForEach(images.indices, id: \.self) { Text("写真\($0 + 1)").tag($0) }
                }
                .pickerStyle(.segmented).padding(.horizontal)
                .onChange(of: index) { _, _ in reset() }
            }
            if let img = image {
                GeometryReader { geo in
                    let W = geo.size.width, H = geo.size.height
                    let iw = max(img.size.width, 1), ih = max(img.size.height, 1)
                    let fitK = min(W / iw, H / ih)
                    ZStack {
                        Color.black
                        Image(uiImage: img)
                            .resizable()
                            .frame(width: iw * fitK, height: ih * fitK)
                            .scaleEffect(scale)
                            .offset(offset)
                        crosshair.position(x: W / 2, y: H / 2).allowsHitTesting(false)
                    }
                    .frame(width: W, height: H)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(
                        MagnifyGesture()
                            .onChanged { v in
                                let s = min(max(lastScale * v.magnification, 1), 30)
                                // 十字の所を中心に拡大する
                                offset = CGSize(width: lastOffset.width * s / lastScale, height: lastOffset.height * s / lastScale)
                                scale = s
                            }
                            .onEnded { _ in lastScale = scale; lastOffset = offset }
                            .simultaneously(with: DragGesture(minimumDistance: 2)
                                .onChanged { v in
                                    offset = CGSize(width: lastOffset.width + v.translation.width,
                                                    height: lastOffset.height + v.translation.height)
                                }
                                .onEnded { _ in lastOffset = offset })
                    )
                    // 2回タップした所を十字の所へ持ってきて、2倍に拡大する
                    .onTapGesture(count: 2) { loc in
                        let dx = loc.x - W / 2, dy = loc.y - H / 2
                        let ns = min(scale * 2, 30)
                        offset = CGSize(width: (offset.width - dx) * ns / scale, height: (offset.height - dy) * ns / scale)
                        scale = ns
                        lastScale = scale; lastOffset = offset
                    }
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 8) {
                            if let note {
                                Text(note).font(.caption.bold()).foregroundStyle(.red)
                                    .padding(6).background(.black.opacity(0.7)).clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            HStack(spacing: 14) {
                                Button { zoom(by: 0.5) } label: { Image(systemName: "minus.magnifyingglass").font(.title2) }
                                Button { zoom(by: 2) } label: { Image(systemName: "plus.magnifyingglass").font(.title2) }
                                Button {
                                    // 十字の下の写真の位置(写真のポイント)
                                    let k = fitK * scale
                                    let px = CGPoint(x: iw / 2 - offset.width / k, y: ih / 2 - offset.height / k)
                                    guard px.x >= 0, px.y >= 0, px.x <= iw, px.y <= ih else { return }
                                    onPick(index, px)
                                } label: {
                                    Label(working ? "合わせています…" : "ここで合わせる", systemImage: "scope")
                                        .font(.headline).padding(.horizontal, 6)
                                }
                                .buttonStyle(.borderedProminent).tint(.red)
                                .disabled(working)
                            }
                            .padding(10).background(.black.opacity(0.6)).clipShape(Capsule())
                        }
                        .padding(.bottom, 12)
                    }
                }
            }
            Text("2本の指で広げて拡大、1本の指で動かします。2回タップした所が十字の所に来ます")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal)
            Button("やめる") { onCancel() }.font(.subheadline).padding(.bottom, 8)
        }
        .background(Color(white: 0.1).ignoresSafeArea())
        .onAppear {
            guard !started else { return }
            started = true
            index = images.indices.contains(startIndex) ? startIndex : 0
        }
    }

    private var crosshair: some View {
        ZStack {
            Rectangle().fill(Color.red).frame(width: 2, height: 60)
            Rectangle().fill(Color.red).frame(width: 60, height: 2)
            Circle().stroke(Color.red, lineWidth: 2).frame(width: 26, height: 26)
        }
        .shadow(color: .white, radius: 1)
    }

    private func zoom(by f: CGFloat) {
        let ns = min(max(scale * f, 1), 30)
        offset = CGSize(width: offset.width * ns / scale, height: offset.height * ns / scale)
        scale = ns
        lastScale = scale; lastOffset = offset
    }

    private func reset() { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero }
}
