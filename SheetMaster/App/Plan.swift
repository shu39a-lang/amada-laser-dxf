import Foundation
import StoreKit
import Observation
import UserNotifications

// MARK: - v5.1.0 料金プラン(1週間の無料お試し → 月額・年額)
//
// ・ダウンロードは無料。新しい図面を作るには、月額または年額のプランに申し込む(アプリ内課金の自動更新サブスクリプション)。
// ・はじめての人は最初の1週間が無料。App Store の「お試しオファー(無料・1週間)」を使う。
//   お試しの日数・使ったことがあるかは Apple が数えるので、アプリの中では数えない。
// ・図面は、利用者の Claude のアプリで読む(写真と指示文を共有の画面で送り、答えをペーストする)。
//   アプリは図面をどこにも送らない。鍵(キー)も作者のサーバーも使わない(5.1.0 で外した)。
// ・すでに作った図面を見る・直す・DXFを作る・メールで送る、見本で試すのは、プランがなくても使える。

enum PlanConfig {
    /// App Store Connect で作ったサブスクリプションの製品ID(同じサブスクリプショングループに入れる)
    static let monthlyID = "sheetmaster.pro.monthly"
    static let yearlyID = "sheetmaster.pro.yearly"
    static var productIDs: [String] { [monthlyID, yearlyID] }
    /// 説明に出す料金(実際の料金は App Store Connect で決める。変えたらここも直す)
    static let monthlyPriceText = "2,500円"
    static let yearlyPriceText = "25,000円"
    /// 無料のお試し(App Store Connect のお試しオファーと合わせる)
    static let trialText = "1週間"
    /// Apple 標準の利用規約(アプリの利用規約・プライバシーポリシーは LegalText)
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/jp/terms.html")!
}

@MainActor
@Observable
final class PlanStore {
    static let shared = PlanStore()

    var products: [Product] = []
    var isSubscribed = false
    var activeProductID: String?
    /// 無料のお試しの期間中か
    var inTrial = false
    /// 今の期間が終わる日(お試し中は、お試しが終わる日)
    var expiresAt: Date?
    /// 次も自動で更新されるか(解約の手続きをすると false)
    var willRenew = true
    /// お試しをまだ使っていないか(App Store の答え。分かるまでは使っていないとみなす)
    var trialAvailable = true
    var productsError: String?
    var purchasing = false
    /// 購入の状態を1回でも確かめたか(起動してすぐは、申し込み済みの人にプランの画面を出さない)
    private var checked = false

    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    /// 新しい図面を作れる
    var canCreateDrawing: Bool { isSubscribed || !checked }

    var monthly: Product? { products.first { $0.id == PlanConfig.monthlyID } }
    var yearly: Product? { products.first { $0.id == PlanConfig.yearlyID } }

    /// お試しが終わるまでの日数(その日のうちに終わるときは0)
    var trialDaysLeft: Int? {
        guard inTrial, let e = expiresAt else { return nil }
        let c = Calendar.current
        return max(0, c.dateComponents([.day], from: c.startOfDay(for: Date()), to: c.startOfDay(for: e)).day ?? 0)
    }

    var statusText: String {
        if isSubscribed, !willRenew, let e = expiresAt { return "解約済み(\(Self.dateText(e))まで使えます)" }
        if inTrial {
            guard let d = trialDaysLeft else { return "無料お試し中" }
            return d == 0 ? "無料お試し中(今日まで)" : "無料お試し中(あと\(d)日)"
        }
        if isSubscribed { return activeProductID == PlanConfig.yearlyID ? "年額プランをご利用中" : "月額プランをご利用中" }
        return trialAvailable ? "\(PlanConfig.trialText)無料でお試しいただけます" : "プランに申し込むと図面を作れます"
    }

    /// アプリの起動時に1回呼ぶ
    func start() {
        guard updatesTask == nil else { return }
        AIAccess.removeOldKeys()
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let t) = update { await t.finish() }
                await self?.refresh()
            }
        }
        Task {
            await refresh()
            await loadProducts()
        }
    }

    func loadProducts() async {
        do {
            let list = try await Product.products(for: PlanConfig.productIDs)
            products = list.sorted { $0.price < $1.price }
            productsError = list.isEmpty ? "プランの情報を読み込めませんでした。電波を確かめて、しばらくしてから開き直してください。" : nil
            await checkTrial()
        } catch {
            productsError = "プランの情報を読み込めませんでした(\(error.localizedDescription))"
        }
    }

    /// お試しをまだ使っていないかを App Store に聞く
    private func checkTrial() async {
        // お試しオファーが付いている商品だけを見る(App Store Connect で付け忘れたときに「無料」と出さない)
        let subs = products.compactMap(\.subscription).filter { $0.introductoryOffer?.paymentMode == .freeTrial }
        guard let sub = subs.first else {
            if !products.isEmpty { trialAvailable = false }
            return
        }
        trialAvailable = await sub.isEligibleForIntroOffer
    }

    /// その商品に付いている無料のお試しの長さ(付いていない・もう使ったときは nil)
    func trialPeriodText(_ p: Product) -> String? {
        guard trialAvailable, let offer = p.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let n = offer.period.value * offer.periodCount
        switch offer.period.unit {
        case .day: return n == 7 ? "1週間" : "\(n)日間"
        case .week: return "\(n)週間"
        case .month: return "\(n)か月"
        case .year: return "\(n)年"
        @unknown default: return nil
        }
    }

    func refresh() async {
        var active: Transaction?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil,
                  PlanConfig.productIDs.contains(t.productID) else { continue }
            if let a = active, (a.expirationDate ?? .distantPast) > (t.expirationDate ?? .distantPast) { continue }
            active = t
        }
        activeProductID = active?.productID
        expiresAt = active?.expirationDate
        inTrial = active?.offerType == .introductory
        var renew = true
        if let g = active?.subscriptionGroupID, let list = try? await Product.SubscriptionInfo.status(for: g) {
            for st in list {
                guard case .verified(let r) = st.renewalInfo, r.currentProductID == active?.productID else { continue }
                renew = r.willAutoRenew
            }
        }
        willRenew = renew
        isSubscribed = active != nil
        checked = true
        if isSubscribed { trialAvailable = false }
        await TrialReminder.update(endsAt: inTrial && willRenew ? expiresAt : nil)
    }

    nonisolated static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日"
        return f.string(from: d)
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
                await TrialReminder.askPermission()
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
}

// MARK: - v5.1.1 お試しが終わる前のお知らせ

/// お試しが終わる2日前に、iPhone の通知で1回だけ知らせる(アプリを開いていなくても届く。どこにも送信しない)
enum TrialReminder {
    static let daysBefore = 2
    private static let id = "trialEnd"

    /// 申し込んだ直後に、通知の許可を聞く(許可しなくても使える。その場合は最初の画面の帯で知らせる)
    static func askPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// お試しが終わる日に合わせて予約し直す。お試し中でない・解約済みのときは予約を消す
    @MainActor static func update(endsAt: Date?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard let end = endsAt,
              let day = Calendar.current.date(byAdding: .day, value: -daysBefore, to: end), day > Date() else { return }
        let c = UNMutableNotificationContent()
        c.title = "無料のお試しは \(PlanStore.dateText(end)) に終わります"
        c.body = "続けてお使いになる場合は、手続きはいりません(料金がかかります)。続けない場合は、終わる24時間前までに解約してください。すでに解約したかたは、そのままで大丈夫です。"
        c.sound = .default
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: day)
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }
}

enum AIAccessError: LocalizedError {
    case needPlan
    /// アプリの中で直接読む方法は 5.1.0 で外した(画面からは呼ばれない)
    case unavailable

    var errorDescription: String? {
        switch self {
        case .needPlan:
            return "新しい図面を作るには、プランへのお申し込みが必要です。はじめてのかたは、最初の\(PlanConfig.trialText)を無料でお試しいただけます。"
        case .unavailable:
            return "「Claudeで読む」をお使いください。"
        }
    }
}

/// v5.1.0: アプリの中で直接読む方法は外した。残っている読み取りの部品がここを通っても、必ず止まる(どこにも送らない)
@MainActor
enum AIAccess {
    static func claudeKey(_ store: AppStore) async throws -> String { throw AIAccessError.unavailable }

    /// 前の版(テスト)で端末に保存した鍵を消す
    static func removeOldKeys() {
        for k in ["claude_api_key", "gemini_api_key", "trial_install_id", "free_drawings_used"] { Keychain.write(k, value: "") }
        UserDefaults.standard.removeObject(forKey: "inAppAIOn")
    }
}
