import Foundation
import WebKit

/// Why the launcher could not read a save out of the running game.
enum SaveReadFailure: Error, Equatable {
    /// The page has not finished booting SugarCube/DoL yet.
    case notReady
    /// The game refuses to save in the current scene (`Config.saves.isAllowed`).
    case disallowed
    /// Ironman mode allows the autosave only.
    case ironman
    /// `Save.serialize()` returned a non-string or an empty string.
    case empty
    /// The game threw while serialising; the string is the game's message.
    case game(String)
    /// The WKWebView transfer failed; the string is the system message.
    case bridge(String)

    var message: String {
        switch self {
        case .notReady:
            return "Игра ещё загружается, сохранение пока недоступно. Подожди несколько секунд и попробуй снова."
        case .disallowed:
            return "В этой сцене игра запрещает сохранение. Вернись в обычную игру и повтори."
        case .ironman:
            return "В режиме Железного Человека игра разрешает только автосохранение."
        case .empty:
            return "Игра вернула пустое сохранение."
        case .game(let text):
            return "Игра не смогла подготовить сохранение: \(text)"
        case .bridge(let text):
            return "Не удалось получить сохранение из игры: \(text)"
        }
    }
}

/// Pulls a save out of the game page in slices.
///
/// Two things matter here:
///
/// 1. `Save` is **not** a page global in DoL: SugarCube's engine keeps it in its
///    own closure, and only the story JavaScript exposes it, as
///    `window.SerializeGame` (= `Save.serialize`). Calling `Save.serialize()`
///    from the launcher throws `ReferenceError: Save is not defined`.
/// 2. A save is megabytes long, and WKWebView may hand back an empty result for
///    such a large JavaScript string. So the text is parked on
///    `window.__dolLauncherSave`, its length is checked, and the save is read
///    back in `chunkSize` pieces that are joined and verified in Swift.
final class SaveReader {
    static let chunkSize = 128 * 1024

    static let probeScript = """
    (function () {
        try {
            let serialize = window.SerializeGame;
            if (typeof serialize !== "function") {
                serialize = (window.Save && typeof window.Save.serialize === "function")
                    ? window.Save.serialize
                    : null;
            }
            if (typeof serialize !== "function") {
                return { ok: false, reason: "notReady" };
            }
            if (window.V && window.V.ironmanmode) {
                return { ok: false, reason: "ironman" };
            }
            const settings = window.Config && window.Config.saves;
            if (settings && typeof settings.isAllowed === "function") {
                let allowed = false;
                try {
                    allowed = settings.isAllowed();
                } catch (error) {
                    allowed = false;
                }
                if (!allowed) {
                    return { ok: false, reason: "disallowed" };
                }
            }
            const text = serialize();
            if (typeof text !== "string" || text.length === 0) {
                return { ok: false, reason: "empty" };
            }
            window.__dolLauncherSave = text;
            return { ok: true, length: text.length };
        } catch (error) {
            return { ok: false, reason: "game", message: String((error && error.message) || error) };
        }
    })();
    """

    private let webView: WKWebView
    private var completion: ((Result<String, SaveReadFailure>) -> Void)?
    private var ranges: [Range<Int>] = []
    private var index = 0
    private var text = ""

    init(webView: WKWebView) {
        self.webView = webView
    }

    /// Slices `length` into chunk-sized ranges; the last one may be shorter.
    static func chunkRanges(length: Int, chunkSize: Int = SaveReader.chunkSize) -> [Range<Int>] {
        guard length > 0, chunkSize > 0 else { return [] }
        var ranges: [Range<Int>] = []
        var start = 0
        while start < length {
            let end = min(start + chunkSize, length)
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }

    func read(_ completion: @escaping (Result<String, SaveReadFailure>) -> Void) {
        self.completion = completion
        webView.evaluateJavaScript(Self.probeScript) { result, error in
            if let error {
                self.finish(.failure(.bridge(error.localizedDescription)))
                return
            }
            guard let payload = result as? [String: Any],
                  let ok = payload["ok"] as? Bool else {
                self.finish(.failure(.bridge("игра не ответила на запрос")))
                return
            }
            guard ok else {
                self.finish(.failure(Self.failure(from: payload)))
                return
            }
            guard let length = payload["length"] as? Int, length > 0 else {
                self.finish(.failure(.empty))
                return
            }
            self.ranges = Self.chunkRanges(length: length)
            self.index = 0
            self.text = ""
            self.fetchNext()
        }
    }

    private func fetchNext() {
        guard index < ranges.count else {
            finish(.success(text))
            return
        }
        let range = ranges[index]
        let script = "window.__dolLauncherSave.substring(\(range.lowerBound), \(range.upperBound))"
        webView.evaluateJavaScript(script) { result, error in
            if let error {
                self.finish(.failure(.bridge(error.localizedDescription)))
                return
            }
            guard let piece = result as? String, piece.utf16.count == range.count else {
                self.finish(.failure(.bridge("кусок сохранения пришёл не целиком")))
                return
            }
            self.text += piece
            self.index += 1
            self.fetchNext()
        }
    }

    private func finish(_ result: Result<String, SaveReadFailure>) {
        webView.evaluateJavaScript("window.__dolLauncherSave = null;") { _, _ in }
        let handler = completion
        completion = nil
        handler?(result)
    }

    /// Maps the probe's `reason` to a failure the UI can explain.
    static func failure(from payload: [String: Any]) -> SaveReadFailure {
        switch payload["reason"] as? String {
        case "notReady": return .notReady
        case "disallowed": return .disallowed
        case "ironman": return .ironman
        case "empty": return .empty
        case "game":
            let text = payload["message"] as? String ?? "неизвестная ошибка"
            return .game(text)
        default:
            return .bridge("игра ответила непонятно")
        }
    }
}
