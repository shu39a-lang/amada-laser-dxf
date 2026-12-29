import SwiftUI
import CryptoKit

/// 数値を直す(変更はプレビューにすぐ反映)
struct PartEditSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    let partID: UUID
    @State private var showPositions = true

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            if let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
               let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) {
                let binding = $store.drawings[di].parts[pi]
                let part = store.drawings[di].parts[pi]
                let built = Geometry.build(part: part, settings: store.settings)
                let flat = Binding<FlatPattern>(
                    get: { binding.wrappedValue.flat ?? FlatPattern() },
                    set: { binding.wrappedValue.flat = $0 }
                )
                // v5.0.3: 1行ずつの確認の印
                let checks = Binding<[String: String]>(
                    get: { binding.wrappedValue.rowChecks ?? [:] },
                    set: { binding.wrappedValue.rowChecks = $0 }
                )
                // v5.0.24: 結果の画面のオレンジの注意書きは、ここで1行ずつ確認する
                // v5.0.25: 下の欄に同じ注意が出ているものは、上の一覧には出さない(重複をなくす)
                //  ・穴の「要確認」→ その穴の行(右の丸)で確認するので、一覧からも確認の数からも外す
                //  ・欄に関係するAI確認事項 → その欄の中で1行ずつ右の丸で確認する(確認の数には入る)
                let checkNotes = CheckRows.checkNotes(part, built)
                let below = CheckRows.relatedNotes(part)
                let notes = checkNotes.filter { !below.contains($0) }
                let required = CheckRows.required(for: part, notes: checkNotes)
                let remaining = required.filter { checks.wrappedValue[$0.key] != $0.value }.count
                // v5.0.58: 図面全体についてのAIからの質問(前は結果の画面に出していた)。
                //  板厚の質問は「板厚」の欄(赤の必須)で分かるので出さない。下の「確かめてほしいこと」とほぼ同じ文も出さない
                let questions = CheckRows.drawingQuestions(store.drawings[di].questions,
                                                           notes: checkNotes.map { CheckRows.displayText($0) })
                Form {
                    Section {
                        if !built.outline.isEmpty {
                            PartPreview(built: built, showLabels: true, showPositions: showPositions)
                                .frame(height: 200)
                            Toggle("穴の位置(X, Y)を表示", isOn: $showPositions).font(.footnote)
                        }
                        Text("位置は左下の角を(0, 0)として、右がX、上がYです(mm)。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !questions.isEmpty {
                        Section {
                            ForEach(questions, id: \.self) { q in
                                Text(q).font(.footnote).fixedSize(horizontal: false, vertical: true)
                            }
                        } header: {
                            Text("AIからの質問(図面全体)").foregroundStyle(.orange)
                        } footer: {
                            Text("図面と見比べて、違っていれば下の欄で数値を直してください。")
                        }
                    }
                    // v5.0.24: 確かめてほしいこと(推定した所・寸法の不一致・AIの確認事項)を1行ずつ。右の丸で確認
                    if !notes.isEmpty {
                        Section {
                            ForEach(notes, id: \.self) { n in
                                let on = checks.wrappedValue[CheckRows.noteKey(n)] == CheckRows.notePrint(n)
                                // v5.0.26: オレンジは「計算が合わない所・図面に書いてない所」だけ。AIの読み方のメモは普通の色
                                let alert = CheckRows.isAlert(n)
                                HStack(alignment: .center, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        if !alert {
                                            Text("AIのメモ").font(.caption2.bold()).foregroundStyle(Theme.goldText)
                                        }
                                        Text(CheckRows.displayText(n))
                                            .font(.footnote)
                                            .foregroundStyle(on ? Color.white.opacity(0.6) : (alert ? Color.orange : Color.white))
                                            .fixedSize(horizontal: false, vertical: true)
                                        // v5.0.26: どこで直すか
                                        Label("直す場所: " + CheckRows.fixPlace(n, part), systemImage: "arrow.turn.down.right")
                                            .font(.caption2)
                                            .foregroundStyle(Color.white.opacity(0.75))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 4)
                                    RowCheckButton(key: CheckRows.noteKey(n), print: CheckRows.notePrint(n), checks: checks)
                                }
                                .attention(on || !alert ? .ok : .check)
                            }
                        } header: {
                            Text("確かめてほしいこと(\(notes.count)件)")
                        } footer: {
                            Text("オレンジは計算が合わない所・図面に書いてない所です。図面と見比べて、合っていれば右の丸を押します。違っていれば「直す場所」で値を直してから丸を押してください。")
                        }
                    }
                    Section("板") {
                        TextField("名前", text: binding.name)
                        // v4.0: 材質が空なら赤(必須)
                        HStack {
                            TextField("材質(例: SUS304)", text: binding.material)
                            AttentionTag(level: part.material.isEmpty ? .required : .ok)
                        }
                        .attention(part.material.isEmpty ? .required : .ok)
                        HStack {
                            Text("板厚 t")
                            ThicknessField(part: binding)
                        }
                        Stepper("数量 \(part.quantity)枚", value: binding.quantity, in: 1...999)
                        Toggle("勝手違い(左右反転)も作る", isOn: binding.mirrorPair)
                        // v5.0.3: 板全体(名前・材質・板厚・数量・勝手違い)の確認。右下のオレンジのボタン
                        HStack {
                            Spacer()
                            PlateCheckButton(key: CheckRows.plateKey, print: CheckRows.platePrint(part), checks: checks)
                        }
                    }
                    // v4.0: 取り込んだDXFは形を直せない(材質・板厚・数量だけ)
                    if part.importedDXF != nil {
                        Section {
                            Text("パソコンで作ったDXFを取り込んだ部品です。形・穴はDXFのまま使います。ここでは材質・板厚・数量だけを直せます。形を変えるときは、パソコンで直したDXFを取り込み直してください。")
                                .font(.footnote)
                        }
                    } else {
                    if flat.wrappedValue.developedBy == .faces, flat.wrappedValue.faces != nil {
                        FacesEditor(faces: Binding<FaceModel>(
                            get: { flat.wrappedValue.faces ?? FaceModel() },
                            set: { flat.wrappedValue.faces = $0 }
                        ), checks: checks)
                    } else if flat.wrappedValue.developedBy == .plateWalls, flat.wrappedValue.plate != nil {
                        PlateEditor(plate: Binding<PlateModel>(
                            get: { flat.wrappedValue.plate ?? PlateModel() },
                            set: { flat.wrappedValue.plate = $0 }
                        ), checks: checks)
                    } else {
                    Section("穴(\(flat.wrappedValue.holes.count)個)") {
                        // v4.4.9: 穴に関係する要確認(検算が合わない など)をこの欄にオレンジで出す
                        RelatedChecks(texts: CheckRows.related(flat.wrappedValue).holes, checks: checks)
                        ForEach(flat.holes) { $hole in
                            HoleEditor(index: (flat.wrappedValue.holes.firstIndex { $0.id == hole.id } ?? 0) + 1, hole: $hole, checks: checks)
                        }
                        .onDelete { flat.wrappedValue.holes.remove(atOffsets: $0) }
                        Button("丸穴を追加") { flat.wrappedValue.holes.append(Hole(type: .circle, d: 10)) }
                    }
                    if flat.wrappedValue.developedBy == .outerDims || !flat.wrappedValue.bends.isEmpty {
                        Section {
                            // v4.4.9: 曲げに関係する要確認をこの欄に。位置の数字が書かれている曲げ線は、その行をオレンジに
                            RelatedChecks(texts: CheckRows.related(flat.wrappedValue).bends, checks: checks)
                            ForEach(flat.bends) { $bend in
                                HStack {
                                    Text(bend.axis == .x ? "縦線 X" : "横線 Y").font(.caption)
                                    NumField(label: "位置", value: $bend.position)
                                    NumField(label: "角度", value: $bend.angleDeg)
                                    RowCheckButton(key: "bend:" + bend.id.uuidString, print: CheckRows.print(bend), checks: checks)
                                }
                                .attention(bendFlagged(bend, flat.wrappedValue.uncertain) ? .check : .ok)
                            }
                            .onDelete { flat.wrappedValue.bends.remove(atOffsets: $0) }
                        } header: {
                            Text("曲げ線")
                        } footer: {
                            Text("曲げ線の位置は外寸で入れます。展開長は設定の曲げ控除表で自動計算します。")
                        }
                    }
                    }
                    if flat.wrappedValue.developedBy != .faces && flat.wrappedValue.developedBy != .plateWalls {
                    Section {
                        // v4.4.9: 寸法・外形に関係する要確認
                        RelatedChecks(texts: CheckRows.related(flat.wrappedValue).dims, checks: checks)
                        // v5.0.3: 外形はまとめて1行で確認する
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("外形(\(flat.wrappedValue.outline.count)点)").font(.subheadline.bold())
                                Text("上の図の外形が図面と合っていれば確認").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            RowCheckButton(key: CheckRows.outlineKey, print: CheckRows.print(flat.wrappedValue.outline), checks: checks)
                        }
                        DisclosureGroup("外形の頂点(上級者向け)") {
                            ForEach(flat.outline) { $v in
                                VStack(alignment: .leading) {
                                    if let c = v.check {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text("要確認: " + c).font(.caption2).foregroundStyle(.orange)
                                            Spacer()
                                            Button("確定") { v.check = nil }
                                                .font(.caption2).buttonStyle(.smRaised)
                                        }
                                    }
                                    HStack {
                                        NumField(label: "X", value: $v.x)
                                        NumField(label: "Y", value: $v.y)
                                    }
                                    HStack {
                                        Picker("角", selection: $v.cornerType) {
                                            ForEach(CornerType.allCases) { Text($0.label).tag($0) }
                                        }
                                        if v.cornerType != .none {
                                            NumField(label: "大きさ", value: $v.cornerSize)
                                        }
                                    }
                                    .font(.caption)
                                }
                                .attention(v.check != nil ? .check : .ok)   // v4.0: 推定した頂点はオレンジ
                            }
                            .onDelete { flat.wrappedValue.outline.remove(atOffsets: $0) }
                        }
                    } footer: {
                        Text("外形が大きく違うときは、ここを直すより「指示して読み直す」の方が簡単です。")
                    }
                    }
                    }   // v4.0: 取り込んだDXFの部品でなければ(ここまで)
                    // v5.0.3: 最後に「すべて確認しました」→ DXFを作れるようになる
                    Section {
                        if part.isConfirmed {
                            Label("この部品は確認済みです", systemImage: "checkmark.seal.fill")
                                .font(.headline).foregroundStyle(.green)
                        }
                        Button {
                            if part.flat?.plate != nil { DrawingReader.syncStrips(in: &store.drawings[di], parentID: partID) }
                            CheckRows.confirm(&store.drawings[di].parts[pi])
                            store.save()
                            dismiss()
                        } label: {
                            Label("すべて確認しました", systemImage: "checkmark.seal.fill")
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.smRaisedProminent)
                        .tint(.green)
                        .disabled(remaining > 0)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } footer: {
                        Text(remaining > 0
                             ? "あと\(remaining)か所が未確認です。図面と見比べて、合っている行の右の丸を押してください(値を直した行は、もう一度確認が必要です)。"
                             : "すべての行を確認しました。押すとこの部品が確認済みになり、DXFを作れるようになります。")
                            .font(.footnote.bold())
                            .foregroundStyle(remaining > 0 ? Color.orange : Color.green)
                    }
                    // v5.0.16: 「区分」は外した(対象外の板は結果の画面の「板として読む」、不要な部品は削除で扱う)
                    Section {
                        NavigationLink("AIの返答(生データ)") {
                            RawTextView(title: "AIの返答", text: part.flat?.rawJSON ?? (part.readError ?? "まだ返答がありません"))
                        }
                    }
                }
                .smScreen() // v3.9: アマダの赤の背景
                .navigationTitle("確認・変更 " + part.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完了") {
                            // v3.3: 側壁を直したら、分けた帯板も作り直す
                            if part.flat?.plate != nil { DrawingReader.syncStrips(in: &store.drawings[di], parentID: partID) }
                            store.save()
                            dismiss()
                        }.bold()
                    }
                }
            } else {
                Text("部品が見つかりません")
            }
        }
    }
}

struct HoleEditor: View {
    let index: Int
    @Binding var hole: Hole
    /// v5.0.3: 1行ずつの確認の印(nil なら確認の丸を出さない)
    var checks: Binding<[String: String]>? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            fields
            if let checks {
                RowCheckButton(key: "hole:" + hole.id.uuidString, print: CheckRows.print(hole), checks: checks)
            }
        }
        .attention(hole.check != nil ? .check : .ok)   // v4.0: 推定した穴はオレンジ
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("穴\(index)").font(.caption.bold()).foregroundStyle(.red)
                Picker("", selection: $hole.type) {
                    ForEach(HoleType.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            switch hole.type {
            case .circle:
                HStack { NumField(label: "X", value: $hole.cx); NumField(label: "Y", value: $hole.cy); NumField(label: "φ", value: $hole.d) }
            case .slot:
                HStack { NumField(label: "X1", value: $hole.x1); NumField(label: "Y1", value: $hole.y1) }
                HStack { NumField(label: "X2", value: $hole.x2); NumField(label: "Y2", value: $hole.y2); NumField(label: "幅", value: $hole.width) }
            case .rect:
                HStack { NumField(label: "X", value: $hole.cx); NumField(label: "Y", value: $hole.cy) }
                HStack { NumField(label: "幅", value: $hole.w); NumField(label: "高", value: $hole.h); NumField(label: "R", value: $hole.cornerR) }
            case .polygon:
                Text("異形の穴(数値の変更は「指示して読み直す」で)").font(.caption)
            }
            if !hole.note.isEmpty { Text(hole.note).font(.caption2).foregroundStyle(.secondary) }
            if let c = hole.check {
                HStack(alignment: .firstTextBaseline) {
                    Text("要確認: " + c).font(.caption2).foregroundStyle(.orange)
                    Spacer()
                    // v3.6: 実物・図面で確かめたら確定にする(オレンジの印が消える)
                    Button("確定") { hole.check = nil }
                        .font(.caption2).buttonStyle(.smRaised)
                }
            }
        }
    }
}

/// 指示して読み直す
struct RereadSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    let partID: UUID
    @State private var redo: ClaudeRedoRequest?   // v5.0.98
    @State private var hint = ""
    @State private var running = false
    @State private var errorText: String?
    @State private var progressText = ""
    /// v4.0: true = 指示した所だけ直す(前回の答えを元にする。速い)/ false = 最初から読み直す
    @State private var onlyFix = true
    @State private var hasPrevious = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("例: 穴3の位置は、左から10・下から263", text: $hint, axis: .vertical)
                        .lineLimit(3...8)
                    // v4.1: 定型文・よく使う文・見本
                    TemplateBar(set: .reread, text: $hint)
                } header: {
                    Text("AIへの指示(空でも可)")
                } footer: {
                    Text("違っている所を1行に1つずつ書いてください。下のボタンで決まった言い回しが入ります。この部品だけ読み直します。")
                }
                // v4.0: 読み直し方を選ぶ
                if hasPrevious && InAppAI.isOn {
                    Section {
                        Picker("読み直し方", selection: $onlyFix) {
                            Text("指示した所だけ直す(速い)").tag(true)
                            Text("最初から読み直す").tag(false)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("読み直し方")
                    } footer: {
                        Text(onlyFix
                             ? "前回の読み取り結果を元に、指示した所だけを直します。速く、指示していない所は変わりません。"
                             : "図面を最初から読み直します。時間はかかりますが、指示していない所の間違いにも気づきやすくなります。形が大きく違うときはこちら。")
                    }
                }
                Section {
                    Button {
                        guard !running else { return }
                        startInBackground()
                    } label: {
                        HStack {
                            Spacer()
                            Text(InAppAI.isOn ? "読み直す(裏で読む)" : "Claudeで読み直す").bold()   // v5.0.98
                            Spacer()
                        }
                    }
                    if let e = errorText { Text(e).foregroundStyle(.red).font(.footnote) }
                } footer: {
                    Text("Claude のアプリに、写真と今の答え・指示を送ります。新しい答えをコピーして戻ると、部品の形が入れ替わります。")
                }
            }
            .smScreen() // v3.9: アマダの赤の背景
            .navigationTitle("指示して読み直す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("閉じる") { dismiss() }.disabled(running) } }
            .modifier(ClaudeRedoHost(drawingID: drawingID, request: $redo))   // v5.0.98
            .onAppear {
                if let d = store.drawings.first(where: { $0.id == drawingID }),
                   let p = d.parts.first(where: { $0.id == partID }) {
                    hint = p.userHint
                    // v4.0: 前回の読み取り結果(AIの返答)がある部品だけ「指示した所だけ直す」を選べる
                    hasPrevious = !(p.flat?.rawJSON ?? "").isEmpty
                    onlyFix = hasPrevious
                }
            }
        }
    }

    /// v4.0: 指示を保存して、裏で読み直しを始め、画面を閉じる
    @MainActor private func startInBackground() {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) else { return }
        guard !store.drawings[di].imageFiles.isEmpty else { errorText = "元の写真がありません"; return }
        store.drawings[di].parts[pi].userHint = hint
        store.save()
        // v5.0.98: アプリの中のAIを使わないときは、Claude のアプリで読み直す
        if !InAppAI.isOn {
            let name = store.drawings[di].parts[pi].name
            let h = hint.trimmingCharacters(in: .whitespacesAndNewlines)
            redo = ClaudeRedoRequest(title: "指示して読み直す",
                                     request: "部品「\(name)」を読み直してください。" + (h.isEmpty ? "" : "\n直す所: " + h) + "\nほかの部品は今の答えのままでよい。")
            return
        }
        BackgroundReads.shared.reread(store: store, drawingID: drawingID, partID: partID, onlyFix: onlyFix && hasPrevious)
        dismiss()
    }

    @MainActor private func run() async {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
              let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) else { return }
        running = true
        errorText = nil
        progressText = ""
        let keep = KeepAwake()
        keep.begin()
        defer { running = false; keep.end() }
        store.drawings[di].parts[pi].userHint = hint
        let d = store.drawings[di]
        let part = d.parts[pi]
        let imgs = d.imageFiles.compactMap { store.loadImage($0) }
        guard !imgs.isEmpty else { errorText = "元の写真がありません"; return }
        // v5.0.0: 自分のキー、または無料体験の受付
        let reader: DrawingReader
        do {
            reader = DrawingReader(apiKey: try await AIAccess.claudeKey(store), settings: store.settings)
        } catch {
            errorText = error.localizedDescription
            return
        }
        do {
            let f = try await reader.reread(part: part, drawing: d, images: imgs) { text in progressText = text }
            if let di2 = store.drawings.firstIndex(where: { $0.id == drawingID }),
               let pi2 = store.drawings[di2].parts.firstIndex(where: { $0.id == partID }) {
                store.drawings[di2].parts[pi2].flat = f
                store.drawings[di2].parts[pi2].readError = nil
                let pid = store.drawings[di2].parts[pi2].id
                DrawingReader.syncStrips(in: &store.drawings[di2], parentID: pid)
                store.save()
            }
            DoneChime.shared.done(success: true, title: d.title)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// 曲げ部品(面モデル)の数値を直す
struct FacesEditor: View {
    @Binding var faces: FaceModel
    /// v5.0.3: 1行ずつの確認の印(nil なら確認の丸を出さない)
    var checks: Binding<[String: String]>? = nil

    private func faceName(_ id: String) -> String {
        if id == "base" { return faces.baseName }
        return faces.flanges.first { $0.id == id }.map { $0.name.isEmpty ? $0.id : $0.name } ?? id
    }

    var body: some View {
        Section {
            HStack {
                Text(faces.baseName).font(.caption.bold())
                NumField(label: "横", value: $faces.width)
                NumField(label: "縦", value: $faces.height)
                if let checks {
                    RowCheckButton(key: CheckRows.baseKey, print: CheckRows.print([faces.width, faces.height]), checks: checks)
                }
            }
            ForEach($faces.flanges) { $f in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(f.name.isEmpty ? f.id : f.name)(\(edgeLabel(f.edge))・\(f.up ? "手前へ" : "奥へ")\(Fmt.num(f.angleDeg))°)")
                        .font(.caption.bold())
                    HStack {
                        NumField(label: "長さ", value: $f.length)
                        Toggle("内寸", isOn: $f.lengthInner).font(.caption2).fixedSize()
                        if let checks {
                            RowCheckButton(key: "flange:" + f.id, print: CheckRows.print(f), checks: checks)
                        }
                    }
                }
            }
        } header: {
            Text("面の寸法(外寸)")
        } footer: {
            Text("曲げのある部品は、面ごとの外寸から展開長・角の逃げをアプリが計算します。「内寸」は図面の寸法が反対側の面から測られている場合(板厚を足します)。")
        }
        Section {
            ForEach($faces.features) { $ft in
                VStack(alignment: .leading, spacing: 4) {
                    if ft.kind == "notch" {
                        Text("切欠き(\(faceName(ft.face)))").font(.caption.bold()).foregroundStyle(.red)
                        HStack {
                            NumField(label: "位置", value: $ft.center)
                            NumField(label: "幅", value: $ft.width)
                            NumField(label: "深さ", value: $ft.depth)
                        }
                    } else {
                        Text("穴(\(faceName(ft.face)))").font(.caption.bold()).foregroundStyle(.red)
                        switch ft.hole.type {
                        case .circle:
                            HStack { NumField(label: "a", value: $ft.hole.cx); NumField(label: "d", value: $ft.hole.cy); NumField(label: "φ", value: $ft.hole.d) }
                        case .slot:
                            HStack { NumField(label: "a1", value: $ft.hole.x1); NumField(label: "d1", value: $ft.hole.y1) }
                            HStack { NumField(label: "a2", value: $ft.hole.x2); NumField(label: "d2", value: $ft.hole.y2); NumField(label: "幅", value: $ft.hole.width) }
                        case .rect:
                            HStack { NumField(label: "a", value: $ft.hole.cx); NumField(label: "d", value: $ft.hole.cy) }
                            HStack { NumField(label: "幅", value: $ft.hole.w); NumField(label: "高", value: $ft.hole.h); NumField(label: "R", value: $ft.hole.cornerR) }
                        case .polygon:
                            Text("異形の穴").font(.caption)
                        }
                        // v4.0: 推定した穴は理由を出し、図面で確かめたら「確定」で印を消す
                        if let c = ft.hole.check {
                            HStack(alignment: .firstTextBaseline) {
                                AttentionTag(level: .check)
                                Text(c).font(.caption2)
                                Spacer()
                                Button("確定") { ft.hole.check = nil }
                                    .font(.caption2).buttonStyle(.smRaised)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, checks == nil ? 0 : 44)
                .overlay(alignment: .trailing) {
                    if let checks {
                        RowCheckButton(key: "feature:" + ft.id.uuidString, print: CheckRows.print(ft), checks: checks)
                    }
                }
                // v4.0: 推定した穴は行全体をオレンジの背景にする
                .attention(ft.kind != "notch" && ft.hole.check != nil ? .check : .ok)
            }
            .onDelete { faces.features.remove(atOffsets: $0) }
            // v3.6: 形から作った部品などに、面を選んで丸穴を足す
            Menu {
                Button(faces.baseName) { addHole("base") }
                ForEach(faces.flanges) { f in
                    Button(f.name.isEmpty ? f.id : f.name) { addHole(f.id) }
                }
            } label: {
                Label("丸穴を追加(面を選ぶ)", systemImage: "plus.circle")
            }
        } header: {
            Text("穴・切欠き(\(faces.features.count))")
        } footer: {
            Text("a = 辺に沿った位置、d = その面の先端からの距離(基準面は左下からの X, Y)。")
        }
    }

    private func addHole(_ face: String) {
        var ft = FaceFeature()
        ft.face = face
        ft.kind = "hole"
        var h = Hole(type: .circle, d: 10)
        if face == "base" {
            h.cx = (faces.width / 2 * 10).rounded() / 10
            h.cy = (faces.height / 2 * 10).rounded() / 10
        } else {
            h.cx = 20
            h.cy = 10
        }
        ft.hole = h
        faces.features.append(ft)
    }

    private func edgeLabel(_ e: String) -> String {
        switch e {
        case "bottom": return "下辺"
        case "top": return "上辺"
        case "left": return "左辺"
        case "right": return "右辺"
        default: return "先端"
        }
    }
}

/// v3.0: 部品表に無い板を足して、その板だけ読みに行く
struct AddPartSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    @State private var redo: ClaudeRedoRequest?   // v5.0.98
    @State private var name = "妻板"
    @State private var hint = ""
    @State private var sameAsMain = true
    @State private var material = ""
    @State private var thicknessText = ""
    @State private var quantity = 2
    @State private var running = false
    @State private var errorText: String?
    @State private var progressText = ""

    /// 本体(1つ目のレーザー部品)
    private var mainPart: Part? {
        store.drawings.first { $0.id == drawingID }?.parts.first { $0.process == .laser }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名前(例: 妻板)", text: $name)
                    TextField("例: ①の矢印の下の台形も板。樋の両端をふさぐ", text: $hint, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("どの板か(一言でOK)")
                } footer: {
                    Text("図面のどこに描かれている板かを普通の言葉で書いてください。寸法が無くても、本体の断面などから計算して形を作ります。推定した所はオレンジで表示されます。")
                }
                Section("材質・板厚・数量") {
                    Toggle("本体と同じ材質・板厚", isOn: $sameAsMain)
                    if sameAsMain {
                        if let m = mainPart {
                            Text("\(m.material.isEmpty ? "材質未確定" : m.material)  t\(m.thickness.map(Fmt.num) ?? "?")")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        TextField("材質(例: SPCC)", text: $material)
                        TextField("板厚(例: 2.3)", text: $thicknessText).keyboardType(.decimalPad)
                    }
                    Stepper("数量 \(quantity)枚", value: $quantity, in: 1...999)
                }
                Section {
                    Button {
                        guard !running else { return }
                        // v5.0.98: アプリの中のAIを使わないときは、Claude のアプリで足す
                        if !InAppAI.isOn {
                            var spec = "材質・板厚: 本体と同じ"
                            if !sameAsMain { spec = "材質: \(material.isEmpty ? "図面のとおり" : material)、板厚: \(thicknessText.isEmpty ? "図面のとおり" : thicknessText)" }
                            redo = ClaudeRedoRequest(title: "板を追加して読む",
                                                     request: "図面に描かれているのに今の答えに無い板を1枚足してください。\n名前: \(name.isEmpty ? "追加の板" : name)\nどの板か: \(hint)\n\(spec)、数量: \(quantity)\n今の答えの部品は、そのまま全部残してください。")
                            return
                        }
                        Task { await run() }
                    } label: {
                        HStack {
                            Spacer()
                            if running { SpinningGear(size: 28) }
                            Text(running ? (progressText.isEmpty ? "読み取り中…(数分かかります)" : progressText) : (InAppAI.isOn ? "追加して読む" : "Claudeで追加して読む")).bold()
                            Spacer()
                        }
                    }
                    .disabled(!running && hint.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let e = errorText { Text(e).foregroundStyle(.red).font(.footnote) }
                }
            }
            .smScreen() // v3.9: アマダの赤の背景
            .navigationTitle("板を追加して読む")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("閉じる") { dismiss() }.disabled(running) } }
            .modifier(ClaudeRedoHost(drawingID: drawingID, request: $redo))   // v5.0.98
        }
    }

    @MainActor private func run() async {
        guard let di = store.drawings.firstIndex(where: { $0.id == drawingID }) else { return }
        running = true
        errorText = nil
        progressText = ""
        let keep = KeepAwake()
        keep.begin()
        defer { running = false; keep.end() }

        var p = Part()
        let laserCount = store.drawings[di].parts.filter { $0.process == .laser }.count
        p.partKey = "P\(store.drawings[di].parts.count + 1)"
        p.name = (name.isEmpty ? "追加の板\(laserCount + 1)" : name) + "(追加)"
        p.process = .laser
        p.include = true
        p.quantity = quantity
        p.addedBy = "user"
        p.userHint = hint
        if sameAsMain, let m = mainPart {
            p.material = m.material
            p.thickness = m.thickness
            p.thicknessSource = m.thickness == nil ? "unknown" : "user"
        } else {
            p.material = material
            p.thickness = Double(thicknessText.replacingOccurrences(of: ",", with: "."))
            p.thicknessSource = p.thickness == nil ? "unknown" : "user"
        }
        // 先に部品を足しておく(読み取りに失敗しても「指示して読み直す」でやり直せる)
        store.drawings[di].parts.append(p)
        store.save()

        let d = store.drawings[di]
        let imgs = d.imageFiles.compactMap { store.loadImage($0) }
        guard !imgs.isEmpty else { errorText = "元の写真がありません"; return }
        // v5.0.0: 自分のキー、または無料体験の受付
        let reader: DrawingReader
        do {
            reader = DrawingReader(apiKey: try await AIAccess.claudeKey(store), settings: store.settings)
        } catch {
            errorText = error.localizedDescription
            return
        }
        do {
            let f = try await reader.reread(part: p, drawing: d, images: imgs) { text in progressText = text }
            if let di2 = store.drawings.firstIndex(where: { $0.id == drawingID }),
               let pi2 = store.drawings[di2].parts.firstIndex(where: { $0.id == p.id }) {
                store.drawings[di2].parts[pi2].flat = f
                store.drawings[di2].parts[pi2].readError = nil
                let pid = store.drawings[di2].parts[pi2].id
                DrawingReader.syncStrips(in: &store.drawings[di2], parentID: pid)
                store.save()
            }
            DoneChime.shared.done(success: true, title: d.title)
            dismiss()
        } catch {
            if let di2 = store.drawings.firstIndex(where: { $0.id == drawingID }),
               let pi2 = store.drawings[di2].parts.firstIndex(where: { $0.id == p.id }) {
                store.drawings[di2].parts[pi2].readError = error.localizedDescription
                store.save()
            }
            errorText = error.localizedDescription + "(部品は追加済みです。カードの「指示して読み直す」でやり直せます)"
        }
    }
}

/// v3.3: 前板+側壁の数値を直す
struct PlateEditor: View {
    @Binding var plate: PlateModel
    /// v5.0.3: 1行ずつの確認の印(nil なら確認の丸を出さない)
    var checks: Binding<[String: String]>? = nil

    private func edgeLabel(_ i: Int) -> String {
        let n = plate.outline.count
        guard n > 0, i < n else { return "辺\(i + 1)" }
        let a = plate.outline[i], b = plate.outline[(i + 1) % n]
        let len = hypot(b.x - a.x, b.y - a.y)
        return "辺\(i + 1)(長さ\(Fmt.num(len)))"
    }

    var body: some View {
        Section {
            ForEach($plate.walls, id: \.edge) { $w in
              VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(edgeLabel(w.edge)).font(.caption.bold())
                    NumField(label: "奥行", value: $w.depth)
                    // v5.0.46: 先端の返し(0 なら無し)
                    NumField(label: "返し", value: Binding(get: { w.lip ?? 0 }, set: { w.lip = $0 > 0 ? $0 : nil }))
                    if let checks {
                        RowCheckButton(key: "wall:\(w.edge)", print: CheckRows.print(w), checks: checks)
                    }
                }
                // v5.0.69: 返しの両端の逃げ・先の角のR(返しがあるときだけ)
                if (w.lip ?? 0) > 0 {
                    HStack {
                        Text("返し").font(.caption2).foregroundStyle(.secondary)
                        NumField(label: "両端の逃げ", value: Binding(get: { w.lipInset ?? 0 }, set: { w.lipInset = $0 > 0 ? $0 : nil }))
                        NumField(label: "先の角R", value: Binding(get: { w.lipCornerR ?? 0 }, set: { w.lipCornerR = $0 > 0 ? $0 : nil }))
                    }
                }
              }
            }
            .onDelete { plate.walls.remove(atOffsets: $0) }
        } header: {
            Text("側壁(奥行は外寸)")
        } footer: {
            Text("内角で重なる側壁は、自動で別部品(帯板)になります。完了を押すと帯板も作り直します。")
        }
        Section("前板の穴(\(plate.holes.count)個)") {
            ForEach($plate.holes) { $hole in
                HoleEditor(index: (plate.holes.firstIndex { $0.id == hole.id } ?? 0) + 1, hole: $hole, checks: checks)
            }
            .onDelete { plate.holes.remove(atOffsets: $0) }
            Button("丸穴を追加") { plate.holes.append(Hole(type: .circle, d: 10)) }
        }
        Section {
            ForEach(plate.wallHoles.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(plate.wallHoles[i].onLip == true ? "返し" : "側壁")の\(wallHoleKind(plate.wallHoles[i].hole.type)) \(edgeLabel(plate.wallHoles[i].edge))").font(.caption.bold()).foregroundStyle(.red)
                    HStack {
                        NumField(label: "位置", value: $plate.wallHoles[i].along)
                        NumField(label: "先端から", value: $plate.wallHoles[i].fromFree)
                        if plate.wallHoles[i].hole.type == .rect || plate.wallHoles[i].hole.type == .slot {
                            // v5.0.69: 側壁の開口・長穴
                            NumField(label: "長さ", value: $plate.wallHoles[i].hole.w)
                            NumField(label: "幅", value: $plate.wallHoles[i].hole.h)
                            if plate.wallHoles[i].hole.type == .rect {
                                NumField(label: "R", value: $plate.wallHoles[i].hole.cornerR)
                            }
                        } else {
                            NumField(label: "φ", value: $plate.wallHoles[i].hole.d)
                        }
                        if let checks {
                            RowCheckButton(key: "wallhole:\(i)", print: CheckRows.print(plate.wallHoles[i]), checks: checks)
                        }
                    }
                    if let c = plate.wallHoles[i].hole.check {
                        Text("要確認: " + c).font(.caption2).foregroundStyle(.orange)
                    }
                }
                .attention(plate.wallHoles[i].hole.check != nil ? .check : .ok)   // v4.0
            }
            .onDelete { plate.wallHoles.remove(atOffsets: $0) }
        } header: {
            Text("側壁の穴(\(plate.wallHoles.count)個)")
        } footer: {
            Text("位置 = 辺に沿った位置(前板と同じ座標)、先端から = 側壁の先端(前板から遠い縁)からの距離(返しの穴は返しの先端から)。開口は 長さ = 辺に沿った長さ、幅 = 奥行の向きの長さ。")
        }
    }

    private func wallHoleKind(_ t: HoleType) -> String {
        switch t {
        case .rect: return "開口"
        case .slot: return "長穴"
        default: return "穴"
        }
    }
}


// MARK: - v3.6 形から部品を作る

/// 形の種類を選び、外寸を入れて部品を作る(AIは使わない)。
///  曲げのある形は面モデルにして、展開・控除・角の逃げは既存の計算(FaceBuilder)に任せる
struct ShapePartSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let drawingID: UUID
    @State private var kind: ShapeKind = .channel
    @State private var values: [Double] = ShapeKind.channel.fields.map { $0.value }
    @State private var name = ""
    @State private var sameAsMain = true
    @State private var material = ""
    @State private var thicknessText = ""
    @State private var quantity = 1
    @State private var mirror = false

    /// 本体(1つ目のレーザー部品)
    private var mainPart: Part? {
        store.drawings.first { $0.id == drawingID }?.parts.first { $0.process == .laser && $0.thickness != nil }
    }
    private var useMaterial: String { sameAsMain ? (mainPart?.material ?? "") : material }
    private var useThickness: Double? {
        sameAsMain ? mainPart?.thickness : Double(thicknessText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    private func valueBinding(_ i: Int) -> Binding<Double> {
        Binding(get: { i < values.count ? values[i] : 0 },
                set: { if i < values.count { values[i] = $0 } })
    }

    /// 入力中の形で作った部品(プレビュー用)
    private var draft: (part: Part?, error: String?) {
        let r = ShapeTemplates.make(kind, values)
        guard let f = r.flat else { return (nil, r.error) }
        var p = Part()
        p.name = name.isEmpty ? kind.label : name
        p.material = useMaterial
        p.thickness = useThickness
        p.thicknessSource = useThickness == nil ? "unknown" : "user"
        p.process = .laser
        p.include = true
        p.quantity = quantity
        p.mirrorPair = mirror
        p.addedBy = "user"
        p.shapeKind = kind.rawValue
        p.bendsCount = f.faces?.flanges.count ?? 0
        p.flat = f
        return (p, nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("形", selection: $kind) {
                        ForEach(ShapeKind.allCases) { Text($0.label).tag($0) }
                    }
                    Text(kind.help).font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(kind.fields.indices, id: \.self) { i in
                        NumField(label: kind.fields[i].label, value: valueBinding(i))
                    }
                } header: {
                    Text("寸法(mm・外寸)")
                }
                Section("プレビュー") {
                    let dr = draft
                    if let p = dr.part {
                        if p.thickness == nil {
                            Text("板厚を入れると展開のプレビューが出ます").font(.footnote).foregroundStyle(.yellow)
                        } else {
                            let built = Geometry.build(part: p, settings: store.settings)
                            if built.outline.isEmpty {
                                ForEach(built.blocking, id: \.self) { Text("・" + $0).font(.caption).foregroundStyle(.red) }
                            } else {
                                PartPreview(built: built, showLabels: true)
                                    .frame(height: 220)
                                Text("展開寸法 \(Fmt.num(built.width)) × \(Fmt.num(built.height)) mm")
                                    .font(.subheadline)
                                ForEach(built.warnings, id: \.self) { Text("・" + $0).font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    } else if let e = dr.error {
                        Text(e).font(.footnote).foregroundStyle(.red)
                    }
                }
                Section {
                    TextField("名前(例: 本体コの字板)", text: $name)
                    Toggle("本体と同じ材質・板厚", isOn: $sameAsMain)
                    if sameAsMain {
                        if let m = mainPart {
                            Text("\(m.material.isEmpty ? "材質未確定" : m.material)  t\(m.thickness.map(Fmt.num) ?? "?")")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("板厚の決まった部品がまだありません。下のスイッチを切って入れてください").font(.caption).foregroundStyle(.yellow)
                        }
                    } else {
                        TextField("材質(例: SUS304)", text: $material)
                        TextField("板厚(例: 1.5)", text: $thicknessText).keyboardType(.decimalPad)
                    }
                    Stepper("数量 \(quantity)枚", value: $quantity, in: 1...999)
                    Toggle("勝手違い(左右反転)も作る", isOn: $mirror)
                } header: {
                    Text("名前・材質・板厚・数量")
                } footer: {
                    Text("穴は、作ったあとの「確認・変更」で面を選んで足せます。")
                }
            }
            .onChange(of: kind) { _, k in values = k.fields.map { $0.value } }
            .smScreen() // v3.9: アマダの赤の背景
            .navigationTitle("形から部品を作る")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("作る") { add() }
                        .bold()
                        .disabled(draft.part == nil)
                }
            }
        }
    }

    private func add() {
        guard var p = draft.part,
              let di = store.drawings.firstIndex(where: { $0.id == drawingID }) else { return }
        p.partKey = PartOps.newKey(store.drawings[di])
        store.drawings[di].parts.append(p)
        store.save()
        dismiss()
    }
}

// MARK: - v4.1 指示の定型文・見本・よく使う文

/// 指示の定型文。text の「○」は、押したときに入力欄が出る所
struct InstructionTemplate: Identifiable, Hashable {
    let title: String
    let text: String
    var id: String { title + text }
    var blanks: Int { text.components(separatedBy: "○").count - 1 }
}

/// どの指示欄の定型文か
enum TemplateSet {
    case hintsFlat, hintsBent, hintsAssembly, reread

    static func hints(_ kind: ReadKind) -> TemplateSet {
        switch kind {
        case .flat: return .hintsFlat
        case .bent: return .hintsBent
        case .assembly: return .hintsAssembly
        }
    }

    var items: [InstructionTemplate] {
        switch self {
        case .hintsFlat:
            return [
                InstructionTemplate(title: "板厚", text: "板厚は t○"),
                InstructionTemplate(title: "材質", text: "材質は ○"),
                InstructionTemplate(title: "数量", text: "数量は○枚"),
                InstructionTemplate(title: "表の行", text: "部品表は●印の行(板厚○・材質○)を使う"),
                InstructionTemplate(title: "穴の数", text: "穴は全部で○個"),
                InstructionTemplate(title: "手書き優先", text: "手書きの寸法を優先する"),
            ]
        case .hintsBent:
            return [
                InstructionTemplate(title: "曲げの回数", text: "曲げは○回"),
                InstructionTemplate(title: "面の並び", text: "面は ○ → ○ → ○ の順につながる(外寸)"),
                InstructionTemplate(title: "全体寸法", text: "○は全体の奥行(外から外)で、1つの面の長さではない"),
                InstructionTemplate(title: "逆向き曲げ", text: "○番目の曲げは逆向き"),
                InstructionTemplate(title: "別部品は出さない", text: "リブ・補強板は別部品なので、この板には入れない"),
                InstructionTemplate(title: "板厚", text: "板厚は t○"),
                InstructionTemplate(title: "手書き優先", text: "手書きの寸法を優先する"),
            ]
        case .hintsAssembly:
            return [
                InstructionTemplate(title: "部品の数", text: "部品は全部で○種類・○枚"),
                InstructionTemplate(title: "板厚違い", text: "板厚が違う部品は○種類(t○)"),
                InstructionTemplate(title: "断面図", text: "上の図は断面図。曲げ板は○回曲げ"),
                InstructionTemplate(title: "リブ", text: "三角のリブが側面(外側)に付く。別部品として出す"),
                InstructionTemplate(title: "1枚で曲げる", text: "○と○は1枚の板を曲げて作る"),
                InstructionTemplate(title: "購入品", text: "○は購入品(溶接ナットなど)なので読まない"),
                InstructionTemplate(title: "手書き優先", text: "手書きの寸法を優先する"),
            ]
        case .reread:
            return [
                InstructionTemplate(title: "穴の位置", text: "穴○の位置は、左から○・下から○"),
                InstructionTemplate(title: "穴の径", text: "穴○の径はφ○"),
                InstructionTemplate(title: "穴が不要", text: "穴○は不要"),
                InstructionTemplate(title: "穴が足りない", text: "φ○の穴が○個足りない(左から○・下から○)"),
                InstructionTemplate(title: "外形", text: "外形は横○×縦○"),
                InstructionTemplate(title: "曲げの回数", text: "曲げは○回"),
                InstructionTemplate(title: "逆向き曲げ", text: "○番目の曲げは逆向き"),
                InstructionTemplate(title: "別部品", text: "○の面は別の部品なので、この板から外す"),
                InstructionTemplate(title: "寸法の読み違い", text: "○の寸法は○が正しい"),
                InstructionTemplate(title: "角", text: "○の角はR○"),
            ]
        }
    }
}

/// よく使う文(作業者が登録した指示)。端末に保存する
enum SavedPhrases {
    private static let key = "savedPhrases"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var a = load().filter { $0 != t }
        a.insert(t, at: 0)
        UserDefaults.standard.set(Array(a.prefix(30)), forKey: key)
    }
    static func remove(_ s: String) {
        UserDefaults.standard.set(load().filter { $0 != s }, forKey: key)
    }
}

/// 指示欄の下に置く: 定型文のボタン・よく使う文・見本
struct TemplateBar: View {
    let set: TemplateSet
    @Binding var text: String
    @State private var filling: InstructionTemplate?
    @State private var showSamples = false
    @State private var saved: [String] = SavedPhrases.load()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // v5.0.4: 図面の種類ごとの見本(20個)から、いくつでも選んで入れる
            if let samples = set.samples {
                // v5.0.20: 任意のボタンなので金の縁だけ(本流の「読み取る」より控えめに)
                Button { showSamples = true } label: {
                    Label("見本から選ぶ(\(samples.reduce(0) { $0 + $1.texts.count }))",
                          systemImage: "list.bullet.rectangle.portrait")
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .goldOutlineButton()
                }
                .buttonStyle(.smPress)
                Text("選んで入れたあと、「○」の所を数字などに直してください").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("タップで入る(○の所は数字などを入れる)").font(.caption2).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(set.items) { t in
                            Button(t.title) { tap(t) }
                                .buttonStyle(.smRaised)
                                .font(.caption.bold())
                        }
                    }
                }
            }
            if !saved.isEmpty {
                // v5.0.23: よく使う文は1行ずつ縦に並べる(横に並べると選びにくいため)
                VStack(alignment: .leading, spacing: 10) {
                        ForEach(saved, id: \.self) { p in
                            Button { append(p) } label: {
                                Label(p, systemImage: "star.fill")
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            // v5.0.22: 登録した文は立体にせず、普通の文字で(押すと入る)
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color.yellow)
                            .font(.subheadline)
                            .contextMenu {
                                Button("よく使う文から消す", role: .destructive) {
                                    SavedPhrases.remove(p)
                                    saved = SavedPhrases.load()
                                }
                            }
                        }
                }
                .padding(.vertical, 2)
            }
            // v5.0.5: 「見本を見る」は「見本から選ぶ」で足りるので外した
            HStack {
                Spacer()
                Button {
                    SavedPhrases.add(text)
                    saved = SavedPhrases.load()
                } label: {
                    Label("今の文をよく使う文に登録", systemImage: "star")
                }
                // v5.0.22: 立体のボタンに
                .buttonStyle(.smRaised)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .font(.caption)
        }
        .sheet(item: $filling) { t in
            TemplateFillSheet(template: t) { filled in append(filled) }
        }
        .sheet(isPresented: $showSamples) {
            SamplePickerSheet(groups: set.samples ?? []) { lines in
                for l in lines { append(l) }
            }
        }
    }

    private func tap(_ t: InstructionTemplate) {
        if t.blanks == 0 { append(t.text) } else { filling = t }
    }

    private func append(_ s: String) {
        let cur = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = cur.isEmpty ? s : cur + "\n" + s
    }
}

/// 定型文の「○」を埋める小さな画面
struct TemplateFillSheet: View {
    let template: InstructionTemplate
    let onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String] = []

    private var pieces: [String] { template.text.components(separatedBy: "○") }

    private var filled: String {
        var out = ""
        for (i, p) in pieces.enumerated() {
            out += p
            if i < pieces.count - 1 {
                let v = i < values.count ? values[i].trimmingCharacters(in: .whitespaces) : ""
                out += v.isEmpty ? "○" : v
            }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("入れる文") {
                    Text(filled).font(.body.bold())
                }
                Section {
                    ForEach(0..<max(0, pieces.count - 1), id: \.self) { i in
                        TextField("○ の\(i + 1)つ目", text: binding(i))
                    }
                } footer: {
                    Text("数字は半角でも全角でもかまいません。空のままの所は ○ のまま入ります(あとで直せます)。")
                }
            }
            .smScreen()
            .navigationTitle(template.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("やめる") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("入れる") { onDone(filled); dismiss() }.bold()
                }
            }
            .onAppear { values = Array(repeating: "", count: max(0, pieces.count - 1)) }
        }
        .presentationDetents([.medium, .large])
    }

    private func binding(_ i: Int) -> Binding<String> {
        Binding(get: { i < values.count ? values[i] : "" },
                set: { v in
                    while values.count <= i { values.append("") }
                    values[i] = v
                })
    }
}

/// 伝わる指示・伝わりにくい指示の見本
struct InstructionExamplesView: View {
    let set: TemplateSet
    @Environment(\.dismiss) private var dismiss

    private struct Pair: Identifiable {
        let bad: String
        let good: String
        var id: String { good }
    }

    private var pairs: [Pair] {
        switch set {
        case .reread:
            return [
                Pair(bad: "穴がずれてる", good: "穴3の位置は、左から10・下から263"),
                Pair(bad: "穴が足りない", good: "φ10の穴が2個足りない(右端から29、上から55と155)"),
                Pair(bad: "形が違う", good: "外形は横250×縦290。曲げは2回(主板250・壁180・しっぽ60)"),
                Pair(bad: "寸法がおかしい", good: "180は全体の奥行で、壁の高さではない"),
                Pair(bad: "リブがない", good: "三角のリブは別の部品なので、この板から外す"),
            ]
        case .hintsFlat:
            return [
                Pair(bad: "普通の板", good: "板厚は t3。数量は2枚"),
                Pair(bad: "表のとおり", good: "部品表は●印の行(板厚3・SUS304)を使う"),
                Pair(bad: "穴いっぱい", good: "穴は全部で9個"),
            ]
        case .hintsBent:
            return [
                Pair(bad: "Z曲げ", good: "面は 主板250 → 壁180 → しっぽ60 の順につながる(外寸)。曲げは2回"),
                Pair(bad: "上の図を見て", good: "180は全体の奥行(外から外)で、1つの面の長さではない"),
                Pair(bad: "リブもある", good: "リブ・補強板は別部品なので、この板には入れない"),
            ]
        case .hintsAssembly:
            return [
                Pair(bad: "いろいろ付いてる", good: "部品は全部で2種類・2枚(曲げ板1枚、三角のリブ1枚)"),
                Pair(bad: "上の図が三角", good: "三角のリブが側面(外側)に付く。別部品として出す"),
                Pair(bad: "曲げて作る", good: "前板と底板は1枚の板を曲げて作る"),
            ]
        }
    }

    var body: some View {
        List {
            Section {
                Text("・1行に1つのことを書く\n・数字はmmで、「左から○・下から○」のように基準をつける\n・穴の番号は「図面と見比べる」の画面の番号を使う\n・わからない所は書かなくてよい(書いた所だけ直します)")
                    .font(.footnote)
            } header: {
                Text("書き方のこつ")
            }
            ForEach(pairs) { p in
                Section {
                    Label(p.bad, systemImage: "xmark.circle").foregroundStyle(.orange)
                    Label(p.good, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
        }
        .smScreen()
        .navigationTitle("指示の見本")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
    }
}


// MARK: - v4.4.9 欄に関係する要確認をオレンジで出す

/// 「確かめてほしいこと」のうち、この欄に関係するものをオレンジの枠で出す(無ければ何も出さない)
struct RelatedChecks: View {
    let texts: [String]
    /// v5.0.25: 1行ずつ右の丸で確認する(上の「確かめてほしいこと」には出さない)
    var checks: Binding<[String: String]>? = nil

    var body: some View {
        if !texts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    AttentionTag(level: .check)
                    Text("この欄に関係する確認").font(.caption.bold())
                }
                ForEach(Array(texts.enumerated()), id: \.offset) { _, t in
                    HStack(alignment: .center, spacing: 8) {
                        Text((CheckRows.isAlertAI(t) ? "・" : "・AIのメモ: ") + t).font(.footnote)
                            .foregroundStyle(CheckRows.isAlertAI(t) ? Color.orange : Color.white)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if let checks {
                            let n = CheckRows.aiPrefix + t
                            RowCheckButton(key: CheckRows.noteKey(n), print: CheckRows.notePrint(n), checks: checks)
                        }
                    }
                }
            }
            .attention(texts.contains(where: CheckRows.isAlertAI) ? .check : .ok)   // v5.0.26: メモだけなら普通の色
        }
    }
}

/// 曲げ線の位置の数字(例: 20、364.8)が、曲げについての要確認に書かれているか
func bendFlagged(_ bend: Bend, _ texts: [String]) -> Bool {
    let pos = Fmt.num(bend.position)
    return texts.contains { t in t.contains("曲げ線 " + pos) || t.contains("曲げ線" + pos) }
}


// MARK: - v5.0.3 1行ずつの確認(「確認・変更」の画面)
//
// 行ごとに「確認したときの値の指紋」を Part.rowChecks に覚える。値を直すと指紋が変わり、自動で未確認に戻る。
// 全部の行が確認済みになると「すべて確認しました」が押せ、部品が確認済み(isConfirmed)になって DXF を作れる。

enum CheckRows {
    static let plateKey = "plate"
    static let outlineKey = "outline"
    static let baseKey = "faces:base"

    /// 値の指紋(JSON にして SHA-256 の先頭16文字。アプリを開き直しても同じになる)
    static func print<T: Encodable>(_ value: T) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = (try? enc.encode(value)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    /// 板全体(名前・材質・板厚・数量・勝手違い)の指紋
    static func platePrint(_ p: Part) -> String {
        print([p.name, p.material, p.thickness.map { String($0) } ?? "", String(p.quantity), String(p.mirrorPair)])
    }

    /// v5.0.24: 確かめてほしいこと(結果の画面で出していたオレンジの注意書き)を1行ずつ
    static func notes(_ built: BuiltPart) -> [String] {
        guard !built.outline.isEmpty else { return [] }
        let marks = built.checkMarks.map { "推定: " + $0.note }
        return (marks + built.warnings).uniqued()
    }
    static func noteKey(_ text: String) -> String { "note:" + print(text) }

    /// v5.0.26: オレンジにするか(確率ではなく根拠で分ける)
    ///  ・アプリの計算で見つけた食い違い(AI確認事項以外の注意: 寸法の不一致・穴が外・重なり・仮値など)
    ///  ・図面に寸法が無く、計算・推定で決めた所(推定: …)
    ///  ・AI確認事項のうち「検算が合わない」「不一致」と書かれたもの
    ///  それ以外のAI確認事項(「〜と読んだ」など読み方の説明)は「AIのメモ」として普通の色(確認の丸は残す)
    static func isAlert(_ text: String) -> Bool {
        guard text.hasPrefix(aiPrefix) else { return true }   // アプリの計算・推定した所はオレンジ
        return isAlertAI(String(text.dropFirst(aiPrefix.count)))
    }
    /// AI確認事項(頭の文字なし)のうち、食い違い・読めない所を書いたもの
    static func isAlertAI(_ body: String) -> Bool {
        ["検算", "合いません", "合わない", "不一致", "矛盾", "読めない", "読み取れない"].contains { body.contains($0) }
    }

    /// 画面に出す文(AIのメモは頭の「AI確認事項: 」を外す)
    static func displayText(_ text: String) -> String {
        if text.hasPrefix(aiPrefix) && !isAlert(text) { return String(text.dropFirst(aiPrefix.count)) }
        return text
    }

    /// v5.0.26: どこで直すか
    static func fixPlace(_ text: String, _ p: Part) -> String {
        let simple = p.flat.map { $0.developedBy != .faces && $0.developedBy != .plateWalls } ?? true
        if text.contains("控除値が仮値") { return "設定の「曲げ控除表」" }
        if text.contains("勝手違い") { return "下の「板」の欄" }
        guard simple else { return "下の各欄で数値を直す。形が大きく違えば結果の画面の「指示して読み直す」" }
        if text.hasPrefix("推定: ") { return "下の「外形」の欄 →「外形の頂点」" }
        if text.contains("全体寸法") || text.contains("外形") { return "下の「外形」の欄。形が大きく違えば結果の画面の「指示して読み直す」" }
        if text.contains("穴") { return "下の「穴」の欄" }
        if text.contains("曲げ") { return "下の「曲げ線」の欄" }
        if text.contains("板厚") || text.contains("材質") || text.contains("数量") { return "下の「板」の欄" }
        return "合っていなければ、結果の画面の「指示して読み直す」"
    }

    /// v5.0.25: Geometry が AI確認事項 に付ける頭の文字
    static let aiPrefix = "AI確認事項: "

    /// v5.0.25: 確認が必要な注意(穴の「要確認」は、その穴の行の丸で確認するので外す)
    /// v5.0.58: 「確認・変更」の上に出すAIからの質問(図面全体)。板厚の質問と、注意とほぼ同じ文は外す
    static func drawingQuestions(_ qs: [String], notes: [String]) -> [String] {
        func norm(_ s: String) -> String {
            s.filter { !$0.isWhitespace && !"・。、,.「」『』()()".contains($0) }
        }
        let ns = notes.map(norm).filter { $0.count >= 8 }
        var seen = Set<String>()
        return qs.filter { q in
            let n = norm(q)
            guard !n.isEmpty, !q.contains("板厚"), !seen.contains(n) else { return false }
            seen.insert(n)
            return !ns.contains { $0.contains(n) || n.contains($0) }
        }
    }

    static func checkNotes(_ p: Part, _ built: BuiltPart) -> [String] {
        guard p.importedDXF == nil else { return [] }
        let holeNotes = holeCheckNotes(p)
        return notes(built).filter { !holeNotes.contains($0) }
    }

    /// 穴の行に「要確認」として出ている注意(推定: …)
    static func holeCheckNotes(_ p: Part) -> Set<String> {
        guard let f = p.flat else { return [] }
        var hs = f.holes
        if let pl = f.plate { hs += pl.holes + pl.wallHoles.map(\.hole) }
        if let fc = f.faces { hs += fc.features.filter { $0.kind != "notch" }.map(\.hole) }
        return Set(hs.compactMap { h in h.check.map { "推定: " + $0 } })
    }

    /// 確認・変更の画面で、欄(穴・曲げ線・外形)の中に出すAI確認事項
    static func related(_ f: FlatPattern) -> (holes: [String], bends: [String], dims: [String]) {
        guard f.developedBy != .faces && f.developedBy != .plateWalls else { return ([], [], []) }
        let holes = f.uncertain.filter { $0.contains("穴") }
        let bends = (f.developedBy == .outerDims || !f.bends.isEmpty) ? f.uncertain.filter { $0.contains("曲げ") } : []
        let dims = f.uncertain.filter { ($0.contains("寸法") || $0.contains("外形")) && !$0.contains("穴") && !$0.contains("曲げ") }
        return (holes, bends, dims)
    }

    /// 欄の中に出しているAI確認事項(上の一覧からは外す)
    static func relatedNotes(_ p: Part) -> Set<String> {
        guard p.importedDXF == nil, let f = p.flat else { return [] }
        let r = related(f)
        return Set((r.holes + r.bends + r.dims).map { aiPrefix + $0 })
    }
    static func notePrint(_ text: String) -> String { print(["note", text]) }

    /// 確認が必要な行(行の名前 → いまの値の指紋)。画面に出ている確認の丸と同じものを並べる
    static func required(for p: Part, notes: [String] = []) -> [String: String] {
        var r: [String: String] = [plateKey: platePrint(p)]
        for n in notes { r[noteKey(n)] = notePrint(n) }
        guard p.importedDXF == nil, let f = p.flat else { return r }
        if f.developedBy == .faces, let faces = f.faces {
            r[baseKey] = print([faces.width, faces.height])
            for fl in faces.flanges { r["flange:" + fl.id] = print(fl) }
            for ft in faces.features { r["feature:" + ft.id.uuidString] = print(ft) }
        } else if f.developedBy == .plateWalls, let plate = f.plate {
            for w in plate.walls { r["wall:\(w.edge)"] = print(w) }
            for h in plate.holes { r["hole:" + h.id.uuidString] = print(h) }
            for (i, wh) in plate.wallHoles.enumerated() { r["wallhole:\(i)"] = print(wh) }
        } else {
            for h in f.holes { r["hole:" + h.id.uuidString] = print(h) }
            for b in f.bends { r["bend:" + b.id.uuidString] = print(b) }
            if !f.outline.isEmpty { r[outlineKey] = print(f.outline) }
        }
        return r
    }

    /// 「すべて確認しました」: そのときの形・板厚・数量を覚えて確認済みにする
    static func confirm(_ p: inout Part) {
        p.confirmed = true
        p.confirmedFlat = p.flat
        p.confirmedThickness = p.thickness
        p.confirmedQuantity = p.quantity
    }
}

/// 行の右端の確認の丸(押すと緑のチェック。もう一度押すと外れる)
struct RowCheckButton: View {
    let key: String
    let print: String
    @Binding var checks: [String: String]

    private var on: Bool { checks[key] == print }

    var body: some View {
        Button {
            if on { checks[key] = nil } else { checks[key] = print }
        } label: {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 30))
                .foregroundStyle(on ? Color.green : Color.orange)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(on ? "確認済み" : "確認する")
    }
}

/// 板全体の確認(右下のオレンジのボタン → 押すと緑の「確認済み」)
struct PlateCheckButton: View {
    let key: String
    let print: String
    @Binding var checks: [String: String]

    private var on: Bool { checks[key] == print }

    var body: some View {
        Button {
            if on { checks[key] = nil } else { checks[key] = print }
        } label: {
            Label(on ? "確認済み" : "確認済みにする", systemImage: on ? "checkmark.seal.fill" : "seal")
                .font(.subheadline.bold())
                .foregroundStyle(on ? Color.white : Color.black)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(on ? Color.green : Color.orange))
        }
        .buttonStyle(.borderless)
    }
}


// MARK: - v5.0.4 図面の種類ごとの見本(各20個)。いくつでも選んで入れる

struct SampleGroup: Identifiable {
    let title: String
    let texts: [String]
    var id: String { title }
}

extension TemplateSet {
    /// 見本(前提の欄だけ。読み直しの欄は今までの定型文)
    var samples: [SampleGroup]? {
        switch self {
        case .hintsFlat: return SampleGroup.flat
        case .hintsBent: return SampleGroup.bent
        case .hintsAssembly: return SampleGroup.assembly
        case .reread: return nil
        }
    }
}

extension SampleGroup {
    static let flat: [SampleGroup] = [
        SampleGroup(title: "基本", texts: [
            "板厚は t○、材質は ○",
            "数量は○枚",
            "部品表の●印の行(板厚○・材質○)を使う",
            "手書きの寸法を優先する",
            "図面の縮尺は無視し、寸法の数字だけを使う",
        ]),
        SampleGroup(title: "外形", texts: [
            "外形は横○ × 縦○",
            "左下の角を基準(0, 0)にする",
            "四隅の角はR○(○の角はC○)",
            "○の辺は斜め(左から○の所から右上へ○)",
            "外形に切欠きがある(幅○・深さ○、左から○)",
        ]),
        SampleGroup(title: "穴", texts: [
            "穴は全部で○個",
            "φ○の穴が○個、ピッチ○で横に並ぶ",
            "同じ穴が上下・左右対称に並ぶ",
            "長穴は 幅○ × 長さ○(中心は左から○・下から○)",
            "角穴は ○ × ○、角はR○",
            "M○のタップ穴は下穴φ○で抜く",
            "皿穴・バーリングは下穴だけ抜く(φ○)",
            "穴の位置は、すべて左端・下端からの寸法",
        ]),
        SampleGroup(title: "その他", texts: [
            "点線・一点鎖線は加工しない(曲げ線・中心線)",
            "刻印・文字・けがき線は加工しない",
        ]),
    ]

    static let bent: [SampleGroup] = [
        SampleGroup(title: "基本", texts: [
            "曲げは○回(曲げ線はすべて平行/直交)",
            "部品は○種類(本体と○)",
            "板厚は t○、材質は ○",
            "寸法はすべて外寸",
            "○の寸法は内寸(板厚を足す)",
        ]),
        SampleGroup(title: "面のつながり", texts: [
            "面は ○ → ○ → ○ の順につながる",
            "○は全体の高さ(外から外)で、1つの面の長さではない",
            "正面図の幅○が底の面、側面図の○が立ち上がり",
            "○番目の曲げは逆向き(Z曲げ)",
            "曲げ角度は○°(90°以外)",
            "ヘミング(折り返し)は ○mm",
        ]),
        SampleGroup(title: "穴・切欠き", texts: [
            "穴は○の面にあり、位置は曲げ線から○",
            "立ち上がりの面の穴は、先端から○",
            "角の逃げ(切欠き)は ○ × ○",
            "曲げにかかる穴は、展開した位置で抜く",
        ]),
        SampleGroup(title: "部品の扱い", texts: [
            "○は別の板(溶接する)なので、別部品として出す",
            "リブ・補強板は別部品。この板には入れない",
            "左右の側板は同じ形で勝手違い",
            "溶接ナット・スタッドは購入品なので読まない",
            "曲げた状態の寸法から展開する(曲げ控除は設定の表を使う)",
        ]),
    ]

    static let assembly: [SampleGroup] = [
        SampleGroup(title: "全体", texts: [
            "部品は全部で○種類・合計○枚",
            "部品表の番号どおりに出す(①〜○)",
            "部品表にない板(妻板など)も出す",
            "板厚が違う部品が○種類ある(t○とt○)",
            "材質はすべて ○(○だけ ○)",
        ]),
        SampleGroup(title: "図の読み方", texts: [
            "上の図は正面図、右は側面図、下は平面図",
            "○は断面図。曲げ板は○回曲げ",
            "拡大図(詳細図○)の寸法を優先する",
            "手書きのスケッチの分け方を優先する",
        ]),
        SampleGroup(title: "板の分け方", texts: [
            "○と○は1枚の板を曲げて作る",
            "○と○は別の板で、溶接してつなぐ",
            "底板は1枚、側板は左右で2枚(勝手違い)",
            "三角のリブが○枚、側面の外側に付く",
            "補強板 ○ × ○ が○枚",
        ]),
        SampleGroup(title: "除外", texts: [
            "○は購入品(ナット・ボルト・ヒンジ)なので読まない",
            "パイプ・丸棒・アングルはレーザーで抜かないので出さない",
            "○はこの図面では作らない(別図面)",
        ]),
        SampleGroup(title: "寸法", texts: [
            "板どうしの重なりは板厚分を引いた寸法にする",
            "全体寸法○は外から外。部品ごとの寸法は図の数字を使う",
            "穴位置は組み立てた状態の寸法なので、各部品の位置に直す",
        ]),
    ]
}

/// 見本の一覧。いくつでもチェックして「入れる」で、まとめて入力欄に入る
struct SamplePickerSheet: View {
    let groups: [SampleGroup]
    let onInsert: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [String] = []   // 選んだ順に入れる

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups) { g in
                    Section(g.title) {
                        ForEach(g.texts, id: \.self) { t in
                            Button {
                                if let i = picked.firstIndex(of: t) { picked.remove(at: i) } else { picked.append(t) }
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: picked.contains(t) ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(picked.contains(t) ? Color.green : Color.secondary)
                                    Text(t)
                                        .foregroundStyle(.white)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
            .smScreen()
            .navigationTitle("見本から選ぶ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("やめる") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onInsert(picked)
                    dismiss()
                } label: {
                    Text(picked.isEmpty ? "見本をチェックしてください" : "選んだ\(picked.count)個を入れる")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.smRaisedProminent)
                .foregroundStyle(Theme.red)
                .disabled(picked.isEmpty)
                .padding()
                .background(.ultraThinMaterial)
            }
        }
    }
}
