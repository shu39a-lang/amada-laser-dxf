import SwiftUI
import UniformTypeIdentifiers

struct PartRef: Identifiable, Hashable {
    let id: UUID
}

/// ② 形を確かめる(部品1・部品2… ごとに大きなプレビュー)
struct ResultView: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var editing: PartRef?
    @State private var rereading: PartRef?
    @State private var zooming: PartRef?
    @State private var comparing: PartRef?
    @State private var addingPart = false
    @State private var showExport = false
    /// v5.0.64: DXFを作る前の自動チェックで見つかった問題
    @State private var checkResults: [DXFCheck.PartIssues] = []
    @State private var showOriginal = false
    /// v3.6
    @State private var makingShape = false
    @State private var deleting: PartRef?
    /// v5.0.24: 画面を開いたときに、確認の手順を別枠で1回だけ案内する(OKで閉じる)
    @State private var showCheckGuide = false
    @State private var guideShown = false

    private var drawing: DrawingRecord? { store.drawings.first { $0.id == drawingID } }

    var body: some View {
        if drawing?.reviewPending == true {
            // v3.6: 展開を読む前に、部品の分け方を確かめる
            InventoryReviewView(drawingID: drawingID)
        } else if let d = drawing {
            let laser = d.parts.filter { $0.process == .laser }
            let others = d.parts.filter { $0.process != .laser }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StepHeader(number: 2, title: "形を確かめる")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.title.isEmpty ? "(品名なし)" : d.title).font(.title3.bold())
                        Text("図番 \(d.drawingNumber)" + (d.productNumber.isEmpty ? "" : "  製番 \(d.productNumber)"))
                            .font(.footnote).foregroundStyle(.white.opacity(0.8))
                        Text(laser.count <= 1 ? "この図面の板は1種類です" : "この図面には\(laser.count)種類の板があります(部品1〜\(laser.count))")
                            .font(.subheadline.bold()).foregroundStyle(.white).padding(.top, 4)
                    }
                    // v4.0: 会社名(DXFの保存フォルダの分類)。読み取れなければここで入力する
                    CompanyField(drawingID: drawingID, onRed: true)

                    // v4.2: 選んだ種類が図面と合わないときの注意(黄色)
                    KindSuggestionBanner(drawingID: drawingID)

                    // v4.0: 確認の進み具合・加工済みの印・色の意味(別の小さな画面部品にした)
                    ResultStatusBar(drawingID: drawingID)

                    // v5.0.61: 写真をUSB・パソコンへ移して消してあれば「写真を戻す」
                    PhotoRestoreBanner(drawingID: drawingID)

                    // v5.0.58: 「確認してください」(AIからの質問)は、ここではなく「確認・変更」の画面の上に移した

                    if laser.isEmpty {
                        Text("板の部品が見つかりませんでした。写真を撮り直すか、下の「元の図面を見る」で写真を確認してください。")
                            .foregroundStyle(.red)
                    }

                    ForEach(Array(laser.enumerated()), id: \.element.id) { pair in
                        PartCard(number: pair.offset + 1, part: pair.element, settings: store.settings,
                                 onEdit: { editing = PartRef(id: pair.element.id) },
                                 onReread: { rereading = PartRef(id: pair.element.id) },
                                 onZoom: { zooming = PartRef(id: pair.element.id) },
                                 onCompare: { comparing = PartRef(id: pair.element.id) },
                                 onDelete: { deleting = PartRef(id: pair.element.id) })
                    }

                    // v3.6: 読み取りが実物と大きく違うとき、形と寸法から部品を作る
                    Button {
                        makingShape = true
                    } label: {
                        // v5.0.96: 金のボタンにした
                        GoldWideButtonLabel(title: "形から部品を作る", systemImage: "square.on.square.dashed")
                    }
                    .buttonStyle(.smPress)
                    Text("L字・コの字・門形などの形を選んで外寸を入れると、曲げ控除表で展開した部品ができます(AIは使いません)。")
                        .font(.caption).foregroundStyle(.secondary)

                    // v3.0: 部品表に無い板(妻板など)を作業者が足す
                    Button {
                        addingPart = true
                    } label: {
                        Label("板を追加して読む", systemImage: "plus.rectangle.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.smRaised)
                    .controlSize(.large)
                    Text("図面に描かれているのに出てこない板(両端の妻板など)があれば、ここから「①の下の台形も板」のように一言書いて追加できます。")
                        .font(.caption).foregroundStyle(.secondary)

                    // v4.2.4: パソコンで作ったDXFの取り込みは、最初の画面に移した(DXFだけで1件の図面を作る)

                    if !others.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("レーザー対象外(データは作りません)").font(.subheadline.bold())
                            ForEach(others) { p in
                                HStack {
                                    Text("・\(p.name)(\(p.process.label))").font(.footnote)
                                    Spacer()
                                    // AIが板を対象外に分けてしまったとき用
                                    Button("板として読む") { makeLaser(p.id) }
                                        .font(.caption).buttonStyle(.smRaised)
                                }
                            }
                        }
                        .foregroundStyle(.secondary)
                        .padding().frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.09)))
                    }

                    // v5.0.86: 数字で直して、Claudeに出し直してもらう
                    ClaudeCorrectionButton(drawingID: drawingID)

                    // v4.1: 図面の種類を変えて読み直す(平板 → 曲げ板 → 組立品)。v5.0.16: 上の段階だけ
                    ReadKindSwitchSection(drawingID: drawingID)

                    Button {
                        showOriginal = true
                    } label: {
                        Label("元の図面を見る", systemImage: "doc.text.image")
                    }
                    // v3.6: 部品の分け方からやり直す(読み済みの部品の展開は残る)
                    Button {
                        backToReview()
                    } label: {
                        Label("部品の分け方に戻る(まとめる・複製・読み直し)", systemImage: "list.bullet.rectangle")
                    }
                    // v5.0.64: この図面について問い合わせる(写真と読み取りの記録を付ける)
                    SupportButton(drawingID: drawingID, title: "この図面について問い合わせる")
                        .padding(.bottom, 90)
                }
                .padding()
            }
            .smScreen() // v3.9: アマダの赤の背景
            .navigationTitle("読み取り結果")
            .onAppear {
                guard !guideShown else { return }
                guideShown = true
                if d.processed != true && laser.contains(where: { $0.needsCheck }) { showCheckGuide = true }
            }
            // v5.0.25: 見出しをオレンジ・本文を白で読みやすく(普通のアラートは色を変えられないため、自前の枠)
            .overlay {
                if showCheckGuide { CheckGuidePopup { showCheckGuide = false } }
            }
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                // v5.0.2: 全部の部品を図面と見比べて「確認しました」を押すまで、DXFを作れない
                //  (加工済みの図面は、前に作ったものなので確認なしで作れる)
                let waiting = d.processed == true ? [] : laser.filter { $0.needsCheck }
                VStack(spacing: 4) {
                    if !waiting.isEmpty {
                        Text(waitingText(waiting, in: laser))
                            .font(.footnote.bold())
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        // v5.0.64: 先に形を自動で点検し、「問題」があれば知らせる(注意だけなら、そのまま作る)
                        let found = DXFCheck.checkParts(laser.filter { $0.include }, settings: store.settings)
                        if found.contains(where: { $0.issues.contains { $0.level == .error || $0.stop } }) {
                            checkResults = found
                        } else {
                            showExport = true
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text("3").font(.headline).frame(width: 26, height: 26).background(Circle().fill(Color.black.opacity(0.2)))
                            Text(waiting.isEmpty ? "DXFファイルを作る" : "DXFファイルを作る(確認待ち)").font(.title3.bold())
                            Spacer()
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.smRaisedProminent)
                    .foregroundStyle(Theme.red)
                    .disabled(laser.isEmpty || !waiting.isEmpty)
                }
                .padding(.horizontal)
                .padding(.top, 6)
                .padding(.bottom, 6)
                .background(.ultraThinMaterial)
            }
            .sheet(item: $editing) { ref in
                PartEditSheet(drawingID: drawingID, partID: ref.id)
            }
            .sheet(item: $rereading) { ref in
                RereadSheet(drawingID: drawingID, partID: ref.id)
            }
            .sheet(item: $zooming) { ref in
                if let p = d.parts.first(where: { $0.id == ref.id }) {
                    FullPreviewView(title: p.name, built: Geometry.build(part: p, settings: store.settings),
                                    loadImages: { d.imageFiles.compactMap { store.loadImage($0) } },
                                    savedAlign: SampleDrawing.align(for: d) ?? p.manualAlign,
                                    onSaveAlign: { saveAlign(p.id, $0) },
                                    drawingScale: d.drawingScale, viewHint: p.viewHint)
                }
            }
            .sheet(isPresented: $addingPart) {
                AddPartSheet(drawingID: drawingID)
            }

            .sheet(isPresented: $makingShape) {
                ShapePartSheet(drawingID: drawingID)
            }
            .alert("この部品を削除しますか?",
                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("削除", role: .destructive) {
                    if let r = deleting { PartOps.remove(store, drawingID: drawingID, partID: r.id) }
                    deleting = nil
                }
                Button("やめる", role: .cancel) { deleting = nil }
            } message: {
                Text("DXFにも出なくなります。間違えて消したときは「形から部品を作る」か「板を追加して読む」で作り直せます。")
            }
            .sheet(item: $comparing) { ref in
                if let p = d.parts.first(where: { $0.id == ref.id }) {
                    CompareSheet(title: p.name, built: Geometry.build(part: p, settings: store.settings),
                                 loadImages: { d.imageFiles.compactMap { store.loadImage($0) } },
                                 savedAlign: SampleDrawing.align(for: d) ?? p.manualAlign,
                                 onSaveAlign: { saveAlign(p.id, $0) },
                                 drawingScale: d.drawingScale, viewHint: p.viewHint)
                }
            }
            .navigationDestination(isPresented: $showExport) {
                ExportView(drawingID: drawingID)
            }
            .sheet(isPresented: Binding(get: { !checkResults.isEmpty }, set: { if !$0 { checkResults = [] } })) {
                DXFCheckSheet(results: checkResults,
                              onFix: { checkResults = [] },
                              onMakeAnyway: {
                                  checkResults = []
                                  DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showExport = true }
                              })
            }
            .sheet(isPresented: $showOriginal) {
                NavigationStack {
                    ScrollView {
                        ForEach(d.imageFiles, id: \.self) { f in
                            if let img = store.loadImage(f) { Image(uiImage: img).resizable().scaledToFit() }
                        }
                    }
                    .navigationTitle("元の図面")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // v5.0.34: 戻るボタン(元の画面に戻る)
                        ToolbarItem(placement: .topBarLeading) {
                            Button { showOriginal = false } label: {
                                Image(systemName: "chevron.left").font(.headline)
                            }
                            .accessibilityLabel("戻る")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink("AIの返答") {
                                RawTextView(title: "部品一覧の返答", text: d.rawInventory ?? "まだ返答がありません")
                            }
                        }
                    }
                }
            }
        } else {
            Text("図面が見つかりません")
        }
    }

    /// v3.1: 見比べ画面で手で合わせた写真の位置を部品に保存(次に開いたときも同じ位置)
    private func saveAlign(_ partID: UUID, _ v: [Double]?) {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) else { return }
        store.drawings[di].parts[pi].manualAlign = v
        store.save()
    }

    /// v3.6: 「部品を確かめる」画面に戻す
    private func backToReview() {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }) else { return }
        store.drawings[di].reviewPending = true
        store.save()
    }

    /// 対象外の部品をレーザー部品に変えて、読み直しの画面を開く
    private func makeLaser(_ partID: UUID) {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) else { return }
        store.drawings[di].parts[pi].process = .laser
        store.drawings[di].parts[pi].include = true
        store.save()
        rereading = PartRef(id: partID)
    }
}

/// 部品1枚分のカード
struct PartCard: View {
    let number: Int
    let part: Part
    let settings: AppSettings
    var onEdit: () -> Void
    var onReread: () -> Void
    var onZoom: () -> Void
    var onCompare: () -> Void = {}
    /// v3.6
    var onDelete: () -> Void = {}

    var body: some View {
        let built = Geometry.build(part: part, settings: settings)
        VStack(alignment: .leading, spacing: 10) {
            // v4.0: 裏で読み直している間・失敗したときの表示
            if let msg = BackgroundReads.shared.running[part.id] {
                HStack(spacing: 8) {
                    SpinningGear(size: 28)
                    Text("裏で読み直し中 " + msg).font(.caption.bold()).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .attention(.check)
            }
            if let e = BackgroundReads.shared.errors[part.id] {
                Text("読み直しに失敗しました: " + e).font(.caption).foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .attention(.required)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("部品\(number)").font(.title2.bold()).foregroundStyle(Theme.redText)
                Text(part.name).font(.headline).lineLimit(2)
                Spacer()
                // v3.6: いらない部品を消す
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash").font(.body)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
                .accessibilityLabel("この部品を削除")
            }
            // v4.0: パソコンで作って取り込んだDXF
            if part.importedDXF != nil {
                Text("パソコンで作ったDXF(取り込み)" + (part.importedName.map { ": " + $0 } ?? ""))
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .lineLimit(2)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.mint))
            }
            if let k = part.shapeKind, let sk = ShapeKind(rawValue: k) {
                Text("形から作った部品(\(sk.label))")
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.cyan))
            }
            if let by = part.addedBy {
                Text(by == "user" ? "部品表に無い板(追加した板)" : "部品表に無い板(AIが図から見つけて追加)")
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange))
            }

            if !built.outline.isEmpty {
                PartPreview(built: built)
                    .frame(height: 230)
                    .onTapGesture(perform: onZoom)
                HStack {
                    PreviewLegend(showCheck: !built.checkMarks.isEmpty)
                    Spacer()
                    Button(action: onZoom) { Label("拡大", systemImage: "arrow.up.left.and.arrow.down.right") }
                        .font(.caption)
                }
                // v2.9: データのすぐ下に「図面と見比べる」(v5.0.2: ここで確認する)
                Button(action: onCompare) {
                    Label("図面と見比べる", systemImage: "rectangle.split.2x1")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.smRaisedProminent)
                .foregroundStyle(Theme.red)
                if part.importedDXF == nil {
                    // v5.0.24: 長い説明は、画面を開いたときの案内(OKで閉じる)に移した
                    Label(part.isConfirmed ? "確認済み" : "未確認",
                          systemImage: part.isConfirmed ? "checkmark.seal.fill" : "exclamationmark.circle.fill")
                        .font(.footnote.bold())
                        .foregroundStyle(part.isConfirmed ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("形を読み取れませんでした").font(.headline).foregroundStyle(.red)
                    if let e = part.readError { Text(e).font(.caption).foregroundStyle(.red.opacity(0.8)).lineLimit(4) }
                    else {
                        ForEach(built.blocking, id: \.self) { Text("・" + $0).font(.caption).foregroundStyle(.red.opacity(0.8)) }
                    }
                    Text("「指示して読み直す」を押してください").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                // v4.0: 必須が空なら赤、推定ならオレンジの背景
                GridRow {
                    Text("材質").foregroundStyle(.secondary)
                    if part.material.isEmpty {
                        HStack(spacing: 6) {
                            AttentionTag(level: .required)
                            Text("未入力 →「確認・変更」で入力").foregroundStyle(Color.white)
                        }
                        .attention(.required)
                    } else {
                        Text(part.material)
                    }
                }
                GridRow {
                    Text("板厚").foregroundStyle(.secondary)
                    if let t = part.thickness {
                        if part.thicknessSource == "inferred" {
                            HStack(spacing: 6) {
                                AttentionTag(level: .check)
                                Text("t\(Fmt.num(t))(推定)")
                            }
                            .attention(.check)
                        } else {
                            Text("t\(Fmt.num(t))")
                        }
                    } else {
                        HStack(spacing: 6) {
                            AttentionTag(level: .required)
                            Text("未入力 →「確認・変更」で入力").foregroundStyle(Color.white)
                        }
                        .attention(.required)
                    }
                }
                GridRow {
                    Text("数量").foregroundStyle(.secondary)
                    Text("\(part.quantity)枚" + (part.mirrorPair ? " + 勝手違い\(part.quantity)枚" : ""))
                }
                if !built.outline.isEmpty {
                    GridRow {
                        Text("展開寸法").foregroundStyle(.secondary)
                        Text("\(Fmt.num(built.width)) × \(Fmt.num(built.height)) mm")
                    }
                    GridRow {
                        Text("穴").foregroundStyle(.secondary)
                        Text(built.holeLabels.isEmpty ? "なし" : "\(built.holeLabels.count)個(" + built.holeLabels.map(\.text).uniqued().joined(separator: "、") + ")")
                    }
                }
            }
            .font(.subheadline)

            // v5.0.24: オレンジの注意書き(要確認・確かめてほしいこと)は、ここには出さず
            //  「確認・変更」の画面に1行ずつ出して、そこで確認する(結果の画面をすっきり見せるため)
            // v4.0: DXFを作れない理由は赤、確かめてほしいことはオレンジの背景
            if !built.blocking.isEmpty && !built.outline.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        AttentionTag(level: .required)
                        Text("このままではDXFを作れません").font(.caption.bold()).foregroundStyle(Color.white)
                    }
                    ForEach(built.blocking, id: \.self) { Text("・" + $0).font(.caption).foregroundStyle(Color.white) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .attention(.required)
            }
            // v5.0.3: 要のボタン「確認・変更」(オレンジで大きく)。確認済みなら緑
            // v5.0.26: ボタンの件数はオレンジ(計算が合わない所・図面に書いてない所)だけ
            let noteCount = CheckRows.checkNotes(part, built).filter { CheckRows.isAlert($0) }.count + CheckRows.holeCheckNotes(part).count
            Button(action: onEdit) {
                Label(part.isConfirmed || part.importedDXF != nil ? "確認・変更(確認済み)"
                      : (noteCount > 0 ? "確認・変更(要確認\(noteCount)件)" : "確認・変更"),
                      systemImage: part.isConfirmed ? "checkmark.seal.fill" : "checklist")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.smRaisedProminent)
            .tint(part.isConfirmed || part.importedDXF != nil ? Color.green : Color.orange)
            .foregroundStyle(Color.black)
            // v4.0: 取り込んだDXFはAIで読まないので、読み直しは出さない
            if part.importedDXF == nil {
                Button(action: onReread) {
                    Label("指示して読み直す", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .buttonStyle(.smRaised)
                .controlSize(.large)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.11)))
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

// MARK: - v3.6 部品の削除・複製・まとめる

enum PartOps {
    /// 図面の中でまだ使っていない部品キー(P1, P2 …)
    static func newKey(_ rec: DrawingRecord) -> String {
        let used = Set(rec.parts.map(\.partKey))
        var n = rec.parts.count + 1
        while used.contains("P\(n)") { n += 1 }
        return "P\(n)"
    }

    /// 部品を消す(前板+側壁から分けた帯板があれば一緒に消す)
    static func remove(_ store: AppStore, drawingID: UUID, partID: UUID) {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let p = store.drawings[di].parts.first(where: { $0.id == partID }) else { return }
        let stripPrefix = p.partKey + "-W"
        if let n = p.importedDXF, !store.drawings[di].parts.contains(where: { $0.id != partID && $0.importedDXF == n }) {
            ImportedDXF.remove(n)   // v4.0: 取り込んだDXFのファイルも消す(複製した部品が使っていなければ)
        }
        store.drawings[di].parts.removeAll { $0.id == partID || $0.partKey.hasPrefix(stripPrefix) }
        store.save()
    }

    /// 同じ部品をもう1つ作る(1つの部品を2つに分けたいとき。名前・指示は作業者が直す)
    static func duplicate(_ store: AppStore, drawingID: UUID, partID: UUID) {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) else { return }
        var c = store.drawings[di].parts[pi]
        c.id = UUID()
        c.partKey = newKey(store.drawings[di])
        c.name = c.name + "(複製)"
        c.manualAlign = nil
        c.addedBy = "user"
        store.drawings[di].parts.insert(c, at: pi + 1)
        store.save()
    }

    /// 選んだ部品を1枚の板にまとめる(例: 側板・天板・側板 → コの字の1枚)。展開は読み直す
    static func merge(_ store: AppStore, drawingID: UUID, partIDs: [UUID], name: String, hint: String) {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }) else { return }
        let rec = store.drawings[di]
        let picked = rec.parts.filter { partIDs.contains($0.id) }
        guard picked.count >= 2, let first = picked.first,
              let at = rec.parts.firstIndex(where: { $0.id == first.id }) else { return }
        var m = Part()
        m.partKey = newKey(rec)
        m.name = name.isEmpty ? picked.map(\.name).joined(separator: "+") : name
        m.material = first.material
        m.thickness = first.thickness
        m.thicknessSource = first.thicknessSource
        m.thicknessEvidence = first.thicknessEvidence
        m.process = .laser
        m.include = true
        m.quantity = first.quantity
        m.mirrorPair = picked.contains { $0.mirrorPair }
        m.bendsCount = max(picked.count - 1, picked.map(\.bendsCount).reduce(0, +))
        m.viewsDescription = picked.map { "\($0.name): \($0.viewsDescription)" }.joined(separator: " / ")
        m.addedBy = "user"
        m.userHint = hint
        store.drawings[di].parts.removeAll { partIDs.contains($0.id) }
        store.drawings[di].parts.insert(m, at: min(at, store.drawings[di].parts.count))
        store.save()
    }
}

// MARK: - v3.6 ② 部品を確かめる(展開を読む前)

/// 洗い出した部品の一覧を、展開を読む前に作業者が直す画面。
///  削除・複製・まとめる・形から作る・板厚と数量の変更ができ、「この部品で展開を読む」で段階Bへ進む
struct InventoryReviewView: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var selected: Set<UUID> = []
    @State private var running = false
    @State private var progressText = ""
    @State private var errorText: String?
    @State private var makingShape = false
    @State private var showMerge = false
    @State private var mergeName = ""
    @State private var mergeHint = ""
    @State private var showReinventory = false
    @State private var reHints = ""
    @State private var showOriginal = false
    @State private var deleting: PartRef?
    @State private var redo: ClaudeRedoRequest?   // v5.0.98

    private var drawing: DrawingRecord? { store.drawings.first { $0.id == drawingID } }

    /// 部品1つ分の Binding(削除しても落ちないように、毎回IDで探す)
    private func binding(_ id: UUID) -> Binding<Part> {
        Binding(
            get: { store.drawings.first { $0.id == drawingID }?.parts.first { $0.id == id } ?? Part() },
            set: { nv in
                if let a = store.drawings.firstIndex(where: { $0.id == drawingID }),
                   let b = store.drawings[a].parts.firstIndex(where: { $0.id == id }) {
                    store.drawings[a].parts[b] = nv
                    store.save()
                }
            }
        )
    }

    var body: some View {
        if let d = drawing {
            let laser = d.parts.filter { $0.process == .laser }
            let others = d.parts.filter { $0.process != .laser }
            Form {
                Section {
                    StepHeader(number: 2, title: "部品を確かめる")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.title.isEmpty ? "(品名なし)" : d.title).font(.headline)
                        Text("図番 \(d.drawingNumber)").font(.caption).foregroundStyle(.secondary)
                    }
                    // v4.0: 会社名(DXFの保存フォルダの分類)。読み取れなければここで入力する
                    CompanyField(drawingID: drawingID)
                    AttentionLegend()
                    Text("展開を読む前に、部品の分け方を確かめてください。いらない部品は削除、足りない部品は「形から部品を作る」、1枚の板を曲げて作る部品は2つ以上選んで「まとめる」を押します。")
                        .font(.footnote)
                }

                if let h = d.hints, !h.isEmpty {
                    Section("入れた前提") { Text(h).font(.footnote) }
                }
                if !d.questions.isEmpty {
                    Section {
                        ForEach(d.questions, id: \.self) { Text("・" + $0).font(.footnote) }
                    } header: {
                        Text("AIからの確認").foregroundStyle(.orange)
                    }
                }
                if !d.analysis.isEmpty {
                    Section {
                        DisclosureGroup("AIが考えた部品の分け方") {
                            Text(d.analysis).font(.caption)
                        }
                    }
                }

                Section {
                    if laser.isEmpty {
                        Text("板の部品がありません。「形から部品を作る」で足すか、「部品一覧を読み直す」を押してください。")
                            .foregroundStyle(.red).font(.footnote)
                    }
                    ForEach(Array(laser.enumerated()), id: \.element.id) { pair in
                        ReviewPartRow(number: pair.offset + 1,
                                      part: binding(pair.element.id),
                                      selected: selected.contains(pair.element.id),
                                      settings: store.settings,
                                      onSelect: { toggle(pair.element.id) },
                                      onDuplicate: { PartOps.duplicate(store, drawingID: drawingID, partID: pair.element.id) },
                                      onExclude: { setProcess(pair.element.id, .other) },
                                      onDelete: { deleting = PartRef(id: pair.element.id) })
                    }
                } header: {
                    Text("板(レーザー)\(laser.count)種類")
                } footer: {
                    Text("左の丸をタップすると選べます。2つ以上選ぶと「まとめる」が使えます。")
                }

                Section {
                    Button {
                        mergeName = laser.filter { selected.contains($0.id) }.map(\.name).joined(separator: "+")
                        mergeHint = "「" + laser.filter { selected.contains($0.id) }.map(\.name).joined(separator: "」「")
                            + "」は1枚の板を曲げて作る(例: コの字に曲げて3面を覆う)。1枚の展開にしてください。"
                        showMerge = true
                    } label: {
                        Label("選んだ\(selected.count)つを1枚にまとめる", systemImage: "arrow.triangle.merge")
                    }
                    .disabled(selected.count < 2 || running)
                    // v5.0.97: 大事なボタンなので金のボタンにした
                    Button {
                        makingShape = true
                    } label: {
                        GoldWideButtonLabel(title: "形から部品を作る", systemImage: "square.on.square.dashed")
                    }
                    .buttonStyle(.smPress)
                    .disabled(running)
                    Button {
                        reHints = d.hints ?? ""
                        showReinventory = true
                    } label: {
                        Label("前提を足して部品一覧を読み直す", systemImage: "arrow.clockwise")
                    }
                    .disabled(running)
                    Button {
                        showOriginal = true
                    } label: {
                        Label("元の図面を見る", systemImage: "doc.text.image")
                    }
                }

                if !others.isEmpty {
                    Section {
                        ForEach(others) { p in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(p.name).font(.footnote)
                                    Text(p.process.label).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("板にする") { setProcess(p.id, .laser) }
                                    .font(.caption).buttonStyle(.smRaised)
                                Button(role: .destructive) {
                                    PartOps.remove(store, drawingID: drawingID, partID: p.id)
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        Text("レーザー対象外(データは作りません)")
                    }
                }

                if let e = errorText {
                    Section { Text(e).foregroundStyle(.red).font(.footnote) }
                }
                Section {
                    Color.clear.frame(height: 60)
                }
                .listRowBackground(Color.clear)
            }
            .smScreen() // v3.9: アマダの赤の背景
            .modifier(ClaudeRedoHost(drawingID: drawingID, request: $redo))   // v5.0.98
            .navigationTitle("部品を確かめる")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button {
                    guard !running else { return }
                    Task { await readFlats() }
                } label: {
                    HStack {
                        Spacer()
                        if running { SpinningGear(size: 30) }
                        Text(running ? (progressText.isEmpty ? "展開を読み取り中…" : progressText) : "この部品で展開を読む")
                            .font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.6)
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.smRaisedProminent)
                .foregroundStyle(Theme.red)
                .disabled(laser.isEmpty && !running)
                .padding(.horizontal)
                .padding(.bottom, 6)
                .background(.ultraThinMaterial)
            }
            .sheet(isPresented: $makingShape) {
                ShapePartSheet(drawingID: drawingID)
            }
            .sheet(isPresented: $showMerge) {
                NavigationStack {
                    Form {
                        Section("まとめた板の名前") {
                            TextField("名前", text: $mergeName)
                        }
                        Section {
                            TextField("どう曲げて作るか", text: $mergeHint, axis: .vertical).lineLimit(3...8)
                        } header: {
                            Text("AIへの指示")
                        } footer: {
                            Text("例: 「側板・天板・側板を1枚の細長い板でコの字に曲げる」。材質・板厚・数量は最初に選んだ部品と同じになります(あとで直せます)。")
                        }
                    }
                    .smScreen() // v3.9: アマダの赤の背景
                    .navigationTitle("1枚にまとめる")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("やめる") { showMerge = false } }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("まとめる") {
                                PartOps.merge(store, drawingID: drawingID, partIDs: Array(selected), name: mergeName, hint: mergeHint)
                                selected = []
                                showMerge = false
                            }.bold()
                        }
                    }
                }
            }
            .sheet(isPresented: $showReinventory) {
                NavigationStack {
                    Form {
                        Section {
                            TextField("例: 部品は8種類。板厚違いは1種類。大きい板をコの字に曲げて3面を覆う", text: $reHints, axis: .vertical)
                                .lineLimit(3...8)
                            TemplateBar(set: .hintsAssembly, text: $reHints)   // v4.1
                        } header: {
                            Text("前提")
                        } footer: {
                            Text("部品一覧をAIに読み直させます。今の一覧(直した所も)は置き換わります。「形から作った部品」は残ります。")
                        }
                    }
                    .smScreen() // v3.9: アマダの赤の背景
                    .navigationTitle("部品一覧を読み直す")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("やめる") { showReinventory = false } }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("読み直す") {
                                showReinventory = false
                                Task { await reInventory() }
                            }.bold()
                        }
                    }
                }
            }
            .sheet(isPresented: $showOriginal) {
                NavigationStack {
                    ScrollView {
                        ForEach(d.imageFiles, id: \.self) { f in
                            if let img = store.loadImage(f) { Image(uiImage: img).resizable().scaledToFit() }
                        }
                    }
                    .navigationTitle("元の図面")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // v5.0.34: 戻るボタン(元の画面に戻る)
                        ToolbarItem(placement: .topBarLeading) {
                            Button { showOriginal = false } label: {
                                Image(systemName: "chevron.left").font(.headline)
                            }
                            .accessibilityLabel("戻る")
                        }
                    }
                }
            }
            .alert("この部品を削除しますか?",
                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("削除", role: .destructive) {
                    if let r = deleting {
                        selected.remove(r.id)
                        PartOps.remove(store, drawingID: drawingID, partID: r.id)
                    }
                    deleting = nil
                }
                Button("やめる", role: .cancel) { deleting = nil }
            }
        } else {
            Text("図面が見つかりません")
        }
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func setProcess(_ id: UUID, _ p: PartProcess) {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let pi = store.drawings[di].parts.firstIndex(where: { $0.id == id }) else { return }
        store.drawings[di].parts[pi].process = p
        store.drawings[di].parts[pi].include = p == .laser
        selected.remove(id)
        store.save()
    }

    /// 段階B: 展開がまだ無い部品だけ読む
    @MainActor private func readFlats() async {
        guard let d = drawing else { return }
        errorText = nil
        // v5.0.98: アプリの中のAIを使わないときは、Claude のアプリで展開を読む(形から作った部品・取り込んだDXFだけなら読まなくてよい)
        if !InAppAI.isOn, d.parts.contains(where: { $0.process == .laser && $0.shapeKind == nil && $0.flat == nil && $0.importedDXF == nil }) {
            let names = d.parts.filter { $0.process == .laser && $0.include }.map { $0.name }.joined(separator: "・")
            redo = ClaudeRedoRequest(title: "この部品で展開を読む",
                                     request: "次の部品の分け方で、それぞれの展開を読んでください: \(names)。")
            return
        }
        running = true
        let keep = KeepAwake()
        keep.begin()
        defer { running = false; keep.end() }
        let imgs = d.imageFiles.compactMap { store.loadImage($0) }
        let needsAI = d.parts.contains { $0.process == .laser && $0.shapeKind == nil && $0.flat == nil && $0.importedDXF == nil }
        if needsAI && imgs.isEmpty { errorText = "元の写真がありません"; return }
        // v5.0.0: AIで読むときだけ、自分のキーか無料体験の受付を用意する
        let reader: DrawingReader
        do {
            let key = needsAI ? (try await AIAccess.claudeKey(store)) : store.apiKey
            reader = DrawingReader(apiKey: key, settings: store.settings)
        } catch {
            errorText = error.localizedDescription
            return
        }
        do {
            // v4.0: 先読みが済んでいる部品(中身を変えていないもの)は、その結果を使う
            let pre = Prefetcher.shared.take(record: d)
            let result = try await reader.readFlats(record: d, images: imgs, prefetched: pre) { text in progressText = text }
            store.upsert(result)
            DoneChime.shared.done(success: true, title: result.title)
        } catch {
            errorText = error.localizedDescription
            DoneChime.shared.done(success: false)
        }
    }

    /// 前提を足して段階Aをやり直す(形から作った部品は残す)
    @MainActor private func reInventory() async {
        guard let d = drawing else { return }
        errorText = nil
        // v5.0.98: アプリの中のAIを使わないときは、Claude のアプリで読み直す
        if !InAppAI.isOn {
            let h = reHints.trimmingCharacters(in: .whitespacesAndNewlines)
            redo = ClaudeRedoRequest(title: "部品一覧を読み直す",
                                     request: "次の前提を足して、部品の分け方から読み直してください。" + (h.isEmpty ? "" : "\n前提: " + h),
                                     kind: .assembly, includeCurrent: false)
            return
        }
        running = true
        let keep = KeepAwake()
        keep.begin()
        defer { running = false; keep.end() }
        let imgs = d.imageFiles.compactMap { store.loadImage($0) }
        guard !imgs.isEmpty else { errorText = "元の写真がありません"; return }
        let reader: DrawingReader
        do {
            reader = DrawingReader(apiKey: try await AIAccess.claudeKey(store), settings: store.settings)
        } catch {
            errorText = error.localizedDescription
            return
        }
        do {
            var result = try await reader.readInventory(images: imgs, into: d, hints: reHints) { text in progressText = text }
            let kept = d.parts.filter { $0.shapeKind != nil }
            for var k in kept {
                if result.parts.contains(where: { $0.partKey == k.partKey }) { k.partKey = PartOps.newKey(result) }
                result.parts.append(k)
            }
            selected = []
            store.upsert(result)
            // v4.0: 部品一覧を読み直したら、先読みもやり直す
            Prefetcher.shared.start(record: result, images: imgs, reader: reader)
            DoneChime.shared.done(success: true, title: result.title)
        } catch {
            errorText = error.localizedDescription
            DoneChime.shared.done(success: false)
        }
    }
}

/// 「部品を確かめる」の1行(部品1つ分)
struct ReviewPartRow: View {
    let number: Int
    @Binding var part: Part
    let selected: Bool
    let settings: AppSettings
    var onSelect: () -> Void
    var onDuplicate: () -> Void
    var onExclude: () -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onSelect) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(selected ? Color.yellow : Color.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(selected ? "選択を外す" : "選ぶ")
                Text("部品\(number)").font(.headline).foregroundStyle(Theme.redText)
                TextField("名前", text: $part.name).font(.headline)
            }
            if let k = part.shapeKind, let sk = ShapeKind(rawValue: k) {
                Text("形から作成済み(\(sk.label))・展開は読みません")
                    .font(.caption.bold()).foregroundStyle(.cyan)
                let built = Geometry.build(part: part, settings: settings)
                if !built.outline.isEmpty {
                    PartPreview(built: built, showLabels: false)
                        .frame(height: 120)
                }
            } else if part.flat != nil {
                Text("展開は読み取り済み").font(.caption.bold()).foregroundStyle(.green)
            }
            if let by = part.addedBy {
                Text(by == "user" ? "作業者が追加・まとめた部品" : "部品表に無い板(AIが追加)")
                    .font(.caption2).foregroundStyle(.orange)
            }
            if !part.viewsDescription.isEmpty {
                Text("描かれている所: " + part.viewsDescription)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack {
                // v4.0: 材質が空なら赤(必須)
                TextField("材質(必須)", text: $part.material)
                    .textFieldStyle(.roundedBorder)
                    .attention(part.material.isEmpty ? .required : .ok)
                Text("t")
                ThicknessField(part: $part)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 80, maxWidth: 140)
            }
            .font(.subheadline)
            Stepper("数量 \(part.quantity)枚", value: $part.quantity, in: 1...999)
                .font(.subheadline)
            Toggle("勝手違い(左右反転)も作る", isOn: $part.mirrorPair)
                .font(.subheadline)
            if part.shapeKind == nil {
                TextField("この部品への指示(任意)例: 3面を1枚で覆うコの字", text: $part.userHint, axis: .vertical)
                    .font(.footnote)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 8) {
                Button(action: onDuplicate) { Label("複製", systemImage: "plus.square.on.square") }
                Button(action: onExclude) { Label("対象外", systemImage: "nosign") }
                Spacer()
                Button(role: .destructive, action: onDelete) { Label("削除", systemImage: "trash") }
            }
            .font(.caption)
            .buttonStyle(.smRaised)
        }
        .padding(.vertical, 4)
    }
}


/// v4.0: 会社名の表示と入力。
///  DXFは「DXF → 会社 → 素材 → 板厚」のフォルダに分けて保存するので、会社名が空だと
///  「会社名未確定」のフォルダに入ってしまう。②の画面で見えるようにし、読み取れなかったときは入力をうながす
struct CompanyField: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    /// 赤い背景の上に置くとき true(注意の文字を黄色にする)
    var onRed: Bool = false

    /// v5.0.63: 入力欄の文字は画面の中で持ち、図面の記録へはそこから書き写す
    ///  (記録から直接読み書きすると、保存のたびに入力欄が作り直され、日本語入力の途中でカーソルが消えることがあった)
    @State private var text = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var stored: String { store.drawings.first(where: { $0.id == drawingID })?.company ?? "" }

    private func commit() {
        guard loaded, let di = store.drawings.firstIndex(where: { $0.id == drawingID }) else { return }
        if store.drawings[di].company != text {
            store.drawings[di].company = text
            store.save()
        }
    }

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("会社名").font(.subheadline.bold())
                // v4.0: 文字は白(暗い入力欄に黒い文字で、会社名が入っていても見えなかった)
                TextField("例: 日新電子工業", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .foregroundStyle(Color.white)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { commit() }
                AttentionTag(level: empty ? .check : .ok)
            }
            .attention(empty ? .check : .ok)   // v4.0: 空なら オレンジ(DXFは作れるが「会社名未確定」に入る)
            if empty {
                Text("図面から会社名を読み取れませんでした。入力しないと、DXFは「会社名未確定」のフォルダに保存されます")
                    .font(.caption)
                    .foregroundStyle(onRed ? Color.yellow : Color.orange)
            } else {
                Text("DXFは「DXF → \(Exporter.companyFolder(text)) → 素材 → 板厚」のフォルダに保存されます")
                    .font(.caption)
                    .foregroundStyle(onRed ? Color.white.opacity(0.8) : Color.secondary)
            }
        }
        .onAppear {
            if !loaded { text = stored; loaded = true }
        }
        .onChange(of: text) { _, _ in commit() }   // DXFを作るボタンをすぐ押しても、入れた会社名が使われるように
        .onChange(of: focused) { _, now in
            if !now { commit() }
        }
        .onDisappear { commit() }
    }
}


/// v4.0: 部品の「確認済み」ボタン
struct ConfirmPartButton: View {
    let confirmed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: confirmed ? "checkmark.square.fill" : "square")
                    .font(.title3)
                Text(confirmed ? "確認済み(図面と見比べた)" : "図面と見比べたら、ここを押して確認済みにする")
                    .font(.subheadline.bold())
                Spacer()
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(.smRaised)
        .tint(confirmed ? Color.green : Color.yellow)
    }
}

extension ResultView {
    /// v5.0.2: 見比べ画面の「確認しました」(そのときの形・板厚・数量を覚える。あとで変えるとまた確認が必要)
    func confirmPart(_ id: UUID) {
        guard let a = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let b = store.drawings[a].parts.firstIndex(where: { $0.id == id }) else { return }
        var p = store.drawings[a].parts[b]
        p.confirmed = true
        p.confirmedFlat = p.flat
        p.confirmedThickness = p.thickness
        p.confirmedQuantity = p.quantity
        store.drawings[a].parts[b] = p
        store.save()
    }

    /// v5.0.2: DXFのボタンの上の「あと何個」
    func waitingText(_ waiting: [Part], in laser: [Part]) -> String {
        let numbers = waiting.compactMap { w in laser.firstIndex(where: { $0.id == w.id }).map { "部品\($0 + 1)" } }
        return "確認待ち: \(numbers.joined(separator: "・"))(オレンジの「確認・変更」から)"
    }

    /// v4.0: 確認済みの印を付ける/外す
    func toggleConfirm(_ id: UUID) {
        guard let a = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let b = store.drawings[a].parts.firstIndex(where: { $0.id == id }) else { return }
        var p = store.drawings[a].parts[b]
        if p.isConfirmed {
            p.confirmed = nil
            p.confirmedFlat = nil
            p.confirmedThickness = nil
            p.confirmedQuantity = nil
        } else {
            p.confirmed = true
            p.confirmedFlat = p.flat
            p.confirmedThickness = p.thickness
            p.confirmedQuantity = p.quantity
        }
        store.drawings[a].parts[b] = p
        store.save()
    }
}


/// v4.0: 「② 形を確かめる」の上の、確認の進み具合・加工済みの印・色の意味
struct ResultStatusBar: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID

    var body: some View {
        let d = store.drawings.first(where: { $0.id == drawingID })
        let processed = d?.processed == true
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                // v4.2.3: 「確認済み」の表示は外した(見比べと要確認の表示で確かめる)
                Spacer()
                Button {
                    toggleProcessed()
                } label: {
                    Label(processed ? "加工済み" : "加工済みにする",
                          systemImage: processed ? "checkmark.seal.fill" : "seal")
                        .font(.subheadline.bold())
                }
                .buttonStyle(.smRaised)
                .tint(processed ? Color.green : Color.white)
            }
            AICostLine(drawingID: drawingID)
            AttentionLegend()
        }
        .onAppear { CostLedger.shared.openDrawing = drawingID }
    }

    private func toggleProcessed() {
        guard let a = store.drawings.firstIndex(where: { $0.id == drawingID }) else { return }
        let on = store.drawings[a].processed != true
        store.drawings[a].processed = on ? true : nil
        store.drawings[a].processedAt = on ? Date() : nil
        store.save()
    }
}

/// v4.0: パソコンで作ったDXFを、この図面の部品として取り込むボタン
struct ImportDXFSection: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                importing = true
            } label: {
                Label("パソコンで作ったDXFを取り込む", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.smRaised)
            .controlSize(.large)
            Text("手入力でしか作れない複雑な板などを、パソコンで作ったDXFのまま、この図面の部品として一緒にしておけます。OneDrive・Googleドライブ・iCloud・「ファイル」アプリから選べます(いくつでも)。形もDXFも変えずにそのまま送ります。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let m = message {
                Text(m)
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .attention(.check)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [ImportedDXF.contentType],
                      allowsMultipleSelection: true) { result in
            importDXF(result)
        }
    }

    /// 選んだDXFファイルを、この図面の部品として追加する
    private func importDXF(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result,
              let di = store.drawings.firstIndex(where: { $0.id == drawingID }) else {
            message = "ファイルを選べませんでした"
            return
        }
        var added = 0
        var failed: [String] = []
        for u in urls {
            guard let saved = ImportedDXF.copyIn(u) else { failed.append(u.lastPathComponent); continue }
            guard DXFReader.load(ImportedDXF.url(saved)) != nil else {
                ImportedDXF.remove(saved)
                failed.append(u.lastPathComponent)
                continue
            }
            let base = u.deletingPathExtension().lastPathComponent
            let g = ImportedDXF.guess(from: base)
            let defaultMaterial = store.drawings[di].parts.first(where: { $0.process == .laser })?.material ?? ""
            var p = Part()
            p.partKey = PartOps.newKey(store.drawings[di])
            p.name = base + "(取り込みDXF)"
            p.material = g.material ?? defaultMaterial
            p.thickness = g.thickness
            p.thicknessSource = g.thickness == nil ? "unknown" : "user"
            p.quantity = g.quantity ?? 1
            p.process = .laser
            p.include = true
            p.addedBy = "user"
            p.importedDXF = saved
            p.importedName = u.lastPathComponent
            store.drawings[di].parts.append(p)
            added += 1
        }
        store.save()
        var msg = ""
        if added > 0 {
            msg = "\(added)個のDXFを部品として追加しました。材質・板厚・数量を確かめてください(赤い所は必ず入力)"
        }
        if !failed.isEmpty {
            if !msg.isEmpty { msg += "\n" }
            msg += "読み込めなかったファイル: " + failed.joined(separator: "、") + "(線・円弧・円・ポリラインのDXFに対応しています)"
        }
        message = msg
    }
}

/// v4.0.2: この図面の読み取りにかかったAIの費用(読み直し・写真合わせも含む)
struct AICostLine: View {
    let drawingID: UUID
    var compact = false

    // v5.0.99: 金額の表示はアプリから外した(呼ばれても何も出さない)
    var body: some View { EmptyView() }
    @ViewBuilder var oldBody: some View {
        let _ = CostBoard.shared.version   // 費用が増えたら表示し直す
        if let e = CostLedger.shared.entry(drawingID), e.usd > 0 {
            if compact {
                Text("AI費用 " + CostLedger.text(e.usd))
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "yensign.circle")
                    Text("この図面のAI費用 " + CostLedger.text(e.usd))
                    // v4.3.4: 答えの長さ(出力トークン)も出す。高くなった原因が分かるように
                    // v4.4.7: 読み取りにかかった時間も出す
                    Text("(AIに\(e.calls)回・答え\(e.outputTokens)トークン" + (e.seconds.map { "・" + CostLedger.timeText($0) } ?? "") + ")")
                        .foregroundStyle(.white.opacity(0.7))
                }
                .font(.footnote)
                .foregroundStyle(.white)
            }
        }
    }
}

/// v4.1: 平板・曲げ板で読んだ図面を、別の種類で読み直す
struct ReadKindSwitchSection: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var redo: ClaudeRedoRequest?   // v5.0.98
    @State private var running = false
    @State private var progressText = ""
    @State private var errorText: String?
    @State private var asking: ReadKind?

    var body: some View {
        // v5.0.16: 組立品(いちばん上の段階)で読んだときは、この枠ごと出さない
        if let d = store.drawings.first(where: { $0.id == drawingID }), d.kind != .assembly,
           ReadKind.allCases.contains(where: { $0.rank > d.kind.rank }) {
            VStack(alignment: .leading, spacing: 8) {
                Text("今の読み方: \(d.kind.label)(\(d.kind.detail))")
                    .font(.subheadline.bold()).foregroundStyle(.white)
                // v5.0.16: 今より下の段階(曲げ板 → 平板など)では読み直さないので、上の段階だけを出す
                ForEach(ReadKind.allCases.filter { $0.rank > d.kind.rank }) { k in
                    Button {
                        // v5.0.99: Claude で読むとき(初期値)は、費用の確認(以前の案内)を出さずにすぐ開く
                        if InAppAI.isOn { asking = k } else { Task { await reread(as: k) } }
                    } label: {
                        HStack {
                            Image(systemName: k.icon)
                            Text("\(k.label)(\(k.detail))として読み直す")
                            Spacer()
                        }
                    }
                    .buttonStyle(.smRaised)
                    .disabled(running)
                }
                if running {
                    HStack {
                        SpinningGear(size: 28)
                        Text(progressText.isEmpty ? "読み直し中…" : progressText).font(.footnote)
                    }
                    .foregroundStyle(.white)
                }
                Text("図面の種類を間違えたとき・形が足りないときに使います。今の部品の形は置き換わります(形から作った部品・取り込んだDXFは残ります)。")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                if let e = errorText { Text(e).foregroundStyle(.red).font(.footnote) }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.09)))
            .modifier(ClaudeRedoHost(drawingID: drawingID, request: $redo))   // v5.0.98
            .confirmationDialog(asking.map { "\($0.label)として読み直しますか?" } ?? "",
                                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible) {
                Button("読み直す") {
                    if let k = asking { Task { await reread(as: k) } }
                    asking = nil
                }
                Button("やめる", role: .cancel) { asking = nil }
            } message: {
                Text(asking?.costHint ?? "")
            }
        }
    }

    @MainActor private func reread(as k: ReadKind) async {
        guard !running else { return }
        errorText = nil
        // v5.0.98: アプリの中のAIを使わないとき(初期値)は、Claude のアプリで読み直す
        if !InAppAI.isOn {
            redo = ClaudeRedoRequest(title: "\(k.label)として読み直す",
                                     request: "この図面を「\(k.label)(\(k.detail))」として、最初から読み直してください。前の答えの部品の分け方にこだわらず、図面にある板をすべて出してください。",
                                     kind: k, includeCurrent: false)
            return
        }
        running = true
        let keep = KeepAwake()
        keep.begin()
        defer { running = false; keep.end() }
        do {
            try await Self.perform(store: store, drawingID: drawingID, as: k) { text in progressText = text }
        } catch {
            errorText = error.localizedDescription
            DoneChime.shared.done(success: false)
        }
    }

    /// 別の種類で読み直す(このセクションと、v4.2 の黄色の注意の両方から使う)
    @MainActor static func perform(store: AppStore, drawingID: UUID, as k: ReadKind,
                                   progress: @escaping @MainActor (String) -> Void) async throws {
        guard let d = store.drawings.first(where: { $0.id == drawingID }) else { return }
        let imgs = d.imageFiles.compactMap { store.loadImage($0) }
        guard !imgs.isEmpty else { throw ClaudeError.noToolResult("元の写真がありません") }
        let reader = DrawingReader(apiKey: try await AIAccess.claudeKey(store), settings: store.settings)
        // v5.0.10: 別の種類での読み直しも「正確」で(平板だけ速め)。手で足した部品・取り込んだDXFは残す
        var result = try await reader.readChatStyle(kind: k, images: imgs, into: d, hints: d.hints ?? "",
                                                    fast: k == .flat, progress: progress)
        let kept = d.parts.filter { $0.shapeKind != nil || $0.importedDXF != nil }
        for var p in kept {
            if result.parts.contains(where: { $0.partKey == p.partKey }) { p.partKey = PartOps.newKey(result) }
            result.parts.append(p)
        }
        result.kindSuggestion = nil
        result.kindSuggestionNote = nil
        store.upsert(result)
        DoneChime.shared.done(success: true, title: result.title)
    }
}

/// v4.2: 選んだ種類(平板・曲げ板)が図面と合わないと分かったときの注意。
///  例:「この図面は3つの部品からなる組立品で、そのうち2つに曲げがあるものではありませんか?」
///  ボタン1つで勧める種類で読み直せる。「このままでよい」で消せる
struct KindSuggestionBanner: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var redo: ClaudeRedoRequest?   // v5.0.98
    @State private var running = false
    @State private var progressText = ""
    @State private var errorText: String?

    var body: some View {
        if let d = store.drawings.first(where: { $0.id == drawingID }),
           let raw = d.kindSuggestion, let k = ReadKind(rawValue: raw), k.rank > d.kind.rank {
            // v5.0.16: 下の段階(平板など)を勧める注意は出さない
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("図面の種類を確かめてください").font(.subheadline.bold())
                }
                .foregroundStyle(Color.yellow)
                Text(d.kindSuggestionNote ?? "")
                    .font(.footnote)
                    .foregroundStyle(Color.yellow)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await reread(as: k) }
                } label: {
                    HStack {
                        Image(systemName: k.icon)
                        Text("\(k.label)として読み直す")
                            .bold()
                        Spacer()
                    }
                }
                .buttonStyle(.smRaisedProminent)
                .tint(Color.yellow)
                .foregroundStyle(Color.black)
                .disabled(running)
                Button("このままでよい(注意を消す)") { dismiss() }
                    .font(.footnote)
                    .foregroundStyle(Color.yellow.opacity(0.85))
                    .disabled(running)
                if running {
                    HStack {
                        SpinningGear(size: 28)
                        Text(progressText.isEmpty ? "読み直し中…" : progressText).font(.footnote)
                    }
                    .foregroundStyle(Color.white)
                }
                Text(k.costHint).font(.caption).foregroundStyle(Color.white.opacity(0.7))
                if let e = errorText { Text(e).foregroundStyle(Color.red).font(.footnote) }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.yellow.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.yellow, lineWidth: 1.5))
            .modifier(ClaudeRedoHost(drawingID: drawingID, request: $redo))   // v5.0.98
        }
    }

    @MainActor private func reread(as k: ReadKind) async {
        guard !running else { return }
        errorText = nil
        // v5.0.98: アプリの中のAIを使わないとき(初期値)は、Claude のアプリで読み直す
        if !InAppAI.isOn {
            redo = ClaudeRedoRequest(title: "\(k.label)として読み直す",
                                     request: "この図面を「\(k.label)(\(k.detail))」として、最初から読み直してください。前の答えの部品の分け方にこだわらず、図面にある板をすべて出してください。",
                                     kind: k, includeCurrent: false)
            return
        }
        running = true
        let keep = KeepAwake()
        keep.begin()
        defer { running = false; keep.end() }
        do {
            try await ReadKindSwitchSection.perform(store: store, drawingID: drawingID, as: k) { text in progressText = text }
        } catch {
            errorText = error.localizedDescription
            DoneChime.shared.done(success: false)
        }
    }

    @MainActor private func dismiss() {
        guard var d = store.drawings.first(where: { $0.id == drawingID }) else { return }
        d.kindSuggestion = nil
        d.kindSuggestionNote = nil
        store.upsert(d)
    }
}


/// v5.0.25: 結果の画面を開いたときの案内(OKで閉じる)
struct CheckGuidePopup: View {
    var onOK: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text("DXFを作る前に確認してください")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.title3.bold())
                .foregroundStyle(Color.orange)
                VStack(alignment: .leading, spacing: 12) {
                    Text("読み取った数値には、推定した所や確かめてほしい所があります。")
                    Text("各部品のオレンジの「確認・変更」を押し、図面と見比べながら1行ずつ右の丸を押してください。")
                    // v5.0.26: オレンジでない所も確認が必要なことをはっきり書く
                    Text("オレンジの所は特に注意が必要な所です。オレンジでない所も読み取りの誤りがありえるので、すべての行を図面と見比べてください。")
                        .foregroundStyle(Color.orange.opacity(0.95))
                    Text("最後に「すべて確認しました」を押すと、DXFファイルを作れるようになります。")
                }
                .font(.body)
                .foregroundStyle(Color.white)
                .fixedSize(horizontal: false, vertical: true)
                Button(action: onOK) {
                    Text("OK")
                        .font(.title3.bold())
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.orange))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(22)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(Color(red: 0.16, green: 0.07, blue: 0.08))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.orange.opacity(0.8), lineWidth: 1.5))
            )
            .padding(.horizontal, 28)
        }
        .transition(.opacity)
    }
}


// MARK: - v5.0.86 数字で直してClaudeに送り直す
//  部品ごとに「直す所」を数字で書くと、今の答え(sheetmaster-1)と直す所をまとめた訂正文を作る。
//  共有の画面でClaude(写真付き)に送るか、コピーして同じチャットに貼る。
//  Claudeが出し直した答えをペーストすると、この図面の部品を置き換える(写真・図面の記録はそのまま)。

enum ClaudeCorrection {
    static let marker = "【SHEET MASTER 訂正依頼(sheetmaster-1)】"

    /// 今の答え(アプリで直した名前・材質・板厚・数量は上書き)
    static func currentJSON(_ d: DrawingRecord) -> String {
        var parts: [[String: Any]] = []
        for p in d.parts where p.include {
            var o: [String: Any] = [:]
            if let raw = p.flat?.rawJSON, let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                o = obj
            } else {
                o["note"] = "この部品はアプリで作った(AIの答えが無い)。外形の頂点数 \(p.flat?.outline.count ?? 0)・穴 \(p.flat?.holes.count ?? 0)"
            }
            o["part_name"] = p.name
            if !p.material.isEmpty { o["material"] = p.material }
            if let t = p.thickness { o["thickness_mm"] = t }
            o["quantity"] = p.quantity
            o["mirror_pair"] = p.mirrorPair
            parts.append(o)
        }
        var root: [String: Any] = [
            "format": "sheetmaster-1",
            "drawing_number": d.drawingNumber,
            "title": d.title,
            "company": d.company ?? "",
            "product_number": d.productNumber,
            "notes": d.notes,
            "questions": d.questions,
        ]
        root["parts"] = parts
        return J.pretty(root)
    }

    static func text(_ d: DrawingRecord, fixes: [(String, String)], general: String) -> String {
        var t = marker + """

前に読んだ図面の答えを、図面に詳しい作業者が数字で訂正します。訂正を反映して、sheetmaster-1 の JSON 全体を出し直してください。
- 訂正していない部品も、すべて parts に入れる(アプリは JSON 全体で置き換える)
- 作業者の数字は、図面の読みや推定より優先する。訂正に合わせて、関係する外形の頂点・穴・曲げ線もそろえて直す
- 訂正した所の check は消す。まだ推定の所には check を残す
- 「消す」と書かれた部品は消す。「足す」と書かれた板は新しく parts に入れる
- 説明は短くし、最後に JSON を1つだけ返す。図面の写真が付いていなければ、このチャットの前の写真を使う

【訂正】

"""
        for (name, fix) in fixes {
            t += "・\(name): \(fix)\n"
        }
        let g = general.trimmingCharacters(in: .whitespacesAndNewlines)
        if !g.isEmpty { t += "・全体: \(g)\n" }
        t += "\n【今の答え】\n```json\n" + currentJSON(d) + "\n```\n"
        return t
    }
}

struct ClaudeCorrectionButton: View {
    let drawingID: UUID
    @State private var show = false

    var body: some View {
        Button { show = true } label: {
            Label("数字で直してClaudeに送り直す", systemImage: "pencil.and.list.clipboard")
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.smRaised)
        .sheet(isPresented: $show) {
            NavigationStack { ClaudeCorrectionView(drawingID: drawingID) }
        }
    }
}

struct ClaudeCorrectionView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    @State private var fixes: [UUID: String] = [:]
    @State private var general = ""
    @State private var shareItems: [Any] = []
    @State private var showShare = false
    @State private var message: String?
    @State private var isError = false
    @State private var sent = false

    private var drawing: DrawingRecord? { store.drawings.first { $0.id == drawingID } }

    var body: some View {
        List {
            Section {
                Text("違っている所を、部品ごとに数字で書いてください。図面の寸法どおりの言い方で大丈夫です。")
                    .font(.subheadline)
                Text("例: 「左側板の上の欠きの高さは120」「幅は235ではなく230」「この部品は無い(消す)」")
                    .font(.caption).foregroundStyle(Theme.goldText)
                // v5.0.102: 組立品の直し方の例(折りたたみ)
                if (drawing?.parts.count ?? 0) > 1 {
                    DisclosureGroup("組立品の直し方の例") {
                        AssemblyFixGuide(numbered: false).padding(.vertical, 6)
                    }
                    .font(.subheadline.bold())
                    .tint(Theme.gold)
                }
            }
            if let d = drawing {
                Section {
                    ForEach(Array(d.parts.filter { $0.include }.enumerated()), id: \.element.id) { pair in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("部品\(pair.offset + 1) \(pair.element.name)").font(.subheadline.bold())
                            TextField("直す所(空ならそのまま)", text: Binding(
                                get: { fixes[pair.element.id] ?? "" },
                                set: { fixes[pair.element.id] = $0 }), axis: .vertical)
                                .lineLimit(1...4)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("部品ごとに直す所")
                }
                Section {
                    TextField("例: 奥に550×25の小さい板が1枚足りない", text: $general, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("全体(足りない板・部品の分け方など)")
                }
                Section {
                    Button {
                        send(d)
                    } label: {
                        Label("Claudeに送る(写真と一緒に)", systemImage: "paperplane.fill").font(.headline)
                    }
                    Button {
                        if let t = buildText(d) {
                            UIPasteboard.general.string = t
                            sent = true
                            isError = false
                            message = "訂正文をコピーしました。前に読んだClaudeのチャットに貼り付けて送ってください。"
                        }
                    } label: {
                        Label("訂正文をコピーだけする(同じチャットに貼る)", systemImage: "doc.on.doc")
                    }
                } footer: {
                    Text("前に読んだチャットが残っていれば、コピーして同じチャットに貼るのが一番正確です。")
                }
                if sent {
                    Section {
                        Button {
                            replaceFromClipboard(d)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.on.clipboard")
                                Text("出し直した答えをペーストして置き換える").lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .font(.subheadline.bold())
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Capsule().fill(Theme.gold))
                        }
                        .buttonStyle(.borderless)
                    } footer: {
                        Text("Claudeの答えをコピーしてから押します。部品がそっくり置き換わります(写真・図面の記録はそのまま)。")
                    }
                }
                if let m = message {
                    Section {
                        Text(m).font(.caption.bold()).foregroundStyle(isError ? Color.orange : Theme.goldText)
                    }
                }
            }
        }
        .smScreen()
        .navigationTitle("数字で直す")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
        .sheet(isPresented: $showShare) {
            ClaudeShareSheet(items: shareItems) { completed in
                Task { @MainActor in
                    showShare = false
                    sent = true
                    isError = false
                    message = completed
                        ? "Claudeで送信してください。答えが出たらコピーして、下の「出し直した答えをペーストして置き換える」を押します。"
                        : "共有の画面を閉じました。訂正文はコピーしてあるので、Claudeのチャットに貼り付けても送れます。"
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func buildText(_ d: DrawingRecord) -> String? {
        var list: [(String, String)] = []
        for (i, p) in d.parts.filter({ $0.include }).enumerated() {
            let f = (fixes[p.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !f.isEmpty { list.append(("部品\(i + 1)「\(p.name)」", f)) }
        }
        guard !list.isEmpty || !general.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            isError = true
            message = "直す所を1つ以上書いてください。"
            return nil
        }
        return ClaudeCorrection.text(d, fixes: list, general: general)
    }

    private func send(_ d: DrawingRecord) {
        guard let t = buildText(d) else { return }
        UIPasteboard.general.string = t
        let photos: [Any] = d.imageFiles.compactMap { store.loadImage($0) }.map { ClaudeAuto.sendable($0) as Any }
        // v5.0.99: 共有の画面は UIKit で直接出す
        SharePresenter.present([t as Any] + photos) { completed in
            sent = true
            isError = false
            message = completed
                ? "Claudeで送信してください。答えが出たらコピーして、下の「出し直した答えをペーストして置き換える」を押します。"
                : "共有の画面を閉じました。訂正文はコピーしてあるので、Claudeのチャットに貼り付けても送れます。"
        }
    }

    private func replaceFromClipboard(_ d: DrawingRecord) {
        guard let text = PasteGuide.shared.readClipboard(), text.contains("{") else {
            isError = true
            message = "コピーされた答えがありません。Claudeの答えの下のコピーのボタンを押してから、もう一度押してください。"
            return
        }
        if text.contains(ClaudeCorrection.marker) || (text.contains(Prompts.chatPromptMarker) && !text.contains("\"parts\"")) {
            isError = true
            message = "コピーされているのは訂正文(または指示文)です。Claudeが出し直した答えをコピーしてから押してください。"
            return
        }
        // v5.0.96: 答えが出ている途中でコピーしたとき
        if PasteCheck.isCut(text) {
            isError = true
            message = PasteCheck.cutMessage
            return
        }
        do {
            let fresh = try DrawingReader.importPasted(text)
            var rec = d
            rec.parts = fresh.parts
            if !fresh.drawingNumber.isEmpty { rec.drawingNumber = fresh.drawingNumber }
            if !fresh.title.isEmpty { rec.title = fresh.title }
            if let c = fresh.company, !c.isEmpty { rec.company = c }
            if !fresh.productNumber.isEmpty { rec.productNumber = fresh.productNumber }
            rec.notes = fresh.notes
            rec.questions = fresh.questions
            rec.readKind = fresh.readKind
            store.upsert(rec)
            isError = false
            message = nil
            dismiss()
        } catch {
            isError = true
            message = error.localizedDescription
        }
    }
}

// MARK: - v5.0.98 アプリの中のAIを使わないとき(初期値)の読み直し: Claudeに送って、答えをペーストで置き換える
//  「○○として読み直す」「指示して読み直す」「板を追加して読む」「前提を足して部品一覧を読み直す」「この部品で展開を読む」は、
//  アプリの中のAIがオフのとき、この画面で Claude のアプリに頼む(写真と指示文と今の答えを送る → 答えをペースト)。

struct ClaudeRedoRequest: Identifiable {
    let id = UUID()
    /// 画面の題(例: 組立品として読み直す)
    let title: String
    /// Claudeに頼むこと(作業者の言葉や、決まった依頼文)
    let request: String
    /// 読み方を変えるとき(nil = 今の読み方のまま)
    var kind: ReadKind? = nil
    /// 今の答えを付けるか(最初から読み直すときは付けない)
    var includeCurrent = true
}

enum ClaudeRedo {
    static let marker = "【SHEET MASTER 読み直し依頼(sheetmaster-1)】"

    static func text(_ d: DrawingRecord, _ r: ClaudeRedoRequest, settings: AppSettings) -> String {
        let kind = r.kind ?? d.kind
        var t = marker + "\n"
        t += Prompts.chatPrompt(tapTable: settings.tapDrills, kind: kind, burring: settings.burringDrillsValue)
        t += "\n\n━━━━━━━━━━━━━━━━━━━━\n【今回の依頼(この部分を優先)】\n"
        t += r.request.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        t += "- ほかの部品も含めて、sheetmaster-1 の JSON 全体を出す(アプリは JSON 全体で置き換える)\n"
        t += "- 説明は短くし、最後に JSON を1つだけ返す。図面の写真が付いていなければ、このチャットの前の写真を使う\n"
        let h = (d.hints ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !h.isEmpty { t += "\n【前提(作業者から)】\n" + h + "\n" }
        if r.includeCurrent && !d.parts.isEmpty {
            t += "\n【今の答え(参考)】\n```json\n" + ClaudeCorrection.currentJSON(d) + "\n```\n"
        }
        t += Prompts.copyNoticeManual   // v5.0.100: こちらはボタンで置き換える
        return t
    }

    /// Claudeの答えで、この図面の部品を置き換える(写真・図面の記録はそのまま)
    static func apply(_ text: String, to d: DrawingRecord, kind: ReadKind?) throws -> DrawingRecord {
        let fresh = try DrawingReader.importPasted(text)
        var rec = d
        // 形から作った部品・取り込んだDXFは残す
        let keep = d.parts.filter { $0.shapeKind != nil || $0.importedDXF != nil }
        rec.parts = fresh.parts + keep
        if !fresh.drawingNumber.isEmpty { rec.drawingNumber = fresh.drawingNumber }
        if !fresh.title.isEmpty { rec.title = fresh.title }
        if let c = fresh.company, !c.isEmpty { rec.company = c }
        if !fresh.productNumber.isEmpty { rec.productNumber = fresh.productNumber }
        rec.notes = fresh.notes
        rec.questions = fresh.questions
        if let k = kind { rec.readKind = k.rawValue } else { rec.readKind = fresh.readKind }
        return rec
    }
}

struct ClaudeRedoView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    let req: ClaudeRedoRequest
    @State private var shareItems: [Any] = []
    @State private var showShare = false
    @State private var sent = false
    @State private var message: String?
    @State private var isError = false

    private var drawing: DrawingRecord? { store.drawings.first { $0.id == drawingID } }

    var body: some View {
        List {
            Section {
                Text("Claude のアプリで読み直します。")
                    .font(.subheadline.bold())
                Text(req.request).font(.footnote).foregroundStyle(Theme.goldText)
            }
            if let d = drawing {
                Section {
                    Button { send(d) } label: {
                        GoldWideButtonLabel(title: "Claudeに送る(写真と一緒に)", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.smPress)
                    .listRowBackground(Color.clear)
                    Button { paste(d) } label: {
                        GoldWideButtonLabel(title: "答えをペーストして置き換える", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.smPress)
                    .listRowBackground(Color.clear)
                    .opacity(sent ? 1 : 0.6)
                } footer: {
                    Text("① 送る先の一覧から Claude を選んで送信 → ② 答えが最後まで出たら一番下のコピー(⧉)→ ③ ここに戻って「答えをペーストして置き換える」。部品が置き換わります(写真・形から作った部品・取り込んだDXFは残ります)。")
                }
                if let m = message {
                    Section {
                        Text(m).font(.caption.bold()).foregroundStyle(isError ? Color.orange : Theme.goldText)
                    }
                }
            }
        }
        .smScreen()
        .navigationTitle(req.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
        .sheet(isPresented: $showShare) {
            ClaudeShareSheet(items: shareItems) { completed in
                Task { @MainActor in
                    showShare = false
                    sent = true
                    isError = false
                    message = completed
                        ? "Claude で送信してください。答えが最後まで出たらコピーして、「答えをペーストして置き換える」を押します。"
                        : "共有の画面を閉じました。依頼文はコピーしてあるので、Claude のチャットに貼り付けても送れます。"
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func send(_ d: DrawingRecord) {
        let t = ClaudeRedo.text(d, req, settings: store.settings)
        UIPasteboard.general.string = t
        let photos: [Any] = d.imageFiles.compactMap { store.loadImage($0) }.map { ClaudeAuto.sendable($0) as Any }
        if photos.isEmpty {
            isError = true
            message = "この図面には写真がありません。依頼文はコピーしたので、Claude のチャットに貼り付け、図面の写真を付けて送ってください。"
            sent = true
            return
        }
        // v5.0.99: 共有の画面は UIKit で直接出す(1回目に別の画面がはさまって出ていた)
        SharePresenter.present([t as Any] + photos) { completed in
            sent = true
            isError = false
            message = completed
                ? "Claude で送信してください。答えが最後まで出たらコピーして、「答えをペーストして置き換える」を押します。"
                : "共有の画面を閉じました。依頼文はコピーしてあるので、Claude のチャットに貼り付けても送れます。"
        }
    }

    private func paste(_ d: DrawingRecord) {
        guard let text = PasteGuide.shared.readClipboard(), text.contains("{") else {
            isError = true
            message = "コピーされた答えがありません。Claude の答えの一番下のコピー(⧉)を押してから、もう一度押してください。"
            return
        }
        if text.contains(ClaudeRedo.marker) || text.contains(ClaudeCorrection.marker) || text.contains(Prompts.chatPromptMarker) {
            isError = true
            message = "コピーされているのは依頼文です。Claude の答えをコピーしてから押してください。"
            return
        }
        if PasteCheck.isCut(text) {
            isError = true
            message = PasteCheck.cutMessage
            return
        }
        do {
            let rec = try ClaudeRedo.apply(text, to: d, kind: req.kind)
            store.upsert(rec)
            isError = false
            message = nil
            dismiss()
        } catch {
            isError = true
            message = error.localizedDescription
        }
    }
}

/// どの画面からでも付けられる「Claudeで読み直す」画面
struct ClaudeRedoHost: ViewModifier {
    let drawingID: UUID
    @Binding var request: ClaudeRedoRequest?
    func body(content: Content) -> some View {
        content.sheet(item: $request) { r in
            NavigationStack { ClaudeRedoView(drawingID: drawingID, req: r) }
        }
    }
}
