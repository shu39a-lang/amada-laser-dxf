import UIKit
import Observation
import Vision

/// 図面写真 → DrawingRecord(部品一覧+各部品の展開形状)
struct DrawingReader {
    let client: ClaudeClient
    let settings: AppSettings

    /// 回答を控えられたとき用のもう一方のモデル
    let fallbackClient: ClaudeClient

    init(apiKey: String, settings: AppSettings) {
        self.client = ClaudeClient(apiKey: apiKey, model: settings.model)
        let other = settings.model == "claude-opus-5-5" ? "claude-sonnet-5-5" : "claude-opus-5-5"
        self.fallbackClient = ClaudeClient(apiKey: apiKey, model: other)
        self.settings = settings
    }

    /// 洗い出しと展開を続けて行う(v3.5までの動き。今は使っていないが残しておく)
    func read(images: [UIImage],
              into base: DrawingRecord,
              progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        let rec = try await readInventory(images: images, into: base, hints: "", progress: progress)
        return try await readFlats(record: rec, images: images, progress: progress)
    }

    /// v3.6: 段階A(部品の洗い出し)だけ。
    ///  結果は「部品を確かめる」画面で作業者が直してから、readFlats で展開を読む
    ///  (組立図のビューを別々の部品と読み違えたまま展開まで進むと、全部やり直しになるため)
    func readInventory(images: [UIImage],
                       into base: DrawingRecord,
                       hints: String,
                       progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        // v4.0.2: この読み取りのAI費用を、この図面の分として記録する
        try await CostLedger.$drawingID.withValue(base.id) {
            try await readInventoryBody(images: images, into: base, hints: hints, progress: progress)
        }
    }

    private func readInventoryBody(images: [UIImage],
                                   into base: DrawingRecord,
                                   hints: String,
                                   progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        await progress("写真を拡大タイルに分割中…")
        let prepared = ImagePreprocessor.prepare(images, grid: settings.tileMode.grid)
        guard !prepared.isEmpty else { throw ClaudeError.noToolResult("画像を読み込めませんでした") }
        let hintText = hints.trimmingCharacters(in: .whitespacesAndNewlines)

        // 段階A
        await progress("部品を洗い出し中(材質・板厚・数量)…")
        var rec = base
        rec.readKind = ReadKind.assembly.rawValue   // v4.1
        let counterA = ReceiveCounter()
        let inv = try await inventory(prepared, hints: hintText) { n in
            if let total = counterA.add(n) {
                Task { @MainActor in progress("部品を洗い出し中…(受信 \(total)字)") }
            }
        }
        apply(inventory: inv, to: &rec)
        rec.rawInventory = J.pretty(inv)
        /// v3.7: 採用した段階Aの回答(組立品の面とつなぎ方を部品に書き込むため)
        var usedInv = inv

        // v2.8: 板の部品が0件なら、理由を添えて1回だけ洗い出しをやり直す
        if !rec.parts.contains(where: { $0.process == .laser }) {
            await progress("板の部品が見つからなかったので、もう一度洗い出し中…")
            let found = rec.parts.map { "\($0.name)(\($0.process.rawValue))" }.joined(separator: "、")
            let note = """
            前回の回答では、レーザーで抜く板の部品が0件でした(返ってきた部品: \(found.isEmpty ? "なし" : found))。
            表題欄の品名の部品(カバー・ブラケット・板など)は、溶接ナット・溶接・焼け取り・みがきの指示があっても板金部品なので、必ず parts に process="laser" で入れてください。
            溶接ナット・ボルトなどは process="purchased" で別の行にします。parts は配列で返してください(文字列にしない)。
            """
            if let inv2 = try? await inventory(prepared, hints: hintText, retryNote: note, onProgress: { _ in }) {
                var rec2 = base
                apply(inventory: inv2, to: &rec2)
                if rec2.parts.contains(where: { $0.process == .laser }) {
                    rec = rec2
                    rec.rawInventory = J.pretty(inv2)
                    usedInv = inv2
                }
            }
        }

        // v3.7: 組立品の「面とつなぎ方」と部品一覧が食い違っていれば、理由を添えて1回だけやり直す
        //  (例: 前板・底・後板を同じ板厚なのに3枚の平板に分けた/曲げでつなぐ面を別部品にした)
        let probs = Self.assemblyProblems(usedInv, parts: rec.parts)
        if !probs.isEmpty {
            await progress("部品の分け方を見直し中…")
            let note = """
            前回の回答では、組立品の面のつなぎ方(assembly)と部品一覧(parts)に次の食い違いがありました:
            \(probs.map { "・" + $0 }.joined(separator: "\n"))
            【作り方を決める手順】に従って、面のつなぎ方と部品の分け方を決め直してください。
            溶接にする理由(板厚・材質が違う/溶接記号・溶接線がある/定尺を超える/展開すると重なる/共有する辺が一直線でない)がはっきりしていれば、溶接のままでかまいません。その場合は joins の reason にその理由を書いてください。
            """
            if let inv2 = try? await inventory(prepared, hints: hintText, retryNote: note, onProgress: { _ in }) {
                var rec2 = base
                apply(inventory: inv2, to: &rec2)
                let probs2 = Self.assemblyProblems(inv2, parts: rec2.parts)
                if rec2.parts.contains(where: { $0.process == .laser }) && probs2.count < probs.count {
                    rec = rec2
                    rec.rawInventory = J.pretty(inv2)
                    usedInv = inv2
                }
            }
        }
        Self.applyAssembly(usedInv, to: &rec)
        for p in Self.assemblyProblems(usedInv, parts: rec.parts) {
            rec.questions.insert("部品の分け方: " + p, at: 0)
        }

        // それでも0件なら、表題欄の品名で板を1つ作って展開を読みに行く(1枚もの図面が大半のため)
        if !rec.parts.contains(where: { $0.process == .laser }) {
            var p = Part()
            p.partKey = "P\(rec.parts.count + 1)"
            p.name = rec.title.isEmpty ? "部品1(自動追加)" : rec.title + "(自動追加)"
            p.material = J.str(inv["default_material"])
            p.process = .laser
            p.include = true
            p.quantity = 1
            p.thicknessSource = "unknown"
            rec.parts.insert(p, at: 0)
            rec.questions.insert("板の部品を自動で見つけられなかったため、品名の板を1つ追加して読みました。材質・板厚・数量を確認してください", at: 0)
        }

        rec.hints = hintText.isEmpty ? nil : hintText
        rec.readKind = ReadKind.assembly.rawValue   // v4.1
        rec.reviewPending = true
        rec.appVersion = AppInfo.version
        return rec
    }

    /// v3.6: 段階B(展開形状)。展開がまだ無いレーザー部品だけを読む。
    ///  「形から部品を作る」で作った部品と、すでに展開のある部品は読まない
    func readFlats(record: DrawingRecord,
                   images: [UIImage],
                   prefetched: [UUID: Task<FlatPattern?, Never>] = [:],
                   progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        try await CostLedger.$drawingID.withValue(record.id) {
            try await readFlatsBody(record: record, images: images, prefetched: prefetched, progress: progress)
        }
    }

    private func readFlatsBody(record: DrawingRecord,
                               images: [UIImage],
                               prefetched: [UUID: Task<FlatPattern?, Never>],
                               progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        var rec = record
        let targets = rec.parts.filter { $0.process == .laser && $0.shapeKind == nil && $0.flat == nil && $0.importedDXF == nil }
        if targets.isEmpty {
            rec.reviewPending = nil
            rec.appVersion = AppInfo.version
            return rec
        }
        await progress("写真を拡大タイルに分割中…")
        let prepared = ImagePreprocessor.prepare(images, grid: settings.tileMode.grid)
        guard !prepared.isEmpty else { throw ClaudeError.noToolResult("画像を読み込めませんでした") }

        // 段階B(レーザー部品だけ、並列)
        await progress("展開形状を読み取り中(0/\(targets.count))…")
        var done = 0
        let snapshot = rec
        let counterB = ReceiveCounter()
        let total = targets.count
        var results: [UUID: Result<FlatPattern, Error>] = [:]
        // v4.0: 1つ目の部品の送信で画像・指示文がAIに覚えられてから、残りを送る(画像の再利用が効いて速くなる)
        let gate = CacheGate(timeoutSeconds: 20)
        let fresh = targets.filter { prefetched[$0.id] == nil }
        let firstFreshID = fresh.first?.id
        try await withThrowingTaskGroup(of: (UUID, Result<FlatPattern, Error>).self) { group in
            for p in targets {
                let pre = prefetched[p.id]
                group.addTask {
                    // v4.0: 「部品を確かめる」の間に先読みした結果があれば、それを使う
                    if let t = pre, let f = await t.value { return (p.id, .success(f)) }
                    if p.id != firstFreshID { await gate.wait() }
                    do {
                        let f = try await flatPattern(for: p, drawing: snapshot, images: prepared) { n in
                            if p.id == firstFreshID { gate.open() }
                            if let chars = counterB.add(n) {
                                Task { @MainActor in progress("展開形状を読み取り中(\(total)部品)…受信 \(chars)字") }
                            }
                        }
                        if p.id == firstFreshID { gate.open() }
                        return (p.id, .success(f))
                    }
                    catch {
                        if p.id == firstFreshID { gate.open() }
                        return (p.id, .failure(error))
                    }
                }
            }
            for try await (id, r) in group {
                results[id] = r
                done += 1
                await progress("展開形状を読み取り中(\(done)/\(total))…")
            }
        }
        for i in rec.parts.indices {
            switch results[rec.parts[i].id] {
            case .success(let f)?: rec.parts[i].flat = f; rec.parts[i].readError = nil
            case .failure(let e)?: rec.parts[i].readError = e.localizedDescription
            case nil: break
            }
        }
        // v3.3: 内角で重なる側壁を別部品(帯板)として足す
        for id in rec.parts.filter({ $0.flat?.plate != nil }).map(\.id) {
            Self.syncStrips(in: &rec, parentID: id)
        }
        rec.reviewPending = nil
        rec.appVersion = AppInfo.version
        return rec
    }

    /// 1部品だけ読み直す(ユーザーのヒント付き)
    ///  v4.0: previous に前回の回答(JSON)を渡すと「指示した所だけ直す」読み直しになる(速い)
    func reread(part: Part, drawing: DrawingRecord, images: [UIImage], previous: String? = nil,
                progress: (@MainActor (String) -> Void)? = nil) async throws -> FlatPattern {
        try await CostLedger.$drawingID.withValue(drawing.id) {
            try await rereadBody(part: part, drawing: drawing, images: images, previous: previous, progress: progress)
        }
    }

    private func rereadBody(part: Part, drawing: DrawingRecord, images: [UIImage], previous: String?,
                            progress: (@MainActor (String) -> Void)?) async throws -> FlatPattern {
        let prepared = ImagePreprocessor.prepare(images, grid: settings.tileMode.grid)
        let counter = ReceiveCounter()
        return try await flatPattern(for: part, drawing: drawing, images: prepared, previous: previous) { n in
            if let p = progress, let chars = counter.add(n) {
                Task { @MainActor in p("読み取り中…受信 \(chars)字") }
            }
        }
    }

    /// v4.0: 先読み用。1部品の展開を読む(画像は準備済みのものを使う)
    func readOne(part: Part, drawing: DrawingRecord, prepared: [PreparedImage],
                 onProgress: @escaping (Int) -> Void) async throws -> FlatPattern {
        try await CostLedger.$drawingID.withValue(drawing.id) {
            try await flatPattern(for: part, drawing: drawing, images: prepared, onProgress: onProgress)
        }
    }

    // MARK: - v4.1 平板・曲げ板(AIに1回だけ。組立品用の決まりは使わない)

    /// 平板・曲げ板(1部品)で使うAI。軽めの Sonnet(設定で Sonnet を選んでいればそれ)。
    ///  断られた・形式が崩れたときは Opus で1回だけ試す
    private var simpleClient: ClaudeClient { ClaudeClient(apiKey: client.apiKey, model: "claude-sonnet-5-5") }
    private var simpleFallback: ClaudeClient { ClaudeClient(apiKey: client.apiKey, model: "claude-opus-5-5") }

    /// 平板・曲げ板の読み取り。表題欄と、1部品の展開形状を1回で読む。
    ///  base に入っている「形から作った部品」「取り込んだDXF」は残す
    func readSimple(kind: ReadKind,
                    images: [UIImage],
                    into base: DrawingRecord,
                    hints: String,
                    progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        try await CostLedger.$drawingID.withValue(base.id) {
            try await readSimpleBody(kind: kind, images: images, into: base, hints: hints, progress: progress)
        }
    }

    private func readSimpleBody(kind: ReadKind,
                                images: [UIImage],
                                into base: DrawingRecord,
                                hints: String,
                                progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        await progress("写真を準備中…")
        // v4.2: 紙の部分だけを切り出して「全体+2×2」で送る(速く・安く・文字が大きく写る)
        let prepared = ImagePreprocessor.prepareSimple(images)
        guard !prepared.isEmpty else { throw ClaudeError.noToolResult("画像を読み込めませんでした") }
        var rec = base
        rec.readKind = kind.rawValue
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        rec.hints = h.isEmpty ? nil : h

        await progress("\(kind.label)として読み取り中…")
        let counter = ReceiveCounter()
        let onProgress: (Int) -> Void = { n in
            if let total = counter.add(n) {
                Task { @MainActor in progress("\(kind.label)として読み取り中…(受信 \(total)字)") }
            }
        }
        var out = try await simpleCall(kind: kind, images: prepared, hints: h, retryNote: nil, previous: nil,
                                       partHint: "", onProgress: onProgress)
        var part = Self.simplePart(out, kind: kind)
        var f = Self.parseFlat(out)
        // v4.2.7: 読み直すのは「形が作れなかった」ときだけ(1回)。
        //  検算(穴の数・曲げ線の位置・断面の合計)が合わないだけなら読み直さず、「要確認」に出して作業者が直す
        //  (4.2.6までは検算が合わないたびにもう1回送っていたため、時間と費用が2〜3倍になっていた)
        var shape = Self.shapeProblem(f, part: part, settings: settings)
        var problems = Self.simpleCheck(out, f, kind: kind)
        if shape != nil {
            let reason = ([shape].compactMap { $0 } + problems).joined(separator: " / ")
            await progress("形が作れなかったので、もう一度読み取り中…")
            var note = "前回の回答は検算が合いませんでした(\(reason))。"
            note += kind == .bent
                ? "手順1〜3をやり直し、section・bends・outline・holes・hole_callouts が互いに合うようにしてください。"
                : "図面の寸法と穴の指示を見直し、outline・holes・hole_callouts が合うようにしてください。"
            if shape != nil { note += "outline か faces を必ず書いてください。" }
            if let again = try? await simpleCall(kind: kind, images: prepared, hints: h, retryNote: note,
                                                 previous: nil, partHint: "", onProgress: onProgress) {
                let f2 = Self.parseFlat(again)
                let part2 = Self.simplePart(again, kind: kind)
                let shape2 = Self.shapeProblem(f2, part: part2, settings: settings)
                let problems2 = Self.simpleCheck(again, f2, kind: kind)
                let score1 = (shape == nil ? 0 : 100) + problems.count
                let score2 = (shape2 == nil ? 0 : 100) + problems2.count
                if score2 < score1 {
                    out = again
                    f = f2
                    part = part2
                    shape = shape2
                    problems = problems2
                }
            }
        }
        // それでも合わない所は「要確認」に出す(作業者が見比べ画面で確かめる)
        if !problems.isEmpty {
            f.uncertain = problems.map { "検算が合いません: " + $0 } + f.uncertain
        }
        Self.normalizePhotos(&f, images: prepared)
        f.rawJSON = J.pretty(out)
        part.flat = f
        part.viewHint = Self.parseViewHint(out)  // v5.0.76

        // 表題欄(読めた所だけ上書き)
        let num = J.str(out["drawing_number"]); if !num.isEmpty { rec.drawingNumber = num }
        if let sc = Self.parseScale(J.str(out["drawing_scale"])) { rec.drawingScale = sc }
        let title = J.str(out["title"]); if !title.isEmpty { rec.title = title }
        let company = J.str(out["company"]); if !company.isEmpty { rec.company = company }
        let prod = J.str(out["product_number"]); if !prod.isEmpty { rec.productNumber = prod }
        rec.notes = J.strs(out["notes"])
        rec.questions = J.strs(out["questions"])
        rec.analysis = f.analysis
        rec.rawInventory = nil
        if part.name.isEmpty { part.name = rec.title.isEmpty ? "板" : rec.title }
        // v4.2: 選んだ種類が図面と合っていなければ、勧める種類を記録(結果の画面の上に黄色で出す)
        let sug = Self.kindSuggestion(out, f, kind: kind)
        rec.kindSuggestion = sug?.kind.rawValue
        rec.kindSuggestionNote = sug?.note

        // 前の読み取りの部品(AIで読んだもの)は入れ替える。形から作った部品・取り込んだDXFは残す
        let kept = rec.parts.filter { $0.shapeKind != nil || $0.importedDXF != nil }
        rec.parts = [part] + kept
        rec.reviewPending = nil
        rec.appVersion = AppInfo.version
        return rec
    }

    /// 平板・曲げ板の1回分の問い合わせ(読み直しでも使う)
    private func simpleCall(kind: ReadKind, images: [PreparedImage], hints: String, retryNote: String?,
                            previous: String?, partHint: String,
                            onProgress: @escaping (Int) -> Void) async throws -> [String: Any] {
        var content = ClaudeClient.imageBlocks(images, cacheLast: true)
        var text = "この図面の板(\(kind.label)・1部品)の形と表題欄を読んでください。"
        if !hints.isEmpty { text += "\n\n【作業者からの前提(最優先)】\n" + hints }
        if !partHint.isEmpty { text += "\n\n【作業者からの指示(最優先)】\n" + partHint }
        if let n = retryNote { text += "\n\n【読み直しの理由】\n" + n }
        if let prev = previous, !prev.isEmpty {
            text += "\n\n【前回の回答(これを元に直す)】\n作業者の指示した所だけを直し、ほかは前回の値をそのまま使ってください。\n" + prev
        }
        content.append(["type": "text", "text": text])
        let system = Prompts.simpleSystem(kind: kind, tapTable: settings.tapDrills)
        let schema = Prompts.simpleSchema(kind: kind)
        // v4.2.7: 考える量を大きく減らす(平板は考えない、曲げ板は2000)。
        //  費用と時間のほとんどは「考える分」だった。細かいずれは作業者が図面と見比べて直すので、
        //  大きく外れない形を速く安く出すことを優先する
        //  v4.2.8: 曲げ板も考えない(0) → 形が大きく外れた。
        //  v4.3.4: 少しだけ考えさせる(平板 1024 = 最小、曲げ板 4000)。答えの前の文章は書かせない(回答方法の決まり)
        let budget = kind == .flat ? 1024 : 4000
        func call(_ c: ClaudeClient, _ maxTokens: Int,
                  _ blocks: [[String: Any]], _ thinking: Int) async throws -> [String: Any] {
            try await c.callTool(system: system, content: blocks, toolName: "report_flat_pattern",
                                 toolDescription: "板1枚の形と表題欄を報告する",
                                 inputSchemaJSON: schema, maxTokens: maxTokens,
                                 thinkingBudget: thinking, onProgress: onProgress)
        }
        // v4.2.5: 途中で切れたときは、同じ頼み方で上限だけ上げても、また切れていた
        //  (円弧長穴・Rの円弧を細かい点で書いて答えが何万字にもなる)。
        //  短く書く決まりを添え、考える量も減らして1回だけ読み直す
        var shortContent = content
        shortContent.append(["type": "text", "text": Self.shortAnswerNote])
        let shortBudget = min(budget, 2000)
        do {
            // v4.2.8: 答えのデータは1,500〜3,000トークンほどなので、上限は8000で十分
            // v4.3.4: 考える分(最大4000)+答え(1,500〜3,000)。上限12000
            return try await call(simpleClient, 12000, content, budget)
        } catch ClaudeError.truncated {
            return try await call(simpleClient, 16000, shortContent, shortBudget)
        } catch ClaudeError.refused {
            // 安全チェックの誤判定。もう一方のAIで1回
            return try await call(simpleFallback, 8000, content, shortBudget)
        } catch ClaudeError.noToolResult(_) {
            return try await call(simpleFallback, 8000, content, budget)
        }
    }

    /// v4.2.5: 回答が長すぎて切れたあとの読み直しに添える決まり
    static let shortAnswerNote = """
【前回は回答が長すぎて途中で切れました。今回は短く答えてください】
- 円弧・円弧長穴・Rを、細かい点の列(polygon・outline の頂点)で書かない。円弧の辺は arc_to_next、円弧長穴は type="arc_slot"、角のRは corner_type="radius" を使う
- polygon の頂点は20個以内
- analysis は150字以内。notes・questions・uncertain は各3件以内。同じことを2回書かない
- 考えるのは短く。迷った所は uncertain に書いて先へ進む
"""

    /// v4.2: 平板・曲げ板の答えの検算。合わない所の説明を返す(合っていれば空)
    ///  1) 穴の数 = 図面の穴の指示(2-M6 など)の数の合計
    ///  2) 曲げ板(外寸並べ): 曲げ線の位置 = 断面の外寸の積み上げ、外形の長さ = 断面の合計、
    ///     曲げ線の上に外形の頂点が2つ以上(面がつながっている)
    static func simpleCheck(_ o: [String: Any], _ f: FlatPattern, kind: ReadKind) -> [String] {
        var probs: [String] = []
        if let m = featureMismatch(o, f) { probs.append(m.text) }
        guard kind == .bent, f.developedBy == .outerDims else { return probs }
        let sec: [Double] = J.arr(o["section"]).compactMap { J.num($0["outer_length"]) }
        let bends = f.bends
        if sec.count >= 2 && bends.isEmpty {
            probs.append("断面は\(sec.count)面なのに曲げ線がありません")
            return probs
        }
        let allY = bends.allSatisfy { $0.axis == .y }
        let allX = bends.allSatisfy { $0.axis == .x }
        if sec.count >= 2, !bends.isEmpty, allY || allX {
            var cum: [Double] = []
            var acc = 0.0
            for v in sec.dropLast() { acc += v; cum.append(acc) }
            let pos = bends.map { $0.position }.sorted()
            if pos.count != cum.count {
                probs.append("曲げ線の数(\(pos.count)本)と断面の折れ(\(cum.count)か所)")
            } else {
                for (p, c) in zip(pos, cum) where abs(p - c) > 0.6 {
                    probs.append("曲げ線の位置 \(Fmt.num(p)) / 断面の外寸の積み上げ \(Fmt.num(c))")
                }
            }
            let bb = Geometry.outlineBBox(f.outline)
            let span = allY ? bb.h : bb.w
            let total = sec.reduce(0, +)
            if abs(span - total) > 0.6 {
                probs.append("外形の長さ \(Fmt.num(span)) / 断面の外寸の合計 \(Fmt.num(total))")
            }
        }
        for b in bends {
            let n = f.outline.filter { abs((b.axis == .y ? $0.y : $0.x) - b.position) < 0.05 }.count
            if n < 2 { probs.append("曲げ線 \(Fmt.num(b.position)) の両端に外形の頂点がありません") }
        }
        return probs
    }

    /// v4.2: 作業者の選んだ種類(平板・曲げ板)が図面と合っているか。合っていなければ勧める種類と説明
    ///  - 板が2枚以上 → 組立品
    ///  - 平板を選んだのに曲げのある板・曲げ線がある → 曲げ板
    ///  - 曲げ板を選んだのに曲げが1つも無い → 平板
    static func kindSuggestion(_ o: [String: Any], _ f: FlatPattern, kind: ReadKind) -> (kind: ReadKind, note: String)? {
        guard kind != .assembly else { return nil }
        let plates = Int(J.num(o["plate_count"]) ?? 1)
        let bentPlates = Int(J.num(o["bent_plate_count"]) ?? 0)
        let reason = J.str(o["kind_reason"])
        let why = reason.isEmpty ? "" : "\n(AIの見立て: \(reason))"
        let hasBends = !f.bends.isEmpty || f.faces != nil || Int(J.num(o["bends_count"]) ?? 0) > 0
        if plates >= 2 {
            let bentText = bentPlates >= 1 ? "そのうち\(bentPlates)つに曲げがある" : "曲げの無い板を組み合わせた"
            return (.assembly, "この図面は\(plates)つの部品からなる組立品で、\(bentText)ものではありませんか?「\(kind.label)」は板1枚の読み方なので、ほかの部品が出ていません。" + why)
        }
        if kind == .flat && (bentPlates >= 1 || hasBends) {
            return (.bent, "この板には曲げがあるのではありませんか?「平板」の読み方では曲げを展開しません。" + why)
        }
        if kind == .bent && bentPlates == 0 && !hasBends {
            return (.flat, "この板には曲げが無いのではありませんか?(曲げ板として読みましたが、曲げが見つかりませんでした)" + why)
        }
        return nil
    }

    /// "2-M6" → 2、"4×φ5.5" → 4、"φ8" → 1
    /// v5.0.69: 穴・開口の数の検算。指示(hole_callouts)+開口の一覧(opening_callouts)の数と、答えの穴・開口の数
    ///  missing = 答えの方が少ない(どこかのビューの穴・開口を落としている)
    static func featureMismatch(_ o: [String: Any], _ f: FlatPattern) -> (text: String, missing: Bool)? {
        let callouts = J.strs(o["hole_callouts"])
        let openings = J.strs(o["opening_callouts"])
        guard !callouts.isEmpty || !openings.isEmpty else { return nil }
        let expHoles = callouts.reduce(0) { $0 + calloutCount($1) }
        let expOpen = openings.reduce(0) { $0 + calloutCount($1) }
        var all: [Hole] = f.holes
        if let fm = f.faces { all += fm.features.filter { $0.kind == "hole" }.map(\.hole) }
        // v5.0.46: 前板+側壁の穴
        if let pm = f.plate { all += pm.holes + pm.wallHoles.map(\.hole) }
        let actual = all.count
        let expected = expHoles + expOpen
        guard expected != actual else { return nil }
        let actOpen = all.filter { $0.type == .rect || $0.type == .polygon }.count
        var t = "穴・開口の数(指示 \(callouts.joined(separator: "、"))"
        if !openings.isEmpty { t += "、開口 \(openings.joined(separator: "、"))" }
        t += " で\(expected)個 / 答えは\(actual)個"
        if !openings.isEmpty && actOpen < expOpen { t += "。開口・角穴が\(expOpen - actOpen)個足りません" }
        t += ")"
        return (t, actual < expected)
    }

    static func calloutCount(_ s: String) -> Int {
        let t = s.trimmingCharacters(in: .whitespaces)
        var digits = ""
        for ch in t {
            if ch.isASCII && ch.isNumber { digits.append(ch) } else { break }
        }
        guard let n = Int(digits), n > 0 else { return 1 }
        let rest = t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        guard let first = rest.first else { return 1 }
        // v5.0.69: 「2×6-φ5」= 2か所 × 6個 = 12個(5.0.68 までは 2 と数えていた)
        if "×xX*".contains(first) {
            let after = rest.dropFirst().trimmingCharacters(in: .whitespaces)
            var d2 = ""
            for ch in after { if ch.isASCII && ch.isNumber { d2.append(ch) } else { break } }
            if let m = Int(d2), m > 0 {
                let tail = after.dropFirst(d2.count).trimmingCharacters(in: .whitespaces)
                if let f2 = tail.first, "-−‐ー".contains(f2) { return n * m }
            }
            return n
        }
        if "-−‐ー".contains(first) { return n }
        return 1
    }

    /// 平板・曲げ板の答えから部品を作る(形はあとで入れる)
    static func simplePart(_ o: [String: Any], kind: ReadKind) -> Part {
        var p = Part()
        p.partKey = "P1"
        p.name = J.str(o["part_name"])
        p.material = J.str(o["material"])
        p.thickness = J.num(o["thickness_mm"])
        p.thicknessSource = p.thickness == nil ? "unknown" : "explicit"
        p.thicknessEvidence = J.str(o["thickness_evidence"])
        p.process = .laser
        p.quantity = max(1, Int(J.num(o["quantity"]) ?? 1))
        // v4.2.5: 「本図通り1個・勝手反対1個」などの勝手違い
        p.mirrorPair = (o["mirror_pair"] as? Bool) ?? (J.str(o["mirror_pair"]).lowercased() == "true")
        p.bendsCount = kind == .flat ? 0 : Int(J.num(o["bends_count"]) ?? 0)
        p.viewsDescription = kind.label
        p.confidence = J.num(o["confidence"]) ?? 0
        p.include = true
        return p
    }

    // MARK: - 段階A

    private func inventory(_ images: [PreparedImage], hints: String = "", retryNote: String? = nil,
                           onProgress: @escaping (Int) -> Void) async throws -> [String: Any] {
        // v4.0: 自動の読み直しで同じ画像を送るときに再利用されるよう、画像をAIに覚えさせる
        var content = ClaudeClient.imageBlocks(images, cacheLast: true)
        var text = "この図面のレーザー加工対象の板部品をすべて洗い出してください。"
        if !hints.isEmpty {
            text += "\n\n【作業者からの前提(最優先。図面の読み方と食い違うときはこちらに合わせる)】\n" + hints
        }
        if let n = retryNote { text += "\n\n【読み直しの理由】\n" + n }
        content.append(["type": "text", "text": text])
        do {
            return try await client.callTool(system: Prompts.inventorySystem, content: content,
                                             toolName: "report_inventory",
                                             toolDescription: "図面から部品一覧を報告する",
                                             inputSchemaJSON: Prompts.inventorySchema, maxTokens: 16000,
                                             thinkingBudget: 5000, onProgress: onProgress)
        } catch ClaudeError.truncated {
            return try await client.callTool(system: Prompts.inventorySystem, content: content,
                                             toolName: "report_inventory",
                                             toolDescription: "図面から部品一覧を報告する",
                                             inputSchemaJSON: Prompts.inventorySchema, maxTokens: 32000,
                                             thinkingBudget: 5000, onProgress: onProgress)
        }
    }

    private func apply(inventory o: [String: Any], to rec: inout DrawingRecord) {
        rec.analysis = J.str(o["analysis"])
        rec.drawingNumber = J.str(o["drawing_number"])
        if let sc = Self.parseScale(J.str(o["drawing_scale"])) { rec.drawingScale = sc }
        rec.title = J.str(o["title"])
        if !J.str(o["company"]).isEmpty { rec.company = J.str(o["company"]) }
        rec.productNumber = J.str(o["product_number"])
        rec.notes = J.strs(o["notes"])
        rec.questions = J.strs(o["questions"])
        let defMat = J.str(o["default_material"])
        rec.parts = J.arr(o["parts"]).enumerated().map { pair -> Part in
            let i = pair.offset
            let p = pair.element
            var part = Part()
            part.partKey = J.str(p["id"]).isEmpty ? "P\(i + 1)" : J.str(p["id"])
            part.name = J.str(p["name"])
            let m = J.str(p["material"])
            part.material = m.isEmpty ? defMat : m
            part.thickness = J.num(p["thickness_mm"])
            part.thicknessSource = J.str(p["thickness_source"]).isEmpty ? "unknown" : J.str(p["thickness_source"])
            part.thicknessEvidence = J.str(p["thickness_evidence"])
            part.process = PartProcess(rawValue: J.str(p["process"])) ?? .laser
            part.quantity = max(1, Int(J.num(p["quantity"]) ?? 1))
            part.mirrorPair = (p["mirror_pair"] as? Bool) ?? (J.str(p["mirror_pair"]).lowercased() == "true")
            part.bendsCount = Int(J.num(p["bends_count"]) ?? 0)
            part.viewsDescription = J.str(p["views"])
            part.confidence = J.num(p["confidence"]) ?? 0
            part.include = part.process == .laser
            if (p["not_in_parts_list"] as? Bool) == true || J.str(p["not_in_parts_list"]).lowercased() == "true" {
                part.addedBy = "ai"
            }
            return part
        }
    }

    // MARK: - 段階B

    /// v2.7: 1回目の回答から外形が作れなければ、理由を添えて1回だけ自動で読み直す
    ///  (長円・円弧の板に曲げがある部品などで「形を読み取れませんでした」になっていた対策)
    private func flatPattern(for part: Part, drawing: DrawingRecord, images: [PreparedImage],
                             previous: String? = nil,
                             onProgress: @escaping (Int) -> Void) async throws -> FlatPattern {
        let first: FlatPattern
        do {
            first = try await flatPatternOnce(for: part, drawing: drawing, images: images,
                                              retryNote: nil, previous: previous, onProgress: onProgress)
        } catch ClaudeError.truncated {
            // 64000でも切れた → 説明を短くさせて再送
            return try await flatPatternOnce(for: part, drawing: drawing, images: images,
                                             retryNote: "前回は回答が長すぎて途中で切れました。analysis は200字以内、uncertain は5件以内にして、座標だけを確実に返してください。",
                                             previous: previous, onProgress: onProgress)
        }
        let problem = Self.shapeProblem(first, part: part, settings: settings)
        guard let reason = problem else { return first }
        let note = drawing.kind != .assembly
        ? "前回の回答では形を作れませんでした(理由: \(reason))。outline か faces を必ず書いてください。"
        : """
        前回の回答では展開形状を作れませんでした(理由: \(reason))。
        ・基準面に円弧の端・長円・斜めカットがあり、一部の辺にだけフランジがある部品は developed_by="outer_dims" で、outline(円弧は arc_to_next)と bends(start/end付き)を書く。
        ・段付き・L字・凹形の前板の辺に側壁がある箱形は developed_by="plate_walls" で、plate.outline(前板の外寸)と plate.walls を書く。
        ・曲げの無い板(帯板を含む)は developed_by="flat" で outline を3点以上書く。
        ・faces を使う場合は width・height・flanges を必ず入れる。
        """
        do {
            let second = try await flatPatternOnce(for: part, drawing: drawing, images: images,
                                                   retryNote: note, previous: previous, onProgress: onProgress)
            return Self.shapeProblem(second, part: part, settings: settings) == nil ? second : first
        } catch {
            return first
        }
    }

    /// 外形が作れない・頂点が足りない等の、読み直しが必要な問題(無ければ nil)
    static func shapeProblem(_ f: FlatPattern, part: Part, settings: AppSettings) -> String? {
        var tmp = part
        tmp.flat = f
        if tmp.thickness == nil { tmp.thickness = 1 }   // 板厚未確定は読み直しの理由にしない
        let b = Geometry.build(part: tmp, settings: settings)
        if b.outline.isEmpty {
            let r = b.blocking.filter { !$0.contains("控除表") && !$0.contains("板厚") }
            return r.isEmpty ? (b.blocking.isEmpty ? "外形が空でした" : nil) : r.joined(separator: " / ")
        }
        if b.width < 1 || b.height < 1 { return "外形の大きさが0でした" }
        // v2.9: 部品一覧では曲げがあるのに、展開に曲げ線が1本も無い(フランジの読み落とし)
        if part.bendsCount > 0 && b.bendLines.isEmpty {
            return "部品一覧では曲げが\(part.bendsCount)か所あるのに、展開形状に曲げ線(フランジ)がありませんでした。二重線で描かれた辺・側面図の立ち上がりを確認し、フランジを含めた展開にしてください"
        }
        return nil
    }

    private func flatPatternOnce(for part: Part, drawing: DrawingRecord, images: [PreparedImage],
                                 retryNote: String?,
                                 previous: String? = nil,
                                 onProgress: @escaping (Int) -> Void) async throws -> FlatPattern {
        // v4.1: 平板・曲げ板で読んだ図面の読み直しは、同じ短い指示で読む(組立品用の決まりを使わない)
        let kind = drawing.kind
        if kind != .assembly {
            let out = try await simpleCall(kind: part.bendsCount > 0 && kind == .flat ? .bent : kind,
                                           images: images, hints: drawing.hints ?? "",
                                           retryNote: retryNote, previous: previous,
                                           partHint: part.userHint, onProgress: onProgress)
            var f = Self.parseFlat(out)
            Self.normalizePhotos(&f, images: images)
            f.rawJSON = J.pretty(out)
            return f
        }
        var content = ClaudeClient.imageBlocks(images, cacheLast: true)
        let others = drawing.parts.filter { $0.id != part.id }
            .map { "\($0.partKey) \($0.name)(\($0.process.label)、t\($0.thickness.map(Fmt.num) ?? "?"))" }
            .joined(separator: " / ")
        var text = """
        対象部品: \(part.partKey)「\(part.name)」
        材質: \(part.material)  板厚: \(part.thickness.map { "t" + Fmt.num($0) } ?? "未確定")  曲げ回数(参考): \(part.bendsCount)
        描かれている場所: \(part.viewsDescription)
        図面の注記: \(drawing.notes.joined(separator: " / "))
        同じ図面の他の部品(これらは出さない): \(others.isEmpty ? "なし" : others)
        この部品1つだけの展開形状を出してください。
        """
        if part.addedBy != nil {
            text += "\n\n【この部品について】部品表に無い板です(\(part.addedBy == "user" ? "作業者が追加" : "図から見つけて追加")。寸法が書かれていなければ本体の断面などから計算し、推定した頂点・穴には check に理由を書いてください。"
        }
        if let h = drawing.hints, !h.isEmpty {
            text += "\n\n【図面全体についての作業者の前提】\n\(h)"
        }
        if !part.userHint.isEmpty {
            text += "\n\n【作業者からの指示(最優先)】\n\(part.userHint)"
        }
        if let note = retryNote {
            text += "\n\n【読み直しの理由】\n\(note)"
        }
        // v4.0: 「指示した所だけ直す」読み直し。前回の回答を元に、指示された所だけを直させる(考える量が減って速い)
        if let prev = previous, !prev.isEmpty {
            text += "\n\n【前回の回答(これを元に直す)】\n作業者の指示した所だけを直し、ほかの頂点・穴・曲げ・面の寸法は前回の値をそのまま使ってください。指示と関係なく明らかな間違いに気づいたときだけ、それも直して uncertain に書いてください。\n" + prev
        }
        content.append(["type": "text", "text": text])
        let system = Prompts.flatSystem(tapTable: settings.tapDrills)
        let out: [String: Any]
        let budget = 12000
        do {
            out = try await client.callTool(system: system, content: content, toolName: "report_flat_pattern",
                                            toolDescription: "1部品の展開形状を報告する",
                                            inputSchemaJSON: Prompts.flatSchema, maxTokens: 32000,
                                            thinkingBudget: budget, onProgress: onProgress)
        } catch ClaudeError.truncated {
            out = try await client.callTool(system: system, content: content, toolName: "report_flat_pattern",
                                            toolDescription: "1部品の展開形状を報告する",
                                            inputSchemaJSON: Prompts.flatSchema, maxTokens: 64000,
                                            thinkingBudget: budget, onProgress: onProgress)
        } catch ClaudeError.refused {
            // 何度送っても回答を控えられた場合は、もう一方のモデルで1回だけ試す
            out = try await fallbackClient.callTool(system: system, content: content, toolName: "report_flat_pattern",
                                                    toolDescription: "1部品の展開形状を報告する",
                                                    inputSchemaJSON: Prompts.flatSchema, maxTokens: 32000,
                                                    thinkingBudget: budget, onProgress: onProgress)
        } catch ClaudeError.noToolResult(_) {
            out = try await fallbackClient.callTool(system: system, content: content, toolName: "report_flat_pattern",
                                                    toolDescription: "1部品の展開形状を報告する",
                                                    inputSchemaJSON: Prompts.flatSchema, maxTokens: 32000,
                                                    thinkingBudget: budget, onProgress: onProgress)
        }
        var f = Self.parseFlat(out)
        Self.normalizePhotos(&f, images: images)
        f.rawJSON = J.pretty(out)
        return f
    }

    static func parseFlat(_ o0: [String: Any]) -> FlatPattern {
        // v5.0.77: 穴の位置が「寸法と起点」(x_ref・y_ref)で書かれていれば、ここで座標に直す
        let o = resolveHoleRefs(o0)
        var f = FlatPattern()
        f.analysis = J.str(o["analysis"])
        switch J.str(o["developed_by"]) {
        case "faces": f.developedBy = .faces
        case "outer_dims": f.developedBy = .outerDims
        case "plate_walls": f.developedBy = .plateWalls
        default: f.developedBy = .flat
        }
        if let fo = J.obj(o["faces"]) {
            f.faces = parseFaces(fo)
            if f.developedBy != .faces, f.faces != nil, J.arr(o["outline"]).count < 3 { f.developedBy = .faces }
        }
        if f.developedBy == .faces && f.faces == nil { f.developedBy = .flat }
        if let po = J.obj(o["plate"]) { f.plate = parsePlate(po) }
        if f.developedBy == .plateWalls && f.plate == nil { f.developedBy = .flat }
        f.outline = J.arr(o["outline"]).compactMap { (v) -> OutlineVertex? in
            guard let x = J.num(v["x"]), let y = J.num(v["y"]) else { return nil }
            var ov = OutlineVertex(x: x, y: y)
            ov.cornerType = CornerType(rawValue: J.str(v["corner_type"])) ?? .none
            ov.cornerSize = J.num(v["corner_size"]) ?? 0
            ov.check = J.str(v["check"]).isEmpty ? nil : J.str(v["check"])
            if ov.cornerSize <= 0 { ov.cornerType = .none }
            if let a = J.obj(v["arc_to_next"]), let cx = J.num(a["cx"]), let cy = J.num(a["cy"]) {
                ov.arcToNext = ArcSpec(cx: cx, cy: cy, clockwise: (a["clockwise"] as? Bool) ?? false)
            }
            return ov
        }
        // 最後の頂点が最初と同じなら除く
        if f.outline.count > 2, let a = f.outline.first, let b = f.outline.last,
           abs(a.x - b.x) < 0.001, abs(a.y - b.y) < 0.001 { f.outline.removeLast() }

        f.holes = J.arr(o["holes"]).compactMap { (h) -> Hole? in
            // v4.2.5: 円弧長穴(arc_slot)は、アプリの中では「円弧で結ぶ長穴」にする
            if J.str(h["type"]) == "arc_slot" { return Self.parseArcSlot(h) }
            guard let t = HoleType(rawValue: J.str(h["type"])) else { return nil }
            var hole = Hole(type: t)
            hole.cx = J.num(h["cx"]) ?? 0; hole.cy = J.num(h["cy"]) ?? 0; hole.d = J.num(h["d"]) ?? 0
            hole.x1 = J.num(h["x1"]) ?? 0; hole.y1 = J.num(h["y1"]) ?? 0
            hole.x2 = J.num(h["x2"]) ?? 0; hole.y2 = J.num(h["y2"]) ?? 0
            hole.width = J.num(h["width"]) ?? 0
            hole.w = J.num(h["w"]) ?? 0; hole.h = J.num(h["h"]) ?? 0
            hole.angle = J.num(h["angle"]) ?? 0; hole.cornerR = J.num(h["corner_r"]) ?? 0
            hole.points = J.list(h["points"]).compactMap { (p) -> P2? in
                guard let a = p as? [Any], a.count >= 2, let x = J.num(a[0]), let y = J.num(a[1]) else { return nil }
                return P2(x: x, y: y)
            }
            hole.note = J.str(h["note"])
            hole.check = J.str(h["check"]).isEmpty ? nil : J.str(h["check"])
            parsePhoto(h, into: &hole)
            return hole
        }
        f.bends = J.arr(o["bends"]).compactMap { (b) -> Bend? in
            guard let pos = J.num(b["position"]) else { return nil }
            var bend = Bend()
            bend.axis = J.str(b["axis"]) == "y" ? .y : .x
            bend.position = pos
            bend.angleDeg = J.num(b["angle_deg"]) ?? 90
            bend.up = J.str(b["direction"]) != "down"
            bend.note = J.str(b["note"])
            bend.from = J.num(b["start"])
            bend.to = J.num(b["end"])
            // v4.0: 図面に手書きされた、この曲げの控除値(例: 45°×2で「−0.8」→ 0.4)
            if let d = J.num(b["deduction"]), d >= 0, d < 30 { bend.deduction = d }
            if let a = bend.from, let z = bend.to, a > z { bend.from = z; bend.to = a }
            return bend
        }
        f.keyDimensions = J.arr(o["key_dimensions"]).compactMap { (k) -> KeyDimension? in
            guard let v = J.num(k["value"]) else { return nil }
            return KeyDimension(label: J.str(k["label"]), value: v, axis: J.str(k["axis"]))
        }
        f.uncertain = J.strs(o["uncertain"])
        f.confidence = J.num(o["confidence"]) ?? 0
        return f
    }
}

extension DrawingReader {
    /// v3.3: 前板+側壁モデル
    static func parsePlate(_ o: [String: Any]) -> PlateModel? {
        var m = PlateModel()
        m.outline = J.arr(o["outline"]).compactMap { v -> P2? in
            guard let x = J.num(v["x"]), let y = J.num(v["y"]) else { return nil }
            return P2(x: x, y: y)
        }
        if m.outline.count > 2, let a = m.outline.first, let b = m.outline.last,
           abs(a.x - b.x) < 0.001, abs(a.y - b.y) < 0.001 { m.outline.removeLast() }
        let n = m.outline.count
        guard n >= 3 else { return nil }
        /// 辺の番号は1から(頂点N → 頂点N+1)
        func edgeIndex(_ a: Any?) -> Int? {
            guard let v = J.num(a) else { return nil }
            let i = Int(v.rounded()) - 1
            return i >= 0 && i < n ? i : nil
        }
        /// v5.0.70: 辺の番号を1つ・配列・"1,3"・"1と3" のどれで書かれても読む
        func edgeList(_ a: Any?) -> [Int] {
            if let list = a as? [Any] { return list.compactMap { edgeIndex($0) } }
            if let i = edgeIndex(a) { return [i] }
            let parts = J.str(a).split(whereSeparator: { !($0.isASCII && $0.isNumber) })
            return parts.compactMap { Int($0) }.compactMap { edgeIndex($0) }
        }
        for w in J.arr(o["walls"]) {
            guard let depth = J.num(w["depth"]), depth > 0 else { continue }
            let angle = J.num(w["angle_deg"]) ?? 90
            let up = J.str(w["direction"]) == "up"
            var edges: [Int] = []
            if J.str(w["edge"]).lowercased() == "all" || (w["all_edges"] as? Bool) == true {
                edges = Array(0..<n)
            } else {
                // v5.0.70: [1, 3] や "1,3" のように辺をまとめて書いた行も読む
                //  (5.0.69 では配列の行を読み捨てていたため、上下の耳(短い辺の側壁)が消えた)
                edges = edgeList(w["edge"])
            }
            // v5.0.46: 側壁の先端の返し(外寸)
            let lip = J.num(w["lip"]).flatMap { $0 > 0 ? $0 : nil }
            // v5.0.69: 返しの両端の逃げ・先端の角のR
            let lipInset = J.num(w["lip_inset"]).flatMap { $0 > 0 ? $0 : nil }
            let lipR = J.num(w["lip_corner_r"]).flatMap { $0 > 0 ? $0 : nil }
            for i in edges where !m.walls.contains(where: { $0.edge == i }) {
                m.walls.append(PlateWall(edge: i, depth: depth, angleDeg: angle, up: up, lip: lip,
                                         lipInset: lip == nil ? nil : lipInset, lipCornerR: lip == nil ? nil : lipR))
            }
        }
        for h in J.arr(o["holes"]) {
            guard let t = HoleType(rawValue: J.str(h["type"])) else { continue }
            var hole = Hole(type: t)
            hole.cx = J.num(h["cx"]) ?? 0; hole.cy = J.num(h["cy"]) ?? 0; hole.d = J.num(h["d"]) ?? 0
            hole.x1 = J.num(h["x1"]) ?? 0; hole.y1 = J.num(h["y1"]) ?? 0
            hole.x2 = J.num(h["x2"]) ?? 0; hole.y2 = J.num(h["y2"]) ?? 0
            hole.width = J.num(h["width"]) ?? 0
            hole.w = J.num(h["w"]) ?? 0; hole.h = J.num(h["h"]) ?? 0
            hole.angle = J.num(h["angle"]) ?? 0; hole.cornerR = J.num(h["corner_r"]) ?? 0
            hole.note = J.str(h["note"])
            hole.check = J.str(h["check"]).isEmpty ? nil : J.str(h["check"])
            parsePhoto(h, into: &hole)
            m.holes.append(hole)
        }
        for h in J.arr(o["wall_holes"]) {
            guard let along = J.num(h["along"]), let from = J.num(h["from_free"]) else { continue }
            // v5.0.69: 「両側の側壁」に同じ穴があるとき、edge に辺の番号の配列を書いてもよい
            let targets = edgeList(h["edge"])
            guard !targets.isEmpty else { continue }
            // v5.0.69: 側壁の開口(角穴)・長穴も読む。w = 辺に沿った長さ、h = 奥行の向きの長さ
            let type = J.str(h["type"]).lowercased()
            var hole: Hole
            if type == "rect" || type == "slot" {
                let w = J.num(h["w"]) ?? J.num(h["length"]) ?? 0
                let hh = J.num(h["h"]) ?? J.num(h["width"]) ?? 0
                guard w > 0, hh > 0 else { continue }
                hole = Hole(type: type == "rect" ? .rect : .slot)
                hole.w = w
                hole.h = hh
                hole.cornerR = type == "rect" ? (J.num(h["corner_r"]) ?? 0) : min(w, hh) / 2
            } else {
                guard let dia = J.num(h["dia"]) ?? J.num(h["d"]), dia > 0 else { continue }
                hole = Hole(type: .circle)
                hole.d = dia
            }
            hole.note = J.str(h["note"])
            hole.check = J.str(h["check"]).isEmpty ? nil : J.str(h["check"])
            parsePhoto(h, into: &hole)
            let onLip = J.str(h["on"]).lowercased() == "lip" || (h["on_lip"] as? Bool) == true
            for i in targets {
                var hc = hole
                hc.id = UUID()
                m.wallHoles.append(PlateWallHole(edge: i, along: along, fromFree: from, hole: hc, onLip: onLip ? true : nil))
            }
        }
        return m
    }

    /// v3.3: 本体(前板+側壁)から外した側壁を、別部品(帯板)として図面に足す/更新する。
    ///  部品キーは「親のキー-W1」「-W2」…。読み直すたびに作り直す
    static func syncStrips(in rec: inout DrawingRecord, parentID: UUID) {
        guard let parent = rec.parts.first(where: { $0.id == parentID }) else { return }
        let prefix = parent.partKey + "-W"
        let strips = parent.flat?.plate.map { PlateBuilder.strips($0) } ?? []
        // 前回の帯板で、今回は無くなったものを消す
        rec.parts.removeAll { p in
            guard p.partKey.hasPrefix(prefix), let k = Int(p.partKey.dropFirst(prefix.count)) else { return false }
            return k > strips.count
        }
        for (k, s) in strips.enumerated() {
            let key = prefix + "\(k + 1)"
            var f = FlatPattern()
            f.developedBy = .flat
            let note = "溶接で付ける側壁。突き当てか重ねかで、長さ・幅が板厚分変わります"
            f.outline = [OutlineVertex(x: 0, y: 0), OutlineVertex(x: s.length, y: 0),
                         OutlineVertex(x: s.length, y: s.depth, check: note), OutlineVertex(x: 0, y: s.depth)]
            f.holes = s.holes
            f.analysis = "\(parent.name)の辺\(s.edge + 1)の側壁(長さ\(Fmt.num(s.length))×奥行\(Fmt.num(s.depth)))。内角で隣の側壁と重なるため、本体から分けた帯板"
            f.confidence = 0.6
            if let i = rec.parts.firstIndex(where: { $0.partKey == key }) {
                rec.parts[i].flat = f
                rec.parts[i].readError = nil
                rec.parts[i].material = parent.material
                rec.parts[i].thickness = parent.thickness
                rec.parts[i].quantity = parent.quantity
            } else {
                var p = Part()
                p.partKey = key
                p.name = "内角の側壁\(k + 1)(\(parent.partKey)から分割・長さ\(Fmt.num(s.length)))"
                p.material = parent.material
                p.thickness = parent.thickness
                p.thicknessSource = parent.thicknessSource
                p.thicknessEvidence = "本体と同じ"
                p.process = .laser
                p.include = true
                p.quantity = parent.quantity
                p.mirrorPair = parent.mirrorPair
                p.addedBy = "ai"
                p.flat = f
                // 本体のすぐ後ろに並べる
                let last = rec.parts.lastIndex(where: { $0.id == parent.id || $0.partKey.hasPrefix(prefix) }) ?? (rec.parts.count - 1)
                rec.parts.insert(p, at: min(last + 1, rec.parts.count))
            }
        }
    }

    /// v4.2.5: 円弧長穴。AIの答え: cx, cy = 円弧の中心、r = 長穴の中心線の半径、width = 長穴の幅、
    ///  start_angle → end_angle(度。0°=右、反時計回りに進む)
    static func parseArcSlot(_ h: [String: Any]) -> Hole? {
        guard let cx = J.num(h["cx"]), let cy = J.num(h["cy"]), let r = J.num(h["r"]),
              let w = J.num(h["width"]), let a1 = J.num(h["start_angle"]), let a2 = J.num(h["end_angle"]),
              r > 0, w > 0 else { return nil }
        var hole = Hole(type: .slot)
        hole.cx = cx; hole.cy = cy
        let t1 = a1 * Double.pi / 180, t2 = a2 * Double.pi / 180
        hole.x1 = cx + r * cos(t1); hole.y1 = cy + r * sin(t1)
        hole.x2 = cx + r * cos(t2); hole.y2 = cy + r * sin(t2)
        hole.width = w
        hole.arcCCW = true
        hole.note = J.str(h["note"])
        hole.check = J.str(h["check"]).isEmpty ? nil : J.str(h["check"])
        parsePhoto(h, into: &hole)
        return hole
    }

    /// v2.9: 穴の「写真上の位置」(全体画像のピクセル)をいったんそのまま入れる。割合への変換は normalizePhotos
    static func parsePhoto(_ h: [String: Any], into hole: inout Hole) {
        guard let p = J.obj(h["photo"]), let no = J.num(p["no"]),
              let px = J.num(p["px"]), let py = J.num(p["py"]) else { return }
        hole.photoNo = Int(no)
        hole.photoX = px
        hole.photoY = py
    }

    /// v2.9: ピクセル → 写真の幅・高さに対する割合(0〜1)。おかしな値は捨てる
    static func normalizePhotos(_ f: inout FlatPattern, images: [PreparedImage]) {
        var sizes: [Int: CGSize] = [:]
        var crops: [Int: CGRect] = [:]
        for im in images {
            if let sz = im.fullSize { sizes[im.photoNo] = sz }
            if im.fullSize != nil, let c = im.crop { crops[im.photoNo] = c }
        }
        func fix(_ h: inout Hole) {
            defer {
                if h.photoX == nil || h.photoY == nil { h.photoNo = nil; h.photoX = nil; h.photoY = nil }
            }
            guard let no = h.photoNo, let x = h.photoX, let y = h.photoY,
                  let sz = sizes[no], sz.width > 0, sz.height > 0 else { h.photoX = nil; return }
            // すでに割合(0〜1)で返ってきた場合はそのまま
            var u = (x <= 1 && y <= 1) ? x : x / Double(sz.width)
            var v = (x <= 1 && y <= 1) ? y : y / Double(sz.height)
            if u < 0 || u > 1 || v < 0 || v > 1 { h.photoX = nil; return }
            // v4.2: 紙の部分を切り出して送った写真は、元の写真の割合に戻す
            if let c = crops[no] {
                u = Double(c.minX) + u * Double(c.width)
                v = Double(c.minY) + v * Double(c.height)
            }
            h.photoX = u
            h.photoY = v
        }
        for i in f.holes.indices { fix(&f.holes[i]) }
        if var fm = f.faces {
            for i in fm.features.indices where fm.features[i].kind == "hole" { fix(&fm.features[i].hole) }
            f.faces = fm
        }
        if var pm = f.plate {
            for i in pm.holes.indices { fix(&pm.holes[i]) }
            for i in pm.wallHoles.indices { fix(&pm.wallHoles[i].hole) }
            f.plate = pm
        }
    }

    static func parseFaces(_ o: [String: Any]) -> FaceModel? {
        var m = FaceModel()
        m.baseName = J.str(o["base_name"]).isEmpty ? "基準面" : J.str(o["base_name"])
        guard let w = J.num(o["width"]), let h = J.num(o["height"]), w > 0, h > 0 else { return nil }
        m.width = w
        m.height = h
        func corners(_ a: Any?) -> [FaceCorner] {
            J.arr(a).compactMap { c -> FaceCorner? in
                guard let size = J.num(c["size"]), size > 0,
                      let type = CornerType(rawValue: J.str(c["type"])), type != .none else { return nil }
                return FaceCorner(at: J.str(c["at"]), type: type, size: size)
            }
        }
        m.baseCorners = corners(o["base_corners"])
        m.flanges = J.arr(o["flanges"]).enumerated().compactMap { pair -> FaceFlange? in
            let x = pair.element
            guard let len = J.num(x["length"]), len > 0 else { return nil }
            let id = J.str(x["id"]).isEmpty ? "F\(pair.offset + 1)" : J.str(x["id"])
            var f = FaceFlange(id: id)
            f.name = J.str(x["name"])
            f.parent = J.str(x["parent"]).isEmpty ? "base" : J.str(x["parent"])
            f.edge = J.str(x["edge"]).isEmpty ? (f.parent == "base" ? "bottom" : "free") : J.str(x["edge"])
            f.length = len
            f.lengthInner = J.str(x["length_ref"]) == "inner"
            f.angleDeg = J.num(x["angle_deg"]) ?? 90
            f.up = J.str(x["direction"]) == "up"
            f.start = J.num(x["start"])
            f.end = J.num(x["end"])
            f.corners = corners(x["corners"])
            if let d = J.num(x["deduction"]), d >= 0, d < 30 { f.deduction = d }   // v4.0
            return f
        }
        var feats: [FaceFeature] = []
        for x in J.arr(o["holes"]) {
            guard let t = HoleType(rawValue: J.str(x["type"])) else { continue }
            var ft = FaceFeature()
            ft.face = J.str(x["face"]).isEmpty ? "base" : J.str(x["face"])
            ft.kind = "hole"
            var hole = Hole(type: t)
            hole.cx = J.num(x["a"]) ?? 0
            hole.cy = J.num(x["d"]) ?? 0
            hole.d = J.num(x["dia"]) ?? 0
            hole.x1 = J.num(x["a"]) ?? 0
            hole.y1 = J.num(x["d"]) ?? 0
            hole.x2 = J.num(x["a2"]) ?? 0
            hole.y2 = J.num(x["d2"]) ?? 0
            hole.width = J.num(x["width"]) ?? 0
            hole.w = J.num(x["w"]) ?? 0
            hole.h = J.num(x["h"]) ?? 0
            hole.cornerR = J.num(x["corner_r"]) ?? 0
            hole.note = J.str(x["note"])
            hole.check = J.str(x["check"]).isEmpty ? nil : J.str(x["check"])
            parsePhoto(x, into: &hole)
            ft.hole = hole
            feats.append(ft)
        }
        for x in J.arr(o["notches"]) {
            guard let width = J.num(x["width"]), width > 0 else { continue }
            var ft = FaceFeature()
            ft.face = J.str(x["face"]).isEmpty ? "base" : J.str(x["face"])
            ft.kind = "notch"
            ft.edge = J.str(x["edge"]).isEmpty ? "free" : J.str(x["edge"])
            ft.center = J.num(x["center"]) ?? 0
            ft.width = width
            ft.depth = J.num(x["depth"]) ?? 0
            ft.roundEnd = (x["round_end"] as? Bool) ?? true
            ft.mouthR = J.num(x["mouth_r"]) ?? 0
            feats.append(ft)
        }
        m.features = feats
        return m
    }
}

// MARK: - v3.7 組立品の作り方(面とつなぎ方)
//
// 段階AでAIに「立体の面」と「面どうしを曲げでつなぐか溶接でつなぐか」を答えさせ、
// 部品一覧と食い違っていないかをアプリが確かめる。手書きの作り方スケッチが無い図面でも、
// 同じ板厚の面を一列に溶接で並べる(前板・底・後板を3枚の平板にする)ような分け方を見つける。

struct AssemblyFace {
    var id: String
    var name: String
    var width: Double?
    var height: Double?
    var seenIn: String
    var part: String
}

struct AssemblyJoin {
    var a: String
    var b: String
    var bend: Bool
    var edgeLength: Double?
    var reason: String
}

extension DrawingReader {
    static func parseAssembly(_ o: [String: Any]) -> (faces: [AssemblyFace], joins: [AssemblyJoin], endPlates: String) {
        guard let a = J.obj(o["assembly"]) else { return ([], [], "") }
        let faces = J.arr(a["faces"]).compactMap { f -> AssemblyFace? in
            let id = J.str(f["id"])
            guard !id.isEmpty else { return nil }
            return AssemblyFace(id: id, name: J.str(f["name"]).isEmpty ? id : J.str(f["name"]),
                                width: J.num(f["width"]), height: J.num(f["height"]),
                                seenIn: J.str(f["seen_in"]), part: J.str(f["part"]))
        }
        let joins = J.arr(a["joins"]).compactMap { j -> AssemblyJoin? in
            let x = J.str(j["a"]), y = J.str(j["b"])
            guard !x.isEmpty, !y.isEmpty, x != y else { return nil }
            return AssemblyJoin(a: x, b: y, bend: J.str(j["method"]).lowercased() == "bend",
                                edgeLength: J.num(j["edge_length"]), reason: J.str(j["reason"]))
        }
        return (faces, joins, J.str(a["end_plates"]))
    }

    /// 面のつなぎ方と部品一覧の食い違い(無ければ空)
    static func assemblyProblems(_ o: [String: Any], parts: [Part]) -> [String] {
        let (faces, joins, _) = parseAssembly(o)
        guard !faces.isEmpty else { return [] }
        var probs: [String] = []
        var partByKey: [String: Part] = [:]
        for p in parts where partByKey[p.partKey] == nil { partByKey[p.partKey] = p }
        var byID: [String: AssemblyFace] = [:]
        for f in faces { byID[f.id] = f }

        // 1) 面を作る部品が一覧に無い
        for f in faces where partByKey[f.part] == nil {
            probs.append("面「\(f.name)」を作る部品「\(f.part)」が部品一覧にありません")
        }
        // 2) 曲げでつなぐ2面が別の部品になっている
        for j in joins {
            guard let fa = byID[j.a], let fb = byID[j.b] else { continue }
            if j.bend && fa.part != fb.part {
                probs.append("「\(fa.name)」と「\(fb.name)」は曲げでつなぐのに、別の部品(\(fa.part)・\(fb.part))になっています")
            }
        }
        // 3) 同じ材質・板厚の面が一列に並び、両側とも溶接(曲げで1枚にできる可能性が高い)
        //   例: 底が前板・後板の両方と溶接で、前板と後板も別の部品(3枚の平板に分けている)
        func sameStock(_ x: String, _ y: String) -> Bool {
            guard let p = partByKey[x], let q = partByKey[y],
                  p.process == .laser, q.process == .laser,
                  let t1 = p.thickness, let t2 = q.thickness else { return false }
            return abs(t1 - t2) < 0.01 && materialGroup(p.material) == materialGroup(q.material)
        }
        func joined(_ x: String, _ y: String) -> Bool {
            joins.contains { ($0.a == x && $0.b == y) || ($0.a == y && $0.b == x) }
        }
        for f in faces {
            let mine = joins.filter { $0.a == f.id || $0.b == f.id }
            if mine.contains(where: { $0.bend }) { continue }
            let others: [AssemblyFace] = mine.filter { !$0.bend }
                .compactMap { j in byID[j.a == f.id ? j.b : j.a] }
                .filter { $0.part != f.part && sameStock($0.part, f.part) }
            var pair: (AssemblyFace, AssemblyFace)? = nil
            for i in others.indices {
                for k in others.indices where k > i {
                    let g = others[i], h = others[k]
                    if pair == nil && g.part != h.part && !joined(g.id, h.id) { pair = (g, h) }
                }
            }
            if let p = pair {
                probs.append("「\(f.name)」は「\(p.0.name)」と「\(p.1.name)」の間にあり、同じ材質・板厚なのにどちらとも溶接の別板になっています。一列に並ぶ同じ板厚の面は、曲げで1枚(U字・コの字)にするのが基本です")
            }
        }
        return probs
    }

    /// 面とつなぎ方を、部品ごとの説明(段階Bへの指示)と画面の説明に書き込む
    static func applyAssembly(_ o: [String: Any], to rec: inout DrawingRecord) {
        let (faces, joins, endPlates) = parseAssembly(o)
        guard !faces.isEmpty else { return }
        var byID: [String: AssemblyFace] = [:]
        for f in faces { byID[f.id] = f }
        func name(_ id: String) -> String { byID[id]?.name ?? id }
        func size(_ f: AssemblyFace) -> String {
            guard let w = f.width, let h = f.height else { return "" }
            return " \(Fmt.num(w))×\(Fmt.num(h))"
        }
        for i in rec.parts.indices {
            let key = rec.parts[i].partKey
            let mine = faces.filter { $0.part == key }
            guard !mine.isEmpty else { continue }
            let ids = Set(mine.map { $0.id })
            let bends = joins.filter { $0.bend && ids.contains($0.a) && ids.contains($0.b) }
            let welds = joins.filter { !$0.bend && ids.contains($0.a) != ids.contains($0.b) }
            var s = "この部品の面: " + mine.map { $0.name + size($0) + ($0.seenIn.isEmpty ? "" : "(\($0.seenIn))") }.joined(separator: " / ")
            if !bends.isEmpty {
                s += "。曲げでつなぐ面: " + bends.map { "\(name($0.a))–\(name($0.b))" }.joined(separator: "、")
                s += "(この部品は1枚の板。面ごとに別の板にしない)"
                if rec.parts[i].bendsCount < bends.count { rec.parts[i].bendsCount = bends.count }
            }
            if !welds.isEmpty {
                let others = welds.map { ids.contains($0.a) ? name($0.b) : name($0.a) }
                s += "。溶接で付く相手: " + Array(Set(others)).sorted().joined(separator: "、")
            }
            if mine.count == 1, !welds.isEmpty, endPlates == "outside" || endPlates == "inside" {
                s += endPlates == "outside" ? "。端板は外側に当てる" : "。端板は内側にはめる"
            }
            let v = rec.parts[i].viewsDescription
            rec.parts[i].viewsDescription = v.isEmpty ? s : v + "。" + s
        }
        // 「部品を確かめる」画面に出す要約
        let b = joins.filter { $0.bend }.map { "\(name($0.a))–\(name($0.b))" }
        let w = joins.filter { !$0.bend }.map { "\(name($0.a))–\(name($0.b))" + ($0.reason.isEmpty ? "" : "(\($0.reason))") }
        var summary = "【作り方】"
        summary += b.isEmpty ? "曲げでつなぐ面なし" : "曲げ: " + b.joined(separator: "、")
        if !w.isEmpty { summary += " / 溶接: " + w.joined(separator: "、") }
        if endPlates == "outside" { summary += " / 端板は外側に当てる" }
        if endPlates == "inside" { summary += " / 端板は内側にはめる" }
        rec.analysis = rec.analysis.isEmpty ? summary : rec.analysis + "\n" + summary
    }
}

/// 型がぶれても読めるJSONヘルパー(数値が文字列で来ても可)
enum J {
    static func pretty(_ o: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(o),
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: d, encoding: .utf8) else { return "\(o)" }
        return s
    }
    static func str(_ a: Any?) -> String {
        if let s = a as? String { return s }
        if let n = a as? NSNumber { return n.stringValue }
        return ""
    }
    /// v2.8: AIが配列・オブジェクトを「JSONの文字列」で返すことがあるので、文字列なら中身を解析して使う
    ///  (v2.7までは部品一覧が文字列で返ると0件扱いになり「板の部品が見つかりませんでした」になっていた)
    static func decoded(_ a: Any?) -> Any? {
        guard let s = a as? String else { return a }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let f = t.first, f == "[" || f == "{", let d = t.data(using: .utf8),
              let v = try? JSONSerialization.jsonObject(with: d) else { return a }
        return v
    }
    static func strs(_ a: Any?) -> [String] { (decoded(a) as? [Any] ?? []).map { str($0) }.filter { !$0.isEmpty } }
    static func arr(_ a: Any?) -> [[String: Any]] {
        let v = decoded(a)
        if let x = v as? [[String: Any]] { return x }
        if let x = v as? [Any] { return x.compactMap { decoded($0) as? [String: Any] } }
        if let x = v as? [String: Any] { return [x] }      // 1件だけオブジェクトで返った場合
        return []
    }
    static func obj(_ a: Any?) -> [String: Any]? { decoded(a) as? [String: Any] }
    static func list(_ a: Any?) -> [Any] { decoded(a) as? [Any] ?? [] }
    static func num(_ a: Any?) -> Double? {
        if let n = a as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = a as? String {
            let cleaned = s.replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " tTφΦmMR"))
            return Double(cleaned)
        }
        return nil
    }
}

/// v3.2: 見比べ画面で、作業者がタップした所に描かれている部品を写真の中から探し、
///  外形の角の位置(ピクセル)を答えてもらって、写真の縮尺・傾きを合わせる
enum PartLocator {
    struct Corner { let label: String; let mm: P2 }

    /// 外形の角(重なりを除いて最大10点)
    static func corners(_ built: BuiltPart) -> [Corner] {
        var pts: [P2] = []
        func add(_ p: P2) { if !pts.contains(where: { Geometry.dist($0, p) < 1 }) { pts.append(p) } }
        for sg in built.outline {
            switch sg {
            case .line(let a, let b): add(a); add(b)
            case .arc(let c, let r, let s0, let e0):
                for a in [s0, e0] {
                    let t = a * .pi / 180
                    add(P2(x: c.x + r * cos(t), y: c.y + r * sin(t)))
                }
            case .circle: break
            }
        }
        if pts.count > 10 {
            let step = Double(pts.count) / 10
            pts = (0..<10).map { pts[Int(Double($0) * step)] }
        }
        return pts.enumerated().map { Corner(label: "P\($0.offset + 1)", mm: $0.element) }
    }

    static let schema = """
    {"type": "object", "properties": {
      "found": {"type": "boolean"},
      "points": {"type": "array", "items": {"type": "object", "properties": {
        "label": {"type": "string"}, "px": {"type": "number"}, "py": {"type": "number"}}, "required": ["label", "px", "py"]}},
      "note": {"type": "string"}},
     "required": ["found", "points"]}
    """

    static func locate(apiKey: String, model: String, image: UIImage, photoNo: Int, tap: CGPoint,
                       partName: String, built: BuiltPart, drawingID: UUID? = nil) async throws -> PhotoAlignment? {
        try await CostLedger.$drawingID.withValue(drawingID ?? CostLedger.shared.openDrawing) {
            try await locateBody(apiKey: apiKey, model: model, image: image, photoNo: photoNo, tap: tap,
                                 partName: partName, built: built)
        }
    }

    private static func locateBody(apiKey: String, model: String, image: UIImage, photoNo: Int, tap: CGPoint,
                                   partName: String, built: BuiltPart) async throws -> PhotoAlignment? {
        let cs = corners(built)
        guard cs.count >= 2 else { return nil }
        // タップした所に赤い丸と十字を描き込んでから送る
        let W = image.size.width, H = image.size.height
        let marked = UIGraphicsImageRenderer(size: image.size, format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; return f
        }()).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: image.size))
            let r = max(W, H) * 0.025
            let c = ctx.cgContext
            c.setStrokeColor(UIColor.red.cgColor)
            c.setLineWidth(max(2, max(W, H) * 0.004))
            c.strokeEllipse(in: CGRect(x: tap.x - r, y: tap.y - r, width: r * 2, height: r * 2))
            c.move(to: CGPoint(x: tap.x - r * 1.6, y: tap.y)); c.addLine(to: CGPoint(x: tap.x + r * 1.6, y: tap.y))
            c.move(to: CGPoint(x: tap.x, y: tap.y - r * 1.6)); c.addLine(to: CGPoint(x: tap.x, y: tap.y + r * 1.6))
            c.strokePath()
        }
        let sent = ImagePreprocessor.resized(marked, maxEdge: ImagePreprocessor.maxEdge)
        let sw = sent.size.width * sent.scale, sh = sent.size.height * sent.scale
        let ratio = Double(sw / W)
        guard let jpeg = ImagePreprocessor.jpeg(sent, quality: 0.85) else { return nil }

        let list = cs.map { "\($0.label) (\(Fmt.num($0.mm.x)), \(Fmt.num($0.mm.y)))" }.joined(separator: "\n")
        var content = ClaudeClient.imageBlocks([PreparedImage(label: "図面の写真(幅\(Int(sw))×高さ\(Int(sh))ピクセル)。赤い丸と十字は作業者がタップした所", jpeg: jpeg)], cacheLast: false)
        content.append(["type": "text", "text": """
        赤い丸の近くに描かれている部品「\(partName)」の外形を写真の中で探してください。
        この部品の外形(mm、原点は形の左下、Xは右、Yは上)の大きさは 横\(Fmt.num(built.width))×縦\(Fmt.num(built.height))で、角は次のとおりです:
        \(list)
        写真の中で、それぞれの角が描かれている位置を、上の画像のピクセル座標(左上が0,0、右・下が正)で答えてください。
        ・図面のビューに描かれている形のうち、この外形と同じ形の線を探す(縮尺は図面の尺度のまま、向きは図面どおり)
        ・見つかった角だけでよい。できるだけ離れた角を3点以上、数ピクセルの精度で
        ・見つからなければ found=false
        """])
        let system = "あなたは板金図面の読み取り担当です。図面の写真の中で、指定された部品の外形の角の位置を正確に答えます。"
        let client = ClaudeClient(apiKey: apiKey, model: model)
        let out = try await client.callTool(system: system, content: content, toolName: "report_corners",
                                            toolDescription: "部品の角の写真上の位置を報告する",
                                            inputSchemaJSON: schema, maxTokens: 8000, thinkingBudget: 3000)
        guard (out["found"] as? Bool) != false else { return nil }
        var z: [(Double, Double)] = []
        var w: [(Double, Double)] = []
        for p in J.arr(out["points"]) {
            guard let c = cs.first(where: { $0.label == J.str(p["label"]) }),
                  let px = J.num(p["px"]), let py = J.num(p["py"]) else { continue }
            z.append((c.mm.x, -c.mm.y))
            w.append((px / ratio, py / ratio))
        }
        guard let r = PhotoAlignment.solve(z, w) else { return nil }
        return PhotoAlignment(image: image, photoNo: photoNo, ar: r.0, ai: r.1, br: r.2, bi: r.3, manual: true)
    }
}


// MARK: - v4.0 読み取りの時間短縮

/// 1つ目の送信が始まる(=画像と指示文がAIに覚えられる)まで、残りの送信を待たせる門。
///  20秒たったら自動で開く(1つ目が遅いときに全体が待たされないように)
final class CacheGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(timeoutSeconds: Double) {
        let ns = UInt64(max(1, timeoutSeconds) * 1_000_000_000)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            self?.open()
        }
    }

    func open() {
        lock.lock()
        if opened { lock.unlock(); return }
        opened = true
        let ws = waiters
        waiters = []
        lock.unlock()
        for w in ws { w.resume() }
    }

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if opened {
                lock.unlock()
                c.resume()
                return
            }
            waiters.append(c)
            lock.unlock()
        }
    }
}

/// 「部品を確かめる」画面で作業者が確かめている間に、部品の展開を裏で先に読んでおく。
///  「この部品で展開を読む」を押したとき、変えなかった部品はその結果をそのまま使う(読み方は同じなので精度は変わらない)。
///  部品の名前・材質・板厚・指示などを変えた部品は使わずに読み直す
@MainActor
final class Prefetcher {
    static let shared = Prefetcher()
    /// 図面の id → (部品の中身の目印 → 先読みの処理)
    private var tasks: [UUID: [String: Task<FlatPattern?, Never>]] = [:]

    /// 先読みに使う部品の中身の目印。ここが変わった部品は先読みの結果を使わない
    static func signature(_ p: Part, _ d: DrawingRecord) -> String {
        [p.partKey, p.name, p.material, p.thickness.map(Fmt.num) ?? "-", p.process.rawValue,
         String(p.bendsCount), p.viewsDescription, p.userHint, p.addedBy ?? "-", d.hints ?? ""]
            .joined(separator: "|")
    }

    func start(record: DrawingRecord, images: [UIImage], reader: DrawingReader) {
        cancel(drawingID: record.id)
        let targets = record.parts.filter { $0.process == .laser && $0.include && $0.shapeKind == nil && $0.flat == nil && $0.importedDXF == nil }
        guard !targets.isEmpty, !images.isEmpty else { return }
        let prepared = ImagePreprocessor.prepare(images, grid: reader.settings.tileMode.grid)
        guard !prepared.isEmpty else { return }
        let gate = CacheGate(timeoutSeconds: 20)
        var map: [String: Task<FlatPattern?, Never>] = [:]
        for (i, p) in targets.enumerated() {
            let sig = Self.signature(p, record)
            map[sig] = Task.detached(priority: .utility) {
                if i > 0 { await gate.wait() }
                let f = try? await reader.readOne(part: p, drawing: record, prepared: prepared) { _ in
                    if i == 0 { gate.open() }
                }
                if i == 0 { gate.open() }
                return f
            }
        }
        tasks[record.id] = map
    }

    /// 部品ごとの先読み(部品の中身が変わっていないものだけ)。取り出したものは一覧から消す
    func take(record: DrawingRecord) -> [UUID: Task<FlatPattern?, Never>] {
        guard var map = tasks[record.id] else { return [:] }
        var out: [UUID: Task<FlatPattern?, Never>] = [:]
        for p in record.parts where p.process == .laser && p.shapeKind == nil && p.flat == nil && p.importedDXF == nil {
            if let t = map.removeValue(forKey: Self.signature(p, record)) { out[p.id] = t }
        }
        for t in map.values { t.cancel() }   // 使わなかった先読み(部品を変えた・消した)は止める
        tasks[record.id] = nil
        return out
    }

    func cancel(drawingID: UUID) {
        tasks[drawingID]?.values.forEach { $0.cancel() }
        tasks[drawingID] = nil
    }
}

/// 「指示して読み直す」を裏で行う(読み直し中も、ほかの部品の確認・見比べができる)
@MainActor
@Observable
final class BackgroundReads {
    static let shared = BackgroundReads()
    /// 読み直し中の部品の id → 進み具合の文字
    var running: [UUID: String] = [:]
    /// 失敗した部品の id → 理由
    var errors: [UUID: String] = [:]

    func reread(store: AppStore, drawingID: UUID, partID: UUID, onlyFix: Bool) {
        guard running[partID] == nil,
              let d = store.drawings.first(where: { $0.id == drawingID }),
              let part = d.parts.first(where: { $0.id == partID }) else { return }
        let imgs = d.imageFiles.compactMap { store.loadImage($0) }
        guard !imgs.isEmpty else { errors[partID] = "元の写真がありません"; return }
        let previous: String? = onlyFix ? part.flat?.rawJSON : nil
        running[partID] = "読み直し中…"
        errors[partID] = nil
        Task { @MainActor in
            let keep = KeepAwake()
            keep.begin()
            defer { keep.end() }
            do {
                // v5.0.0: 自分のキー、または無料体験の受付
                let reader = DrawingReader(apiKey: try await AIAccess.claudeKey(store), settings: store.settings)
                let f = try await reader.reread(part: part, drawing: d, images: imgs, previous: previous) { text in
                    if self.running[partID] != nil { self.running[partID] = text }
                }
                if let di = store.drawings.firstIndex(where: { $0.id == drawingID }),
                   let pi = store.drawings[di].parts.firstIndex(where: { $0.id == partID }) {
                    store.drawings[di].parts[pi].flat = f
                    store.drawings[di].parts[pi].readError = nil
                    DrawingReader.syncStrips(in: &store.drawings[di], parentID: partID)
                    store.save()
                }
                DoneChime.shared.done(success: true, title: d.title)
            } catch {
                errors[partID] = error.localizedDescription
                DoneChime.shared.done(success: false)
            }
            running[partID] = nil
        }
    }
}

// MARK: - v4.2 Claude(チャット)の答えを貼り付けて図面を作る(APIを使わないので費用がかからない)

struct PasteError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension DrawingReader {
    /// 「sheetmaster-1」形式の答え(説明文やコードブロックの印が混ざっていてもよい)から図面の記録を作る。
    ///  部品ごとの形は、AIで読んだときと同じ parseFlat・検算(simpleCheck)・控除の計算を通る
    static func importPasted(_ text: String) throws -> DrawingRecord {
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let data = String(text[s...e]).data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PasteError(message: "データを読み込めませんでした。Claudeの答えの最初の { から最後の } までを、全部コピーして貼り付けてください")
        }
        let partsJSON = J.arr(o["parts"])
        guard !partsJSON.isEmpty else {
            throw PasteError(message: "部品(parts)が入っていません。図面を読ませたときの指示文(sheetmaster-1)を使ってください")
        }
        var rec = DrawingRecord()
        rec.drawingNumber = J.str(o["drawing_number"])
        if let sc = Self.parseScale(J.str(o["drawing_scale"])) { rec.drawingScale = sc }
        rec.title = J.str(o["title"])
        let company = J.str(o["company"])
        rec.company = company.isEmpty ? nil : company
        rec.productNumber = J.str(o["product_number"])
        rec.notes = J.strs(o["notes"]) + J.strs(o["unused_dimensions"]).map { "使わなかった寸法: " + $0 }
        rec.questions = J.strs(o["questions"])
        var anyBend = false
        for (i, p) in partsJSON.enumerated() {
            var f = parseFlat(p)
            let bent = f.developedBy != .flat || !f.bends.isEmpty || (J.num(p["bends_count"]) ?? 0) > 0
            let kind: ReadKind = bent ? .bent : .flat
            if bent { anyBend = true }
            var part = simplePart(p, kind: kind)
            part.partKey = "P\(i + 1)"
            if part.name.isEmpty { part.name = "部品\(i + 1)" }
            let problems = simpleCheck(p, f, kind: kind)
            if !problems.isEmpty { f.uncertain = problems.map { "検算が合いません: " + $0 } + f.uncertain }
            f.rawJSON = J.pretty(p)
            // v5.0.101: 角の数・寸法の無い斜めの線
            let corners = CornerCheck.issues(f).map { "角の点検: " + $0.text }
            if !corners.isEmpty { f.uncertain = corners + f.uncertain }
            part.flat = f
            part.viewHint = Self.parseViewHint(p)  // v5.0.76
            rec.parts.append(part)
        }
        rec.readKind = rec.parts.count > 1 ? ReadKind.assembly.rawValue
            : (anyBend ? ReadKind.bent.rawValue : ReadKind.flat.rawValue)
        rec.analysis = "Claudeの答えを貼り付けて作成"
        rec.appVersion = AppInfo.version
        return rec
    }
}

// MARK: - v4.4.0 数字だけ速く読む(初期の版と同じ考え方)
//  初期(11月22〜23日)の版は、AIに「長方形の板の幅・高さ・C・丸穴」だけを聞き、写真1枚・考えない・上限4096で、
//  30秒〜1分・数円で正確だった。その後、AIに展開の形まで描かせるようにして、遅く高く不正確になった。
//  ここでは AI に面ごとの外寸・幅・穴の位置などの数字だけを答えさせ、展開の形(外寸並べ・曲げ線)はアプリが組み立てる。
//  控除は今までどおり Geometry(外寸並べ)が控除表で引く。

extension DrawingReader {
    func readQuick(kind: ReadKind,
                   images: [UIImage],
                   into base: DrawingRecord,
                   hints: String,
                   progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        try await CostLedger.$drawingID.withValue(base.id) {
            try await readQuickBody(kind: kind, images: images, into: base, hints: hints, progress: progress)
        }
    }

    private func readQuickBody(kind: ReadKind,
                               images: [UIImage],
                               into base: DrawingRecord,
                               hints: String,
                               progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        await progress("写真を準備中…")
        // 全体の画像だけ(拡大の切り分けをしない)
        let prepared = ImagePreprocessor.prepareSimple(images, grid: 1)
        guard !prepared.isEmpty else { throw ClaudeError.noToolResult("画像を読み込めませんでした") }
        var rec = base
        rec.readKind = kind.rawValue
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        rec.hints = h.isEmpty ? nil : h

        await progress("\(kind.label)として数字を読み取り中…")
        let counter = ReceiveCounter()
        let onProgress: (Int) -> Void = { n in
            if let total = counter.add(n) {
                Task { @MainActor in progress("\(kind.label)として数字を読み取り中…(受信 \(total)字)") }
            }
        }
        var content = ClaudeClient.imageBlocks(prepared, cacheLast: false)
        var text = "この図面の板(\(kind.label)・1部品)の数字を読んでください。"
        if !h.isEmpty { text += "\n\n【作業者からの前提(最優先)】\n" + h }
        content.append(["type": "text", "text": text])
        let system = Prompts.quickSystem(kind: kind, tapTable: settings.tapDrills)
        let quickClient = ClaudeClient(apiKey: client.apiKey, model: "claude-sonnet-5-5")
        let out: [String: Any]
        do {
            out = try await quickClient.callPlainJSON(system: system, content: content, maxTokens: 4096, onProgress: onProgress)
        } catch ClaudeError.refused {
            // 安全チェックの誤判定。もう一方のAIで1回だけ
            let other = ClaudeClient(apiKey: client.apiKey, model: "claude-opus-5-5")
            out = try await other.callPlainJSON(system: system, content: content, maxTokens: 4096, onProgress: onProgress)
        }

        var part = Self.simplePart(out, kind: kind)
        var f = Self.quickFlat(out, kind: kind)
        part.bendsCount = f.bends.count
        let problems = Self.simpleCheck(out, f, kind: kind)
        if !problems.isEmpty {
            f.uncertain = problems.map { "検算が合いません: " + $0 } + f.uncertain
        }
        if let shape = Self.shapeProblem(f, part: part, settings: settings) {
            f.uncertain = ["形を作れませんでした: " + shape] + f.uncertain
        }
        f.rawJSON = J.pretty(out)
        part.flat = f
        part.viewHint = Self.parseViewHint(out)  // v5.0.76

        let num = J.str(out["drawing_number"]); if !num.isEmpty { rec.drawingNumber = num }
        if let sc = Self.parseScale(J.str(out["drawing_scale"])) { rec.drawingScale = sc }
        let title = J.str(out["title"]); if !title.isEmpty { rec.title = title }
        let company = J.str(out["company"]); if !company.isEmpty { rec.company = company }
        let prod = J.str(out["product_number"]); if !prod.isEmpty { rec.productNumber = prod }
        rec.notes = J.strs(out["notes"])
        rec.questions = J.strs(out["questions"])
        rec.analysis = f.analysis
        rec.rawInventory = nil
        rec.kindSuggestion = nil
        rec.kindSuggestionNote = nil
        if part.name.isEmpty { part.name = rec.title.isEmpty ? "板" : rec.title }

        let kept = rec.parts.filter { $0.shapeKind != nil || $0.importedDXF != nil }
        rec.parts = [part] + kept
        rec.reviewPending = nil
        rec.appVersion = AppInfo.version
        return rec
    }

    /// 面ごとの外寸・幅・ずれから、外寸並べの展開(外形・曲げ線・穴)を組み立てる
    static func quickFlat(_ o: [String: Any], kind: ReadKind) -> FlatPattern {
        var f = FlatPattern()
        f.analysis = "数字だけを読み、形はアプリで組み立て(v4.4)"
        struct Face { var name: String; var len: Double; var w: Double; var x: Double; var check: String }
        var faces: [Face] = J.arr(o["faces"]).compactMap { (d) -> Face? in
            guard let len = J.num(d["length"]), let w = J.num(d["width"]), len > 0, w > 0 else { return nil }
            return Face(name: J.str(d["name"]), len: len, w: w, x: J.num(d["x"]) ?? 0, check: J.str(d["check"]))
        }
        if kind == .flat, faces.count > 1 { faces = [faces[0]] }
        guard !faces.isEmpty else {
            f.uncertain = ["面の寸法(faces)を読み取れませんでした。「確認・変更」で入れるか、チャットで読ませてください"]
            return f
        }
        let minX = faces.map { $0.x }.min() ?? 0
        for i in faces.indices { faces[i].x -= minX }
        var ys: [Double] = [0]
        for fc in faces { ys.append((ys.last ?? 0) + fc.len) }

        // 外形(反時計回り): 下の辺 → 右側を上へ → 上の辺 → 左側を下へ。曲げ線の両端には必ず頂点を置く
        var pts: [P2] = []
        pts.append(P2(x: faces[0].x, y: 0))
        pts.append(P2(x: faces[0].x + faces[0].w, y: 0))
        for i in faces.indices {
            let xr = faces[i].x + faces[i].w
            pts.append(P2(x: xr, y: ys[i]))
            pts.append(P2(x: xr, y: ys[i + 1]))
        }
        let last = faces.count - 1
        pts.append(P2(x: faces[last].x, y: ys[last + 1]))
        for i in stride(from: last, through: 0, by: -1) {
            pts.append(P2(x: faces[i].x, y: ys[i + 1]))
            pts.append(P2(x: faces[i].x, y: ys[i]))
        }
        var clean: [P2] = []
        for p in pts {
            if let q = clean.last, abs(q.x - p.x) < 1e-6, abs(q.y - p.y) < 1e-6 { continue }
            clean.append(p)
        }
        while clean.count > 1, let a = clean.first, let b = clean.last, abs(a.x - b.x) < 1e-6, abs(a.y - b.y) < 1e-6 {
            clean.removeLast()
        }
        var verts = clean.map { OutlineVertex(x: $0.x, y: $0.y) }

        // 角のC・R
        for c in J.arr(o["corners"]) {
            let fi = Int(J.num(c["face"]) ?? 0)
            guard faces.indices.contains(fi), let size = J.num(c["size"]), size > 0 else { continue }
            let at = J.str(c["at"])
            let x = at.hasSuffix("right") ? faces[fi].x + faces[fi].w : faces[fi].x
            let y = at.hasPrefix("top") ? ys[fi + 1] : ys[fi]
            if let k = verts.firstIndex(where: { abs($0.x - x) < 0.01 && abs($0.y - y) < 0.01 }) {
                verts[k].cornerType = J.str(c["type"]) == "radius" ? .radius : .chamfer
                verts[k].cornerSize = size
            }
        }
        // v4.4.8: 推定した面は、その面の上の端の頂点をオレンジ(要確認)にする
        for (i, fc) in faces.enumerated() where !fc.check.isEmpty {
            for k in verts.indices where verts[k].check == nil
                && abs(verts[k].y - ys[i + 1]) < 0.01
                && (abs(verts[k].x - fc.x) < 0.01 || abs(verts[k].x - (fc.x + fc.w)) < 0.01) {
                verts[k].check = (fc.name.isEmpty ? "" : fc.name + ": ") + fc.check
            }
        }
        f.outline = verts

        // 曲げ線(外寸の積み上げの位置。控除はアプリが引く)
        let angles = J.list(o["bend_angles"]).compactMap { J.num($0) }
        if faces.count > 1 {
            for i in 0..<(faces.count - 1) {
                var b = Bend()
                b.axis = .y
                b.position = ys[i + 1]
                b.angleDeg = (i < angles.count && angles[i] > 0) ? angles[i] : 90
                let lo = max(faces[i].x, faces[i + 1].x)
                let hi = min(faces[i].x + faces[i].w, faces[i + 1].x + faces[i + 1].w)
                if hi - lo > 0.01 { b.from = lo; b.to = hi }
                f.bends.append(b)
            }
            f.developedBy = .outerDims
        } else {
            f.developedBy = .flat
        }

        // 穴(面の中の座標 → 展開の座標)
        for hd in J.arr(o["holes"]) {
            let fi = Int(J.num(hd["face"]) ?? 0)
            guard faces.indices.contains(fi) else { continue }
            let x = (J.num(hd["x"]) ?? 0) + faces[fi].x
            let y = (J.num(hd["y"]) ?? 0) + ys[fi]
            var hole: Hole
            switch J.str(hd["type"]) {
            case "slot":
                let len = J.num(hd["length"]) ?? 0
                guard let w = J.num(hd["width"]), w > 0 else { continue }
                let half = max(0, (len - w) / 2)
                hole = Hole(type: .slot)
                hole.width = w
                if (J.num(hd["angle"]) ?? 0) >= 45 {
                    hole.x1 = x; hole.x2 = x; hole.y1 = y - half; hole.y2 = y + half
                } else {
                    hole.x1 = x - half; hole.x2 = x + half; hole.y1 = y; hole.y2 = y
                }
            case "rect":
                guard let w = J.num(hd["w"]), let hh = J.num(hd["h"]), w > 0, hh > 0 else { continue }
                hole = Hole(type: .rect)
                hole.cx = x; hole.cy = y; hole.w = w; hole.h = hh
                hole.cornerR = J.num(hd["r"]) ?? 0
            default:
                guard let d = J.num(hd["d"]), d > 0 else { continue }
                hole = Hole(type: .circle)
                hole.cx = x; hole.cy = y; hole.d = d
            }
            // v4.4.8: 推定した穴はオレンジ(要確認)
            let ck = J.str(hd["check"])
            if !ck.isEmpty { hole.check = ck }
            f.holes.append(hole)
        }

        let width = faces.map { $0.x + $0.w }.max() ?? 0
        f.keyDimensions = [
            KeyDimension(label: "全体の横", value: width, axis: "x"),
            KeyDimension(label: "全体の縦(外寸の合計)", value: ys.last ?? 0, axis: "y")
        ]
        f.confidence = 0.8
        return f
    }
}

// MARK: - v4.4.1 チャットと同じ指示文(sheetmaster-1)で読む(正確・やや高い)
//  依頼者が Claude のチャットに sheetmaster-1 の指示文と写真を送ると正確に出たので、同じ指示文を API で送る。
//  写真は全体だけ、AIモデルは設定のもの、考える量 8000、答えは JSON の文章だけ。答えは貼り付けと同じ importPasted で読む

extension DrawingReader {
    func readChatStyle(kind: ReadKind,
                       images: [UIImage],
                       into base: DrawingRecord,
                       hints: String,
                       fast: Bool = false,
                       previous: [DrawingRecord] = [],
                       progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        // v5.0.77: リピート品(同じ図番を前に確認してDXFまで作った図面)は、AIで読まずに前のデータを使う(費用0円・間違い無し)
        if !previous.isEmpty {
            await progress("同じ図番の図面が保存されていないか調べています…")
            let imgs = images, prev = previous, myID = base.id
            let old = await Task.detached(priority: .userInitiated) {
                RepeatFinder.find(images: imgs, in: prev, excluding: myID)
            }.value
            if let old { return RepeatFinder.reuse(old, into: base, hints: hints) }
        }
        // v5.0.64: 作業者がこれまでに直した所(お手本)を、前提の後ろに参考として足す。結果の「前提」には残さない
        let lessons = Lessons.promptBlock()
        let sendHints = lessons.isEmpty ? hints : (hints.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? lessons : hints + "\n\n" + lessons)
        var r: DrawingRecord = try await CostLedger.$drawingID.withValue(base.id) {
            // v5.0.36: 組立品は「洗い出し → 1枚ずつ展開(同時に)」の2段で読む
            if kind == .assembly {
                return try await readAssemblySplitBody(images: images, into: base, hints: sendHints, progress: progress)
            }
            return try await readChatStyleSingle(kind: kind, images: images, into: base, hints: sendHints, fast: fast, progress: progress)
        }
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        r.hints = h.isEmpty ? nil : h
        r.aiSummary = Lessons.snapshot(r, settings: settings)
        return r
    }

    /// 平板・曲げ板の1回読み(v5.0.35 までは組立品もこれで読んでいた)
    func readChatStyleSingle(kind: ReadKind,
                                   images: [UIImage],
                                   into base: DrawingRecord,
                                   hints: String,
                                   fast: Bool,
                                   progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        await progress("写真を準備中…")
        // v5.0.77: 写真が1〜2枚なら、4つに分けて拡大した写真も送る(設定で切れる)。小さな寸法の数字の読み違いを減らす
        let grid = settings.zoomTilesOn && images.count <= 2 ? 2 : 1
        let prepared = ImagePreprocessor.prepareSimple(images, grid: grid)
        guard !prepared.isEmpty else { throw ClaudeError.noToolResult("画像を読み込めませんでした") }
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        // v5.0.10: 平板は考える量を減らして速く読む(読み方は同じ「正確」)。曲げ板・組立品は今まで通り
        let budget = fast ? 3000 : 8000

        await progress(fast ? "正確に読み取り中…(平板・1〜2分)" : "正確に読み取り中…(2〜3分)")
        let counter = ReceiveCounter()
        let onProgress: (Int) -> Void = { n in
            if let total = counter.add(n) {
                Task { @MainActor in progress("正確に読み取り中…(受信 \(total)字)") }
            }
        }
        var content = ClaudeClient.imageBlocks(prepared, cacheLast: false)
        // v5.0.43: 種類は目安(図面に曲げがあれば平板を選んでいても曲げ板として読む)
        var text = "添付の図面を読んでください。作業者が選んだ図面の種類: \(kind.label)(目安。図面に曲げがあれば【曲げの見つけ方】に従って曲げ板として読む)"
        if !h.isEmpty { text += "\n\n【作業者からの前提(最優先)】\n" + h }
        content.append(["type": "text", "text": text])
        let system = Prompts.chatPrompt(tapTable: settings.tapDrills, burring: settings.burringDrillsValue)
        let main = ClaudeClient(apiKey: client.apiKey, model: settings.model)
        let out: [String: Any]
        var refusedFirst = false
        do {
            // v4.4.3 で low にしたら、ヒンジ金具の形がまったく読めなかった。v4.4.4 で medium(8000)に戻す
            out = try await main.callPlainJSON(system: system, content: content, maxTokens: 20000,
                                               thinkingBudget: budget, onProgress: onProgress)
        } catch ClaudeError.refused {
            refusedFirst = true
            let otherModel = settings.model == "claude-opus-5-5" ? "claude-sonnet-5-5" : "claude-opus-5-5"
            let other = ClaudeClient(apiKey: client.apiKey, model: otherModel)
            out = try await other.callPlainJSON(system: system, content: content, maxTokens: 20000,
                                                thinkingBudget: budget, onProgress: onProgress)
        }
        var data = try JSONSerialization.data(withJSONObject: out)
        // v5.0.69: 穴・開口が図面の指示より少ない(側面図・下面図の窓や穴を落とした)ときだけ、足りない所を伝えて1回だけ読み直す
        var lookAgainNote: String? = nil
        let miss1 = Self.missingFeatures(out)
        if !miss1.isEmpty {
            await progress("側面図・下面図の穴・開口が足りないので、見直し中…(1分ほど)")
            var again = content
            let prev = String(data: data, encoding: .utf8) ?? ""
            again.append(["type": "text", "text": Prompts.missingFeaturesRequest(previousJSON: prev, problems: miss1)])
            if let out2 = try? await main.callPlainJSON(system: system, content: again, maxTokens: 20000,
                                                        thinkingBudget: budget, onProgress: onProgress),
               let d2 = try? JSONSerialization.data(withJSONObject: out2),
               (try? Self.importPasted(String(data: d2, encoding: .utf8) ?? "")) != nil {
                let miss2 = Self.missingFeatures(out2)
                if Self.featureTotal(out2) > Self.featureTotal(out) || miss2.count < miss1.count {
                    data = d2
                    lookAgainNote = "穴・開口が足りなかったため、AIに見直してもらいました: " + miss1.joined(separator: " / ")
                } else {
                    lookAgainNote = "穴・開口が足りないため見直しましたが、増えませんでした。図面と見比べて足してください: " + miss1.joined(separator: " / ")
                }
            }
        }
        var r = try Self.importPasted(String(data: data, encoding: .utf8) ?? "")
        if let n = lookAgainNote { r.notes.insert(n, at: 0) }
        // v5.0.76/77: AIが答えた図の場所は「紙の所だけ切り出した全体の写真」での位置なので、元の写真での位置に直す
        for i in r.parts.indices {
            guard let vh = r.parts[i].viewHint, vh.count >= 3,
                  let pi = prepared.first(where: { $0.photoNo == Int(vh[0].rounded()) && $0.crop != nil }),
                  let c = pi.crop else { continue }
            r.parts[i].viewHint = [vh[0], Double(c.minX) + vh[1] * Double(c.width), Double(c.minY) + vh[2] * Double(c.height)]
        }
        r.id = base.id
        r.createdAt = base.createdAt
        r.imageFiles = base.imageFiles
        r.hints = h.isEmpty ? nil : h
        r.analysis = "チャットと同じ指示文で読み取り(\(settings.model)\(fast ? "・平板は速め" : ""))"
        // v4.4.3: 送り直しがあったら、その理由を「図面の注記」に残す(費用が何回分かかったか分かるように)
        let retries = RetryLog.shared.items
        if !retries.isEmpty { r.notes.append("AIへの送り直し\(retries.count)回: " + retries.joined(separator: " / ")) }
        if refusedFirst { r.notes.append("最初のAI(\(settings.model))が回答を控えたため、別のAIで読み直しました") }
        return r
    }
}

// MARK: - v5.0.77 リピート品(同じ図番)を見つけて前のデータを使う

enum RepeatFinder {
    /// 写真の中の文字(端末の文字認識。AIは使わない・無料)
    static func texts(_ img: UIImage) -> [String] {
        let im = ImagePreprocessor.resized(ImagePreprocessor.normalized(img), maxEdge: 3200)
        guard let cg = im.cgImage else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["ja-JP", "en-US"]
        req.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    /// 比べるための形: 半角・大文字・英数字だけ。読み違えやすい O→0、I→1
    static func norm(_ s: String) -> String {
        let half = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        let t = half.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return String(t.map { $0 == "O" ? "0" : ($0 == "I" ? "1" : $0) })
    }

    /// 写真の文字に、保存した図面(部品がすべて確認済み)の図番があれば、その図面を返す(いちばん新しいもの)
    static func find(images: [UIImage], in drawings: [DrawingRecord], excluding id: UUID) -> DrawingRecord? {
        let candidates = drawings.filter { d in
            d.id != id && norm(d.drawingNumber).count >= 6 &&
            !d.parts.filter(\.include).isEmpty &&
            d.parts.filter(\.include).allSatisfy { $0.confirmed == true }
        }
        guard !candidates.isEmpty else { return nil }
        let lines = images.prefix(2).flatMap { texts($0) }.map { norm($0) }
        guard !lines.isEmpty else { return nil }
        let joined = lines.joined()
        let hits = candidates.filter { c in
            let n = norm(c.drawingNumber)
            return lines.contains { $0.contains(n) } || joined.contains(n)
        }
        return hits.max { $0.createdAt < $1.createdAt }
    }

    /// 前の図面のデータを、新しい図面の記録に写す。確認の印は外す(改訂で変わっていることがあるため)
    static func reuse(_ old: DrawingRecord, into base: DrawingRecord, hints: String) -> DrawingRecord {
        var r = base
        r.drawingNumber = old.drawingNumber
        r.title = old.title
        r.productNumber = old.productNumber
        r.company = old.company
        r.drawingScale = old.drawingScale
        r.readKind = old.readKind
        r.parts = old.parts.map { p in
            var q = p
            q.id = UUID()
            q.confirmed = nil
            q.manualAlign = nil
            q.viewHint = nil
            return q
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日"
        r.notes = ["リピート: 図番 \(old.drawingNumber) は \(f.string(from: old.createdAt)) に確認済みのデータがあったため、AIで読まずにそのデータを使いました。図面の改訂(△)が前回と同じかを確かめ、「確認・変更」で確認してください。違っていれば「読み直す」で新しく読んでください"]
            + old.notes.filter { !$0.hasPrefix("リピート:") }
        r.questions = old.questions
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        r.hints = h.isEmpty ? nil : h
        r.aiSummary = nil      // AIが読んでいないので、お手本(直した所)の記録はしない
        r.analysis = "リピート(\(old.drawingNumber))の前のデータを使用"
        return r
    }
}

// MARK: - v5.0.77 穴の位置を「図面の寸法と起点」から計算する
//  AIは図面を見るのは得意だが、頭の中での座標の足し引き(どこから測った寸法か)を間違えやすい
//  (テールフレームで、曲げの外側から15の穴を先端から15と取り違えた)。
//  AIには寸法と起点だけを書かせ、足し算・引き算はアプリが行う

extension DrawingReader {
    /// "d": 25 / [24, 63](足す)/ "24+63" / "50-15" → 数
    static func refDistance(_ v: Any?) -> Double? {
        if let n = J.num(v) { return n }
        if let a = v as? [Any] {
            let ns = a.compactMap { J.num($0) }
            return ns.isEmpty ? nil : ns.reduce(0, +)
        }
        guard let s0 = v as? String else { return nil }
        let s = s0.replacingOccurrences(of: "＋", with: "+").replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "ー", with: "-").replacingOccurrences(of: " ", with: "")
        var total = 0.0, cur = "", sign = 1.0, any = false
        for ch in s + "+" {
            if ch == "+" || ch == "-" {
                if let n = Double(cur) { total += sign * n; any = true }
                cur = ""
                sign = ch == "-" ? -1 : 1
            } else if ch.isNumber || ch == "." {
                cur.append(ch)
            }
        }
        return any ? total : nil
    }

    /// 穴の x_ref・y_ref を cx・cy(長穴は x1〜y2)に直した JSON を返す。無ければそのまま
    static func resolveHoleRefs(_ o: [String: Any]) -> [String: Any] {
        let holes = J.arr(o["holes"])
        guard holes.contains(where: { $0["x_ref"] != nil || $0["y_ref"] != nil }) else { return o }
        let xs = J.arr(o["outline"]).compactMap { J.num($0["x"]) }
        let ys = J.arr(o["outline"]).compactMap { J.num($0["y"]) }
        var cum: [Double] = [0]
        for sec in J.arr(o["section"]) {
            if let L = J.num(sec["outer_length"]), L > 0 { cum.append(cum[cum.count - 1] + L) }
        }
        let X0 = xs.min() ?? 0, X1 = xs.max() ?? 0
        let Y0 = ys.min() ?? 0, Y1 = max(ys.max() ?? 0, cum.last ?? 0)
        func xOf(_ r: [String: Any]) -> Double? {
            guard let d = refDistance(r["d"]) else { return nil }
            switch J.str(r["from"]).lowercased() {
            case "right": return X1 > X0 ? X1 - d : nil
            case "center": return X1 > X0 ? (X0 + X1) / 2 + d : nil
            default: return X0 + d
            }
        }
        func yOf(_ r: [String: Any]) -> Double? {
            guard let d = refDistance(r["d"]) else { return nil }
            let from = J.str(r["from"]).lowercased()
            if let kf = J.num(r["face"]) {
                let k = Int(kf.rounded())
                guard k >= 1, k < cum.count else { return nil }
                let a = cum[k - 1], b = cum[k]
                let last = k == cum.count - 1
                switch from {
                case "next", "end": return b - d
                case "center": return (a + b) / 2 + d
                case "edge": return (last && k > 1) ? b - d : a + d
                default: return a + d          // prev(1つ前の面との曲げの外側)
                }
            }
            switch from {
            case "top": return Y1 > Y0 ? Y1 - d : nil
            case "center": return Y1 > Y0 ? (Y0 + Y1) / 2 + d : nil
            default: return Y0 + d
            }
        }
        func text(_ r: [String: Any]?, _ axis: String) -> String? {
            guard let r, let d = refDistance(r["d"]) else { return nil }
            let from = J.str(r["from"]).lowercased()
            let names: [String: String] = ["left": "左の端", "right": "右の端", "bottom": "下の端", "top": "上の端",
                                           "center": "真ん中", "prev": "前の曲げ", "next": "次の曲げ", "edge": "先端"]
            var t = (names[from] ?? (axis == "x" ? "左の端" : "下の端")) + "から" + Fmt.num(d)
            if let k = J.num(r["face"]) { t = "面\(Int(k.rounded()))の" + t }
            return t
        }
        var out = o
        out["holes"] = holes.map { h -> [String: Any] in
            var h2 = h
            let xr = J.obj(h["x_ref"]), yr = J.obj(h["y_ref"])
            let cx = xr.flatMap { xOf($0) }, cy = yr.flatMap { yOf($0) }
            if let cx { h2["cx"] = cx }
            if let cy { h2["cy"] = cy }
            if J.str(h["type"]) == "slot",
               let x = cx ?? J.num(h["cx"]), let y = cy ?? J.num(h["cy"]),
               let L = J.num(h["length"]), let w = J.num(h["width"]), L > w {
                let half = (L - w) / 2
                if J.str(h["dir"]).lowercased() == "y" {
                    h2["x1"] = x; h2["x2"] = x; h2["y1"] = y - half; h2["y2"] = y + half
                } else {
                    h2["x1"] = x - half; h2["x2"] = x + half; h2["y1"] = y; h2["y2"] = y
                }
            }
            if (cx != nil || cy != nil) && J.str(h["note"]).isEmpty {
                h2["note"] = [text(xr, "x"), text(yr, "y")].compactMap { $0 }.joined(separator: "・")
            }
            return h2
        }
        return out
    }
}

// MARK: - v5.0.76 図の場所の手がかり

extension DrawingReader {
    /// "view_hint": {"photo":1, "x":0.42, "y":0.63} → [1, 0.42, 0.63]。x・y が 1 より大きければ % とみなす
    static func parseViewHint(_ o: [String: Any]) -> [Double]? {
        guard let v = o["view_hint"] as? [String: Any],
              var x = J.num(v["x"]), var y = J.num(v["y"]) else { return nil }
        if x > 1 || y > 1 { x /= 100; y /= 100 }
        guard x >= 0, x <= 1, y >= 0, y <= 1 else { return nil }
        let photo = max(1, J.num(v["photo"]) ?? 1)
        return [photo, x, y]
    }
}

// MARK: - v5.0.73 図面の尺度

extension DrawingReader {
    /// 「1:8」「1/8」「S=1:8」「2:1」→ 分母(8、0.5)。読めない・「NTS」「非比例」は nil
    static func parseScale(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: "／", with: "/")
        let nums = t.split(whereSeparator: { !($0.isASCII && ($0.isNumber || $0 == ".")) }).compactMap { Double($0) }
        guard nums.count >= 2, nums[0] > 0, nums[1] > 0 else { return nil }
        let n = nums[1] / nums[0]
        return (n >= 0.1 && n <= 50) ? n : nil
    }
}

// MARK: - v5.0.69 穴・開口の落としの見つけ方

extension DrawingReader {
    /// 答え(sheetmaster-1)の部品ごとに、穴・開口が指示より少ない所の説明
    static func missingFeatures(_ out: [String: Any]) -> [String] {
        var list: [String] = []
        for (i, p) in J.arr(out["parts"]).enumerated() {
            let f = parseFlat(p)
            if let m = featureMismatch(p, f), m.missing {
                let name = J.str(p["part_name"])
                list.append("部品\(i + 1)\(name.isEmpty ? "" : "(\(name))"): " + m.text)
            }
        }
        return list
    }

    /// 答えの穴・開口の数の合計(見直しで増えたかを比べる)
    static func featureTotal(_ out: [String: Any]) -> Int {
        J.arr(out["parts"]).reduce(0) { (acc: Int, p: [String: Any]) -> Int in
            let f = parseFlat(p)
            var n = f.holes.count
            if let fm = f.faces { n += fm.features.filter { $0.kind == "hole" }.count }
            if let pm = f.plate { n += pm.holes.count + pm.wallHoles.count }
            return acc + n
        }
    }
}

// MARK: - v4.4.6 自動(まず速いで読み、読めない形なら正確で読み直す)

extension DrawingReader {
    func readAuto(kind: ReadKind,
                  images: [UIImage],
                  into base: DrawingRecord,
                  hints: String,
                  progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        let quick = try await readQuick(kind: kind, images: images, into: base, hints: hints, progress: progress)
        guard let reason = Self.needsAccurateRead(quick) else { return quick }
        await progress("「速い」では読めない形(\(reason))なので、「正確」で読み直し中…(1〜3分)")
        var r = try await readChatStyle(kind: kind, images: images, into: base, hints: hints, progress: progress)
        r.notes.insert("自動: 「速い」では読めない形(\(reason))だったため、「正確」で読み直しました", at: 0)
        return r
    }

    /// 「速い」の答えに、読めない形の印があれば、その理由を返す(なければ nil)
    static func needsAccurateRead(_ rec: DrawingRecord) -> String? {
        guard let part = rec.parts.first, let f = part.flat, !f.outline.isEmpty else { return "形を作れなかった" }
        let texts = rec.questions + rec.notes + f.uncertain
        let keys: [(String, String)] = [
            ("長方形でない", "長方形でない面"), ("長方形ではない", "長方形でない面"),
            ("書式外", "書けない穴"), ("書けない", "書けない形"),
            ("円弧長穴", "円弧長穴"), ("円弧", "円弧"), ("斜辺", "斜めの辺"), ("斜め", "斜めの辺"),
            ("台形", "台形の面"), ("テーパ", "テーパ"), ("切り欠き", "切り欠き"), ("切欠", "切り欠き"),
            ("異形", "異形"), ("形を作れませんでした", "形を作れなかった"), ("読み取れませんでした", "読み取れなかった")
        ]
        for t in texts {
            for (k, label) in keys where t.contains(k) { return label }
        }
        return nil
    }
}

// MARK: - v5.0.36 組立品: 洗い出し(段1) → 1枚ずつ展開(段2・同時に)
//  1回の呼び出しで全部の板を描かせると、板の多い図面では手書きメモのある板だけを長方形で出し、
//  残りを質問で返していた。段1で板の一覧と受け持ち(ビュー・穴・開口)を決め切り、段2で板ごとに描く。
//  段1・段2は同じ指示文(assemblySystem)・同じ画像を送り、画像の最後に覚えさせる印(cache_control)を付ける。
//  段1で覚えた分を段2のすべての呼び出しが使うので、画像の料金は2回目から約1/10。

extension DrawingReader {
    /// 段2で板を1枚ずつ読む上限。これより多い板は何枚かずつまとめて読む
    static let assemblyMaxPlates = 10

    func readAssemblySplitBody(images: [UIImage],
                               into base: DrawingRecord,
                               hints: String,
                               progress: @escaping @MainActor (String) -> Void) async throws -> DrawingRecord {
        await progress("写真を準備中…(全体+拡大)")
        // 組立品は小さい数字が多いので、紙の部分を切り出した全体+2×2拡大で送る(写真が4枚以上なら全体だけ)
        let prepared = ImagePreprocessor.prepareSimple(images)
        guard !prepared.isEmpty else { throw ClaudeError.noToolResult("画像を読み込めませんでした") }
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        let system = Prompts.assemblySystem(tapTable: settings.tapDrills, burring: settings.burringDrillsValue)
        let imgs = ClaudeClient.imageBlocks(prepared, cacheLast: true)
        // 段1・段2で考える量をそろえる(変えるとAIに覚えさせた画像が使えなくなる)
        let budget = 8000
        let maxTokens = 24000
        var modelUsed = settings.model
        var retries: [String] = []

        // ── 段1: 部品の洗い出し
        await progress("段1/2 部品を洗い出し中…(1分ほど)")
        let c1 = ReceiveCounter()
        var planContent = imgs
        planContent.append(["type": "text", "text": Prompts.planRequest(kind: .assembly, hints: h)])
        let plan: [String: Any]
        do {
            plan = try await ClaudeClient(apiKey: client.apiKey, model: modelUsed)
                .callPlainJSON(system: system, content: planContent, maxTokens: maxTokens, thinkingBudget: budget) { n in
                    if let t = c1.add(n) { Task { @MainActor in progress("段1/2 部品を洗い出し中…(受信 \(t)字)") } }
                }
        } catch ClaudeError.refused {
            modelUsed = fallbackClient.model
            retries.append("段1を最初のAIが控えたため \(modelUsed) で読み直し")
            plan = try await fallbackClient.callPlainJSON(system: system, content: planContent,
                                                          maxTokens: maxTokens, thinkingBudget: budget)
        }
        retries += RetryLog.shared.items

        let plates = J.arr(plan["plates"])
        guard !plates.isEmpty else {
            // 一覧が作れなかったときだけ、今までの1回読みに戻す
            var r = try await readChatStyleSingle(kind: .assembly, images: images, into: base, hints: hints, fast: false, progress: progress)
            r.notes.insert("組立品の洗い出しで板の一覧が作れなかったため、1回読みで読みました", at: 0)
            return r
        }
        // 段2に渡す一覧(図面の情報だけ。長い文は送らない)
        var planForPart = plan
        planForPart["notes"] = nil
        planForPart["questions"] = nil
        let planText = J.pretty(planForPart)

        // ── 段2: 板を何枚かずつまとめて展開(まとまりごとに同時に送る)
        //  v5.0.38: 板1枚につき1回(AIを呼ぶ回数 = 段1の1回 + 板の枚数)。設定は外した。
        //  板が assemblyMaxPlates 枚より多いときだけ、何枚かずつまとめて読む(回数が増えすぎないように)
        let total = plates.count
        let batchCount = max(1, min(total, Self.assemblyMaxPlates))
        var batches: [[Int]] = Array(repeating: [], count: batchCount)
        // 続きの板(一覧で隣どうし=近くの板)を同じまとまりに入れる
        for i in 0..<total { batches[i * batchCount / total].append(i) }
        let plateIDs: [String] = plates.enumerated().map { (i, pl) in
            J.str(pl["id"]).isEmpty ? "P\(i + 1)" : J.str(pl["id"])
        }
        await progress("段2/2 \(total)枚の板を\(batchCount)回に分けて展開中…(0/\(batchCount) 完了)")
        let c2 = ReceiveCounter()
        let model2 = modelUsed
        let fb = fallbackClient
        let key = client.apiKey
        // 答えは Data(JSON)で受け渡す([String: Any] は同時処理の間で受け渡せないため)
        var results: [Int: Result<Data, Error>] = [:]
        try await withThrowingTaskGroup(of: (Int, Result<Data, Error>).self) { group in
            for (bi, idx) in batches.enumerated() {
                let req = idx.map { (id: plateIDs[$0], name: J.str(plates[$0]["name"])) }
                let requestText = Prompts.partRequest(planJSON: planText, plates: req, hints: h)
                let tokens = min(48000, 16000 + 8000 * idx.count)
                group.addTask {
                    var content = imgs
                    content.append(["type": "text", "text": requestText])
                    let onP: (Int) -> Void = { n in
                        if let t = c2.add(n, step: 1500) {
                            Task { @MainActor in progress("段2/2 \(total)枚の板を\(batchCount)回に分けて展開中…(受信 \(t)字)") }
                        }
                    }
                    do {
                        let o = try await ClaudeClient(apiKey: key, model: model2)
                            .callPlainJSON(system: system, content: content, maxTokens: tokens,
                                           thinkingBudget: budget, onProgress: onP)
                        return (bi, .success(try JSONSerialization.data(withJSONObject: o)))
                    } catch ClaudeError.refused {
                        do {
                            let o = try await fb.callPlainJSON(system: system, content: content, maxTokens: tokens,
                                                               thinkingBudget: budget, onProgress: onP)
                            return (bi, .success(try JSONSerialization.data(withJSONObject: o)))
                        } catch { return (bi, .failure(error)) }
                    } catch {
                        if error is CancellationError { throw error }
                        return (bi, .failure(error))
                    }
                }
            }
            var done = 0
            for try await (bi, r) in group {
                results[bi] = r
                done += 1
                await progress("段2/2 \(total)枚の板を\(batchCount)回に分けて展開中…(\(done)/\(batchCount) 完了)")
            }
        }

        // ── まとめる(sheetmaster-1 の形にして、貼り付けと同じ読み込み・検算を通す)
        let defMaterial = J.str(plan["material"])
        let defThickness = J.num(plan["thickness_mm"])
        // 板ごとの答え(まとまりの答えから plate_id で取り出す。無ければ並び順)
        var answer: [Int: [String: Any]] = [:]
        var errorOf: [Int: String] = [:]
        for (bi, idx) in batches.enumerated() {
            switch results[bi] {
            case .success(let d)?:
                let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
                var got = J.arr(o["parts"])
                if got.isEmpty, o["outline"] != nil { got = [o] }
                var rest: [[String: Any]] = []
                for g in got {
                    let pid = J.str(g["plate_id"])
                    if let i = idx.first(where: { plateIDs[$0] == pid }), answer[i] == nil { answer[i] = g } else { rest.append(g) }
                }
                for i in idx where answer[i] == nil {
                    if !rest.isEmpty { answer[i] = rest.removeFirst() } else { errorOf[i] = "答えに板が入っていない" }
                }
            case .failure(let e)?:
                for i in idx { errorOf[i] = e.localizedDescription }
            case nil:
                for i in idx { errorOf[i] = "答えが無い" }
            }
        }
        var parts: [[String: Any]] = []
        var failed: [String] = []
        for (i, pl) in plates.enumerated() {
            let name = J.str(pl["name"]).isEmpty ? "部品\(i + 1)" : J.str(pl["name"])
            var p = answer[i] ?? [:]
            if p.isEmpty {
                failed.append(name + "(" + (errorOf[i] ?? "不明") + ")")
                // 読めなかった板も、一覧の情報だけで残す(作業者が「部品だけ読み直し」か手入力で直せる)
                p = ["developed_by": "flat", "outline": [Any](), "holes": [Any](), "bends": [Any](),
                     "uncertain": ["この板の展開を読み取れませんでした。「この部品を読み直す」か手入力で作ってください"]]
            }
            p["plate_id"] = nil
            Self.fillFromPlan(&p, plate: pl, name: name, material: defMaterial, thickness: defThickness)
            parts.append(p)
        }

        var notes = J.strs(plan["notes"])
        let hand = J.strs(plan["handwritten"])
        if !hand.isEmpty { notes.append("手書きのメモ: " + hand.joined(separator: " / ")) }
        notes += Self.planCoverageProblems(plan)
        if !failed.isEmpty { notes.insert("展開を読み取れなかった板: " + failed.joined(separator: "、"), at: 0) }
        let merged: [String: Any] = [
            "format": "sheetmaster-1",
            "drawing_number": J.str(plan["drawing_number"]), "title": J.str(plan["title"]),
            "drawing_scale": J.str(plan["drawing_scale"]),
            "company": J.str(plan["company"]), "product_number": J.str(plan["product_number"]),
            "notes": notes,
            // 作業者に判断を返す質問は段1の2件まで(段2の質問は捨てる)
            "questions": Array(J.strs(plan["questions"]).prefix(2)),
            "unused_dimensions": [String](),
            "parts": parts
        ]
        let data = try JSONSerialization.data(withJSONObject: merged)
        var r = try Self.importPasted(String(data: data, encoding: .utf8) ?? "")
        r.id = base.id
        r.createdAt = base.createdAt
        r.imageFiles = base.imageFiles
        r.hints = h.isEmpty ? nil : h
        r.readKind = ReadKind.assembly.rawValue
        r.analysis = "組立品: 段1 洗い出し → 段2 \(total)枚を\(batchCount)回に分けて展開(AI \(batchCount + 1)回・\(modelUsed))"
        if !retries.isEmpty { r.notes.append("AIへの送り直し\(retries.count)回: " + retries.joined(separator: " / ")) }
        return r
    }

    /// 段1の一覧の情報(名前・数量・材質・板厚・推定の印)を、段2の答えに足す。
    ///  名前と数量は一覧を正とする(板ごとの呼び出しで食い違うと、同じ板が2回数えられるため)
    static func fillFromPlan(_ p: inout [String: Any], plate pl: [String: Any], name: String,
                             material: String, thickness: Double?) {
        p["part_name"] = name.isEmpty ? (J.str(p["part_name"]).isEmpty ? "部品" : J.str(p["part_name"])) : name
        if let q = J.num(pl["quantity"]), q >= 1 { p["quantity"] = Int(q) }
        if (pl["mirror_pair"] as? Bool) == true { p["mirror_pair"] = true }
        if J.str(p["material"]).isEmpty {
            let m = J.str(pl["material"]); p["material"] = m.isEmpty ? material : m
        }
        if (J.num(p["thickness_mm"]) ?? 0) <= 0 {
            if let t = J.num(pl["thickness_mm"]), t > 0 { p["thickness_mm"] = t }
            else if let t = thickness, t > 0 { p["thickness_mm"] = t }
        }
        var unc = J.strs(p["uncertain"])
        let check = J.str(pl["check"])
        if !check.isEmpty { unc.insert("部品の分け方(推定): " + check, at: 0) }
        p["uncertain"] = unc
    }

    /// 段1の一覧の抜け(作る板の無い面・付く板の無い穴の指示)を、図面の注記に出す
    static func planCoverageProblems(_ plan: [String: Any]) -> [String] {
        let ids = Set(J.arr(plan["plates"]).map { J.str($0["id"]) }.filter { !$0.isEmpty })
        var out: [String] = []
        for f in J.arr(plan["box_faces"]) {
            let pid = J.str(f["plate"])
            if pid.isEmpty || !ids.contains(pid) { out.append("要確認: 「\(J.str(f["face"]))」の面を作る板が一覧にありません") }
        }
        for c in J.arr(plan["callouts"]) {
            let pid = J.str(c["plate"])
            if pid.isEmpty || !ids.contains(pid) { out.append("要確認: 「\(J.str(c["text"]))」の付く板が決まっていません") }
        }
        return out
    }
}
