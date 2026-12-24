import Foundation

/// Languages the verdict can be spoken in. Short sentences only, and the words for "take" and "skip" are chosen
/// to sound clearly different, since they are heard over traffic.
public enum VoiceLanguage: String, Codable, CaseIterable, Sendable {
    case en = "en-US", es = "es-MX", tr = "tr-TR", pt = "pt-BR", de = "de-DE", fr = "fr-FR", ru = "ru-RU",
         zh = "zh-CN", ko = "ko-KR", vi = "vi-VN", hi = "hi-IN", ar = "ar-001"

    /// The language's own name.
    public var name: String {
        switch self {
        case .en: return "English"
        case .es: return "Español"
        case .tr: return "Türkçe"
        case .pt: return "Português"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .ru: return "Русский"
        case .zh: return "中文"
        case .ko: return "한국어"
        case .vi: return "Tiếng Việt"
        case .hi: return "हिन्दी"
        case .ar: return "العربية"
        }
    }

    /// The first of the phone's languages we can speak, else English.
    public static func best(for preferred: [String]) -> VoiceLanguage {
        for p in preferred {
            let code = p.prefix { $0 != "-" && $0 != "_" }
            if let l = allCases.first(where: { $0.rawValue.prefix { $0 != "-" } == code }) { return l }
        }
        return .en
    }

    public func sentence(_ kind: Verdict.Kind, perHour: Int, minutes: Int?) -> String {
        func pick(_ take: String, _ skip: String, _ close: String) -> String {
            switch kind { case .take: return take; case .skip: return skip; case .close: return close }
        }
        let r = perHour
        switch self {
        case .en: return pick("Take it", "Skip", "Close call") + ". \(r) dollars an hour" + (minutes.map { ", \($0) minutes" } ?? "") + "."
        case .es: return pick("Acéptalo", "Déjalo pasar", "Está en el límite") + ". \(r) dólares la hora" + (minutes.map { ", \($0) minutos" } ?? "") + "."
        case .tr: return pick("Bunu al", "Boş ver", "Sınırda") + ". Saatte \(r) dolar" + (minutes.map { ", \($0) dakika" } ?? "") + "."
        case .pt: return pick("Aceite", "Deixe passar", "Está no limite") + ". \(r) dólares por hora" + (minutes.map { ", \($0) minutos" } ?? "") + "."
        case .de: return pick("Nimm ihn", "Lass es", "Grenzfall") + ". \(r) Dollar pro Stunde" + (minutes.map { ", \($0) Minuten" } ?? "") + "."
        case .fr: return pick("Accepte", "Laisse tomber", "C'est limite") + ". \(r) dollars de l'heure" + (minutes.map { ", \($0) minutes" } ?? "") + "."
        case .ru: return pick("Берите", "Пропустите", "На грани") + ". \(r) \(Self.ru(r, "доллар", "доллара", "долларов")) в час"
            + (minutes.map { ", \($0) \(Self.ru($0, "минута", "минуты", "минут"))" } ?? "") + "."
        case .zh: return pick("接单", "跳过", "可接可不接") + "。每小时\(r)美元" + (minutes.map { "，\($0)分钟" } ?? "") + "。"
        case .ko: return pick("받으세요", "넘기세요", "애매해요") + ". 시간당 \(r)달러" + (minutes.map { ", \($0)분" } ?? "") + "."
        case .vi: return pick("Nhận đơn", "Bỏ qua", "Lưng chừng") + ". \(r) đô la một giờ" + (minutes.map { ", \($0) phút" } ?? "") + "."
        case .hi: return pick("ले लो", "छोड़ दो", "सोच लो") + "। \(r) डॉलर प्रति घंटा" + (minutes.map { ", \($0) मिनट" } ?? "") + "।"
        case .ar: return pick("اقبل الطلب", "اتركه", "على الحد") + ". \(r) دولار في الساعة" + (minutes.map { "، \($0) دقيقة" } ?? "") + "."
        }
    }

    private static func ru(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let t = n % 10, h = n % 100
        if t == 1, h != 11 { return one }
        return (2...4).contains(t) && !(12...14).contains(h) ? few : many
    }
}

extension Verdict {
    public func spoken(in language: VoiceLanguage) -> String {
        let minutes = speaksMinutes ? realMinutes.map { Int($0.rounded()) } : nil
        return language.sentence(kind, perHour: max(0, Int(netPerHour.rounded())), minutes: minutes)
    }
    public var spoken: String { spoken(in: .en) }
}
