import Foundation
import UIKit
import Observation
import AVFoundation
import AudioToolbox
import UserNotifications

enum ClaudeError: LocalizedError {
    case noAPIKey
    case http(Int, String)
    case truncated
    case noToolResult(String)
    case network(String)
    case refused

    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "APIキーが設定されていません(設定タブで入力してください)"
        case .http(let code, let msg):
            switch code {
            case 401: return "APIキーが正しくありません(401)"
            case 403: return "このAPIキーでは使えません(403): \(msg)"
            case 413: return "画像が大きすぎます(413)。写真の枚数を減らしてください"
            case 429: return "利用制限に達しました(429)。少し待ってから再実行してください"
            case 529: return "AIが混み合っています(529)。少し待ってから再実行してください"
            default: return "APIエラー(\(code)): \(msg)"
            }
        case .truncated: return "回答が長すぎて途中で切れました" + StreamStats.shared.summary
        case .noToolResult(let s): return "読み取り結果の形式が不正でした: \(s.prefix(200))"
        case .network(let s): return "通信が途中で切れました: \(s)\n電波の良い所で、画面を開いたまま「指示して読み直す」を押してください"
        case .refused: return "AIが回答を控えました(安全チェックの誤判定と思われます)。「この部品だけ読み直す」をもう一度押すか、設定でAIモデルを切り替えてください"
        }
    }
}

/// v4.3.5: 最後の1回の受信の内訳(考えた分・前置きの文章・答えのデータの字数と、文章・データの頭)。
///  「回答が長すぎて途中で切れました」のときに表示して、何が長いのかを分かるようにする
final class StreamStats: @unchecked Sendable {
    static let shared = StreamStats()
    private let lock = NSLock()
    private var thinking = 0, text = 0, json = 0
    private var textHead = "", jsonHead = "", jsonTail = ""
    func reset() { lock.lock(); thinking = 0; text = 0; json = 0; textHead = ""; jsonHead = ""; jsonTail = ""; lock.unlock() }
    func add(thinking t: Int) { lock.lock(); thinking += t; lock.unlock() }
    func add(text s: String) {
        lock.lock(); text += s.count
        if textHead.count < 200 { textHead += s }
        lock.unlock()
    }
    func add(json s: String) {
        lock.lock(); json += s.count
        if jsonHead.count < 200 { jsonHead += s }
        jsonTail = String((jsonTail + s).suffix(200))
        lock.unlock()
    }
    var summary: String {
        lock.lock(); defer { lock.unlock() }
        var out = "\n【内訳】考えた分 \(thinking)字・前置きの文章 \(text)字・答えのデータ \(json)字"
        if !textHead.isEmpty { out += "\n【文章の始め】" + String(textHead.prefix(200)) }
        if !jsonHead.isEmpty { out += "\n【データの始め】" + String(jsonHead.prefix(200)) }
        if !jsonTail.isEmpty { out += "\n【データの終わり】" + jsonTail }
        out += "\n(この画面の写真を Claude に送ってください)"
        return out
    }
}

/// v4.0: 画像・指示文を1時間覚えさせる設定(ttl: 1h)が使えないと分かったら、以後は5分(既定)にする
final class CacheTTLSwitch: @unchecked Sendable {
    static let shared = CacheTTLSwitch()
    private let lock = NSLock()
    private var off = false
    var disabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return off }
        set { lock.lock(); off = newValue; lock.unlock() }
    }
}

/// v4.4.1: 「考えない」(thinking: disabled)の指定に対応していないと分かったら、以後は送らない
final class DisableThinkingParamSwitch: @unchecked Sendable {
    static let shared = DisableThinkingParamSwitch()
    private let lock = NSLock()
    private var off = false
    var unsupported: Bool {
        get { lock.lock(); defer { lock.unlock() }; return off }
        set { lock.lock(); off = newValue; lock.unlock() }
    }
}

/// 「考える機能(thinking)」がこのAPIキー・モデルで使えないと分かったら、以後は使わない
final class ThinkingSwitch: @unchecked Sendable {
    static let shared = ThinkingSwitch()
    private let lock = NSLock()
    private var off = false
    var disabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return off }
        set { lock.lock(); off = newValue; lock.unlock() }
    }
}

/// v4.2.9: tool_choice に "tool"(答えのデータだけを書かせる)を使えないモデルだと分かったら、以後は auto にする
///  (Sonnet 5.5 は 400「tool_choice: type "tool" and "any" are not supported for this model」になる)
final class ForcedToolSwitch: @unchecked Sendable {
    static let shared = ForcedToolSwitch()
    private let lock = NSLock()
    private var off: Set<String> = []
    func disabled(_ model: String) -> Bool { lock.lock(); defer { lock.unlock() }; return off.contains(model) }
    func disable(_ model: String) { lock.lock(); off.insert(model); lock.unlock() }
}

/// v4.4.3: 最後の読み取りで送り直した理由(費用が何回分かかったかを分かるようにする)
final class RetryLog: @unchecked Sendable {
    static let shared = RetryLog()
    private let lock = NSLock()
    private var list: [String] = []
    func reset() { lock.lock(); list = []; lock.unlock() }
    func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
    var items: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

/// v4.4.2: 考える量(今の API の決まり)。
///  最近のモデル(Opus 5.5・Sonnet 5.5 など)は、何も指定しないと見えない所で自由に考える(料金は考えた分もかかり、max_tokens にも数える)。
///  考える量を数(budget_tokens)で指定すると 400 になり、4.4.1 まではそのたびに指定を外して送り直していたため、
///  AI は見えない所で好きなだけ考えていた(数分・数十円・途中で切れる原因)。
///  今は thinking: adaptive + output_config.effort(low / medium / high)で深さを指定する。
///  Sonnet は thinking: disabled で考えないにできる。Opus 5.5 は disabled が 400 なので effort: low で最小にする
enum ThinkLevel: String {
    case off, low, medium, high
    /// 今までの「考える量(トークン数)」を段階に直す
    static func from(budget: Int) -> ThinkLevel {
        if budget <= 0 { return .off }
        if budget <= 5000 { return .low }
        if budget <= 10000 { return .medium }
        return .high
    }
}

/// Claude Messages API を呼び出し、ツール入力(JSON)で受け取る。
/// v2.6: ストリーミング(少しずつ受信)に変更。
///   v2.5 までは回答が全部できるまで通信が無言になり、長い図面では途中で接続が切れて「読み取れない」になっていた。
struct ClaudeClient {
    let apiKey: String
    let model: String

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        // ストリーミング中はデータが流れ続けるので、無通信の待ち時間は短めでよい
        c.timeoutIntervalForRequest = 180
        c.timeoutIntervalForResource = 1500
        c.waitsForConnectivity = true
        return URLSession(configuration: c)
    }()

    /// - thinkingBudget: 0 なら考える機能を使わない。使えない場合は自動で外して再送する
    /// - onProgress: 受信した文字数(増えた分)を知らせる
    func callTool(system: String,
                  content: [[String: Any]],
                  toolName: String,
                  toolDescription: String,
                  inputSchemaJSON: String,
                  maxTokens: Int,
                  thinkingBudget: Int = 0,
                  onProgress: ((Int) -> Void)? = nil) async throws -> [String: Any] {
        guard !apiKey.isEmpty else { throw ClaudeError.noAPIKey }
        guard let schemaData = inputSchemaJSON.data(using: .utf8),
              let schema = try JSONSerialization.jsonObject(with: schemaData) as? [String: Any] else {
            throw ClaudeError.noToolResult("schema")
        }
        let systemWithRule = system + "\n\n【回答方法】必ず \(toolName) ツールを1回だけ呼び出して回答すること。文章だけで答えてはいけない。ツールを呼び出す前に、説明・考えの文章を一切書かないこと(すぐにツールを呼び出す)。"

        var level = ThinkLevel.from(budget: thinkingBudget)
        var dropThinking = false
        var dropEffort = false

        func makeRequest() throws -> URLRequest {
            let tf = Self.thinkingFields(model: model, level: level, dropThinking: dropThinking, dropEffort: dropEffort)
            // v4.0: 指示文(system)もAIに覚えさせる。同じ指示文で続けて送ると、読み始めが速くなる
            let longTTL = !CacheTTLSwitch.shared.disabled
            let systemBlocks: [[String: Any]] = [[
                "type": "text",
                "text": systemWithRule,
                "cache_control": Self.cacheControl(longTTL: longTTL)
            ]]
            var body: [String: Any] = [
                "model": model,
                "max_tokens": maxTokens,
                "stream": true,
                "system": systemBlocks,
                "tools": [["name": toolName, "description": toolDescription, "input_schema": schema]],
                // v4.2.8: 考える機能を使わないときは、ツール(答えのデータ)だけを書かせる。
                //  auto のままだと、答えの前に長い文章を書いて時間と費用が何倍にもなっていた
                //  (考える機能を使うときは、API の決まりで auto しか使えない)
                "tool_choice": (!tf.thinkingOff || ForcedToolSwitch.shared.disabled(model))
                    ? ["type": "auto"] : ["type": "tool", "name": toolName],
                "messages": [["role": "user", "content": Self.withCacheTTL(content, longTTL: longTTL)]]
            ]
            // v4.4.2: 考える量(thinking / output_config)
            for (k, v) in tf.fields { body[k] = v }
            // v5.0.0: 無料体験のときは中継サーバーへ送る(作者のキーは中継サーバーの中だけ)
            var req = URLRequest(url: AIEndpoint.messagesURL(apiKey: apiKey))
            req.httpMethod = "POST"
            AIEndpoint.authorize(&req, apiKey: apiKey)
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            return req
        }

        var lastError: Error = ClaudeError.network("unknown")
        var formatRetried = false
        var refusalRetries = 0
        let waits: [UInt64] = [0, 3, 8, 20]
        var attempt = 0
        while attempt < waits.count {
            if waits[attempt] > 0 { try await Task.sleep(nanoseconds: waits[attempt] * 1_000_000_000) }
            do {
                let req = try makeRequest()
                return try await streamOnce(req, toolName: toolName, onProgress: onProgress)
            } catch ClaudeError.http(let code, let msg) {
                // v4.0: 1時間の覚えさせ方(ttl)に対応していなければ、5分に戻して、すぐ再送
                if code == 400, !CacheTTLSwitch.shared.disabled,
                   msg.lowercased().contains("ttl") || msg.lowercased().contains("cache_control") {
                    CacheTTLSwitch.shared.disabled = true
                    continue
                }
                // v4.2.9: tool_choice の "tool" に対応していないモデルなら、auto に戻して、すぐ再送
                if code == 400, !ForcedToolSwitch.shared.disabled(model), msg.lowercased().contains("tool_choice") {
                    ForcedToolSwitch.shared.disable(model)
                    continue
                }
                // v4.4.2: 考える量の指定に対応していなければ、その項目だけ外してすぐ再送(この1回の送信だけ)
                let lower = msg.lowercased()
                if code == 400, !dropEffort, lower.contains("effort") || lower.contains("output_config") {
                    dropEffort = true
                    continue
                }
                if code == 400, !dropThinking, lower.contains("thinking") {
                    dropThinking = true
                    continue
                }
                lastError = ClaudeError.http(code, msg)
                if [429, 500, 502, 503, 504, 529].contains(code), attempt < waits.count - 1 { attempt += 1; continue }
                throw lastError
            } catch ClaudeError.refused {
                lastError = ClaudeError.refused
                // v4.2.5: 同じ頼み方で3回続けて送ると、同じ所でまた断られていた。
                //  再送は1回だけにし、考える機能(thinking)を外して送る
                if refusalRetries < 1 && attempt < waits.count - 1 {
                    refusalRetries += 1; attempt += 1
                    level = .off
                    continue
                }
                throw lastError
            } catch ClaudeError.noToolResult(let raw) {
                lastError = ClaudeError.noToolResult(raw)
                if !formatRetried && attempt < waits.count - 1 { formatRetried = true; attempt += 1; continue }
                throw lastError
            } catch let e as ClaudeError {
                throw e
            } catch {
                if (error as? URLError)?.code == .cancelled || error is CancellationError { throw error }
                lastError = ClaudeError.network(error.localizedDescription)
                if attempt < waits.count - 1 { attempt += 1; continue }
                throw lastError
            }
        }
        throw lastError
    }

    private struct StreamBlock {
        var type: String
        var name: String
        var text: String = ""
        var json: String = ""
    }

    /// 1回分の送信と、ストリーム(server-sent events)の受信
    private func streamOnce(_ req: URLRequest, toolName: String, onProgress: ((Int) -> Void)?) async throws -> [String: Any] {
        let (bytes, resp) = try await Self.session.bytes(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 {
            var buf = Data()
            for try await b in bytes { buf.append(b); if buf.count > 20000 { break } }
            throw ClaudeError.http(code, Self.errorMessage(buf))
        }

        var blocks: [Int: StreamBlock] = [:]
        var stop: String? = nil
        StreamStats.shared.reset()
        // v4.0.2: 使ったトークンを記録(途中で切れても、そこまでの分は記録する)
        var usage = CallUsage()
        let model = self.model
        defer { CostLedger.shared.record(usage, model: model) }
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let d = payload.data(using: .utf8),
                  let ev = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let type = ev["type"] as? String ?? ""
            switch type {
            case "message_start":
                if let m = ev["message"] as? [String: Any], let u = m["usage"] as? [String: Any] { usage.readStart(u) }
            case "content_block_start":
                let idx = (ev["index"] as? NSNumber)?.intValue ?? 0
                let cb = ev["content_block"] as? [String: Any] ?? [:]
                var blk = StreamBlock(type: cb["type"] as? String ?? "", name: cb["name"] as? String ?? "")
                if let t = cb["text"] as? String { blk.text = t }
                blocks[idx] = blk
            case "content_block_delta":
                let idx = (ev["index"] as? NSNumber)?.intValue ?? 0
                let delta = ev["delta"] as? [String: Any] ?? [:]
                switch delta["type"] as? String ?? "" {
                case "text_delta":
                    let s = delta["text"] as? String ?? ""
                    blocks[idx]?.text += s
                    StreamStats.shared.add(text: s)
                    onProgress?(s.count)
                case "input_json_delta":
                    let s = delta["partial_json"] as? String ?? ""
                    blocks[idx]?.json += s
                    StreamStats.shared.add(json: s)
                    onProgress?(s.count)
                case "thinking_delta":
                    let s = delta["thinking"] as? String ?? ""
                    StreamStats.shared.add(thinking: s.count)
                    onProgress?(s.count)
                default:
                    break
                }
            case "message_delta":
                if let dd = ev["delta"] as? [String: Any], let s = dd["stop_reason"] as? String { stop = s }
                if let u = ev["usage"] as? [String: Any], let o = u["output_tokens"] as? NSNumber {
                    usage.output = max(usage.output, o.intValue)
                }
            case "error":
                let e = ev["error"] as? [String: Any] ?? [:]
                let et = e["type"] as? String ?? ""
                let msg = e["message"] as? String ?? "stream error"
                let mapped: Int
                switch et {
                case "overloaded_error": mapped = 529
                case "rate_limit_error": mapped = 429
                case "api_error": mapped = 500
                default: mapped = 400
                }
                throw ClaudeError.http(mapped, msg)
            default:
                break
            }
        }

        if stop == "refusal" { throw ClaudeError.refused }
        let ordered = blocks.keys.sorted().compactMap { blocks[$0] }
        if let tool = ordered.first(where: { $0.type == "tool_use" && ($0.name == toolName || $0.name.isEmpty) })
            ?? ordered.first(where: { $0.type == "tool_use" }) {
            if stop == "max_tokens" { throw ClaudeError.truncated }
            let js = tool.json.trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = (js.isEmpty ? "{}" : js).data(using: .utf8),
               let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                return o
            }
            throw ClaudeError.noToolResult(String(js.prefix(300)))
        }
        if stop == "max_tokens" { throw ClaudeError.truncated }
        // 予備: 本文にJSONが書かれていればそれを使う
        let text = ordered.filter { $0.type == "text" }.map(\.text).joined(separator: "\n")
        if let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
           let d = String(text[s...e]).data(using: .utf8),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            return o
        }
        if stop == nil && ordered.isEmpty {
            throw ClaudeError.network("回答を受け取る前に接続が終わりました")
        }
        throw ClaudeError.noToolResult(text.isEmpty ? "(回答が空でした)" : text)
    }

    private static func errorMessage(_ data: Data) -> String {
        if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let e = o["error"] as? [String: Any], let m = e["message"] as? String { return m }
        return String(data: data, encoding: .utf8)?.prefix(300).description ?? ""
    }

    // MARK: - v4.0 覚えさせる設定(cache_control)

    /// 1時間(ttl: 1h)か、5分(既定)
    static func cacheControl(longTTL: Bool) -> [String: Any] {
        longTTL ? ["type": "ephemeral", "ttl": "1h"] : ["type": "ephemeral"]
    }

    /// 画像の cache_control を、そのときの設定(1時間/5分)にそろえる
    static func withCacheTTL(_ content: [[String: Any]], longTTL: Bool) -> [[String: Any]] {
        content.map { block in
            guard block["cache_control"] != nil else { return block }
            var b = block
            b["cache_control"] = cacheControl(longTTL: longTTL)
            return b
        }
    }

    // MARK: - 画像ブロック

    static func imageBlocks(_ images: [PreparedImage], cacheLast: Bool) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for (i, img) in images.enumerated() {
            out.append(["type": "text", "text": "【画像\(i + 1)】\(img.label)"])
            var block: [String: Any] = [
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": img.jpeg.base64EncodedString()]
            ]
            if cacheLast && i == images.count - 1 {
                // 部品ごとの2回目以降の呼び出しで画像を再利用(料金と時間の節約)
                block["cache_control"] = ["type": "ephemeral"]
            }
            out.append(block)
        }
        return out
    }
}

/// 読み取り中は画面を消さず、アプリを一瞬切り替えても通信を続ける
@MainActor
final class KeepAwake {
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "SheetMasterReading") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        UIApplication.shared.isIdleTimerDisabled = false
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }
}

/// 受信文字数の合計(並列の読み取りをまとめて表示)
final class ReceiveCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0
    private var lastShown = 0

    /// 加算して、表示を更新すべきなら合計を返す
    func add(_ n: Int, step: Int = 400) -> Int? {
        lock.lock(); defer { lock.unlock() }
        total += n
        if total - lastShown >= step { lastShown = total; return total }
        return nil
    }
}

// MARK: - v4.0.2 図面ごとのAI費用の記録

/// AIの料金表(1Mトークンあたりのドル)。料金が変わったらここを直す
struct CostRates {
    let input: Double, output: Double, write5m: Double, write1h: Double, read: Double

    static func of(_ model: String) -> CostRates {
        let m = model.lowercased()
        // v4.3.0: Google Gemini(1Mトークンあたりのドル。2026年11月の料金表)
        if m.contains("gemini") {
            if m.contains("flash-lite") { return CostRates(input: 0.25, output: 1.5, write5m: 0, write1h: 0, read: 0.025) }
            if m.contains("gemini-3-flash") { return CostRates(input: 0.5, output: 3, write5m: 0, write1h: 0, read: 0.05) }
            if m.contains("2.5-flash") { return CostRates(input: 0.3, output: 2.5, write5m: 0, write1h: 0, read: 0.03) }
            return CostRates(input: 1.5, output: 9, write5m: 0, write1h: 0, read: 0.15)
        }
        if m.contains("haiku") { return CostRates(input: 0.10, output: 0.50, write5m: 0.125, write1h: 0.20, read: 0.01) }
        if m.contains("sonnet") { return CostRates(input: 2, output: 10, write5m: 2.5, write1h: 4, read: 0.20) }
        if m.contains("opus-5-5") { return CostRates(input: 4, output: 20, write5m: 5, write1h: 8, read: 0.20) }
        // そのほか(Opus 5 など)は高めの料金で見積もる
        return CostRates(input: 5, output: 25, write5m: 6.25, write1h: 10, read: 0.50)
    }
}

/// 1回のAI呼び出しで使ったトークン(答えの usage から読む)
struct CallUsage {
    var input = 0, output = 0, write5m = 0, write1h = 0, read = 0

    mutating func readStart(_ u: [String: Any]) {
        func n(_ k: String, _ d: [String: Any]) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }
        input = n("input_tokens", u)
        read = n("cache_read_input_tokens", u)
        if let c = u["cache_creation"] as? [String: Any] {
            write5m = n("ephemeral_5m_input_tokens", c)
            write1h = n("ephemeral_1h_input_tokens", c)
        } else {
            write5m = n("cache_creation_input_tokens", u)
        }
        if let o = u["output_tokens"] as? NSNumber { output = max(output, o.intValue) }
    }

    func usd(_ model: String) -> Double {
        let r = CostRates.of(model)
        let t = Double(input) * r.input + Double(output) * r.output + Double(write5m) * r.write5m
            + Double(write1h) * r.write1h + Double(read) * r.read
        return t / 1_000_000
    }
    var isEmpty: Bool { input + output + write5m + write1h + read == 0 }
}

/// 図面ごと・日ごとのAI費用の記録(端末内のファイルに保存)。
///  どの図面の読み取りかは CostLedger.$drawingID(タスクにひもづく目印)で分かる
final class CostLedger: @unchecked Sendable {
    static let shared = CostLedger()
    @TaskLocal static var drawingID: UUID? = nil

    struct Entry: Codable {
        var usd: Double = 0
        var calls: Int = 0
        var inputTokens: Int = 0
        var outputTokens: Int = 0
        var lastAt = Date()
        /// v4.4.7: 読み取りにかかった時間(秒)の合計。古い記録には無いので Optional
        var seconds: Double? = nil
    }
    private struct Store: Codable {
        var drawings: [String: Entry] = [:]
        /// "yyyyMMdd"(日本の日付) → ドル
        var days: [String: Double] = [:]
        var other: Entry = Entry()
    }

    private let lock = NSLock()
    private var store = Store()
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ai_cost_ledger.json")
    }()

    private init() {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Store.self, from: d) { store = s }
    }

    private static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }

    func record(_ u: CallUsage, model: String) {
        guard !u.isEmpty else { return }
        let usd = u.usd(model)
        let id = Self.drawingID
        lock.lock()
        func add(_ e: inout Entry) {
            e.usd += usd; e.calls += 1
            e.inputTokens += u.input + u.write5m + u.write1h + u.read
            e.outputTokens += u.output
            e.lastAt = Date()
        }
        if let id {
            var e = store.drawings[id.uuidString] ?? Entry()
            add(&e)
            store.drawings[id.uuidString] = e
        } else {
            add(&store.other)
        }
        store.days[Self.dayKey(Date()), default: 0] += usd
        let data = try? JSONEncoder().encode(store)
        lock.unlock()
        try? data?.write(to: url, options: .atomic)
        Task { @MainActor in CostBoard.shared.version += 1 }
    }

    /// v4.4.7: 読み取りにかかった時間を図面に足す
    func addSeconds(_ sec: Double, for id: UUID) {
        guard sec > 0 else { return }
        lock.lock()
        var e = store.drawings[id.uuidString] ?? Entry()
        e.seconds = (e.seconds ?? 0) + sec
        store.drawings[id.uuidString] = e
        let data = try? JSONEncoder().encode(store)
        lock.unlock()
        try? data?.write(to: url, options: .atomic)
        Task { @MainActor in CostBoard.shared.version += 1 }
    }

    /// v4.4.7: 「約2分10秒」「約45秒」
    static func timeText(_ sec: Double) -> String {
        let s = Int(sec.rounded())
        if s < 60 { return "約\(s)秒" }
        return "約\(s / 60)分\(s % 60)秒"
    }

    /// いま開いている図面(写真合わせの「AIに探してもらう」の費用をこの図面に付けるため)
    private var openID: UUID?
    var openDrawing: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return openID }
        set { lock.lock(); openID = newValue; lock.unlock() }
    }

    func entry(_ id: UUID) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        return store.drawings[id.uuidString]
    }

    func usdToday() -> Double {
        lock.lock(); defer { lock.unlock() }
        return store.days[Self.dayKey(Date())] ?? 0
    }

    func usdThisMonth() -> Double {
        let prefix = String(Self.dayKey(Date()).prefix(6))
        lock.lock(); defer { lock.unlock() }
        return store.days.filter { $0.key.hasPrefix(prefix) }.reduce(0) { $0 + $1.value }
    }

    /// 費用の記録がある図面の、1枚あたりの平均(ドル)と件数
    func averagePerDrawing() -> (usd: Double, count: Int) {
        lock.lock(); defer { lock.unlock() }
        let v = store.drawings.values.filter { $0.usd > 0 }
        guard !v.isEmpty else { return (0, 0) }
        return (v.reduce(0) { $0 + $1.usd } / Double(v.count), v.count)
    }

    func clear() {
        lock.lock()
        store = Store()
        lock.unlock()
        try? FileManager.default.removeItem(at: url)
        Task { @MainActor in CostBoard.shared.version += 1 }
    }

    // MARK: 円への換算(設定で変えられる)
    static var yenPerDollar: Double {
        get { let v = UserDefaults.standard.double(forKey: "yenPerDollar"); return v > 0 ? v : 155 }
        set { UserDefaults.standard.set(newValue, forKey: "yenPerDollar") }
    }
    static func text(_ usd: Double) -> String {
        let yen = usd * yenPerDollar
        let y = yen < 10 ? String(format: "%.1f", yen) : String(Int(yen.rounded()))
        return "約\(y)円($\(String(format: "%.2f", usd)))"
    }
}

/// 費用が増えたことを画面に知らせる
@MainActor
@Observable
final class CostBoard {
    static let shared = CostBoard()
    var version = 0
}

// MARK: - v4.2 読み取りが終わったら音で知らせる

/// 読み取りが終わったときの音(オン・オフは設定と最初の画面のスイッチ。UserDefaults "doneChimeOn"、初期値オン)。
///  - アプリを開いているとき: 控えめな「ポーン↑」の2音(約0.45秒)と軽い振動。失敗のときは低い音1回
///  - 別のアプリを見ているとき: 通知(標準の通知音)で知らせる
///  音はマナーモードでも鳴る(工場で気づけるように)。音量は控えめ(本体の音量に従う)
@MainActor
final class DoneChime {
    static let shared = DoneChime()
    nonisolated static let key = "doneChimeOn"
    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
    private var player: AVAudioPlayer?

    func done(success: Bool, title: String = "") {
        // v5.0.95: Claude のアプリで読むとき(初期値)は、アプリの音は鳴らさない(答えができたことは Claude の通知で知らせる)。
        //  アプリの中のAIで読むときだけ鳴らす
        guard InAppAI.isOn, Self.isOn else { return }
        if UIApplication.shared.applicationState == .active {
            play(success: success)
            UINotificationFeedbackGenerator().notificationOccurred(success ? .success : .error)
        } else {
            notify(success: success, title: title)
        }
    }

    /// スイッチを入れたときに1回鳴らして、音を確かめてもらう
    func preview() { play(success: true) }

    /// 別のアプリを見ているときの通知の許可を求める(スイッチを入れたとき・初めて読むとき)
    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(success: Bool, title: String) {
        let c = UNMutableNotificationContent()
        c.title = success ? "読み取りが終わりました" : "読み取りできませんでした"
        c.body = title.isEmpty ? "SHEET MASTERを開いて確かめてください" : title
        c.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    private func play(success: Bool) {
        // 成功: ラ(880Hz)→ミ(1318.5Hz) の上がる2音。失敗: 低いラ(440Hz)1音
        let notes: [(Double, Double)] = success ? [(880, 0.16), (1318.5, 0.30)] : [(440, 0.35)]
        let data = Self.wav(notes)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: data)
            p.volume = 0.5
            p.play()
            player = p
        } catch {
            AudioServicesPlaySystemSound(1057)
        }
    }

    /// 柔らかいチャイムの音(16bit・モノラル・44.1kHz の WAV)をその場で作る(音のファイルを足さないため)
    nonisolated static func wav(_ notes: [(Double, Double)]) -> Data {
        let rate = 44100.0
        var samples: [Int16] = []
        for (freq, dur) in notes {
            let n = Int(rate * dur)
            for i in 0..<n {
                let t = Double(i) / rate
                let attack = min(1, t / 0.01)          // 出だしのプツッという音を防ぐ
                let decay = exp(-t * 7)                // ベルのように自然に消える
                let tail = min(1, (dur - t) / 0.02)    // 終わりもなめらかに
                let v = (sin(2 * Double.pi * freq * t) + 0.25 * sin(4 * Double.pi * freq * t)) / 1.25
                let a = v * attack * decay * max(0, tail) * 0.7
                samples.append(Int16(max(-1, min(1, a)) * 32767))
            }
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let size = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + size)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44100); u32(44100 * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(size)
        for v in samples { u16(UInt16(bitPattern: v)) }
        return d
    }
}

// MARK: - v4.3.0 Google Gemini で読む(安い・速い)

/// 読み取りに使うAI(設定で切り替え)
enum AIProvider: String, CaseIterable, Identifiable {
    case claude, gemini
    var id: String { rawValue }
    var label: String { self == .claude ? "Claude" : "Google Gemini(安い・速い)" }
}

/// Gemini に図面の写真と指示文(sheetmaster-1)を送り、答えの JSON の文字列を受け取る。
///  答えは responseMimeType = application/json で、JSON だけが返る(前置きの文章が付かない)
struct GeminiReader {
    let apiKey: String
    let model: String
    /// v4.3.1: 考える量("low" 速い / "medium" 標準 / "high" 丁寧)
    var effort: String = "medium"

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 300
        c.timeoutIntervalForResource = 900
        return URLSession(configuration: c)
    }()

    func read(images: [PreparedImage], prompt: String) async throws -> String {
        guard !apiKey.isEmpty else { throw ClaudeError.noAPIKey }
        var parts: [[String: Any]] = []
        for img in images {
            parts.append(["text": "【\(img.label)】"])
            parts.append(["inline_data": ["mime_type": "image/jpeg", "data": img.jpeg.base64EncodedString()]])
        }
        parts.append(["text": prompt])

        func body(withThinking: Bool) -> [String: Any] {
            // v4.3.1: 考える分も上限に含まれるので、上限を大きめにする(料金は実際に使った分だけ)
            var gen: [String: Any] = ["responseMimeType": "application/json", "maxOutputTokens": 32768, "temperature": 0.2]
            if withThinking {
                // 考える量(モデルの世代で書き方が違う)
                // v4.3.3: 考えている途中の要約も流してもらう(includeThoughts)。
                //  考えている間も通信にデータが流れ続けるので、無言で切られない(要約は答えには使わない)
                if model.contains("gemini-3") {
                    gen["thinkingConfig"] = ["thinkingLevel": effort, "includeThoughts": effort != "low"] as [String: Any]
                } else if model.contains("2.5") {
                    let budget = effort == "low" ? 0 : (effort == "high" ? 8192 : 2048)
                    gen["thinkingConfig"] = ["thinkingBudget": budget, "includeThoughts": budget > 0] as [String: Any]
                }
            }
            return ["contents": [["role": "user", "parts": parts]], "generationConfig": gen]
        }

        // v4.3.2: 少しずつ受け取る(ストリーミング)。4.3.1 までは答えが全部できるまで通信が無言になり、
        //  考える量を増やすと待ちが長くなって「ネットワーク接続が切れました」になっていた。
        //  それでも通信が切れたときは、1回だけ自動で送り直す
        var useThinkingConfig = true
        var networkRetried = false
        var attempts = 0
        while attempts < 4 {
            attempts += 1
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse") else {
                throw ClaudeError.noToolResult("Gemini のモデル名が正しくありません: \(model)")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body(withThinking: useThinkingConfig))
            do {
                let (bytes, resp) = try await Self.session.bytes(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code != 200 {
                    var buf = Data()
                    for try await b in bytes { buf.append(b); if buf.count > 20000 { break } }
                    let obj = ((try? JSONSerialization.jsonObject(with: buf)) as? [String: Any])
                        ?? (((try? JSONSerialization.jsonObject(with: buf)) as? [[String: Any]])?.first ?? [:])
                    let err = obj["error"] as? [String: Any]
                    let msg = (err?["message"] as? String) ?? (String(data: buf.prefix(300), encoding: .utf8) ?? "")
                    // 考える量の指定に対応していないモデルなら、指定を外してすぐ送り直す
                    if code == 400, useThinkingConfig, msg.lowercased().contains("think") {
                        useThinkingConfig = false
                        continue
                    }
                    throw ClaudeError.http(code, "Gemini: " + msg)
                }
                var text = ""
                var finish = ""
                var usage: [String: Any]? = nil
                for try await line in bytes.lines {
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard let d = payload.data(using: .utf8),
                          let ev = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
                    if let u = ev["usageMetadata"] as? [String: Any] { usage = u }
                    let cands = ev["candidates"] as? [[String: Any]] ?? []
                    if let f = cands.first?["finishReason"] as? String, !f.isEmpty { finish = f }
                    let content = cands.first?["content"] as? [String: Any] ?? [:]
                    let ps = content["parts"] as? [[String: Any]] ?? []
                    for p in ps where (p["thought"] as? Bool) != true {
                        if let t = p["text"] as? String { text += t }
                    }
                }
                // 費用の記録(図面ごと・日ごと)
                if let u = usage {
                    var cu = CallUsage()
                    cu.input = (u["promptTokenCount"] as? NSNumber)?.intValue ?? 0
                    cu.output = ((u["candidatesTokenCount"] as? NSNumber)?.intValue ?? 0)
                        + ((u["thoughtsTokenCount"] as? NSNumber)?.intValue ?? 0)
                    CostLedger.shared.record(cu, model: model)
                }
                if finish == "MAX_TOKENS" { throw ClaudeError.truncated }
                if text.isEmpty {
                    if finish == "SAFETY" || finish == "PROHIBITED_CONTENT" { throw ClaudeError.refused }
                    throw ClaudeError.noToolResult("Gemini の答えが空でした(\(finish))")
                }
                return text
            } catch let e as ClaudeError {
                throw e
            } catch {
                if (error as? URLError)?.code == .cancelled || error is CancellationError { throw error }
                if !networkRetried {
                    networkRetried = true
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    continue
                }
                throw ClaudeError.network(error.localizedDescription)
            }
        }
        throw ClaudeError.network("Gemini に送れませんでした")
    }
}

// MARK: - v4.4.0 ツールも考える機能も使わず、JSON の文章だけを受け取る(初期の版と同じ速い送り方)

extension ClaudeClient {
    /// - thinkingBudget: v4.4.1。0 なら「考えない」とはっきり指定する。1024 以上なら、その量まで考えさせる
    func callPlainJSON(system: String, content: [[String: Any]], maxTokens: Int, thinkingBudget: Int = 0,
                       onProgress: ((Int) -> Void)? = nil) async throws -> [String: Any] {
        guard !apiKey.isEmpty else { throw ClaudeError.noAPIKey }
        var dropThinking = false
        var dropEffort = false
        func makeRequest() throws -> URLRequest {
            var body: [String: Any] = [
                "model": model,
                "max_tokens": maxTokens,
                "stream": true,
                "system": system + "\n\n【回答方法】JSON のオブジェクトを1つだけ返す。前後に説明の文章を書かない。```で囲まない。",
                "messages": [["role": "user", "content": content]]
            ]
            let tf = Self.thinkingFields(model: model, level: ThinkLevel.from(budget: thinkingBudget),
                                         dropThinking: dropThinking, dropEffort: dropEffort)
            for (k, v) in tf.fields { body[k] = v }
            // v5.0.0: 無料体験のときは中継サーバーへ送る(作者のキーは中継サーバーの中だけ)
            var req = URLRequest(url: AIEndpoint.messagesURL(apiKey: apiKey))
            req.httpMethod = "POST"
            AIEndpoint.authorize(&req, apiKey: apiKey)
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            return req
        }
        var lastError: Error = ClaudeError.network("unknown")
        var attempt = 0
        RetryLog.shared.reset()
        // v4.4.3: 途中まで受け取ってから失敗すると、そこまでの分も料金がかかる。
        //  混雑・通信切れでの送り直しは1回だけにする(4.4.2 までは最大3回で、3回分払うことがあった)
        while attempt < 2 {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt * 3) * 1_000_000_000) }
            do {
                return try await streamOnce(try makeRequest(), toolName: "", onProgress: onProgress)
            } catch ClaudeError.http(let code, let msg) {
                lastError = ClaudeError.http(code, msg)
                // 考える量の指定に対応していなければ、その項目だけ外してすぐ再送
                let lower = msg.lowercased()
                if code == 400, !dropEffort, lower.contains("effort") || lower.contains("output_config") { dropEffort = true; continue }
                if code == 400, !dropThinking, lower.contains("thinking") { dropThinking = true; continue }
                if [429, 500, 502, 503, 504, 529].contains(code) {
                    RetryLog.shared.add("混雑・サーバー(\(code))")
                    attempt += 1; continue
                }
                throw lastError
            } catch let e as ClaudeError {
                throw e
            } catch {
                if (error as? URLError)?.code == .cancelled || error is CancellationError { throw error }
                lastError = ClaudeError.network(error.localizedDescription)
                RetryLog.shared.add("通信切れ(" + error.localizedDescription + ")")
                attempt += 1
            }
        }
        throw lastError
    }
}


// MARK: - v4.4.2 考える量の指定(thinking / output_config)

extension ClaudeClient {
    /// - returns: fields = 送る内容に足す項目、thinkingOff = 本当に考えない(ツールの強制が使える)
    static func thinkingFields(model: String, level: ThinkLevel,
                               dropThinking: Bool, dropEffort: Bool) -> (fields: [String: Any], thinkingOff: Bool) {
        var out: [String: Any] = [:]
        let opus = model.lowercased().contains("opus")
        if level == .off && !opus {
            // Sonnet など: はっきり「考えない」
            if !dropThinking {
                out["thinking"] = ["type": "disabled"]
                return (out, true)
            }
            if !dropEffort { out["output_config"] = ["effort": "low"] }
            return (out, false)
        }
        // 考える(Opus 5.5 は「考えない」を指定できないので、off でも low にする)。
        //  考えている途中の要約も流してもらう(display: summarized。料金は同じ。通信が無言にならず、受信の字数も増える)
        let effort = level == .off ? "low" : level.rawValue
        if !dropThinking { out["thinking"] = ["type": "adaptive", "display": "summarized"] }
        if !dropEffort { out["output_config"] = ["effort": effort] }
        return (out, false)
    }
}
