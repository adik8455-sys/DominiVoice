import SwiftUI
import Speech
import AVFoundation
import AudioToolbox

struct ScoreEntry: Identifiable, Codable {
    let id = UUID()
    let playerIndex: Int
    let playerName: String
    let points: Int
    let note: String
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case he = "he"
    case ru = "ru"
    case en = "en"
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .he: return "עברית"
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
}

struct CustomCommand: Identifiable, Codable {
    var id = UUID()
    var phrase: String
    var actionType: String // "addPoints", "readScore", "resetGame", "newRound"
    var points: Int
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    // משתתפים: 2, 3 או 4
    @Published var playerCount: Int = 2 {
        didSet {
            if starterIndex >= playerCount { starterIndex = 0 }
        }
    }
    @Published var names: [String] = ["זוג א׳", "זוג ב׳", "שחקן 3", "שחקן 4"]
    @Published var scores: [Int] = [0, 0, 0, 0]
    @Published var seriesWins: [Int] = [0, 0, 0, 0]
    @Published var seriesTotalPoints: [Int] = [0, 0, 0, 0]
    @Published var history: [ScoreEntry] = []
    
    // ניהול תור התחלה (שרביט הפתיחה)
    @Published var starterIndex: Int = 0
    @Published var hasChosenStarter: Bool = false
    @Published var clockwiseDirection: Bool = true
    
    // רשימת שמות קבוצות/שחקנים שמורה לבחירה מהירה
    @Published var savedRoster: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי", "דני", "יוסי"]
    
    // הגדרות
    @Published var language: AppLanguage = .he {
        didSet { updateRecognizerLocale() }
    }
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var announceEvery50: Bool = true
    @Published var roundToFive: Bool = true
    @Published var playTrumpetOnWin: Bool = true
    @Published var musicMode: Bool = false
    
    // עיצוב וצבעים
    @Published var isDarkMode: Bool = true
    @Published var useCustomBg: Bool = false
    @Published var customBgColor: Color = Color(red: 0.08, green: 0.12, blue: 0.18)
    @Published var playerColors: [Color] = [.blue, .green, .orange, .purple]
    @Published var fullScreenScale: Double = 1.0
    
    // ווליום הקראה עצמאי (0.1 - 1.0)
    @Published var speechVolume: Float = 1.0
    
    // פקודות מותאמות אישית
    @Published var customCommands: [CustomCommand] = [
        CustomCommand(phrase: "דאבל", actionType: "addPoints", points: 20),
        CustomCommand(phrase: "סגירה", actionType: "addPoints", points: 30)
    ]
    
    // שמע וזיהוי דיבור
    @Published var isListening: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winMessage: String = ""
    @Published var isFullScreenGame: Bool = false
    
    private var speechRecognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale(identifier: "he-IL"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var isSpeakingNow: Bool = false
    
    override init() {
        super.init()
        speechRecognizer?.delegate = self
        requestPermissions()
    }
    
    func tr(_ key: String) -> String {
        switch language {
        case .he:
            switch key {
            case "title": return "🎲 דומינו קולי"
            case "startGame": return "התחל משחק (מסך מלא)"
            case "exitFull": return "יציאה"
            case "seriesBalance": return "🏆 מאזן סדרה"
            case "readScore": return "הקרא ניקוד"
            case "readSeries": return "הקרא סדרה"
            case "totalSeriesPts": return "סך נקודות סדרה"
            case "resetSeries": return "אפס סדרה"
            case "resetSeriesConfirm": return "האם לאפס את מאזן הניצחונות ואת סך כל הנקודות בסדרה?"
            case "cancel": return "ביטול"
            case "confirm": return "אפס"
            case "newRound": return "סבב חדש"
            case "starterTag": return "מתחיל (5:5)"
            case "setStarter": return "סמן כמתחיל ראשון"
            case "startListen": return "הפעל האזנה קולית"
            case "stopListen": return "האזנה פעילה (השהה)"
            case "undo": return "בטל מהלך"
            case "newGame": return "משחקון חדש"
            case "history": return "📜 היסטוריית ניקוד"
            case "settings": return "הגדרות"
            case "close": return "סגור"
            case "secGame": return "חוקי משחק ומשתתפים"
            case "playerCount": return "כמות משתתפים"
            case "targetScore": return "יעד ניצחון"
            case "roundFive": return "עיגול אוטומטי ל-5"
            case "turnOrderSec": return "סדר ישיבה ושרביט התחלה"
            case "clockwiseToggle": return "כיוון סבב: עם כיוון השעון"
            case "counterClockwiseToggle": return "כיוון סבב: נגד כיוון השעון"
            case "flipDirBtn": return "הפוך כיוון סבב"
            case "dragHint": return "גרור את השמות לסידור סדר הישיבה:"
            case "rosterSec": return "רשימת שמות שמורה"
            case "addRosterPlaceholder": return "הוסף שם חדש לרשימה..."
            case "voiceSec": return "שמע והקראה קולית"
            case "voiceFeedback": return "הקראה קולית ברמקול"
            case "announce50": return "עדכון אוטומטי כל 50 נקודות"
            case "trumpetWin": return "חצוצרות ניצחון בסיום"
            case "speechVol": return "עוצמת הקראה (נפרד מהטלפון)"
            case "musicMode": return "מצב מוזיקה (YouTube)"
            case "designSec": return "עיצוב, צבעים ומסך מלא"
            case "darkMode": return "מצב כהה (לילה)"
            case "customBgToggle": return "צבע רקע מותאם אישית"
            case "pickBgColor": return "בחר צבע רקע"
            case "fullScale": return "גודל משבצות במסך מלא"
            case "langSec": return "שפה / Language / Язык"
            case "customCmdSec": return "פקודות קוליות אישיות"
            case "winTitle": return "🏆 סיום משחקון!"
            default: return key
            }
        case .ru:
            switch key {
            case "title": return "🎲 Голосовое Домино"
            case "startGame": return "Начать игру (Весь экран)"
            case "exitFull": return "Выход"
            case "seriesBalance": return "🏆 Счёт серии"
            case "readScore": return "Озвучить счёт"
            case "readSeries": return "Озвучить серию"
            case "totalSeriesPts": return "Всего очков серии"
            case "resetSeries": return "Сброс серии"
            case "resetSeriesConfirm": return "Сбросить счёт побед и общие очки серии?"
            case "cancel": return "Отмена"
            case "confirm": return "Сбросить"
            case "newRound": return "Новый раунд"
            case "starterTag": return "Ходит первым"
            case "setStarter": return "Назначить первым"
            case "startListen": return "Включить микрофон"
            case "stopListen": return "Микрофон активен"
            case "undo": return "Отменить ход"
            case "newGame": return "Новая игра"
            case "history": return "📜 История очков"
            case "settings": return "Настройки"
            case "close": return "Закрыть"
            case "secGame": return "Правила и игроки"
            case "playerCount": return "Количество игроков"
            case "targetScore": return "Цель победы"
            case "roundFive": return "Округление до 5"
            case "turnOrderSec": return "Порядок игроков и очередь"
            case "clockwiseToggle": return "Направление: по часовой"
            case "counterClockwiseToggle": return "Направление: против часовой"
            case "flipDirBtn": return "Сменить направление"
            case "dragHint": return "Перетащите для порядка:"
            case "rosterSec": return "Сохранённые имена"
            case "addRosterPlaceholder": return "Новое имя..."
            case "voiceSec": return "Звук и озвучка"
            case "voiceFeedback": return "Голосовая озвучка"
            case "announce50": return "Озвучивать каждые 50 очков"
            case "trumpetWin": return "Фанфары при победе"
            case "speechVol": return "Громкость речи"
            case "musicMode": return "Режим музыки (YouTube)"
            case "designSec": return "Дизайн и цвета"
            case "darkMode": return "Тёмная тема"
            case "customBgToggle": return "Свой цвет фона"
            case "pickBgColor": return "Выбрать цвет фона"
            case "fullScale": return "Масштаб на полном экране"
            case "langSec": return "Язык / Language / שפה"
            case "customCmdSec": return "Свои голосовые команды"
            case "winTitle": return "🏆 Конец партии!"
            default: return key
            }
        case .en:
            switch key {
            case "title": return "🎲 DominoVoice"
            case "startGame": return "Start Game (Full Screen)"
            case "exitFull": return "Exit"
            case "seriesBalance": return "🏆 Series Score"
            case "readScore": return "Read Score"
            case "readSeries": return "Read Series"
            case "totalSeriesPts": return "Total Series Points"
            case "resetSeries": return "Reset Series"
            case "resetSeriesConfirm": return "Reset all series wins and total points?"
            case "cancel": return "Cancel"
            case "confirm": return "Reset"
            case "newRound": return "New Round"
            case "starterTag": return "Starts (5:5)"
            case "setStarter": return "Set as Starter"
            case "startListen": return "Start Voice Listening"
            case "stopListen": return "Listening Active (Pause)"
            case "undo": return "Undo"
            case "newGame": return "New Game"
            case "history": return "📜 Score History"
            case "settings": return "Settings"
            case "close": return "Close"
            case "secGame": return "Game & Players"
            case "playerCount": return "Number of Players"
            case "targetScore": return "Target Score"
            case "roundFive": return "Round to Nearest 5"
            case "turnOrderSec": return "Seating Order & Turn"
            case "clockwiseToggle": return "Direction: Clockwise"
            case "counterClockwiseToggle": return "Direction: Counter-Clockwise"
            case "flipDirBtn": return "Flip Direction"
            case "dragHint": return "Drag to reorder players:"
            case "rosterSec": return "Saved Player Roster"
            case "addRosterPlaceholder": return "Add player name..."
            case "voiceSec": return "Audio & Speech"
            case "voiceFeedback": return "Voice Feedback"
            case "announce50": return "Announce Every 50 Points"
            case "trumpetWin": return "Victory Fanfare"
            case "speechVol": return "Speech Volume"
            case "musicMode": return "Music Mode (YouTube)"
            case "designSec": return "Appearance & Colors"
            case "darkMode": return "Dark Mode"
            case "customBgToggle": return "Custom Background Color"
            case "pickBgColor": return "Pick Background Color"
            case "fullScale": return "Full Screen Card Scale"
            case "langSec": return "Language / שפה / Язык"
            case "customCmdSec": return "Custom Voice Commands"
            case "winTitle": return "🏆 Game Over!"
            default: return key
            }
        }
    }
    
    func updateRecognizerLocale() {
        let id = language == .he ? "he-IL" : (language == .ru ? "ru-RU" : "en-US")
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: id))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    // ניהול שרביט התחלה וסבב חדש
    func selectInitialStarter(_ idx: Int) {
        starterIndex = idx
        hasChosenStarter = true
        let pName = names[idx]
        if language == .he {
            speak("\(pName) מתחיל ראשון")
        } else if language == .ru {
            speak("\(pName) ходит первым")
        } else {
            speak("\(pName) starts first")
        }
    }
    
    func advanceToNextRound() {
        if !hasChosenStarter {
            hasChosenStarter = true
        } else {
            if clockwiseDirection {
                starterIndex = (starterIndex + 1) % playerCount
            } else {
                starterIndex = (starterIndex - 1 + playerCount) % playerCount
            }
        }
        let pName = names[starterIndex]
        if language == .he {
            speak("עכשיו התור להתחיל של \(pName)")
        } else if language == .ru {
            speak("Теперь очередь начинать у \(pName)")
        } else {
            speak("Now it is \(pName)'s turn to start")
        }
    }
    
    func movePlayers(from source: IndexSet, to destination: Int) {
        names.move(fromOffsets: source, toOffset: destination)
        scores.move(fromOffsets: source, toOffset: destination)
        seriesWins.move(fromOffsets: source, toOffset: destination)
        seriesTotalPoints.move(fromOffsets: source, toOffset: destination)
        playerColors.move(fromOffsets: source, toOffset: destination)
    }
    
    // שמע והאזנה
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.defaultToSpeaker, .duckOthers, .allowBluetooth]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
    }
    
    func toggleListening() {
        if isListening { stopListening() } else { startListening() }
    }
    
    func startListening() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        configureAudioSession()
        lastProcessedText = ""
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            self.recognitionRequest?.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.transcript = self.language == .he ? "מאזין..." : (self.language == .ru ? "Слушаю..." : "Listening...")
            }
        } catch {
            return
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result, !self.isSpeakingNow {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.transcript = text
                    if result.isFinal {
                        self.commandTimer?.invalidate()
                        self.handleSpeech(text)
                        self.restartLoopIfNeeded()
                    } else {
                        self.commandTimer?.invalidate()
                        self.commandTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                            DispatchQueue.main.async {
                                if self.isListening && !self.isSpeakingNow && !text.isEmpty && text != self.lastProcessedText {
                                    self.handleSpeech(text)
                                    self.restartLoopIfNeeded()
                                }
                            }
                        }
                    }
                }
            }
            if error != nil {
                DispatchQueue.main.async {
                    if self.isListening && !self.isSpeakingNow {
                        self.restartLoopIfNeeded()
                    }
                }
            }
        }
    }
    
    func stopListening() {
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    
    private func restartLoopIfNeeded() {
        guard isListening else { return }
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if self.isListening && !self.isSpeakingNow {
                self.startListening()
            }
        }
    }
    
    func handleSpeech(_ rawText: String) {
        guard rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        let text = rawText.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "׳", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        if text.isEmpty { return }
        
        // 1. פקודות מותאמות אישית
        for cmd in customCommands {
            let p = cmd.phrase.lowercased().trimmingCharacters(in: .whitespaces)
            if !p.isEmpty && text.contains(p) {
                if cmd.actionType == "readScore" { readCurrentScoreOnly(); return }
                if cmd.actionType == "resetGame" { resetCurrentGame(); return }
                if cmd.actionType == "newRound" { advanceToNextRound(); return }
                if cmd.actionType == "addPoints" {
                    if let idx = detectPlayerIndex(in: text) {
                        addScore(playerIdx: idx, rawPoints: cmd.points, note: "(\(cmd.phrase))")
                    }
                    return
                }
            }
        }
        
        // 2. הקראת ניקוד נוכחי בלבד
        if text.contains("מה הניקוד") || text.contains("כמה כמה") || text.contains("תוצאה") ||
           text.contains("какой счёт") || text.contains("счет") || text.contains("what is the score") {
            readCurrentScoreOnly()
            return
        }
        
        // 3. סבב חדש
        if text.contains("סבב חדש") || text.contains("תור הבא") || text.contains("новый раунд") || text.contains("next round") {
            advanceToNextRound()
            return
        }
        
        // 4. ביטול מהלך
        if text.contains("בטל") || text.contains("מחק מהלך") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            return
        }
        
        // 5. הוספת נקודות
        let pts = extractPoints(from: text)
        if pts > 0, let idx = detectPlayerIndex(in: text) {
            addScore(playerIdx: idx, rawPoints: pts, note: "(קולי)")
        }
    }
    
    private func detectPlayerIndex(in text: String) -> Int? {
        for i in 0..<playerCount {
            let cleanName = names[i].lowercased()
                .replacingOccurrences(of: "׳", with: "")
                .replacingOccurrences(of: "'", with: "")
            let words = cleanName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!cleanName.isEmpty && text.contains(cleanName)) || words.contains(where: { text.contains($0) }) {
                return i
            }
        }
        if text.contains("ראשון") || text.contains("זוג א") || text.contains("זוג 1") || text.contains("первый") || text.contains("player 1") { return 0 }
        if text.contains("שני") || text.contains("זוג ב") || text.contains("זוג 2") || text.contains("второй") || text.contains("player 2") { return 1 }
        if playerCount >= 3 && (text.contains("שלישי") || text.contains("3") || text.contains("третий") || text.contains("player 3")) { return 2 }
        if playerCount >= 4 && (text.contains("רביעי") || text.contains("4") || text.contains("четвёртый") || text.contains("player 4")) { return 3 }
        return nil
    }
    
    private func extractPoints(from text: String) -> Int {
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
            return valid
        }
        let wordsMap: [(String, Int)] = [
            ("חמש עשרה", 15), ("עשרים וחמש", 25), ("שלושים וחמש", 35),
            ("חמש", 5), ("עשר", 10), ("עשרים", 20), ("שלושים", 30), ("ארבעים", 40), ("חמישים", 50),
            ("пять", 5), ("десять", 10), ("пятнадцать", 15), ("двадцать", 20), ("тридцать", 30), ("сорок", 40),
            ("five", 5), ("ten", 10), ("fifteen", 15), ("twenty", 20), ("thirty", 30), ("forty", 40)
        ]
        for (w, v) in wordsMap {
            if text.contains(w) { return v }
        }
        return 0
    }
    
    func addScore(playerIdx: Int, rawPoints: Int, note: String = "") {
        guard playerIdx < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let oldScore = scores[playerIdx]
        let newScore = oldScore + finalPts
        scores[playerIdx] = newScore
        seriesTotalPoints[playerIdx] += finalPts
        
        let pName = names[playerIdx]
        history.insert(ScoreEntry(playerIndex: playerIdx, playerName: pName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        // בדיקת חציית מדרגת 50 נקודות
        let crossed50 = (newScore / 50) > (oldScore / 50) && newScore < targetScore
        
        var announcement = ""
        if language == .he {
            announcement = "נוספו \(finalPts) נקודות ל\(pName)."
            if announceEvery50 && crossed50 {
                let milestone = (newScore / 50) * 50
                announcement += " \(pName) עברו את ה-\(milestone). \(buildCurrentScoreOnlySpeech())"
            }
        } else if language == .ru {
            announcement = "Добавлено \(finalPts) очков для \(pName)."
            if announceEvery50 && crossed50 {
                let milestone = (newScore / 50) * 50
                announcement += " \(pName) прошли \(milestone). \(buildCurrentScoreOnlySpeech())"
            }
        } else {
            announcement = "Added \(finalPts) points to \(pName)."
            if announceEvery50 && crossed50 {
                let milestone = (newScore / 50) * 50
                announcement += " \(pName) passed \(milestone). \(buildCurrentScoreOnlySpeech())"
            }
        }
        
        // בדיקת ניצחון או תיקו
        let activeScores = Array(scores.prefix(playerCount))
        let maxScore = activeScores.max() ?? 0
        if maxScore >= targetScore {
            let winners = (0..<playerCount).filter { scores[$0] == maxScore }
            if winners.count > 1 {
                let tieNames = winners.map { names[$0] }.joined(separator: " ו-")
                winMessage = language == .he ? "תיקו מותח בין \(tieNames) עם \(maxScore) נקודות!" : (language == .ru ? "Ничья: \(maxScore) очков!" : "It's a tie at \(maxScore) points!")
                speak(winMessage)
                showWinAlert = true
            } else if let wIdx = winners.first {
                seriesWins[wIdx] += 1
                if playTrumpetOnWin { playVictoryFanfare() }
                let wName = names[wIdx]
                winMessage = language == .he ? "ניצחון ל\(wName) עם \(maxScore) נקודות!" : (language == .ru ? "Победа: \(wName) (\(maxScore))!" : "\(wName) wins with \(maxScore) points!")
                speak(winMessage)
                showWinAlert = true
            }
        } else {
            speak(announcement)
        }
    }
    
    func buildCurrentScoreOnlySpeech() -> String {
        var parts: [String] = []
        for i in 0..<playerCount {
            if language == .he {
                parts.append("\(names[i]) עם \(scores[i]) נקודות")
            } else if language == .ru {
                parts.append("\(names[i]) \(scores[i]) очков")
            } else {
                parts.append("\(names[i]) has \(scores[i]) points")
            }
        }
        if language == .he {
            return "הניקוד הנוכחי: " + parts.joined(separator: ", ")
        } else if language == .ru {
            return "Текущий счёт: " + parts.joined(separator: ", ")
        } else {
            return "Current score: " + parts.joined(separator: ", ")
        }
    }
    
    func readCurrentScoreOnly() {
        speak(buildCurrentScoreOnlySpeech())
    }
    
    func readSeriesBalanceOnly() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(names[i]) \(seriesWins[i])")
        }
        let msg = language == .he ? "מאזן הסדרה: " + parts.joined(separator: ", ") :
                  (language == .ru ? "Счёт серии: " + parts.joined(separator: ", ") : "Series score: " + parts.joined(separator: ", "))
        speak(msg)
    }
    
    func readTotalSeriesPoints() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(names[i]) \(seriesTotalPoints[i])")
        }
        let msg = language == .he ? "סך כל הנקודות בסדרה: " + parts.joined(separator: ", ") :
                  (language == .ru ? "Всего очков за серию: " + parts.joined(separator: ", ") : "Total series points: " + parts.joined(separator: ", "))
        speak(msg)
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if last.playerIndex < scores.count {
            scores[last.playerIndex] = max(0, scores[last.playerIndex] - last.points)
            seriesTotalPoints[last.playerIndex] = max(0, seriesTotalPoints[last.playerIndex] - last.points)
        }
        speak(language == .he ? "בוטל מהלך אחרון" : (language == .ru ? "Последний ход отменён" : "Last move undone"))
    }
    
    func resetCurrentGame() {
        for i in 0..<4 { scores[i] = 0 }
        history.removeAll()
        hasChosenStarter = false
    }
    
    func resetEntireSeries() {
        for i in 0..<4 {
            seriesWins[i] = 0
            seriesTotalPoints[i] = 0
        }
        resetCurrentGame()
        speak(language == .he ? "הסדרה אופסה" : (language == .ru ? "Серия сброшена" : "Series reset"))
    }
    
    func playVictoryFanfare() {
        AudioServicesPlaySystemSound(1025)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            AudioServicesPlaySystemSound(1335)
        }
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        isSpeakingNow = true
        commandTimer?.invalidate()
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {}
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        let langId = language == .he ? "he-IL" : (language == .ru ? "ru-RU" : "en-US")
        utterance.voice = AVSpeechSynthesisVoice(language: langId)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        utterance.preUtteranceDelay = 0.15
        synthesizer.speak(utterance)
        
        let estimatedDuration = max(1.6, Double(message.count) * 0.085)
        DispatchQueue.main.asyncAfter(deadline: .now() + estimatedDuration) {
            self.isSpeakingNow = false
            if self.musicMode {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            if self.isListening {
                self.startListening()
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var showResetSeriesAlert = false
    @State private var showTotalPointsAlert = false
    @State private var newRosterName = ""
    @State private var newCmdPhrase = ""
    @State private var newCmdType = "addPoints"
    @State private var newCmdPoints = 20
    
    var backgroundColor: Color {
        if vm.useCustomBg { return vm.customBgColor }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    var cardBgColor: Color {
        if vm.useCustomBg { return Color.black.opacity(0.35) }
        return vm.isDarkMode ? Color(UIColor.secondarySystemBackground) : Color.white
    }
    
    // סידור אינדקסים סביב השולחן:
    // אינדקס 0 = ימין למעלה, 1 = שמאל למעלה, 2 = שמאל למטה, 3 = ימין למטה
    // כך מעבר 0 -> 1 -> 2 -> 3 הולך בדיוק עם כיוון השעון!
    var clockwiseGridIndices: [Int] {
        if vm.playerCount == 2 { return [0, 1] }
        if vm.playerCount == 3 { return [0, 1, 2] }
        return [0, 1, 3, 2]
    }
    
    var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()
            
            if vm.isFullScreenGame {
                fullScreenGameView
            } else {
                mainLobbyView
            }
        }
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .environment(\.layoutDirection, vm.language == .he ? .rightToLeft : .leftToRight)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .alert(vm.tr("winTitle"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("newGame")) { vm.resetCurrentGame() }
        } message: {
            Text(vm.winMessage)
        }
        .alert(vm.tr("resetSeries"), isPresented: $showResetSeriesAlert) {
            Button(vm.tr("cancel"), role: .cancel) {}
            Button(vm.tr("confirm"), role: .destructive) { vm.resetEntireSeries() }
        } message: {
            Text(vm.tr("resetSeriesConfirm"))
        }
        .alert(vm.tr("totalSeriesPts"), isPresented: $showTotalPointsAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text((0..<vm.playerCount).map { "\(vm.names[$0]): \(vm.seriesTotalPoints[$0])" }.joined(separator: "\n"))
        }
    }
    
    // מסך ראשי רגיל
    var mainLobbyView: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 12) {
                    // שורת התחל משחק + סבב חדש
                    HStack(spacing: 8) {
                        Button(action: { vm.isFullScreenGame = true }) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                Text(vm.tr("startGame")).fontWeight(.bold)
                            }
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        
                        Button(action: { vm.advanceToNextRound() }) {
                            HStack(spacing: 4) {
                                Image(systemName: vm.clockwiseDirection ? "arrow.clockwise" : "arrow.counterclockwise")
                                Text(vm.tr("newRound")).fontWeight(.bold)
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color.orange)
                            .foregroundColor(.black)
                            .cornerRadius(12)
                        }
                    }
                    
                    // מאזן סדרה וכפתורי הקראה
                    VStack(spacing: 8) {
                        HStack {
                            Text("\(vm.tr("seriesBalance")): " + (0..<vm.playerCount).map { "\(vm.names[$0]) \(vm.seriesWins[$0])" }.joined(separator: " | "))
                                .font(.caption)
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        
                        HStack(spacing: 6) {
                            Button(action: { vm.readCurrentScoreOnly() }) {
                                Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.blue.opacity(0.25))
                                    .cornerRadius(8)
                            }
                            Button(action: { vm.readSeriesBalanceOnly() }) {
                                Label(vm.tr("readSeries"), systemImage: "trophy.fill")
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.purple.opacity(0.25))
                                    .cornerRadius(8)
                            }
                            Button(action: {
                                showTotalPointsAlert = true
                                vm.readTotalSeriesPoints()
                            }) {
                                Label(vm.tr("totalSeriesPts"), systemImage: "sum")
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(Color.teal.opacity(0.25))
                                    .cornerRadius(8)
                            }
                            Spacer()
                            Button(action: { showResetSeriesAlert = true }) {
                                Image(systemName: "arrow.counterclockwise.circle")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                    .padding(10)
                    .background(cardBgColor)
                    .cornerRadius(12)
                    
                    // כרטיסי שחקנים לפי סדר שעון
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(clockwiseGridIndices, id: \.self) { idx in
                            playerCard(index: idx, compactHeight: nil)
                        }
                    }
                    
                    // שליטה קולית
                    VStack(spacing: 8) {
                        Button(action: { vm.toggleListening() }) {
                            HStack {
                                Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                Text(vm.isListening ? vm.tr("stopListen") : vm.tr("startListen"))
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(vm.isListening ? Color.green : Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        if !vm.transcript.isEmpty {
                            Text(vm.transcript)
                                .font(.caption)
                                .frame(maxWidth: .infinity)
                                .padding(6)
                                .background(Color.black.opacity(0.2))
                                .cornerRadius(8)
                        }
                    }
                    .padding(10)
                    .background(cardBgColor)
                    .cornerRadius(12)
                    
                    // ביטול מהלך ומשחקון חדש
                    HStack(spacing: 10) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .fontWeight(.bold)
                                .cornerRadius(10)
                        }
                        Button(action: { vm.resetCurrentGame() }) {
                            Label(vm.tr("newGame"), systemImage: "arrow.clockwise")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .fontWeight(.bold)
                                .cornerRadius(10)
                        }
                    }
                    
                    // היסטוריה
                    if !vm.history.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(vm.tr("history")).font(.subheadline).fontWeight(.bold)
                            ForEach(vm.history.prefix(10)) { item in
                                HStack {
                                    Text("\(item.playerName): +\(item.points)")
                                    Spacer()
                                    Text(item.note).foregroundColor(.secondary).font(.caption2)
                                }
                                .font(.caption)
                                Divider()
                            }
                        }
                        .padding(10)
                        .background(cardBgColor)
                        .cornerRadius(12)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .navigationTitle(vm.tr("title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button(action: { vm.isDarkMode.toggle() }) {
                            Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                        }
                        Button(action: { showSettings = true }) {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
    
    // מסך מלא מותאם אוטומטית לגובה ולרוחב (כולל במצב אופקי ב-3 ו-4 שחקנים)
    var fullScreenGameView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let headerHeight: CGFloat = 34
            let availableHeight = max(200, geo.size.height - headerHeight - 16)
            let rowCount: CGFloat = (vm.playerCount <= 2) ? 1 : 2
            let cardHeight = (availableHeight - (rowCount - 1) * 8) / rowCount
            
            VStack(spacing: 6) {
                // סרגל עליון קומפקטי וקטן
                HStack(spacing: 6) {
                    Button(action: { vm.isFullScreenGame = false }) {
                        HStack(spacing: 3) {
                            Image(systemName: "xmark.circle.fill")
                            Text(vm.tr("exitFull"))
                        }
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.85))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                    
                    Button(action: { vm.readCurrentScoreOnly() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "speaker.wave.2.fill")
                            Text(vm.tr("readScore"))
                        }
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.blue.opacity(0.85))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                    
                    Button(action: { vm.advanceToNextRound() }) {
                        HStack(spacing: 3) {
                            Image(systemName: vm.clockwiseDirection ? "arrow.clockwise" : "arrow.counterclockwise")
                            Text(vm.tr("newRound"))
                        }
                        .font(.caption2)
                        .fontWeight(.bold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.orange)
                        .foregroundColor(.black)
                        .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.toggleListening() }) {
                        Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.caption2)
                            .padding(6)
                            .background(vm.isListening ? Color.green : Color.gray.opacity(0.5))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                }
                .frame(height: headerHeight)
                .padding(.horizontal, 8)
                
                // פריסת המשבצות כך שייכנסו 100% למסך בלי גלילה (גם לאורך וגם לרוחב)
                let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(clockwiseGridIndices, id: \.self) { idx in
                        playerCard(index: idx, compactHeight: cardHeight, isLandscape: isLandscape)
                    }
                }
                .padding(.horizontal, 8)
            }
            .padding(.vertical, 4)
        }
    }
    
    // כרטיס שחקן / זוג
    func playerCard(index: Int, compactHeight: CGFloat?, isLandscape: Bool = false) -> some View {
        let isStarter = vm.hasChosenStarter && vm.starterIndex == index
        let pColor = vm.playerColors[index]
        let isCompact = compactHeight != nil
        let isVeryTight = isCompact && (compactHeight! < 185)
        let scale = isCompact ? CGFloat(vm.fullScreenScale) : 1.0
        
        return VStack(spacing: isVeryTight ? 2 : 5) {
            // שורת שם + בחירת מתחיל + בחירה מרשימה
            HStack(spacing: 4) {
                Button(action: { vm.selectInitialStarter(index) }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(.system(size: isVeryTight ? 11 : 14))
                        .foregroundColor(isStarter ? .yellow : .gray)
                }
                
                TextField("", text: $vm.names[index])
                    .font(.system(size: (isVeryTight ? 13 : 16) * scale, weight: .bold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                
                Menu {
                    ForEach(vm.savedRoster, id: \.self) { savedName in
                        Button(savedName) { vm.names[index] = savedName }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle")
                        .font(.system(size: isVeryTight ? 12 : 15))
                        .foregroundColor(pColor)
                }
            }
            
            if isStarter {
                Text(vm.tr("starterTag"))
                    .font(.system(size: isVeryTight ? 8 : 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.yellow.opacity(0.3))
                    .cornerRadius(4)
            }
            
            // הניקוד המרכזי
            Text("\(vm.scores[index])")
                .font(.system(size: (isVeryTight ? 28 : (isCompact ? 42 : 38)) * scale, weight: .heavy))
                .foregroundColor(pColor)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            
            // כפתורי נקודות +5 עד +40 (4 בשורה במצב צפוף, 4x2 במצב רגיל)
            let btnCols = Array(repeating: GridItem(.flexible(), spacing: 3), count: 4)
            LazyVGrid(columns: btnCols, spacing: isVeryTight ? 2 : 4) {
                ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(playerIdx: index, rawPoints: pts)
                    }
                    .font(.system(size: isVeryTight ? 10 : 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isVeryTight ? 3 : 6)
                    .background(Color.white.opacity(0.14))
                    .cornerRadius(6)
                }
            }
        }
        .padding(isVeryTight ? 5 : 8)
        .frame(height: compactHeight)
        .background(cardBgColor)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : pColor.opacity(0.6), lineWidth: isStarter ? 3 : 1.5)
        )
    }
    
    // מסך הגדרות מלא
    var settingsSheet: some View {
        NavigationView {
            Form {
                // בחירת שפה
                Section(header: Text(vm.tr("langSec"))) {
                    Picker("", selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }
                
                // כמות שחקנים ויעד
                Section(header: HStack {
                    Text(vm.tr("secGame"))
                    Spacer()
                    helpButton("כאן בוחרים אם משחקים 2 זוגות, 3 שחקנים או 4 שחקנים בנפרד, ואת יעד הניצחון.")
                }) {
                    Picker(vm.tr("playerCount"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    
                    Stepper("\(vm.tr("targetScore")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("roundFive"), isOn: $vm.roundToFive)
                }
                
                // סדר ישיבה בגרירה וכיוון סיבוב
                Section(header: HStack {
                    Text(vm.tr("turnOrderSec"))
                    Spacer()
                    helpButton("גרור את השחקנים לפי סדר הישיבה סביב השולחן, והפוך את כיוון הסבב בלחיצה אם צריך.")
                }) {
                    HStack {
                        Text(vm.clockwiseDirection ? vm.tr("clockwiseToggle") : vm.tr("counterClockwiseToggle"))
                            .font(.subheadline)
                        Spacer()
                        Button(vm.tr("flipDirBtn")) {
                            vm.clockwiseDirection.toggle()
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.25))
                        .cornerRadius(8)
                    }
                    
                    Text(vm.tr("dragHint")).font(.caption).foregroundColor(.secondary)
                    
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.gray)
                            Text("\(idx + 1). \(vm.names[idx])")
                            Spacer()
                            ColorPicker("", selection: $vm.playerColors[idx]).labelsHidden()
                        }
                    }
                    .onMove(perform: vm.movePlayers)
                }
                
                // רשימת שמות שמורה + מחיקה
                Section(header: HStack {
                    Text(vm.tr("rosterSec"))
                    Spacer()
                    helpButton("הוסף או מחק שמות קבועים של החבר'ה כדי לבחור אותם בלחיצה אחת בתחילת משחק.")
                }) {
                    HStack {
                        TextField(vm.tr("addRosterPlaceholder"), text: $newRosterName)
                        Button(action: {
                            let trimmed = newRosterName.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !vm.savedRoster.contains(trimmed) {
                                vm.savedRoster.append(trimmed)
                                newRosterName = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill").foregroundColor(.green)
                        }
                    }
                    
                    ForEach(vm.savedRoster, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(action: {
                                vm.savedRoster.removeAll { $0 == name }
                            }) {
                                Image(systemName: "trash").foregroundColor(.red)
                            }
                        }
                    }
                }
                
                // שמע והקראה
                Section(header: HStack {
                    Text(vm.tr("voiceSec"))
                    Spacer()
                    helpButton("כאן שולטים על עוצמת ההקראה בנפרד מווליום הטלפון, ועל הכרזות אוטומטיות.")
                }) {
                    Toggle(vm.tr("voiceFeedback"), isOn: $vm.voiceFeedback)
                    Toggle(vm.tr("announce50"), isOn: $vm.announceEvery50)
                    Toggle(vm.tr("trumpetWin"), isOn: $vm.playTrumpetOnWin)
                    Toggle(vm.tr("musicMode"), isOn: $vm.musicMode)
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("speechVol")): \(Int(vm.speechVolume * 100))%")
                            .font(.caption)
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                }
                
                // עיצוב, צבע רקע וגודל מסך מלא
                Section(header: HStack {
                    Text(vm.tr("designSec"))
                    Spacer()
                    helpButton("החלף בין מצב כהה לבהיר, בחר צבע רקע חופשי, והתאם את גודל המשבצות במסך מלא.")
                }) {
                    Toggle(vm.tr("darkMode"), isOn: $vm.isDarkMode)
                    Toggle(vm.tr("customBgToggle"), isOn: $vm.useCustomBg)
                    if vm.useCustomBg {
                        ColorPicker(vm.tr("pickBgColor"), selection: $vm.customBgColor)
                    }
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("fullScale")): \(Int(vm.fullScreenScale * 100))%")
                            .font(.caption)
                        Slider(value: $vm.fullScreenScale, in: 0.75...1.3, step: 0.05)
                    }
                }
                
                // פקודות קוליות מותאמות אישית
                Section(header: Text(vm.tr("customCmdSec"))) {
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text(cmd.phrase).fontWeight(.bold)
                            Spacer()
                            Text("+\(cmd.points)")
                            Button(action: {
                                vm.customCommands.removeAll { $0.id == cmd.id }
                            }) {
                                Image(systemName: "trash").foregroundColor(.red)
                            }
                        }
                    }
                    HStack {
                        TextField("מילת פקודה...", text: $newCmdPhrase)
                        Stepper("+\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                        Button(action: {
                            let t = newCmdPhrase.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty {
                                vm.customCommands.append(CustomCommand(phrase: t, actionType: "addPoints", points: newCmdPoints))
                                newCmdPhrase = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill").foregroundColor(.blue)
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(vm.tr("settings"))
            .toolbar {
                Button(vm.tr("close")) { showSettings = false }
            }
        }
        .environment(\.layoutDirection, vm.language == .he ? .rightToLeft : .leftToRight)
    }
    
    func helpButton(_ explanation: String) -> some View {
        Button(action: { vm.speak(explanation) }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .foregroundColor(.blue)
        }
    }
}
