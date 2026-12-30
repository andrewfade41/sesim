import Foundation
import Speech

/// Kayıtlarım'daki bir kaydın ilk iki kelimesini, ad önerisi olarak çıkarır.
/// Yalnızca **cihaz üzerindeki** konuşma tanıma kullanılır: ses hiçbir sunucuya gönderilmez.
/// Desteklenmiyorsa ya da izin verilmezse nil döner.
enum ClipTranscriber {
    private static let locale = Locale(identifier: "tr-TR")

    static func transcribe(_ wav: URL, done: @escaping (String?) -> Void) {
        guard let rec = SFSpeechRecognizer(locale: locale), rec.supportsOnDeviceRecognition else { done(nil); return }
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else { DispatchQueue.main.async { done(nil) }; return }
            let req = SFSpeechURLRecognitionRequest(url: wav)
            req.requiresOnDeviceRecognition = true
            req.shouldReportPartialResults = false
            var finished = false
            func finish(_ s: String?) {
                DispatchQueue.main.async { if !finished { finished = true; done(s.flatMap(firstTwoWords)) } }
            }
            let task = rec.recognitionTask(with: req) { result, error in
                if let r = result, r.isFinal { finish(r.bestTranscription.formattedString) }
                else if error != nil { finish(nil) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { task.cancel(); finish(nil) }
        }
    }

    static func firstTwoWords(_ text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace }).prefix(2).map(String.init)
        guard let first = words.first else { return nil }
        let head = String(first.prefix(1)).uppercased(with: locale) + first.dropFirst()
        return ([head] + words.dropFirst()).joined(separator: " ")
    }
}
