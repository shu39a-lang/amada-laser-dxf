import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MessageUI

/// ③ DXFファイルを作る(できたファイルの中身を確認してから送る)
struct ExportView: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var files: [Exporter.ExportedFile] = []
    @State private var skipped: [String] = []
    @State private var made = false
    @State private var showShare = false
    @State private var zoom: Exporter.ExportedFile?
    /// v4.0: できたDXFファイルそのものを開いて見る
    @State private var viewingDXF: DXFFileRef?
    /// v4.5.1: DXFをメールで送る
    @AppStorage(MailSettings.enabledKey) private var mailOn = false
    @AppStorage(MailSettings.recipientsKey) private var mailRecipientsText = ""
    @State private var showMail = false
    @State private var mailNote: String?
    @State private var autoMailDone = false
    /// v4.5.2: DXFができたら「今送る/今は送らない」を聞く
    @State private var askMail = false
    /// v5.0.28: 日付ごとにまとめてメールで送る
    @State private var showDailyMail = false
    /// v5.0.32: DXFを探してまとめて送る
    @State private var showFinder = false

    var body: some View {
        List {
            Section {
                StepHeader(number: 3, title: "DXFファイル")
                if made {
                    Text(files.isEmpty ? "作れたファイルはありません" : "\(files.count)個のファイルができました。形を確かめてから送ってください。")
                        .font(.subheadline)
                }
            }
            if made && !files.isEmpty {
                // v3.5: 「ファイル」アプリに自動で保存した場所
                Section {
                    HStack {
                        Text("会社名").foregroundStyle(.secondary)
                        TextField("例: 日新電子工業", text: companyBinding)
                    }
                    // v4.0: 会社名が空のときは、未確定のフォルダに入ることを知らせる
                    if companyBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("会社名が入っていないため「会社名未確定」のフォルダに保存しました。会社名を入れて「この会社名で保存し直す」を押してください")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    let folders = Array(Set(files.compactMap(\.savedFolder))).sorted()
                    if folders.isEmpty {
                        Text("「ファイル」アプリへの保存に失敗しました").foregroundStyle(.red).font(.footnote)
                    } else {
                        // v3.8: タップすると「ファイル」アプリでそのフォルダを開く
                        ForEach(folders, id: \.self) { f in
                            Button {
                                openInFiles(f)
                            } label: {
                                HStack {
                                    Label(f, systemImage: "folder.fill").font(.footnote)
                                    Spacer()
                                    Text("開く").font(.footnote.bold())
                                }
                            }
                        }
                    }
                    Button("この会社名で保存し直す") { make() }
                        .font(.footnote)
                } header: {
                    Text("iPhoneに自動で保存しました")
                } footer: {
                    Text("「ファイル」アプリ → このiPhone内 → SHEET MASTER(アプリのアイコン付きのフォルダ)→ DXF → 会社 → 素材 → 板厚 のフォルダに入っています。フォルダ名をタップすると「ファイル」アプリで開きます。会社名が違っていたら直して「保存し直す」を押してください。")
                }
            }
            if !files.isEmpty {
                Section("できたファイル") {
                    ForEach(files) { f in
                        HStack(spacing: 12) {
                            PartPreview(built: f.built, showLabels: false)
                                .frame(width: 96, height: 70)
                                .onTapGesture { zoom = f }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title).font(.subheadline.bold()).lineLimit(2)
                                Text("\(Fmt.num(f.built.width)) × \(Fmt.num(f.built.height)) mm ・ 穴\(f.built.holeLabels.count)個 ・ \(f.quantity)枚")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(f.url.lastPathComponent).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                // v4.0: DXFファイルそのものを読み込んで表示する
                                Button {
                                    viewingDXF = DXFFileRef(url: f.url)
                                } label: {
                                    Label("DXFを見る", systemImage: "doc.viewfinder").font(.caption.bold())
                                }
                                .buttonStyle(.smRaised)
                            }
                        }
                    }
                }
                // v5.0.64: DXFの自動チェック(AIなし・無料)
                DXFCheckSection(files: files) { $0.thickness }
                Section {
                    // v5.0.32: 保存したDXFを条件で探して、まとめて送る画面を開く(今作ったDXFは最初から選んでおく)
                    // v5.0.33: 最初の画面と同じ立体の金のボタンに
                    Button {
                        showFinder = true
                    } label: {
                        GoldWideButtonLabel(title: "DXFを探してまとめて送る", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.smPress)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("保存してあるDXFを、会社・素材・板厚・作った日・図番などで探して選び、まとめてメールやOneDrive・LINEなどで送れます(今作ったDXFは最初から選んであります)。")
                }
                mailSection
            }
            if !skipped.isEmpty {
                Section("作れなかった部品") {
                    ForEach(skipped, id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }
                    Text("前の画面で「確認・変更」(板厚の入力など)か「指示して読み直す」をしてから、もう一度作ってください。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                // v4.0: これまでに保存したDXFを一覧から開いて見る
                NavigationLink("保存したDXFを見る") { SavedDXFListView() }
                NavigationLink("会社のパソコンへの送り方") { TransferGuideView() }
            }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("DXFファイル")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            make()
            openMailAutomatically()
        }
        .navigationDestination(isPresented: $showDailyMail) { DailyDXFMailView() }
        .navigationDestination(isPresented: $showFinder) { DXFFinderView(preselect: finderPreselect) }
        // v5.0.27: 見やすい自前の枠(緑系)。オレンジは使わない
        .overlay {
            if askMail {
                MailAskPopup(
                    recipients: MailSettings.parse(mailRecipientsText),
                    dayFolder: Exporter.dayFolderName(),
                    onSend: {
                        askMail = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { openMail() }
                    },
                    onLater: {
                        askMail = false
                        mailNote = DailyDXF.laterText
                    }
                )
            }
        }
        .sheet(isPresented: $showShare) { ShareSheet(items: files.map(\.url)) }
        .sheet(isPresented: $showMail) {
            MailComposer(
                recipients: MailSettings.parse(mailRecipientsText),
                subject: DXFMail.subject(drawing: drawing, fileCount: files.count),
                body: DXFMail.body(drawing: drawing, files: files),
                attachments: files.map(\.url)
            ) { result in
                showMail = false
                mailNote = MailSettings.resultText(result)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $viewingDXF) { r in DXFFileView(url: r.url) }
        .sheet(item: $zoom) { f in
            // v2.9: ここからも見比べられるようにする(勝手違いは写真と左右が逆なので除く)
            if f.title.contains("勝手違い") {
                FullPreviewView(title: f.title, built: f.built)
            } else {
                FullPreviewView(title: f.title, built: f.built, loadImages: {
                    guard let d = store.drawings.first(where: { $0.id == drawingID }) else { return [] }
                    return d.imageFiles.compactMap { store.loadImage($0) }
                }, drawingScale: drawing?.drawingScale)
            }
        }
    }

    private var drawing: DrawingRecord? { store.drawings.first(where: { $0.id == drawingID }) }

    /// v5.0.32: 今作ったDXF(会社/素材/板厚/ファイル名)
    private var finderPreselect: Set<String> {
        Set(files.compactMap { f in
            guard let folder = f.savedFolder else { return nil }
            let rel = folder.hasPrefix("DXF/") ? String(folder.dropFirst(4)) : folder
            return rel + "/" + f.url.lastPathComponent
        })
    }

    /// v4.5.1: メールで送る(ボタン)と、送り先の設定
    @ViewBuilder
    private var mailSection: some View {
        let recipients = MailSettings.parse(mailRecipientsText)
        Section {
            Button {
                openMail()
            } label: {
                HStack {
                    Spacer()
                    Label("メールで送る", systemImage: "envelope.fill").font(.title3.bold())
                    Spacer()
                }
                .padding(.vertical, 8)
            }
            .buttonStyle(.smRaisedProminent)
            // v5.0.27: 薄い緑(上の「まとめて送る・保存する」は濃い緑)
            .tint(MailColors.light)
            .foregroundStyle(MailColors.darkText)
            .disabled(recipients.isEmpty)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            // v5.0.28: 「メールで送る」の下に、日付ごとにまとめて送るボタン(濃い緑)
            Button { showDailyMail = true } label: {
                HStack {
                    Spacer()
                    Label("日付ごとにまとめてメールで送る", systemImage: "paperplane.fill")
                        .font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                }
                .padding(.vertical, 8)
            }
            .buttonStyle(.smRaisedProminent)
            .tint(MailColors.dark)
            .foregroundStyle(Color.white)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
            if let mailNote {
                Text(mailNote).font(.footnote.bold())
                    .foregroundStyle(mailNote.contains("送れません") || mailNote.contains("開けません") ? MailColors.warnText : MailColors.light)
            }
            NavigationLink {
                MailSettingsView()
            } label: {
                Label("メール送信の設定(送り先・オン/オフ)", systemImage: "gearshape.fill").font(.subheadline.bold())
            }
        } header: {
            Text("メール")
        } footer: {
            if recipients.isEmpty {
                Text("送り先がまだ登録されていません。ホーム画面の下方「メール送信の設定」で登録してください。")
            } else {
                Text(mailFooterText(recipients))
            }
        }
    }

    /// v4.5.1: 送り先・DXFの添付が入ったメール画面を開く(送信は利用者が押す)
    private func openMail() {
        guard !files.isEmpty else { return }
        guard !MailSettings.parse(mailRecipientsText).isEmpty else {
            mailNote = "送り先が登録されていません。「メール送信の設定」で登録してください"
            return
        }
        guard MailSettings.canSendMail else {
            mailNote = MailSettings.notReadyText
            return
        }
        showMail = true
    }

    /// v5.0.0: メールの欄の説明(長い式は分けて書く。まとめて書くと型の判断に時間がかかりビルドできない)
    private func mailFooterText(_ recipients: [String]) -> String {
        let state: String = mailOn ? "DXFを作ったら送るか聞く:オン" : "DXFを作ったら送るか聞く:オフ(ボタンを押したときだけ作ります)"
        let to: String = "送り先: " + recipients.joined(separator: "、")
        let folder: String = "このDXFは今日のフォルダ(日付ごとのDXF/" + Exporter.dayFolderName() + ")にも入っています。"
        return [state, to, folder].joined(separator: "\n")
    }

    /// v4.5.2: 設定がオンなら、DXFができたときに一度だけ「今送る/今は送らない」を聞く
    private func openMailAutomatically() {
        guard MailSettings.isActive, !autoMailDone, !files.isEmpty else { return }
        autoMailDone = true
        // 画面の切り替えが終わってから聞く
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { askMail = true }
    }

    private var companyBinding: Binding<String> {
        Binding(
            get: { store.drawings.first(where: { $0.id == drawingID })?.company ?? "" },
            set: { v in
                if let di = store.drawings.firstIndex(where: { $0.id == drawingID }) {
                    store.drawings[di].company = v
                    store.save()
                }
            }
        )
    }

    /// v3.8: 保存したフォルダ(DXF/会社/素材/板厚)を「ファイル」アプリで開く
    private func openInFiles(_ folder: String) {
        let dir = Exporter.dxfRoot.deletingLastPathComponent().appendingPathComponent(folder, isDirectory: true)
        let path = dir.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? dir.path
        if let url = URL(string: "shareddocuments://" + path) {
            UIApplication.shared.open(url)
        }
    }

    private func make() {
        guard let d = store.drawings.first(where: { $0.id == drawingID }) else { return }
        let items = d.parts.filter { $0.process == .laser && $0.include }.map { Exporter.Item(drawing: d, part: $0) }
        let r = Exporter.exportFiles(items: items, settings: store.settings)
        files = r.files
        skipped = r.skipped
        made = true
        // v5.0.64: AIの読み取りと比べて、作業者が直した所を「お手本」として記録する
        Lessons.collect(d, settings: store.settings)
    }
}


// MARK: - v4.0 DXFファイルを見る
//
// 保存したDXFファイルそのものを読み込んで描く(アプリの中の形ではなく、会社のパソコンに送られるファイルの中身)。
// 読めるのは LINE / ARC / CIRCLE(このアプリが書き出す形)。

struct DXFFileRef: Identifiable, Hashable {
    let url: URL
    var id: String { url.path }
}

enum DXFReader {
    struct Loaded {
        var built = BuiltPart()
        var lines = 0
        var arcs = 0
        var circles = 0
        /// v4.0: ポリライン(LWPOLYLINE / POLYLINE)の数
        var polylines = 0
        /// v4.0: 表示できない図形(SPLINE・楕円・ブロックなど)の数
        var unsupported = 0
    }

    /// ポリラインを組み立てる途中の状態
    private struct PolyState {
        var layer: String
        var closed: Bool
        var verts: [(P2, Double)]
    }

    static func load(_ url: URL) -> Loaded? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .shiftJIS)
                ?? String(data: data, encoding: .ascii) else { return nil }
        let raw = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        // グループコードと値の組
        var pairs: [(Int, String)] = []
        var i = 0
        while i + 1 < raw.count {
            if let c = Int(raw[i].trimmingCharacters(in: .whitespaces)) {
                pairs.append((c, raw[i + 1].trimmingCharacters(in: .whitespaces)))
            }
            i += 2
        }

        // ENTITIES セクションの図形を、種類と中身(グループコードの列)に分ける
        var ents: [(String, [(Int, String)])] = []
        var inEntities = false
        var cur: String? = nil
        var buf: [(Int, String)] = []
        for (c, s) in pairs {
            if c == 0 {
                if inEntities, let t = cur { ents.append((t, buf)) }
                cur = nil
                buf = []
                if s == "ENDSEC" { inEntities = false }
                else if inEntities { cur = s }
                continue
            }
            if !inEntities && c == 2 && s == "ENTITIES" { inEntities = true; continue }
            if inEntities && cur != nil { buf.append((c, s)) }
        }

        var out = Loaded()
        var segs: [(Seg, String)] = []
        func num(_ e: [(Int, String)], _ code: Int) -> Double? {
            e.first(where: { $0.0 == code }).flatMap { Double($0.1) }
        }
        func str(_ e: [(Int, String)], _ code: Int) -> String? {
            e.first(where: { $0.0 == code })?.1
        }
        func addPoly(_ verts: [(P2, Double)], closed: Bool, layer: String) {
            let n = verts.count
            guard n >= 2 else { return }
            let last = closed ? n : n - 1
            for k in 0..<last {
                let a = verts[k].0
                let bulge = verts[k].1
                let b = verts[(k + 1) % n].0
                if abs(bulge) < 1e-9 {
                    segs.append((.line(a, b), layer))
                } else if let arc = bulgeArc(a, b, bulge) {
                    segs.append((arc, layer))
                }
            }
            out.polylines += 1
        }
        var poly: PolyState? = nil
        for (t, e) in ents {
            let layer = str(e, 8) ?? "0"
            switch t {
            case "LINE":
                segs.append((.line(P2(x: num(e, 10) ?? 0, y: num(e, 20) ?? 0),
                                   P2(x: num(e, 11) ?? 0, y: num(e, 21) ?? 0)), layer))
                out.lines += 1
            case "ARC":
                segs.append((.arc(center: P2(x: num(e, 10) ?? 0, y: num(e, 20) ?? 0), r: num(e, 40) ?? 0,
                                  startDeg: num(e, 50) ?? 0, endDeg: num(e, 51) ?? 0), layer))
                out.arcs += 1
            case "CIRCLE":
                segs.append((.circle(center: P2(x: num(e, 10) ?? 0, y: num(e, 20) ?? 0), r: num(e, 40) ?? 0), layer))
                out.circles += 1
            case "LWPOLYLINE":
                var verts: [(P2, Double)] = []
                var x: Double? = nil
                for (c, s) in e {
                    if c == 10 {
                        x = Double(s)
                    } else if c == 20, let xv = x, let yv = Double(s) {
                        verts.append((P2(x: xv, y: yv), 0))
                        x = nil
                    } else if c == 42, let b = Double(s), !verts.isEmpty {
                        verts[verts.count - 1].1 = b
                    }
                }
                let flags = Int(str(e, 70) ?? "0") ?? 0
                addPoly(verts, closed: flags & 1 == 1, layer: layer)
            case "POLYLINE":
                let flags = Int(str(e, 70) ?? "0") ?? 0
                poly = PolyState(layer: layer, closed: flags & 1 == 1, verts: [])
            case "VERTEX":
                if poly != nil, let x = num(e, 10), let y = num(e, 20) {
                    poly?.verts.append((P2(x: x, y: y), num(e, 42) ?? 0))
                }
            case "SEQEND":
                if let p = poly { addPoly(p.verts, closed: p.closed, layer: p.layer) }
                poly = nil
            case "TEXT", "MTEXT", "DIMENSION", "POINT", "HATCH", "LEADER", "SOLID":
                break   // 文字・寸法などは切断形状ではないので描かない
            default:
                out.unsupported += 1   // SPLINE・ELLIPSE・INSERT(ブロック)など
            }
        }
        guard !segs.isEmpty else { return nil }

        // 全体の範囲(円弧のふくらみも含める)
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        func add(_ x: Double, _ y: Double) {
            minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
        }
        func norm(_ d: Double) -> Double { var x = d.truncatingRemainder(dividingBy: 360); if x < 0 { x += 360 }; return x }
        for (sg, _) in segs {
            switch sg {
            case .line(let a, let b):
                add(a.x, a.y); add(b.x, b.y)
            case .circle(let c, let r):
                add(c.x - r, c.y - r); add(c.x + r, c.y + r)
            case .arc(let c, let r, let s0, let e0):
                let span = norm(e0 - s0)
                for a in [s0, e0] { add(c.x + r * cos(a * .pi / 180), c.y + r * sin(a * .pi / 180)) }
                for q in [0.0, 90, 180, 270] where norm(q - s0) <= span {
                    add(c.x + r * cos(q * .pi / 180), c.y + r * sin(q * .pi / 180))
                }
            }
        }
        // 左下を (0,0) にそろえて描く
        func sh(_ p: P2) -> P2 { P2(x: p.x - minX, y: p.y - minY) }
        for (sg, layer) in segs {
            let bend = layer.uppercased() == "BEND"
            switch sg {
            case .line(let a, let b):
                let n = Seg.line(sh(a), sh(b))
                if bend { out.built.bendLines.append(n) } else { out.built.outline.append(n) }
            case .arc(let c, let r, let s0, let e0):
                let n = Seg.arc(center: sh(c), r: r, startDeg: s0, endDeg: e0)
                if bend { out.built.bendLines.append(n) } else { out.built.outline.append(n) }
            case .circle(let c, let r):
                let p = sh(c)
                out.built.holes.append(.circle(center: p, r: r))
                out.built.holeLabels.append(HoleLabel(pos: p, text: "φ" + Fmt.num((r * 2 * 100).rounded() / 100),
                                                      position: "(\(Fmt.num((p.x * 10).rounded() / 10)), \(Fmt.num((p.y * 10).rounded() / 10)))",
                                                      boxW: r * 2, boxH: r * 2))
            }
        }
        out.built.width = maxX - minX
        out.built.height = maxY - minY
        return out
    }

    /// ポリラインのふくらみ(bulge)付きの辺を円弧にする。bulge = tan(中心角/4)、正なら反時計回り
    static func bulgeArc(_ a: P2, _ b: P2, _ bulge: Double) -> Seg? {
        let dx = b.x - a.x, dy = b.y - a.y
        let chord = (dx * dx + dy * dy).squareRoot()
        guard chord > 1e-9 else { return nil }
        let theta = 4 * atan(abs(bulge))
        let r = chord / (2 * sin(theta / 2))
        let h = r * cos(theta / 2)
        let mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2
        let nx = -dy / chord, ny = dx / chord
        let sgn: Double = bulge > 0 ? 1 : -1
        let cx = mx + sgn * h * nx, cy = my + sgn * h * ny
        var s = atan2(a.y - cy, a.x - cx) * 180 / .pi
        var e = atan2(b.y - cy, b.x - cx) * 180 / .pi
        if bulge < 0 { swap(&s, &e) }   // Seg の円弧は反時計回り(始点→終点)
        return .arc(center: P2(x: cx, y: cy), r: r, startDeg: DXFWriter.normDeg(s), endDeg: DXFWriter.normDeg(e))
    }
}

/// 1つのDXFファイルを開いて見る
struct DXFFileView: View {
    let url: URL
    private let loaded: DXFReader.Loaded?
    @Environment(\.dismiss) private var dismiss
    @State private var showFull = false
    @State private var showShare = false

    init(url: URL) {
        self.url = url
        self.loaded = DXFReader.load(url)
    }

    var body: some View {
        NavigationStack {
            List {
                if let l = loaded {
                    Section {
                        PartPreview(built: l.built, showLabels: true)
                            .frame(height: 300)
                            .contentShape(Rectangle())
                            .onTapGesture { showFull = true }
                        Text("大きさ \(Fmt.num(l.built.width)) × \(Fmt.num(l.built.height)) mm").font(.subheadline.bold())
                        Text("線 \(l.lines)本・円弧 \(l.arcs)個・円 \(l.circles)個").font(.footnote)
                    } footer: {
                        Text("DXFファイルそのものを読み込んで描いています(会社のパソコンに送るファイルと同じ中身)。図をタップすると拡大できます。")
                    }
                    if !l.built.holeLabels.isEmpty {
                        Section("円(丸穴)の位置(左下が0,0)") {
                            ForEach(Array(l.built.holeLabels.enumerated()), id: \.offset) { p in
                                HStack {
                                    Text(p.element.text).bold()
                                    Spacer()
                                    Text(p.element.position).monospacedDigit()
                                }
                                .font(.footnote)
                            }
                        }
                    }
                    Section {
                        Button { showShare = true } label: {
                            Label("このファイルを送る・保存する", systemImage: "square.and.arrow.up")
                        }
                    }
                } else {
                    Text("このDXFファイルを読み込めませんでした").foregroundStyle(.red)
                }
            }
            .smScreen()
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } }
            }
            .sheet(isPresented: $showFull) {
                if let l = loaded { FullPreviewView(title: url.lastPathComponent, built: l.built) }
            }
            .sheet(isPresented: $showShare) { ShareSheet(items: [url]) }
        }
    }
}

/// 「ファイル」アプリに保存したDXF(DXF → 会社 → 素材 → 板厚)の一覧
struct SavedDXFListView: View {
    struct FileItem: Identifiable {
        let url: URL
        let date: Date
        var id: String { url.path }
    }
    struct Folder: Identifiable {
        let name: String
        var files: [FileItem]
        var id: String { name }
    }
    @State private var folders: [Folder] = []
    @State private var viewing: DXFFileRef?
    /// v4.0: パソコンなど、ほかの場所のDXFを開いて見る
    @State private var pickingOther = false
    @State private var otherError: String?

    var body: some View {
        List {
            Section {
                Button {
                    pickingOther = true
                } label: {
                    Label("ほかの場所のDXFを開いて見る", systemImage: "folder")
                }
                if let e = otherError { Text(e).font(.footnote).foregroundStyle(.orange) }
            } footer: {
                Text("OneDrive・Googleドライブ・iCloud・「ファイル」アプリにあるDXF(パソコンで作ったものなど)を開いて表示します。図面の部品として一緒にしておくときは、図面の「② 形を確かめる」の「パソコンで作ったDXFを取り込む」を使ってください。")
            }
            if folders.isEmpty {
                Text("保存したDXFはまだありません。「③ DXFファイル」を開くと、ここに保存されます。")
                    .font(.footnote)
            }
            ForEach(folders) { f in
                Section(f.name) {
                    ForEach(f.files) { item in
                        Button {
                            viewing = DXFFileRef(url: item.url)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.url.lastPathComponent).font(.footnote.monospaced()).lineLimit(2)
                                Text(Self.dateText(item.date)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .smScreen()
        .navigationTitle("保存したDXF")
        .onAppear(perform: reload)
        .refreshable { reload() }
        .sheet(item: $viewing) { r in DXFFileView(url: r.url) }
        .fileImporter(isPresented: $pickingOther, allowedContentTypes: [ImportedDXF.contentType]) { result in
            openOther(result)
        }
    }

    /// v4.0: 選んだDXFを一時フォルダにコピーして開く(元のファイルは変えない)
    private func openOther(_ result: Result<URL, Error>) {
        otherError = nil
        guard case .success(let src) = result else { otherError = "ファイルを選べませんでした"; return }
        let access = src.startAccessingSecurityScopedResource()
        defer { if access { src.stopAccessingSecurityScopedResource() } }
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(src.lastPathComponent)
        try? FileManager.default.removeItem(at: dst)
        guard let data = try? Data(contentsOf: src), (try? data.write(to: dst)) != nil else {
            otherError = "ファイルを読み込めませんでした"
            return
        }
        guard DXFReader.load(dst) != nil else {
            otherError = "このDXFは表示できませんでした(線・円弧・円・ポリラインのDXFに対応しています)"
            return
        }
        viewing = DXFFileRef(url: dst)
    }

    private func reload() {
        let root = Exporter.dxfRoot
        let fm = FileManager.default
        var dict: [String: [FileItem]] = [:]
        if let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) {
            for case let u as URL in en where u.pathExtension.lowercased() == "dxf" {
                let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                let dir = u.deletingLastPathComponent().standardizedFileURL.path
                let base = root.standardizedFileURL.path
                var rel = dir.hasPrefix(base) ? String(dir.dropFirst(base.count)) : dir
                if rel.hasPrefix("/") { rel.removeFirst() }
                let key = rel.isEmpty ? "DXF" : rel.replacingOccurrences(of: "/", with: " / ")
                dict[key, default: []].append(FileItem(url: u, date: date))
            }
        }
        folders = dict.keys.sorted().map { k in
            Folder(name: k, files: (dict[k] ?? []).sorted { $0.date > $1.date })
        }
    }

    private static func dateText(_ d: Date) -> String {
        guard d != Date.distantPast else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f.string(from: d)
    }
}


// MARK: - v4.0 材質・板厚ごとにまとめて出す
//
// 何枚かの図面の部品を、同じ材質・板厚ごとに集めて、1回でDXFを作って送る(割付はアマダ側でまとめて行う)。
// 図面ごとに作るのとは別に、ここから材質・板厚の単位で送れる。

/// 材質・板厚ごとの一覧
struct BatchExportView: View {
    @Environment(AppStore.self) private var store
    @State private var includeProcessed = false

    var body: some View {
        let targets = store.drawings.filter { $0.reviewPending != true && (includeProcessed || $0.processed != true) }
        let groups = Exporter.groups(targets)
            // v5.0.2: 確認していない部品は出さない(加工済みの図面は前に作ったものなので出す)
            .map { g in Exporter.ExportGroup(key: g.key, items: g.items.filter { $0.part.include && (!$0.part.needsCheck || $0.drawing.processed == true) }) }
            .filter { !$0.items.isEmpty }
        List {
            Section {
                Toggle("加工済みの図面も含める", isOn: $includeProcessed)
            } footer: {
                Text("同じ材質・板厚の部品を、図面をまたいでまとめます。押すと、その材質・板厚の部品の一覧とDXFの作成に進みます。「確認・変更」で「すべて確認しました」を押した部品だけが入ります。")
            }
            if groups.isEmpty {
                Text("まとめられる部品がありません(展開まで済んだ図面の、レーザーの部品が対象です)。").font(.footnote)
            }
            ForEach(groups) { g in
                NavigationLink {
                    BatchGroupView(key: g.key, includeProcessed: includeProcessed)
                } label: {
                    BatchGroupRow(group: g)
                }
            }
        }
        .smScreen()
        .navigationTitle("材質・板厚ごと")
    }
}

/// 一覧の1行(材質・板厚、部品の種類・合計枚数・図面の数)
struct BatchGroupRow: View {
    let group: Exporter.ExportGroup

    var body: some View {
        let drawings = Set(group.items.map { $0.drawing.id }).count
        VStack(alignment: .leading, spacing: 3) {
            Text(group.key).font(.title3.bold())
            Text("部品\(group.items.count)種・合計\(Exporter.sheetCount(group.items))枚・図面\(drawings)枚")
                .font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

/// 1つの材質・板厚の部品を選んで、まとめてDXFを作って送る
struct BatchGroupView: View {
    @Environment(AppStore.self) private var store
    let key: String
    let includeProcessed: Bool
    /// 外した部品(初めは全部選んだ状態)
    @State private var unselected: Set<UUID> = []
    @State private var files: [Exporter.ExportedFile] = []
    @State private var skipped: [String] = []
    @State private var showShare = false
    @State private var made = false
    /// v4.5.1: DXFをメールで送る
    @AppStorage(MailSettings.recipientsKey) private var mailRecipientsText = ""
    @State private var showMail = false
    @State private var mailNote: String?

    private var items: [Exporter.Item] {
        let targets = store.drawings.filter { $0.reviewPending != true && (includeProcessed || $0.processed != true) }
        return Exporter.groups(targets).first(where: { $0.key == key })?.items
            .filter { $0.part.include && (!$0.part.needsCheck || $0.drawing.processed == true) } ?? []
    }

    var body: some View {
        let all = items
        let chosen = all.filter { !unselected.contains($0.id) }
        List {
            Section {
                Text(key).font(.title3.bold())
                Text("選んだ部品 \(chosen.count)種・合計\(Exporter.sheetCount(chosen))枚(勝手違いを含む)")
                    .font(.subheadline.bold())
            }
            Section("部品(タップで選ぶ・外す)") {
                ForEach(all) { it in
                    Button {
                        if unselected.contains(it.id) { unselected.remove(it.id) } else { unselected.insert(it.id) }
                        made = false
                    } label: {
                        BatchItemRow(item: it, on: !unselected.contains(it.id), settings: store.settings)
                    }
                }
            }
            Section {
                Button {
                    let r = Exporter.exportFiles(items: chosen, settings: store.settings)
                    files = r.files
                    skipped = r.skipped
                    made = true
                    // v4.5.1: メールがオンなら、メール画面を開く(できなければ今までどおり送る画面)
                    if !files.isEmpty {
                        if MailSettings.isActive && MailSettings.canSendMail {
                            showMail = true
                        } else {
                            showShare = true
                        }
                    }
                } label: {
                    HStack {
                        Spacer()
                        Label("選んだ部品のDXFを作って送る", systemImage: "square.and.arrow.up").font(.headline)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.smRaisedProminent)
                .foregroundStyle(Theme.red)
                .disabled(chosen.isEmpty)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("DXFは「ファイル」アプリの DXF → 会社 → 素材 → 板厚 のフォルダにも保存されます。")
            }
            if made {
                Section("できたファイル") {
                    Text("\(files.count)個のファイルを作りました").font(.footnote)
                    ForEach(skipped, id: \.self) { Text($0).font(.footnote).foregroundStyle(.red) }
                    if !files.isEmpty {
                        Button("もう一度送る・保存する") { showShare = true }
                        Button("メールで送る") {
                            if MailSettings.parse(mailRecipientsText).isEmpty {
                                mailNote = "送り先が登録されていません。「メール送信の設定」で登録してください"
                            } else if !MailSettings.canSendMail {
                                mailNote = MailSettings.notReadyText
                            } else {
                                showMail = true
                            }
                        }
                        if let mailNote {
                            Text(mailNote).font(.footnote)
                        }
                        NavigationLink("メール送信の設定(送り先・オン/オフ)") { MailSettingsView() }
                        Button("この部品の図面を、まとめて加工済みにする") { markProcessed(chosen) }
                    }
                }
            }
        }
        .smScreen()
        .navigationTitle("まとめて出す")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showShare) { ShareSheet(items: files.map(\.url)) }
        .sheet(isPresented: $showMail) {
            MailComposer(
                recipients: MailSettings.parse(mailRecipientsText),
                subject: DXFMail.batchSubject(key: key, fileCount: files.count,
                                              sheets: Exporter.sheetCount(items.filter { !unselected.contains($0.id) })),
                body: DXFMail.body(drawing: nil, files: files),
                attachments: files.map(\.url)
            ) { result in
                showMail = false
                mailNote = MailSettings.resultText(result)
            }
            .ignoresSafeArea()
        }
    }

    private func markProcessed(_ chosen: [Exporter.Item]) {
        let ids = Set(chosen.map { $0.drawing.id })
        for i in store.drawings.indices where ids.contains(store.drawings[i].id) {
            store.drawings[i].processed = true
            store.drawings[i].processedAt = Date()
        }
        store.save()
    }
}

/// まとめて出す画面の部品の1行
struct BatchItemRow: View {
    let item: Exporter.Item
    let on: Bool
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.title3)
            PartPreview(built: Geometry.build(part: item.part, settings: settings), showLabels: false)
                .frame(width: 70, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.part.partKey) \(item.part.name)").font(.subheadline.bold()).lineLimit(2)
                Text(item.drawing.drawingNumber + (item.drawing.company.map { "・" + $0 } ?? ""))
                    .font(.caption).lineLimit(1)
                Text("\(item.part.sheetCount)枚" + (item.part.mirrorPair ? "(勝手違い含む)" : ""))
                    .font(.caption)
            }
            Spacer()
        }
    }
}


// MARK: - v4.5.2 日付ごとのフォルダのDXFを、まとめてメールで送る
//
// DXFは作った日ごとのフォルダ(「ファイル」アプリ → SHEET MASTER → 日付ごとのDXF → 2026-12-02)にも入る。
// 1日〜2日分をためておき、日付を選んで1通のメールにまとめて送る。

enum DailyDXF {
    /// 送信済みにした日付(改行区切り)
    static let sentKey = "dxfDailySentDays"

    // v5.0.30: いただいた文のとおりに
    static let laterText = "今は送りませんでした。DXFは今日のフォルダにたまっています。ホーム画面の下方「日付ごとにまとめてメールで送る」か、この上のボタンから送信してください。"

    struct Day: Identifiable {
        let name: String
        let files: [URL]
        var id: String { name }
    }

    /// 日付のフォルダの一覧(新しい日が上)
    static func days() -> [Day] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: Exporter.dailyRoot.path) else { return [] }
        return names.sorted(by: >).compactMap { name -> Day? in
            let dir = Exporter.dailyRoot.appendingPathComponent(name, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            let files = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "dxf" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            return files.isEmpty ? nil : Day(name: name, files: files)
        }
    }

    /// 2026-12-02 → 2026年12月2日(水)
    static func title(_ name: String) -> String {
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        p.dateFormat = "yyyy-MM-dd"
        guard let d = p.date(from: name) else { return name }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月d日(E)"
        let text = f.string(from: d)
        return name == Exporter.dayFolderName() ? text + " 今日" : text
    }

    /// 2026-12-02 → 12/2
    static func short(_ name: String) -> String {
        let parts = name.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) else { return name }
        return "\(m)/\(d)"
    }
}

struct DailyDXFMailView: View {
    @AppStorage(MailSettings.recipientsKey) private var mailRecipientsText = ""
    @AppStorage(DailyDXF.sentKey) private var sentText = ""
    @State private var days: [DailyDXF.Day] = []
    @State private var selected: Set<String> = []
    @State private var didPreselect = false
    @State private var showMail = false
    @State private var showShare = false
    @State private var note: String?
    @State private var viewing: DXFFileRef?

    private var recipients: [String] { MailSettings.parse(mailRecipientsText) }
    private var sentDays: Set<String> { Set(MailSettings.parse(sentText)) }
    private var chosenDays: [DailyDXF.Day] { days.filter { selected.contains($0.name) } }

    /// 選んだ日のファイル(同じ名前が別の日にもあれば、新しい日の方を使う)
    private var chosenFiles: [URL] {
        var seen = Set<String>()
        var out: [URL] = []
        for d in chosenDays {
            for u in d.files where !seen.contains(u.lastPathComponent) {
                seen.insert(u.lastPathComponent)
                out.append(u)
            }
        }
        return out
    }

    var body: some View {
        let files = chosenFiles
        List {
            Section {
                if recipients.isEmpty {
                    Text("送り先がまだ登録されていません。下の「メール送信の設定」で登録してください。")
                        .font(.subheadline.bold()).foregroundStyle(.orange)
                } else {
                    Label(recipients.joined(separator: "、"), systemImage: "person.2.fill")
                        .font(.subheadline)
                }
                NavigationLink {
                    MailSettingsView()
                } label: {
                    Label("メール送信の設定(送り先・オン/オフ)", systemImage: "gearshape.fill").font(.subheadline.bold())
                }
            } header: {
                Text("送り先")
            }

            Section {
                if days.isEmpty {
                    Text("まだ日付のフォルダがありません。図面の「③ DXFファイル」を開くと、その日のフォルダにDXFが入ります。")
                        .font(.footnote)
                }
                ForEach(days) { d in
                    Button {
                        if selected.contains(d.name) { selected.remove(d.name) } else { selected.insert(d.name) }
                        note = nil
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected.contains(d.name) ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(selected.contains(d.name) ? Color.green : Color.secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(DailyDXF.title(d.name)).font(.headline)
                                Text("\(d.files.count)ファイル" + (sentDays.contains(d.name) ? " ・ 送信済み" : " ・ まだ送っていません"))
                                    .font(.caption)
                                    .foregroundStyle(sentDays.contains(d.name) ? Color.green : Color.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            } header: {
                Text("送る日を選ぶ(いくつでも)")
            } footer: {
                Text("「ファイル」アプリ → このiPhone内 → SHEET MASTER → 日付ごとのDXF に、作った日ごとのフォルダがあります(会社・素材・板厚のフォルダにも、今までどおり入っています)。")
            }

            Section {
                Button {
                    openMail()
                } label: {
                    HStack {
                        Spacer()
                        Label("選んだ日のDXFをメールで送る(\(files.count)ファイル)", systemImage: "envelope.fill")
                            .font(.headline)
                            .multilineTextAlignment(.center)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                }
                .buttonStyle(.smRaisedProminent)
                .tint(.green)
                .disabled(files.isEmpty || recipients.isEmpty)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if let note {
                    Text(note).font(.footnote.bold())
                        .foregroundStyle(note.contains("送れません") || note.contains("開けません") ? Color.orange : Color.green)
                }
                Button {
                    showShare = true
                } label: {
                    Label("メール以外で送る・保存する(Gmail・OneDriveなど)", systemImage: "square.and.arrow.up")
                        .font(.subheadline)
                }
                .disabled(files.isEmpty)
            } footer: {
                Text("登録した送り先あての、DXFがすべて添付されたメール画面が開きます。「送信」を押すと送られ、その日は「送信済み」になります。")
            }

            if !files.isEmpty {
                Section("送るファイル(タップで中身を見る)") {
                    ForEach(files, id: \.path) { u in
                        Button {
                            viewing = DXFFileRef(url: u)
                        } label: {
                            Text(u.lastPathComponent).font(.footnote.monospaced()).lineLimit(2)
                        }
                    }
                }
            }
        }
        .smScreen()
        .navigationTitle("日付ごとにまとめて送る")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .refreshable { reload() }
        .sheet(item: $viewing) { r in DXFFileView(url: r.url) }
        .sheet(isPresented: $showShare) { ShareSheet(items: chosenFiles) }
        .sheet(isPresented: $showMail) {
            MailComposer(
                recipients: recipients,
                subject: DXFMail.dailySubject(days: chosenDays.map(\.name), fileCount: chosenFiles.count),
                body: DXFMail.dailyBody(days: chosenDays.map(\.name), files: chosenFiles),
                attachments: chosenFiles
            ) { result in
                showMail = false
                note = MailSettings.resultText(result)
                if result == .sent { markSent(chosenDays.map(\.name)) }
            }
            .ignoresSafeArea()
        }
    }

    private func reload() {
        days = DailyDXF.days()
        let names = Set(days.map(\.name))
        selected = selected.intersection(names)
        // 初めて開いたときは、まだ送っていない日(なければ今日)を選んでおく
        if !didPreselect {
            didPreselect = true
            let unsent = days.filter { !sentDays.contains($0.name) }.map(\.name)
            if !unsent.isEmpty {
                selected = Set(unsent)
            } else if names.contains(Exporter.dayFolderName()) {
                selected = [Exporter.dayFolderName()]
            }
        }
    }

    private func openMail() {
        guard !chosenFiles.isEmpty else { return }
        guard !recipients.isEmpty else {
            note = "送り先が登録されていません。「メール送信の設定」で登録してください"
            return
        }
        guard MailSettings.canSendMail else {
            note = MailSettings.notReadyText
            return
        }
        showMail = true
    }

    private func markSent(_ names: [String]) {
        let all = Set(MailSettings.parse(sentText)).union(names)
        sentText = all.sorted().joined(separator: "\n")
    }
}


/// v5.0.27: メール・保存のボタンの緑(オレンジは使わない)
enum MailColors {
    static let dark = Color(red: 0.10, green: 0.48, blue: 0.24)      // 日付ごとにまとめてメールで送る・今送る
    static let light = Color(red: 0.55, green: 0.86, blue: 0.55)     // メールで送る
    static let darkText = Color(red: 0.03, green: 0.22, blue: 0.08)
    static let warnText = Color(red: 0.85, green: 0.95, blue: 0.55)  // 送れないときの注意(黄緑)
}

/// v5.0.27: DXFができたときの「メールで送りますか?」(見やすい自前の枠)
struct MailAskPopup: View {
    let recipients: [String]
    let dayFolder: String
    var onSend: () -> Void
    var onLater: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.fill").foregroundStyle(MailColors.light)
                    Text("このDXFをメールで送りますか?").foregroundStyle(Color.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.title3.bold())

                VStack(alignment: .leading, spacing: 4) {
                    Text("送り先").font(.caption.bold()).foregroundStyle(MailColors.light)
                    ForEach(recipients, id: \.self) { r in
                        Text(r).font(.body.bold()).foregroundStyle(Color.white)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(MailColors.dark.opacity(0.35)))

                Text("今送らなくても、DXFは今日のフォルダ(日付ごとのDXF/\(dayFolder))に入っています。あとでホーム画面の下方「日付ごとにまとめてメールで送る」から、まとめて送れます。")
                    .font(.callout)
                    .foregroundStyle(Color.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: onSend) {
                    Label("今送る(メール画面を開く)", systemImage: "paperplane.fill")
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(MailColors.dark))
                }
                .buttonStyle(.plain)

                Button(action: onLater) {
                    Label("今は送らない(今日のフォルダにためる)", systemImage: "tray.and.arrow.down.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(MailColors.darkText)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Capsule().fill(MailColors.light))
                }
                .buttonStyle(.plain)
            }
            .padding(22)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(Color(red: 0.08, green: 0.12, blue: 0.09))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(MailColors.light.opacity(0.7), lineWidth: 1.5))
            )
            .padding(.horizontal, 24)
        }
    }
}


// MARK: - v5.0.32 保存したDXFを条件で探して、まとめて送る

/// 保存してあるDXF 1つ分(DXF/会社/素材/板厚/ファイル名)
struct SavedDXF: Identifiable, Hashable {
    let url: URL
    let company: String
    let material: String
    let thickness: String
    let date: Date
    /// 図面の品名(分かれば)
    let title: String
    /// 検索用(ファイル名・会社・図番・製番・品名)
    let searchText: String
    var name: String { url.lastPathComponent }
    /// 会社/素材/板厚/ファイル名(場所が変わっても同じになる名前)
    var id: String { [company, material, thickness, name].joined(separator: "/") }
}

enum SavedDXFIndex {
    /// DXF フォルダの中を全部調べる(新しい順)
    static func scan(_ drawings: [DrawingRecord]) -> [SavedDXF] {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: Exporter.dxfRoot,
                                     includingPropertiesForKeys: [.contentModificationDateKey],
                                     options: [.skipsHiddenFiles]) else { return [] }
        let keys: [(String, DrawingRecord)] = drawings.map { d in
            ("_" + Exporter.asciiOnly(d.drawingNumber.isEmpty ? "DWG" : d.drawingNumber) + "_", d)
        }
        var out: [SavedDXF] = []
        for case let u as URL in en where u.pathExtension.lowercased() == "dxf" {
            let c = u.pathComponents
            guard c.count >= 5, c[c.count - 5] == "DXF" else { continue }
            let company = c[c.count - 4], material = c[c.count - 3], thickness = c[c.count - 2]
            let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let matches = keys.filter { u.lastPathComponent.contains($0.0) }.map(\.1)
            let d = matches.first { Exporter.companyFolder($0.company) == company } ?? matches.first
            let parts: [String] = [u.lastPathComponent, company, material, thickness,
                                   d?.drawingNumber ?? "", d?.productNumber ?? "", d?.title ?? "", d?.company ?? ""]
            out.append(SavedDXF(url: u, company: company, material: material, thickness: thickness, date: date,
                                title: d?.title ?? "", searchText: normalize(parts.joined(separator: " "))))
        }
        return out.sorted { $0.date > $1.date }
    }

    static func normalize(_ s: String) -> String {
        s.applyingTransform(.fullwidthToHalfwidth, reverse: false)?.lowercased() ?? s.lowercased()
    }
}

/// 期間の選び方
enum DXFPeriod: String, CaseIterable, Identifiable {
    case all = "すべて", today = "今日", week = "1週間", month = "1か月", day = "日付を選ぶ"
    var id: String { rawValue }
}

/// v5.0.32: 保存したDXFを、会社・素材・板厚・期間・図番などで探して選び、まとめて送る
struct DXFFinderView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(MailSettings.recipientsKey) private var mailRecipientsText = ""
    /// 最初から選んでおくファイル(会社/素材/板厚/ファイル名)
    var preselect: Set<String> = []

    @State private var all: [SavedDXF] = []
    @State private var query = ""
    @State private var company = ""      // 空 = すべて
    @State private var material = ""
    @State private var thickness = ""
    @State private var period: DXFPeriod = .all
    @State private var day = Date()
    @State private var basket: [String] = []   // 選んだ順
    @State private var didLoad = false
    @State private var showMail = false
    @State private var showShare = false
    @State private var note: String?
    @State private var viewing: DXFFileRef?
    @State private var showLimit = 50
    /// v5.0.57: 下の「送るファイル」の中身を開いているか(ふだんは閉じて1行だけ)
    @State private var showBasket = false

    private var recipients: [String] { MailSettings.parse(mailRecipientsText) }
    private var byID: [String: SavedDXF] { Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    private var chosen: [SavedDXF] { let m = byID; return basket.compactMap { m[$0] } }

    private func inPeriod(_ f: SavedDXF) -> Bool {
        let cal = Calendar.current
        switch period {
        case .all: return true
        case .today: return cal.isDateInToday(f.date)
        case .week: return f.date >= cal.date(byAdding: .day, value: -7, to: Date())!
        case .month: return f.date >= cal.date(byAdding: .month, value: -1, to: Date())!
        case .day: return cal.isDate(f.date, inSameDayAs: day)
        }
    }

    private var found: [SavedDXF] {
        let words = SavedDXFIndex.normalize(query).split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        return all.filter { f in
            (company.isEmpty || f.company == company)
            && (material.isEmpty || f.material == material)
            && (thickness.isEmpty || f.thickness == thickness)
            && inPeriod(f)
            && words.allSatisfy { f.searchText.contains($0) }
        }
    }

    private func options(_ key: KeyPath<SavedDXF, String>, among list: [SavedDXF]) -> [String] {
        Array(Set(list.map { $0[keyPath: key] })).sorted()
    }

    var body: some View {
        let hits = found
        let chosenFiles = chosen
        let hitIDs = Set(hits.map(\.id))
        let hiddenCount = chosenFiles.filter { !hitIDs.contains($0.id) }.count
        List {
            // v5.0.57: 選ぶ前に分かるように、使い方を一番上に出す
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(Theme.gold)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("条件を変えて探し直しても、選んだファイルは消えません。")
                            .font(.subheadline.bold())
                        Text("例: t1.5で3件選ぶ → 板厚をt2に変えて2件選ぶ → 5件まとめて送れます。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            // 1. 条件
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("図番・製番・品名・会社名(一部でも可)", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Picker("会社", selection: $company) {
                    Text("すべて").tag("")
                    ForEach(options(\.company, among: all), id: \.self) { Text($0).tag($0) }
                }
                Picker("素材", selection: $material) {
                    Text("すべて").tag("")
                    ForEach(options(\.material, among: all.filter { company.isEmpty || $0.company == company }), id: \.self) { Text($0).tag($0) }
                }
                Picker("板厚", selection: $thickness) {
                    Text("すべて").tag("")
                    ForEach(options(\.thickness, among: all.filter { (company.isEmpty || $0.company == company) && (material.isEmpty || $0.material == material) }), id: \.self) { Text($0).tag($0) }
                }
                Picker("作った日", selection: $period) {
                    ForEach(DXFPeriod.allCases) { Text($0.rawValue).tag($0) }
                }
                if period == .day {
                    DatePicker("日付", selection: $day, displayedComponents: .date)
                        .environment(\.locale, Locale(identifier: "ja_JP"))
                }
                if !query.isEmpty || !company.isEmpty || !material.isEmpty || !thickness.isEmpty || period != .all {
                    Button("条件をクリア") {
                        query = ""; company = ""; material = ""; thickness = ""; period = .all
                    }
                    .font(.subheadline.bold())
                }
            } header: {
                Text("条件で探す")
            } footer: {
                Text("会社・素材・板厚・作った日は組み合わせて使えます。例: 会社「日新電子工業」+ 素材「ステンレス」+ 板厚「t2」")
            }

            // 2. 見つかったDXF
            Section {
                if all.isEmpty {
                    Text("保存したDXFがまだありません。図面から「DXFファイルを作る」と、ここに出てきます。").font(.footnote)
                } else if hits.isEmpty {
                    Text("条件に合うDXFはありません。条件をゆるめてください。").font(.footnote)
                } else {
                    // v5.0.57: 選んだ数(ほかの条件で選んだ分も)を一覧の上に金色で出す
                    if !chosenFiles.isEmpty {
                        Text("選んだファイル: \(chosenFiles.count)件" + (hiddenCount > 0 ? "(ほかの条件で選んだ\(hiddenCount)件を含む)" : ""))
                            .font(.subheadline.bold())
                            .foregroundStyle(Theme.gold)
                    }
                    // v5.0.96: 「すべて選択」と、その右に「取り消す」(見つかった分を選ぶ/外す)
                    HStack(spacing: 10) {
                        Button {
                            for f in hits where !basket.contains(f.id) { basket.append(f.id) }
                            note = nil
                        } label: {
                            Label("すべて選択", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.bold())
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.smRaised)
                        Button {
                            let ids = Set(hits.map(\.id))
                            basket.removeAll { ids.contains($0) }
                            note = nil
                        } label: {
                            Label("取り消す", systemImage: "xmark.circle")
                                .font(.subheadline.bold())
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.smRaised)
                    }
                    .padding(.vertical, 2)
                    ForEach(hits.prefix(showLimit)) { f in row(f) }
                    if hits.count > showLimit {
                        Button("さらに50件表示(残り\(hits.count - showLimit)件)") { showLimit += 50 }
                            .font(.subheadline.bold())
                    }
                }
            } header: {
                Text("見つかったDXF(\(hits.count)件)")
            } footer: {
                Text("行をタップすると選ばれます(もう一度タップで外れます)。選んだものは、いちばん下の「送るファイル」を押すと確かめられます。")
            }

            // 3. 送るファイル(v5.0.57: ふだんは閉じて1行だけ。押すと中身を確かめて外せる)
            Section {
                if chosenFiles.isEmpty {
                    Text("送るファイル: まだ選んでいません").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button {
                        withAnimation { showBasket.toggle() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("送るファイル(\(chosenFiles.count)件)").font(.subheadline.bold())
                                Text(showBasket ? "押すと閉じます" : "押すと中身を確認・外せます")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: showBasket ? "chevron.up.circle.fill" : "chevron.down.circle.fill")
                                .font(.title3).foregroundStyle(Theme.gold)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    if showBasket {
                        ForEach(chosenFiles) { f in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.name).font(.caption.monospaced()).lineLimit(2)
                                    Text("\(f.company) / \(f.material) / \(f.thickness)").font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    basket.removeAll { $0 == f.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Button("送るファイルをすべて外す", role: .destructive) { basket.removeAll() }
                            .font(.subheadline)
                    }
                }
            }

            Color.clear.frame(height: 120).listRowBackground(Color.clear)
        }
        .smScreen()
        .navigationTitle("DXFを探してまとめて送る")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let note {
                    Text(note).font(.footnote.bold())
                        .foregroundStyle(note.contains("送れません") || note.contains("開けません") ? MailColors.warnText : MailColors.light)
                        .multilineTextAlignment(.center)
                }
                Button {
                    openMail()
                } label: {
                    Label("選んだ\(chosenFiles.count)件をメールで送る", systemImage: "envelope.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.smRaisedProminent)
                .tint(MailColors.light)
                .foregroundStyle(MailColors.darkText)
                .disabled(chosenFiles.isEmpty)
                Button {
                    showShare = true
                } label: {
                    Label("ほかのアプリで送る(OneDrive・LINE・AirDropなど)", systemImage: "square.and.arrow.up")
                        .font(.subheadline.bold())
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.smRaised)
                .disabled(chosenFiles.isEmpty)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .onAppear(perform: load)
        .refreshable { all = SavedDXFIndex.scan(store.drawings) }
        .sheet(item: $viewing) { r in DXFFileView(url: r.url) }
        .sheet(isPresented: $showShare) { ShareSheet(items: chosen.map(\.url)) }
        .sheet(isPresented: $showMail) {
            MailComposer(
                recipients: recipients,
                subject: "DXF \(chosen.count)件(SHEET MASTER)",
                body: mailBody(chosen),
                attachments: chosen.map(\.url)
            ) { result in
                showMail = false
                note = MailSettings.resultText(result)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func row(_ f: SavedDXF) -> some View {
        let on = basket.contains(f.id)
        HStack(spacing: 10) {
            Button {
                if on { basket.removeAll { $0 == f.id } } else { basket.append(f.id) }
                note = nil
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(on ? MailColors.light : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        if !f.title.isEmpty { Text(f.title).font(.subheadline.bold()).lineLimit(1) }
                        Text(f.name).font(.caption.monospaced()).lineLimit(2)
                        Text("\(f.company) / \(f.material) / \(f.thickness) ・ \(Self.dayText(f.date))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                viewing = DXFFileRef(url: f.url)
            } label: {
                Image(systemName: "eye").font(.body)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("中身を見る")
        }
    }

    private static func dayText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy/M/d"
        return f.string(from: d)
    }

    private func load() {
        all = SavedDXFIndex.scan(store.drawings)
        guard !didLoad else { return }
        didLoad = true
        let ids = Set(all.map(\.id))
        basket = all.map(\.id).filter { preselect.contains($0) && ids.contains($0) }
    }

    private func mailBody(_ files: [SavedDXF]) -> String {
        var lines = ["SHEET MASTER から DXF を \(files.count) 件送ります。", ""]
        for f in files { lines.append("・\(f.name)(\(f.company) / \(f.material) / \(f.thickness))") }
        return lines.joined(separator: "\n")
    }

    private func openMail() {
        guard !chosen.isEmpty else { return }
        guard !recipients.isEmpty else {
            note = "送り先が登録されていません。「メール送信の設定」で登録してください"
            return
        }
        guard MailSettings.canSendMail else {
            note = MailSettings.notReadyText
            return
        }
        showMail = true
    }
}
