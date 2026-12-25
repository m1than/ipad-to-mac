import Foundation

/// Язык интерфейса. Основной — английский; журнал и терминал всегда на английском.
enum Language: String, CaseIterable {
    case en, ru

    /// nil — ещё не выбирали: спросим при первом запуске.
    static var chosen: Language? {
        get { Profiles.defaults.string(forKey: "language").flatMap(Language.init) }
        set { Profiles.defaults.set(newValue?.rawValue, forKey: "language") }
    }
    static var current: Language { chosen ?? .en }

    var title: String {
        switch self {
        case .en: "English"
        case .ru: "Русский"
        }
    }
}

/// Строка на обоих языках: язык можно сменить, когда она уже на экране.
struct Phrase: Equatable {
    let en: String
    let ru: String
    init(_ en: String, _ ru: String) {
        self.en = en
        self.ru = ru
    }
    var text: String { Language.current == .ru ? ru : en }
}

func t(_ en: String, _ ru: String) -> String { Phrase(en, ru).text }
