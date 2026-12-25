import SwiftUI
import Speech
import AVFoundation
import AudioToolbox

struct ScoreEntry: Identifiable, Codable {
    var id = UUID()
    let playerName: String
    let points: Int
    let note: String
}

struct CustomVoiceCommand: Identifiable, Codable {
    var id = UUID()
    var phrase: String
    var actionType: String // "add5", "add10", "add15", "add20", "add25", "add30", "add35", "add40", "undo", "reset", "readScore", "nextRound"
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case hebrew = "he"
    case russian = "ru"
    case english = "en"
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .hebrew: return "עברית"
        case .russian: return "Русский"
        case .english: return "English"
        }
    }
    
    var localeIdentifier: String {
        switch self {
        case .hebrew: return "he-IL"
        case .russian: return "ru-RU"
        case .english: return "en-US"
        }
    }
    
    var isRTL: Bool {
        self == .hebrew
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    // משתתפים (עד 4 שחקנים/זוגות לפי סדר ישיבה סביב השולחן)
    @Published var playerCount: Int = 2 {
        didSet {
            if starterIndex >= playerCount { starterIndex = 0 }
        }
    }
    @Published var playerNames: [String] = ["זוג א׳", "זוג ב׳", "שחקן 3", "שחקן 4"]
    @Published var scores: [Int] = [0, 0, 0, 0]
    @Published var seriesWins: [Int] = [0, 0, 0, 0]
    @Published var seriesTotalPoints: [Int] = [0, 0, 0, 0]
    @Published var history: [ScoreEntry] = []
    
    // שרביט פתיחה (מי מתחיל ראשון עם 5:5 וסיבוב עם השעון)
    @Published var starterIndex: Int = 0
    @Published var hasChosenFirstStarter: Bool = false
    
    // רשימת שמות שמורים לבחירה מהירה
    @Published var savedPlayerNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי"]
    
    // הגדרות משחק ושמע
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var roundToFive: Bool = true
    @Published var announceFiftyMilestones: Bool = true
    @Published var requireWakeWord: Bool = false
    @Published var wakeWord: String = "דומינו"
    @Published var speechVolume: Float = 1.0
    @Published var duckBackgroundMusic: Bool = true
    
    // עיצוב ושפה
    @Published var language: AppLanguage = .hebrew
    @Published var isDarkMode: Bool = true
    @Published var useCustomBgColor: Bool = false
    @Published var customBgColor: Color = Color(red: 0.1, green: 0.12, blue: 0.18)
    @Published var playerColors: [Color] = [.blue, .green, .orange, .purple]
    @Published var fullScreenScale: CGFloat = 1.0
    
    // פקודות קוליות מותאמות אישית
    @Published var customCommands: [CustomVoiceCommand] = []
    
    // מצב זיהוי קולי והתראות
    @Published var isListening: Bool = false
    @Published var isAwake: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    @Published var isTieAlert: Bool = false
    
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var isSpeakingNow: Bool = false
    
    override init() {
        super.init()
        setupSpeechRecognizer()
        requestPermissions()
    }
    
    func setupSpeechRecognizer() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeIdentifier))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    // תרגום ממשק מלא (עברית / רוסית / אנגלית)
    func tr(_ key: String) -> String {
        switch language {
        case .hebrew:
            switch key {
            case "title": return "🎲 דומינו קולי"
            case "seriesBalance": return "🏆 מאזן סדרה"
            case "totalSeriesPts": return "📊 סך נק׳ בסדרה"
            case "resetSeries": return "אפס סדרה"
            case "resetSeriesConfirmTitle": return "איפוס סדרה מלא"
            case "resetSeriesConfirmMsg": return "האם לאפס את מאזן הניצחונות ואת סך כל הנקודות המצטבר של הסדרה?"
            case "cancel": return "ביטול"
            case "confirm": return "אפס הכל"
            case "startGameFull": return "התחל משחק (מסך מלא)"
            case "exitFull": return "יציאה"
            case "readScore": return "הקרא ניקוד"
            case "readSeries": return "הקרא מאזן סדרה"
            case "newRound": return "סבב חדש"
            case "starterBadge": return "מתחיל (5:5)"
            case "tapToSetStarter": return "קבע כמתחיל"
            case "startMic": return "הפעל האזנה קולית"
            case "stopMic": return "האזנה פעילה (לחץ להשהיה)"
            case "undo": return "בטל מהלך"
            case "newGame": return "משחקון חדש"
            case "history": return "📜 היסטוריית ניקוד"
            case "settings": return "הגדרות"
            case "done": return "סגור"
            case "secLanguage": return "שפה / Language / Язык"
            case "secPlayers": return "משתתפים וסדר ישיבה (גרור לסידור)"
            case "playerCountLabel": return "כמות משתתפים"
            case "savedNamesTitle": return "רשימת שמות שמורים"
            case "addNamePlaceholder": return "הוסף שם לרשימה..."
            case "addBtn": return "הוסף"
            case "secAudio": return "שמע והקראה קולית"
            case "voiceFeedbackToggle": return "הקראה קולית ברמקול"
            case "speechVolLabel": return "עוצמת הקראה (נפרד מהטלפון)"
            case "duckMusicToggle": return "הנמך מוזיקה (YouTube) בזמן הקראה"
            case "testSpeaker": return "🔊 בדוק רמקול עכשיו"
            case "secRules": return "חוקי משחק והתראות"
            case "targetScoreLabel": return "יעד ניצחון"
            case "roundFiveToggle": return "עיגול אוטומטי ל-5"
            case "fiftyAlertToggle": return "הכרזה קולית כל 50 נקודות"
            case "wakeWordToggle": return "דרוש מילת התעוררות"
            case "wakeWordField": return "מילת התעוררות"
            case "secDesign": return "עיצוב, צבעים ומסך מלא"
            case "darkModeToggle": return "מצב לילה (רקע כהה)"
            case "customBgToggle": return "בחר צבע רקע מותאם אישית"
            case "bgColorPicker": return "צבע רקע"
            case "fullScaleLabel": return "גודל משבצות במסך מלא"
            case "secCustomCmds": return "פקודות קוליות מותאמות אישית"
            case "cmdPhrasePlaceholder": return "משפט פקודה (למשל: סגירה)"
            case "winTitle": return "🏆 ניצחון!"
            case "tieTitle": return "🤝 תיקו!"
            default: return key
            }
        case .russian:
            switch key {
            case "title": return "🎲 Голосовое Домино"
            case "seriesBalance": return "🏆 Счет серии"
            case "totalSeriesPts": return "📊 Всего очков"
            case "resetSeries": return "Сброс серии"
            case "resetSeriesConfirmTitle": return "Сброс серии"
            case "resetSeriesConfirmMsg": return "Сбросить счет побед и общую сумму очков за вечер?"
            case "cancel": return "Отмена"
            case "confirm": return "Сбросить"
            case "startGameFull": return "Начать игру (Полный экран)"
            case "exitFull": return "Выход"
            case "readScore": return "Озвучить счет"
            case "readSeries": return "Счет серии"
            case "newRound": return "Новый раунд"
            case "starterBadge": return "Ходит (5:5)"
            case "tapToSetStarter": return "Первый ход"
            case "startMic": return "Включить микрофон"
            case "stopMic": return "Микрофон активен"
            case "undo": return "Отмена хода"
            case "newGame": return "Новая партия"
            case "history": return "📜 История очков"
            case "settings": return "Настройки"
            case "done": return "Готово"
            case "secLanguage": return "Язык / Language / שפה"
            case "secPlayers": return "Игроки и порядок (перетащите)"
            case "playerCountLabel": return "Количество игроков"
            case "savedNamesTitle": return "Сохраненные имена"
            case "addNamePlaceholder": return "Добавить имя..."
            case "addBtn": return "Добавить"
            case "secAudio": return "Звук и озвучка"
            case "voiceFeedbackToggle": return "Голосовая озвучка"
            case "speechVolLabel": return "Громкость голоса (отдельно)"
            case "duckMusicToggle": return "Приглушать музыку при озвучке"
            case "testSpeaker": return "🔊 Проверить динамик"
            case "secRules": return "Правила и уведомления"
            case "targetScoreLabel": return "Очков для победы"
            case "roundFiveToggle": return "Округлять до 5"
            case "fiftyAlertToggle": return "Озвучивать каждые 50 очков"
            case "wakeWordToggle": return "Слово активации"
            case "wakeWordField": return "Слово активации"
            case "secDesign": return "Дизайн и полный экран"
            case "darkModeToggle": return "Темная тема"
            case "customBgToggle": return "Свой цвет фона"
            case "bgColorPicker": return "Цвет фона"
            case "fullScaleLabel": return "Размер карточек на полном экране"
            case "secCustomCmds": return "Свои голосовые команды"
            case "cmdPhrasePlaceholder": return "Фраза команды..."
            case "winTitle": return "🏆 Победа!"
            case "tieTitle": return "🤝 Ничья!"
            default: return key
            }
        case .english:
            switch key {
            case "title": return "🎲 Voice Domino"
            case "seriesBalance": return "🏆 Series Score"
            case "totalSeriesPts": return "📊 Total Series Pts"
            case "resetSeries": return "Reset Series"
            case "resetSeriesConfirmTitle": return "Reset Full Series"
            case "resetSeriesConfirmMsg": return "Reset series wins and cumulative points?"
            case "cancel": return "Cancel"
            case "confirm": return "Reset All"
            case "startGameFull": return "Start Game (Full Screen)"
            case "exitFull": return "Exit"
            case "readScore": return "Read Score"
            case "readSeries": return "Read Series"
            case "newRound": return "New Round"
            case "starterBadge": return "Starts (5:5)"
            case "tapToSetStarter": return "Set Starter"
            case "startMic": return "Start Voice Listening"
            case "stopMic": return "Listening Active (Tap to Pause)"
            case "undo": return "Undo"
            case "newGame": return "New Game"
            case "history": return "📜 Score History"
            case "settings": return "Settings"
            case "done": return "Done"
            case "secLanguage": return "Language / שפה / Язык"
            case "secPlayers": return "Players & Order (Drag to Reorder)"
            case "playerCountLabel": return "Number of Players"
            case "savedNamesTitle": return "Saved Names List"
            case "addNamePlaceholder": return "Add name..."
            case "addBtn": return "Add"
            case "secAudio": return "Audio & Speech"
            case "voiceFeedbackToggle": return "Voice Announcements"
            case "speechVolLabel": return "Speech Volume (Independent)"
            case "duckMusicToggle": return "Duck Music (YouTube) When Speaking"
            case "testSpeaker": return "🔊 Test Speaker Now"
            case "secRules": return "Game Rules & Alerts"
            case "targetScoreLabel": return "Target Score"
            case "roundFiveToggle": return "Round to Nearest 5"
            case "fiftyAlertToggle": return "Announce Every 50 Points"
            case "wakeWordToggle": return "Require Wake Word"
            case "wakeWordField": return "Wake Word"
            case "secDesign": return "Design & Full Screen"
            case "darkModeToggle": return "Dark Mode"
            case "customBgToggle": return "Use Custom Background Color"
            case "bgColorPicker": return "Background Color"
            case "fullScaleLabel": return "Full Screen Card Scale"
            case "secCustomCmds": return "Custom Voice Commands"
            case "cmdPhrasePlaceholder": return "Command phrase..."
            case "winTitle": return "🏆 Victory!"
            case "tieTitle": return "🤝 Tie Game!"
            default: return key
            }
        }
    }
    
    // ניהול שרביט פתיחה עם כיוון השעון
    func setFirstStarter(index: Int) {
        starterIndex = index
        hasChosenFirstStarter = true
        let name = playerNames[index]
        speakStarterTurn(name: name)
    }
    
    func advanceStarterClockwise() {
        if !hasChosenFirstStarter {
            hasChosenFirstStarter = true
            starterIndex = 0
        } else {
            starterIndex = (starterIndex + 1) % playerCount
        }
        let name = playerNames[starterIndex]
        speakStarterTurn(name: name)
    }
    
    func speakStarterTurn(name: String) {
        switch language {
        case .hebrew:
            speak("עכשיו התור להתחיל של \(name)")
        case .russian:
            speak("Сейчас очередь начинать у \(name)")
        case .english:
            speak("Now it is \(name)'s turn to start")
        }
    }
    
    // הקראת ניקוד נוכחי בלבד
    func readCurrentScoresOnly() {
        var parts: [String] = []
        for i in 0..<playerCount {
            let ptsWord = language == .hebrew ? "נקודות" : (language == .russian ? "очков" : "points")
            parts.append("\(playerNames[i]): \(scores[i]) \(ptsWord)")
        }
        let prefix = language == .hebrew ? "מצב הניקוד הנוכחי: " : (language == .russian ? "Текущий счет: " : "Current score: ")
        speak(prefix + parts.joined(separator: ", "))
    }
    
    // הקראת מאזן סדרה בלבד
    func readSeriesWinsOnly() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(playerNames[i]): \(seriesWins[i])")
        }
        let prefix = language == .hebrew ? "מאזן הסדרה הוא: " : (language == .russian ? "Счет серии: " : "Series balance is: ")
        speak(prefix + parts.joined(separator: ", "))
    }
    
    // הקראת סך כל הנקודות המצטבר בסדרה
    func readTotalSeriesPoints() {
        var parts: [String] = []
        for i in 0..<playerCount {
            let ptsWord = language == .hebrew ? "נקודות" : (language == .russian ? "очков" : "points")
            parts.append("\(playerNames[i]): \(seriesTotalPoints[i]) \(ptsWord)")
        }
        let prefix = language == .hebrew ? "סך כל הנקודות בסדרה: " : (language == .russian ? "Всего очков за серию: " : "Total series points: ")
        speak(prefix + parts.joined(separator: ", "))
    }
    
    func resetFullSeries() {
        seriesWins = [0, 0, 0, 0]
        seriesTotalPoints = [0, 0, 0, 0]
        resetCurrentGame()
        let msg = language == .hebrew ? "הסדרה אופסה" : (language == .russian ? "Серия сброшена" : "Series has been reset")
        speak(msg)
    }
    
    // הוספת ניקוד
    func addScore(playerIndex: Int, rawPoints: Int, note: String = "") {
        guard playerIndex >= 0 && playerIndex < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let oldScore = scores[playerIndex]
        let newScore = oldScore + finalPts
        scores[playerIndex] = newScore
        seriesTotalPoints[playerIndex] += finalPts
        
        let pName = playerNames[playerIndex]
        history.insert(ScoreEntry(playerName: pName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        // בדיקת ניצחון או תיקו
        let maxScore = scores.prefix(playerCount).max() ?? 0
        if maxScore >= targetScore {
            let leaders = (0..<playerCount).filter { scores[$0] == maxScore }
            if leaders.count > 1 {
                isTieAlert = true
                let tieMsg = language == .hebrew ? "תיקו ב-\(maxScore) נקודות!" : (language == .russian ? "Ничья при \(maxScore) очках!" : "Tie game at \(maxScore) points!")
                speak(tieMsg)
                showWinAlert = true
            } else if let winIdx = leaders.first {
                isTieAlert = false
                winnerName = playerNames[winIdx]
                seriesWins[winIdx] += 1
                playVictoryFanfare()
                let winMsg = language == .hebrew ? "ניצחון ל\(winnerName) עם \(maxScore) נקודות!" : (language == .russian ? "Победа \(winnerName)!" : "Victory for \(winnerName)!")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    self.speak(winMsg)
                }
                showWinAlert = true
            }
            return
        }
        
        // בדיקת חציית מדרגת 50 נקודות
        let oldMilestone = oldScore / 50
        let newMilestone = newScore / 50
        if announceFiftyMilestones && newMilestone > oldMilestone {
            let milestoneVal = newMilestone * 50
            let msg = language == .hebrew ? "\(pName) עברו את \(milestoneVal) הנקודות! " : (language == .russian ? "\(pName) прошли \(milestoneVal) очков! " : "\(pName) passed \(milestoneVal) points! ")
            speak(msg)
        } else {
            let msg = language == .hebrew ? "נוספו \(finalPts) נקודות ל\(pName)" : (language == .russian ? "Плюс \(finalPts) для \(pName)" : "Added \(finalPts) points to \(pName)")
            speak(msg)
        }
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if let idx = playerNames.firstIndex(of: last.playerName), idx < playerCount {
            scores[idx] = max(0, scores[idx] - last.points)
            seriesTotalPoints[idx] = max(0, seriesTotalPoints[idx] - last.points)
        }
        let msg = language == .hebrew ? "בוטל מהלך אחרון" : (language == .russian ? "Последний ход отменен" : "Last move undone")
        speak(msg)
    }
    
    func resetCurrentGame() {
        scores = [0, 0, 0, 0]
        history.removeAll()
        hasChosenFirstStarter = false
        starterIndex = 0
    }
    
    // צליל תרועת חצוצרות בניצחון
    func playVictoryFanfare() {
        AudioServicesPlaySystemSound(1025)
    }
    
    // שמע והקראה (עם השהיית מיקרופון למניעת שמיעה עצמית)
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        isSpeakingNow = true
        
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckBackgroundMusic {
                opts.insert(.duckOthers)
            } else {
                opts.insert(.mixWithOthers)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: language.localeIdentifier)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        utterance.preUtteranceDelay = 0.15
        synthesizer.speak(utterance)
        
        let estimatedDuration = Double(message.count) * 0.08 + 1.0
        DispatchQueue.main.asyncAfter(deadline: .now() + estimatedDuration) {
            self.isSpeakingNow = false
            self.lastProcessedText = ""
        }
    }
    
    // זיהוי דיבור
    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }
    
    func startListening() {
        if audioEngine.isRunning { stopListening() }
        setupSpeechRecognizer()
        
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckBackgroundMusic { opts.insert(.duckOthers) } else { opts.insert(.mixWithOthers) }
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
        lastProcessedText = ""
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            self.recognitionRequest?.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.transcript = self.language == .hebrew ? "מאזין..." : (self.language == .russian ? "Слушаю..." : "Listening...")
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
                    self.restartLoopIfNeeded()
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
        isAwake = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    
    private func restartLoopIfNeeded() {
        guard isListening else { return }
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if self.isListening { self.startListening() }
        }
    }
    
    func handleSpeech(_ rawText: String) {
        guard !isSpeakingNow, rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        var text = rawText.lowercased().replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        
        if requireWakeWord {
            let wake = wakeWord.lowercased()
            if text.contains(wake) {
                isAwake = true
                text = text.replacingOccurrences(of: wake, with: "").trimmingCharacters(in: .whitespaces)
            } else if !isAwake {
                return
            }
        }
        
        // בדיקת פקודות קוליות מותאמות אישית
        for cmd in customCommands {
            let phrase = cmd.phrase.lowercased().trimmingCharacters(in: .whitespaces)
            if !phrase.isEmpty && text.contains(phrase) {
                executeCustomAction(cmd.actionType)
                isAwake = false
                return
            }
        }
        
        // פקודות מובנות
        if text.contains("מה הניקוד") || text.contains("כמה כמה") || text.contains("תוצאה") || text.contains("какой счет") || text.contains("score") {
            readCurrentScoresOnly()
            return
        }
        if text.contains("סבב חדש") || text.contains("תור הבא") || text.contains("новый раунд") || text.contains("new round") {
            advanceStarterClockwise()
            return
        }
        if text.contains("בטל") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            return
        }
        
        // זיהוי שחקן ומספר נקודות
        var matchedIdx: Int? = nil
        for i in 0..<playerCount {
            let pName = playerNames[i].lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
            let words = pName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!pName.isEmpty && text.contains(pName)) || words.contains(where: { text.contains($0) }) {
                matchedIdx = i
                break
            }
        }
        
        if matchedIdx == nil {
            if text.contains("זוג א") || text.contains("ראשון") || text.contains("первый") || text.contains("player 1") { matchedIdx = 0 }
            else if text.contains("זוג ב") || text.contains("שני") || text.contains("второй") || text.contains("player 2") { matchedIdx = 1 }
            else if (text.contains("שלישי") || text.contains("третий") || text.contains("player 3")) && playerCount >= 3 { matchedIdx = 2 }
            else if (text.contains("רביעי") || text.contains("четвертый") || text.contains("player 4")) && playerCount >= 4 { matchedIdx = 3 }
        }
        
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        var pts = digits.filter { $0 >= 3 && $0 <= 180 }.last ?? 0
        if pts == 0 {
            let wordMap: [(String, Int)] = [("חמש עשרה", 15), ("עשרים וחמש", 25), ("שלושים וחמש", 35), ("חמש", 5), ("עשר", 10), ("עשרים", 20), ("שלושים", 30), ("ארבעים", 40)]
            for (w, v) in wordMap {
                if text.contains(w) { pts = v; break }
            }
        }
        
        if let idx = matchedIdx, pts > 0 {
            addScore(playerIndex: idx, rawPoints: pts, note: "(קולי)")
            isAwake = false
        }
    }
    
    func executeCustomAction(_ action: String) {
        switch action {
        case "add5": addScore(playerIndex: starterIndex, rawPoints: 5, note: "(פקודה)")
        case "add10": addScore(playerIndex: starterIndex, rawPoints: 10, note: "(פקודה)")
        case "add15": addScore(playerIndex: starterIndex, rawPoints: 15, note: "(פקודה)")
        case "add20": addScore(playerIndex: starterIndex, rawPoints: 20, note: "(פקודה)")
        case "add25": addScore(playerIndex: starterIndex, rawPoints: 25, note: "(פקודה)")
        case "add30": addScore(playerIndex: starterIndex, rawPoints: 30, note: "(פקודה)")
        case "add35": addScore(playerIndex: starterIndex, rawPoints: 35, note: "(פקודה)")
        case "add40": addScore(playerIndex: starterIndex, rawPoints: 40, note: "(פקודה)")
        case "undo": undoLast()
        case "reset": resetCurrentGame()
        case "readScore": readCurrentScoresOnly()
        case "nextRound": advanceStarterClockwise()
        default: break
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var isFullScreenGame = false
    @State private var showResetSeriesAlert = false
    
    var activeBackgroundColor: Color {
        if vm.useCustomBgColor {
            return vm.customBgColor
        }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    var body: some View {
        ZStack {
            activeBackgroundColor.ignoresSafeArea()
            
            if isFullScreenGame {
                fullScreenGameView
            } else {
                mainDashboardView
            }
        }
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .sheet(isPresented: $showSettings) {
            SettingsSheetView(vm: vm)
        }
        .alert(vm.isTieAlert ? vm.tr("tieTitle") : vm.tr("winTitle"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("newGame")) { vm.resetCurrentGame() }
        } message: {
            Text(vm.isTieAlert ? "\(vm.targetScore)" : "\(vm.winnerName) -> \(vm.targetScore)")
        }
        .alert(vm.tr("resetSeriesConfirmTitle"), isPresented: $showResetSeriesAlert) {
            Button(vm.tr("cancel"), role: .cancel) {}
            Button(vm.tr("confirm"), role: .destructive) { vm.resetFullSeries() }
        } message: {
            Text(vm.tr("resetSeriesConfirmMsg"))
        }
    }
    
    // מסך ראשי
    var mainDashboardView: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // סרגל סדרה וסיכום נקודות
                    VStack(spacing: 8) {
                        HStack {
                            Text("\(vm.tr("seriesBalance")): \(seriesBalanceText)")
                                .font(.headline)
                            Spacer()
                            Button(action: { vm.readSeriesWinsOnly() }) {
                                Image(systemName: "speaker.wave.2.fill")
                                    .padding(6)
                                    .background(Color.blue.opacity(0.2))
                                    .cornerRadius(8)
                            }
                            Button(vm.tr("resetSeries")) {
                                showResetSeriesAlert = true
                            }
                            .font(.caption)
                            .padding(6)
                            .background(Color.red.opacity(0.2))
                            .foregroundColor(.red)
                            .cornerRadius(8)
                        }
                        
                        HStack {
                            Text("\(vm.tr("totalSeriesPts")): \(totalPointsText)")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button(action: { vm.readTotalSeriesPoints() }) {
                                Label(vm.tr("totalSeriesPts"), systemImage: "sum")
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.purple.opacity(0.2))
                                    .cornerRadius(8)
                            }
                        }
                    }
                    .padding()
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                    .cornerRadius(14)
                    
                    // כפתור התחל משחק (מסך מלא) + סבב חדש + הקראת ניקוד
                    HStack(spacing: 8) {
                        Button(action: { isFullScreenGame = true }) {
                            Label(vm.tr("startGameFull"), systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.green)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.advanceStarterClockwise() }) {
                            Label(vm.tr("newRound"), systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.bold())
                                .padding(.vertical, 12)
                                .padding(.horizontal, 12)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.readCurrentScoresOnly() }) {
                            Image(systemName: "speaker.wave.3.fill")
                                .font(.headline)
                                .padding(12)
                                .background(Color.blue)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                    }
                    
                    // לוח השחקנים מסודר עם כיוון השעון (ללא הצלבה)
                    clockwisePlayersGrid(isFullScreen: false, scale: 1.0)
                    
                    // שליטה קולית
                    VStack(spacing: 8) {
                        Button(action: { vm.toggleListening() }) {
                            HStack {
                                Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                Text(vm.isListening ? vm.tr("stopMic") : vm.tr("startMic"))
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(vm.isListening ? Color.green : Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(14)
                        }
                        
                        if !vm.transcript.isEmpty {
                            Text(vm.transcript)
                                .font(.caption)
                                .frame(maxWidth: .infinity)
                                .padding(8)
                                .background(Color.black.opacity(0.25))
                                .cornerRadius(8)
                        }
                    }
                    .padding()
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                    .cornerRadius(14)
                    
                    // כפתורי בטל מהלך ומשחקון חדש
                    HStack(spacing: 12) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.orange.opacity(0.85))
                                .foregroundColor(.black)
                                .fontWeight(.bold)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.resetCurrentGame() }) {
                            Label(vm.tr("newGame"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.red.opacity(0.85))
                                .foregroundColor(.white)
                                .fontWeight(.bold)
                                .cornerRadius(12)
                        }
                    }
                    
                    // היסטוריה
                    VStack(alignment: .leading, spacing: 6) {
                        Text(vm.tr("history"))
                            .font(.headline)
                        ForEach(vm.history) { item in
                            HStack {
                                Text("\(item.playerName): +\(item.points)")
                                Spacer()
                                Text(item.note).foregroundColor(.secondary).font(.caption)
                            }
                            Divider()
                        }
                    }
                    .padding()
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                    .cornerRadius(14)
                }
                .padding()
            }
            .background(Color.clear)
            .navigationTitle(vm.tr("title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { vm.isDarkMode.toggle(); vm.useCustomBgColor = false }) {
                        Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
    
    // תצוגת מסך מלא מותאמת למסך
    var fullScreenGameView: some View {
        GeometryReader { geo in
            VStack(spacing: 8) {
                // סרגל עליון קומפקטי במסך מלא
                HStack(spacing: 10) {
                    Button(action: { isFullScreenGame = false }) {
                        Label(vm.tr("exitFull"), systemImage: "xmark.circle.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.advanceStarterClockwise() }) {
                        Label(vm.tr("newRound"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.orange)
                            .foregroundColor(.black)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { vm.readCurrentScoresOnly() }) {
                        Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 6)
                
                // לוח המשבצות מתאים עצמו לגובה ולרוחב המסך
                clockwisePlayersGrid(isFullScreen: true, scale: vm.fullScreenScale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
    }
    
    // סידור עם כיוון השעון סביב השולחן:
    // שורה עליונה: [0 (ימין למעלה), 1 (שמאל למעלה)]
    // שורה תחתונה: [3 (ימין למטה), 2 (שמאל למטה)] -> כך 0 -> 1 -> 2 -> 3 זז במעגל עם השעון!
    @ViewBuilder
    func clockwisePlayersGrid(isFullScreen: Bool, scale: CGFloat) -> some View {
        if vm.playerCount == 2 {
            HStack(spacing: 10) {
                playerCard(index: 0, isFullScreen: isFullScreen, scale: scale)
                playerCard(index: 1, isFullScreen: isFullScreen, scale: scale)
            }
        } else if vm.playerCount == 3 {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    playerCard(index: 0, isFullScreen: isFullScreen, scale: scale)
                    playerCard(index: 1, isFullScreen: isFullScreen, scale: scale)
                }
                playerCard(index: 2, isFullScreen: isFullScreen, scale: scale)
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    playerCard(index: 0, isFullScreen: isFullScreen, scale: scale)
                    playerCard(index: 1, isFullScreen: isFullScreen, scale: scale)
                }
                HStack(spacing: 10) {
                    playerCard(index: 3, isFullScreen: isFullScreen, scale: scale)
                    playerCard(index: 2, isFullScreen: isFullScreen, scale: scale)
                }
            }
        }
    }
    
    func playerCard(index: Int, isFullScreen: Bool, scale: CGFloat) -> some View {
        let isStarter = (vm.starterIndex == index)
        let cardColor = vm.playerColors[index]
        
        return VStack(spacing: isFullScreen ? 6 * scale : 8) {
            // שורת שם + בחירה מרשימה שמורה + כוכב פותח (5:5)
            HStack(spacing: 4) {
                Menu {
                    ForEach(vm.savedPlayerNames, id: \.self) { savedName in
                        Button(savedName) {
                            vm.playerNames[index] = savedName
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle.fill")
                        .foregroundColor(cardColor)
                        .font(.title3)
                }
                
                TextField("", text: $vm.playerNames[index])
                    .multilineTextAlignment(.center)
                    .font(.system(size: (isFullScreen ? 18 : 16) * scale, weight: .bold))
                    .padding(4)
                    .background(Color.black.opacity(0.15))
                    .cornerRadius(6)
                
                Button(action: { vm.setFirstStarter(index: index) }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .foregroundColor(isStarter ? .yellow : .gray)
                        .font(.subheadline)
                }
            }
            
            if isStarter {
                Text(vm.tr("starterBadge"))
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.yellow)
                    .foregroundColor(.black)
                    .cornerRadius(6)
            }
            
            // ניקוד גדול
            Text("\(vm.scores[index])")
                .font(.system(size: (isFullScreen ? 52 : 42) * scale, weight: .heavy))
                .foregroundColor(cardColor)
                .minimumScaleFactor(0.5)
            
            // כפתורי ניקוד בכפולות של 5 מ-5 עד 40
            let pointOptions = [5, 10, 15, 20, 25, 30, 35, 40]
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                ForEach(pointOptions, id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(playerIndex: index, rawPoints: pts)
                    }
                    .font(.system(size: (isFullScreen ? 14 : 13) * scale, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, (isFullScreen ? 8 : 6) * scale)
                    .background(cardColor.opacity(0.22))
                    .foregroundColor(.primary)
                    .cornerRadius(7)
                }
            }
        }
        .padding(isFullScreen ? 10 : 12)
        .frame(maxWidth: .infinity, maxHeight: isFullScreen ? .infinity : nil)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.92))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isStarter ? Color.yellow : cardColor.opacity(0.6), lineWidth: isStarter ? 3 : 2)
        )
    }
    
    var seriesBalanceText: String {
        (0..<vm.playerCount).map { "\(vm.playerNames[$0]): \(vm.seriesWins[$0])" }.joined(separator: " | ")
    }
    
    var totalPointsText: String {
        (0..<vm.playerCount).map { "\(vm.playerNames[$0]): \(vm.seriesTotalPoints[$0])" }.joined(separator: " | ")
    }
}

struct SettingsSheetView: View {
    @ObservedObject var vm: DominoViewModel
    @Environment(\.dismiss) var dismiss
    @State private var newSavedName: String = ""
    @State private var newCmdPhrase: String = ""
    @State private var newCmdAction: String = "add10"
    
    var body: some View {
        NavigationView {
            Form {
                // בחירת שפה
                Section(header: settingHeader(vm.tr("secLanguage"), help: "בחירת שפת הממשק, ההקראה הקולית וזיהוי הדיבור")) {
                    Picker("", selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .onChange(of: vm.language) { _ in
                        vm.setupSpeechRecognizer()
                    }
                }
                
                // כמות משתתפים וסידור ישיבה בגרירה
                Section(header: settingHeader(vm.tr("secPlayers"), help: "בחר מספר משתתפים וגרור את השמות לפי סדר הישיבה סביב השולחן עם כיוון השעון")) {
                    Picker(vm.tr("playerCountLabel"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        HStack {
                            Image(systemName: "line.3.horizontal")
                                .foregroundColor(.secondary)
                            TextField("", text: $vm.playerNames[idx])
                            ColorPicker("", selection: $vm.playerColors[idx])
                                .labelsHidden()
                        }
                    }
                    .onMove { source, destination in
                        vm.playerNames.move(fromOffsets: source, toOffset: destination)
                        vm.playerColors.move(fromOffsets: source, toOffset: destination)
                        vm.scores.move(fromOffsets: source, toOffset: destination)
                        vm.seriesWins.move(fromOffsets: source, toOffset: destination)
                        vm.seriesTotalPoints.move(fromOffsets: source, toOffset: destination)
                    }
                }
                
                // רשימת שמות שמורים + מחיקה
                Section(header: settingHeader(vm.tr("savedNamesTitle"), help: "הוסף או מחק שמות קבועים לבחירה מהירה במסך המשחק")) {
                    HStack {
                        TextField(vm.tr("addNamePlaceholder"), text: $newSavedName)
                        Button(vm.tr("addBtn")) {
                            let clean = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty && !vm.savedPlayerNames.contains(clean) {
                                vm.savedPlayerNames.append(clean)
                                newSavedName = ""
                            }
                        }
                    }
                    
                    ForEach(vm.savedPlayerNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(action: {
                                vm.savedPlayerNames.removeAll { $0 == name }
                            }) {
                                Image(systemName: "trash.fill")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(BorderlessButtonStyle())
                        }
                    }
                    .onDelete { offsets in
                        vm.savedPlayerNames.remove(atOffsets: offsets)
                    }
                }
                
                // שמע והקראה נפרדת
                Section(header: settingHeader(vm.tr("secAudio"), help: "שליטה נפרדת בעוצמת ההקראה הקולית בלי לשנות את ווליום הטלפון")) {
                    Toggle(vm.tr("voiceFeedbackToggle"), isOn: $vm.voiceFeedback)
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("speechVolLabel")): \(Int(vm.speechVolume * 100))%")
                            .font(.subheadline)
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    
                    Toggle(vm.tr("duckMusicToggle"), isOn: $vm.duckBackgroundMusic)
                    
                    Button(vm.tr("testSpeaker")) {
                        vm.speak("בדיקת עוצמת הקראה נפרדת מווליום המכשיר")
                    }
                }
                
                // חוקי משחק והתראות
                Section(header: settingHeader(vm.tr("secRules"), help: "הגדרת יעד ניצחון, עיגול ל-5, הכרזה אוטומטית כל 50 נקודות ומילת התעוררות")) {
                    Stepper("\(vm.tr("targetScoreLabel")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("roundFiveToggle"), isOn: $vm.roundToFive)
                    Toggle(vm.tr("fiftyAlertToggle"), isOn: $vm.announceFiftyMilestones)
                    Toggle(vm.tr("wakeWordToggle"), isOn: $vm.requireWakeWord)
                    if vm.requireWakeWord {
                        TextField(vm.tr("wakeWordField"), text: $vm.wakeWord)
                    }
                }
                
                // עיצוב, צבעי רקע וגודל מסך מלא
                Section(header: settingHeader(vm.tr("secDesign"), help: "החלפת צבע רקע חופשית והתאמת גודל המשבצות במצב מסך מלא")) {
                    Toggle(vm.tr("darkModeToggle"), isOn: $vm.isDarkMode)
                    Toggle(vm.tr("customBgToggle"), isOn: $vm.useCustomBgColor)
                    if vm.useCustomBgColor {
                        ColorPicker(vm.tr("bgColorPicker"), selection: $vm.customBgColor)
                    }
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("fullScaleLabel")): \(Int(vm.fullScreenScale * 100))%")
                            .font(.subheadline)
                        Slider(value: $vm.fullScreenScale, in: 0.75...1.35, step: 0.05)
                    }
                }
                
                // פקודות קוליות מותאמות אישית
                Section(header: settingHeader(vm.tr("secCustomCmds"), help: "הוסף משפט משלך שיפעיל פעולה אוטומטית בזיהוי הקולי")) {
                    HStack {
                        TextField(vm.tr("cmdPhrasePlaceholder"), text: $newCmdPhrase)
                        Picker("", selection: $newCmdAction) {
                            Text("+5").tag("add5")
                            Text("+10").tag("add10")
                            Text("+15").tag("add15")
                            Text("+20").tag("add20")
                            Text("+25").tag("add25")
                            Text("+30").tag("add30")
                            Text("+35").tag("add35")
                            Text("+40").tag("add40")
                            Text(vm.tr("undo")).tag("undo")
                            Text(vm.tr("readScore")).tag("readScore")
                            Text(vm.tr("newRound")).tag("nextRound")
                        }
                        .labelsHidden()
                        
                        Button(vm.tr("addBtn")) {
                            let clean = newCmdPhrase.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty {
                                vm.customCommands.append(CustomVoiceCommand(phrase: clean, actionType: newCmdAction))
                                newCmdPhrase = ""
                            }
                        }
                    }
                    
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text(cmd.phrase)
                            Spacer()
                            Text(cmd.actionType).foregroundColor(.secondary).font(.caption)
                            Button(action: {
                                vm.customCommands.removeAll { $0.id == cmd.id }
                            }) {
                                Image(systemName: "trash").foregroundColor(.red)
                            }
                            .buttonStyle(BorderlessButtonStyle())
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(vm.tr("settings"))
            .toolbar {
                Button(vm.tr("done")) { dismiss() }
            }
        }
        .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
    }
    
    func settingHeader(_ title: String, help: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: { vm.speak(help) }) {
                Image(systemName: "speaker.wave.2.circle.fill")
                    .foregroundColor(.blue)
                    .font(.body)
            }
        }
    }
}
