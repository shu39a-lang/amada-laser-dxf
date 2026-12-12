import Foundation
import StoreKit
import DeviceCheck
import Observation

// MARK: - v5.0.0 料金プラン・無料体験・AIの使い方
//
// ・ダウンロードは無料。最初の5件(図面)は無料で作れる。
//   そのときの自動読み取りは、アプリ作者の中継サーバー(trial-relay)を通して、作者のキーで読む。
//   作者のキーは中継サーバーの中にだけあり、iPhoneには届かない。
// ・続けて使うには、月額または年額のプラン(アプリ内課金の自動更新サブスクリプション)。
//   プラン中の自動読み取りは、利用者が自分で用意した Claude(Anthropic)の APIキーで読む。
//   AIの料金は Anthropic から利用者に直接請求される。
// ・TestFlight・開発中の版(サンドボックス)は、プランなしで自分のキーを使える(作者の試験用)。
// ・すでに作った図面を見る・直す・DXFを作る・メールで送るのは、プランがなくても使える。

enum PlanConfig {
    /// App Store Connect で作るサブスクリプションの製品ID(同じサブスクリプショングループに入れる)
    static let monthlyID = "sheetmaster.pro.monthly"
    static let yearlyID = "sheetmaster.pro.yearly"
    static var productIDs: [String] { [monthlyID, yearlyID] }
    /// 無料で作れる図面の数
    static let freeDrawings = 5
    /// v5.0.11: 説明に出す料金(実際の料金は App Store Connect で決める。変えたらここも直す)
    static let monthlyPriceText = "3,500円"
    static let yearlyPriceText = "35,000円"
    /// 中継サーバーのアドレス(deploy-trial-relay.sh の最後に出る https://…run.app)。空なら無料の自動読み取りは使えない
    static let trialRelayURL = ""
    /// 利用規約(Apple 標準の利用規約)とプライバシーポリシー
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let privacyURL = URL(string: "https://github.com/shu39a-lang/amada-laser-dxf/blob/gh-pages/privacy.md")!
    /// 末尾の「/」を除いた中継サーバーのアドレス
    static var trialBaseURL: String {
        var s = trialRelayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
    /// Claude の APIキーを作る所
    static let anthropicConsoleURL = URL(string: "https://console.anthropic.com/")!
}

@MainActor
@Observable
final class PlanStore {
    static let shared = PlanStore()

    var products: [Product] = []
    var isSubscribed = false
    var activeProductID: String?
    /// TestFlight・開発中の版
    var isTestBuild = false
    var productsError: String?
    var purchasing = false
    /// 無料で作った図面の数(アプリを入れ直しても残るよう Keychain に入れる)
    var freeUsed: Int = Int(Keychain.read(PlanStore.freeUsedKey) ?? "") ?? 0
    /// 中継サーバーが知らせた、無料の自動読み取りの残り回数
    var trialServerRemaining: Int?
    /// v5.0.11: テスト版で「販売版と同じ動き」(無料5件 → 使い切ったらプランの画面)を試す
    var simulateSale: Bool = UserDefaults.standard.bool(forKey: "simulateSale") {
        didSet { UserDefaults.standard.set(simulateSale, forKey: "simulateSale") }
    }
    /// テスト版で、プランなしで使える状態(「販売版と同じ動き」を選んでいないとき)
    var testBypass: Bool { isTestBuild && !simulateSale }

    private static let freeUsedKey = "free_drawings_used"
    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    var freeRemaining: Int { max(0, PlanConfig.freeDrawings - freeUsed) }
    /// 自分のキーで読み取れる(プラン中、またはテスト版)
    var ownKeysAllowed: Bool { isSubscribed || testBypass }
    /// 新しい図面を作れる
    var canCreateDrawing: Bool { ownKeysAllowed || freeRemaining > 0 }

    var statusText: String {
        if isSubscribed { return activeProductID == PlanConfig.yearlyID ? "年額プランをご利用中" : "月額プランをご利用中" }
        if testBypass { return "テスト版(TestFlight)のため、プランなしで使えます" }
        return freeRemaining > 0 ? "無料体験中:あと\(freeRemaining)件の図面を無料で作れます" : "無料の\(PlanConfig.freeDrawings)件を使い切りました"
    }

    /// アプリの起動時に1回呼ぶ
    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let t) = update { await t.finish() }
                await self?.refresh()
            }
        }
        Task {
            await detectTestBuild()
            await refresh()
            await loadProducts()
        }
    }

    func detectTestBuild() async {
        #if DEBUG
        isTestBuild = true
        #else
        if let result = try? await AppTransaction.shared, case .verified(let app) = result {
            isTestBuild = app.environment != .production
        }
        #endif
    }

    func loadProducts() async {
        do {
            let list = try await Product.products(for: PlanConfig.productIDs)
            products = list.sorted { $0.price < $1.price }
            productsError = list.isEmpty ? "プランの情報を読み込めませんでした。電波を確かめて、しばらくしてから開き直してください。" : nil
        } catch {
            productsError = "プランの情報を読み込めませんでした(\(error.localizedDescription))"
        }
    }

    func refresh() async {
        var active: String?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil,
                  PlanConfig.productIDs.contains(t.productID) else { continue }
            if let exp = t.expirationDate, exp < Date() { continue }
            active = t.productID
        }
        activeProductID = active
        isSubscribed = active != nil
    }

    /// 購入する。うまくいかなかったときは理由を返す(取り消しは nil)
    func purchase(_ product: Product) async -> String? {
        purchasing = true
        defer { purchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let t) = verification else { return "購入を確かめられませんでした。「購入を復元」を押してください" }
                await t.finish()
                await refresh()
                return nil
            case .userCancelled:
                return nil
            case .pending:
                return "購入の承認待ちです。承認されると使えるようになります"
            @unknown default:
                return nil
            }
        } catch {
            return "購入できませんでした(\(error.localizedDescription))"
        }
    }

    func restore() async -> String {
        do {
            // アプリの「AppStore」(図面の保存)と名前が同じなので、StoreKit のものを明示する
            try await StoreKit.AppStore.sync()
            await refresh()
            return isSubscribed ? "購入を復元しました" : "復元できるプランが見つかりませんでした"
        } catch {
            return "復元できませんでした(\(error.localizedDescription))"
        }
    }

    /// 新しい図面を1件作ったときに呼ぶ(無料体験中だけ数える)
    func countNewDrawing() {
        guard !ownKeysAllowed else { return }
        freeUsed += 1
        Keychain.write(Self.freeUsedKey, value: String(freeUsed))
    }

    /// v5.0.11: テスト版だけ。無料の件数を0件使った状態に戻す(販売版の動きを何度も試すため)
    func resetFreeForTest() {
        guard isTestBuild else { return }
        freeUsed = 0
        trialServerRemaining = nil
        Keychain.write(Self.freeUsedKey, value: "0")
    }

    /// 中継サーバーで無料分が尽きたと分かったとき
    func markTrialUsedUp() {
        trialServerRemaining = 0
        if freeUsed < PlanConfig.freeDrawings {
            freeUsed = PlanConfig.freeDrawings
            Keychain.write(Self.freeUsedKey, value: String(freeUsed))
        }
    }
}

// MARK: - AIを使うときの鍵(自分のキー、または無料体験の受付)

enum AIAccessError: LocalizedError {
    case needConsent
    case needPlan
    case needOwnKey
    case trialUnavailable
    case deviceNotSupported
    case server(String)

    var errorDescription: String? {
        switch self {
        case .needConsent:
            return "図面の写真をAIに送る前に、同意の確認が必要です。もう一度「読み取る」を押してください。"
        case .needPlan:
            return "無料の\(PlanConfig.freeDrawings)件を使い切りました。続けて使うには、月額\(PlanConfig.monthlyPriceText)か年額\(PlanConfig.yearlyPriceText)のプランに申し込んでください。"
        case .needOwnKey:
            return "自動読み取りには、ご自分の Claude の APIキーが必要です。設定の「Claude APIキー」に入れてください(作り方は設定の「プラン」に書いてあります)。"
        case .trialUnavailable:
            return "無料の自動読み取りは、ただいま準備中です。「Claudeで読む」(Claudeのチャットで読ませる方法)をお使いください。"
        case .deviceNotSupported:
            return "この端末では無料の自動読み取りを使えません(実機の iPhone でお使いください)。"
        case .server(let m):
            return m
        }
    }
}

@MainActor
enum AIAccess {
    /// 図面の写真を Anthropic(Claude)に送ることへの同意(App Store の決まり 5.1.2)
    static let consentKey = "aiSendConsent"
    static var hasConsent: Bool { UserDefaults.standard.bool(forKey: consentKey) }
    static let consentText = "自動読み取りでは、選んだ図面の写真と読み取りの指示を、Anthropic社のAI「Claude」に送って読み取ります。無料体験の間はアプリ作者の中継サーバーを通して送ります(写真はサーバーに保存しません)。送った内容は読み取りにだけ使われます。よろしいですか?"

    /// 読み取りに使う鍵を返す。無料体験中は中継サーバーの受付(「trial:」で始まる)を返す
    static func claudeKey(_ store: AppStore) async throws -> String {
        guard hasConsent else { throw AIAccessError.needConsent }
        let plan = PlanStore.shared
        let own = store.apiKey
        if plan.ownKeysAllowed {
            if !own.isEmpty { return own }
            if plan.isSubscribed { throw AIAccessError.needOwnKey }
            // テスト版でキーが無いときは、無料体験の受付で読む
        } else if plan.isTestBuild && !own.isEmpty {
            // v5.0.11: テスト版で「販売版と同じ動き」を試すときの無料体験は、作者のキー(設定に入れたキー)で読む
            return own
        }
        return AIEndpoint.trialPrefix + (try await TrialRelay.session())
    }
}

/// ClaudeClient が送り先と鍵を決めるのに使う
enum AIEndpoint {
    static let trialPrefix = "trial:"

    static func isTrial(_ key: String) -> Bool { key.hasPrefix(trialPrefix) }

    static func messagesURL(apiKey: String) -> URL {
        if isTrial(apiKey) { return URL(string: PlanConfig.trialBaseURL + "/v1/messages")! }
        return URL(string: "https://api.anthropic.com/v1/messages")!
    }

    static func authorize(_ req: inout URLRequest, apiKey: String) {
        if isTrial(apiKey) {
            req.setValue(String(apiKey.dropFirst(trialPrefix.count)), forHTTPHeaderField: "x-trial-session")
        } else {
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        }
    }
}

// MARK: - 無料体験の中継サーバー

@MainActor
enum TrialRelay {
    static var baseURL: String { PlanConfig.trialBaseURL }
    static var available: Bool { !baseURL.isEmpty }

    /// この端末(このアプリ)の番号。アプリを入れ直しても同じになるよう Keychain に入れる
    static var installID: String {
        if let v = Keychain.read("trial_install_id"), !v.isEmpty { return v }
        let v = UUID().uuidString
        Keychain.write("trial_install_id", value: v)
        return v
    }

    /// 受付は30分使える。同じ図面の読み取り(部品の洗い出し → 展開など)は1つの受付で済ませる
    private static var cached: (token: String, expires: Date)?

    static func session() async throws -> String {
        if let c = cached, c.expires > Date().addingTimeInterval(120) { return c.token }
        guard available else { throw AIAccessError.trialUnavailable }
        guard DCDevice.current.isSupported else { throw AIAccessError.deviceNotSupported }
        let deviceToken = try await DCDevice.current.generateToken().base64EncodedString()
        #if DEBUG
        let development = true
        #else
        let development = false
        #endif
        var req = URLRequest(url: URL(string: baseURL + "/v1/trial/start")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "installId": installID, "deviceToken": deviceToken, "development": development
        ])
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AIAccessError.server("無料体験の受付につながりませんでした。電波を確かめて、もう一度押してください。")
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        switch code {
        case 200:
            guard let token = obj["session"] as? String else { throw AIAccessError.server("無料体験の受付の答えが正しくありません") }
            let minutes = (obj["minutes"] as? Int) ?? 30
            cached = (token, Date().addingTimeInterval(Double(minutes) * 60))
            PlanStore.shared.trialServerRemaining = obj["remaining"] as? Int
            return token
        case 402:
            PlanStore.shared.markTrialUsedUp()
            throw AIAccessError.needPlan
        case 403:
            throw AIAccessError.server("この端末を確かめられませんでした。App Store から入れたアプリでお試しください。")
        case 503 where (obj["error"] as? String) == "trial_paused":
            // v5.0.64: 中継サーバーの費用の上限(1日・1か月)に達した
            throw AIAccessError.server((obj["message"] as? String) ?? "無料体験の受付は、ただいま休止しています。しばらくしてからお試しください。")
        default:
            throw AIAccessError.server("無料体験の受付でエラーが起きました(\(code))。しばらくしてからもう一度押してください。")
        }
    }
}
