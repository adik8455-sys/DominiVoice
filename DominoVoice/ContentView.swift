import SwiftUI
import Speech
import AVFoundation
import AudioToolbox

struct ScoreEntry: Identifiable, Codable {
    let id = UUID()
    let teamName: String
    let points: Int
    let note: String
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case he = "he"
    case ru = "ru"
    case en = "en"
    
    var id: String { self.rawValue }
    
    var displayName: String {
        switch self {
        case .he: return "עברית"
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
    
    var speechLocale: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
    
    var layoutDirection: LayoutDirection {
        self == .he ? .rightToLeft : .leftToRight
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    @Published var playerCount: Int = 2 {
        didSet {
            if starterIndex >= playerCount { starterIndex = 0 }
        }
    }
    @Published var names: [String] = ["זוג א׳", "זוג ב׳", "שחקן 3", "שחקן 4"]
    @Published var scores: [Int] = [0, 0, 0, 0]
    @Published var seriesWins: [Int] = [0, 0, 0, 0]
    @Published var seriesTotalPoints: [Int] = [0, 0, 0, 0]
    @Published var playerColors: [Color] = [.blue, .green, .orange, .purple]
    @Published var history: [ScoreEntry] = []
    
    // שרביט התחלה וסדר שחקנים
    @Published var starterIndex: Int = 0
    @Published var isClockwise: Bool = true
    
    // רשימת שמות שמורה
    @Published var savedNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי"]
    @Published var newSavedNameInput: String = ""
    
    // הגדרות משחק ושמע
    @Published var language: AppLanguage = .he
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var announceFiftyMilestones: Bool = true
    @Published var playTrumpetOnWin: Bool = true
    @Published var roundToFive: Bool = true
    @Published var requireWakeWord: Bool = false
    @Published var wakeWord: String = "דומינו"
    
    // ווליום נפרד להקראה ומוזיקה
    @Published var speechVolume: Float = 1.0
    @Published var duckMusicDuringSpeech: Bool = true
    
    // עיצוב וגודל משבצות
    @Published var isDarkMode: Bool = true
    @Published var useCustomBgColor: Bool = false
    @Published var customBgColor: Color = Color(red: 0.1, green: 0.15, blue: 0.25)
    @Published var fullScreenScale: Double = 1.0
    @Published var isFullScreenGame: Bool = false
    
    // פקודות מותאמות אישית
    @Published var customCommands: [String: Int] = ["דאבל": 20, "סגירה": 30]
    @Published var newCmdPhrase: String = ""
    @Published var newCmdPoints: Int = 20
    
    // מצב זיהוי דיבור
    @Published var isListening: Bool = false
    @Published var isAwake: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    @Published var showResetSeriesAlert: Bool = false
    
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
        setupRecognizer()
        requestPermissions()
    }
    
    func setupRecognizer() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocale))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    func tr(_ key: String) -> String {
        switch language {
        case .he:
            let dict: [String: String] = [
                "title": "🎲 דומינו קולי",
                "series_balance": "מאזן הערב",
                "reset_series": "אפס סדרה",
                "reset_series_confirm": "לאפס את מאזן הניצחונות והנקודות של הערב?",
                "cancel": "ביטול",
                "confirm": "אפס",
                "start_game": "התחל משחק (מסך מלא)",
                "exit_fullscreen": "יציאה",
                "read_score": "הקרא ניקוד",
                "read_series": "הקרא מאזן סדרה",
                "total_series_pts": "סך נקודות בסדרה",
                "starter_now": "מתחיל עכשיו:",
                "next_starter": "העבר תור התחלה",
                "mic_on": "האזנה פעילה (לחץ להשהיה)",
                "mic_off": "הפעל האזנה קולית",
                "mic_prompt": "לחץ להפעלת מיקרופון...",
                "undo": "בטל מהלך",
                "new_game": "משחק חדש",
                "history": "היסטוריית ניקוד",
                "settings": "הגדרות",
                "close": "סגור",
                "sec_players": "משתתפים וסדר משחק",
                "player_count": "כמות משתתפים",
                "drag_hint": "גרור שורות לשינוי סדר השחקנים סביב השולחן",
                "clockwise_toggle": "סדר תורות עם כיוון השעון",
                "saved_names": "שמות משתתפים שמורים",
                "add_name": "הוסף שם חדש...",
                "sec_audio": "שמע והקראה קולית",
                "voice_feedback": "הקראה קולית ברמקול",
                "speech_vol": "עוצמת הקראה (עצמאית)",
                "duck_music": "הנמך מוזיקה (YouTube) בזמן הקראה",
                "announce_50": "הכרזה אוטומטית כל 50 נקודות",
                "trumpet_win": "חצוצרות ניצחון בסיום משחק",
                "sec_design": "עיצוב, שפה ומסך מלא",
                "language": "שפת ממשק ודיבור",
                "dark_mode": "מצב לילה (רקע שחור)",
                "custom_bg": "צבע רקע מותאם אישית",
                "pick_bg": "בחר צבע רקע",
                "tile_scale": "גודל משבצות במסך מלא",
                "sec_rules": "חוקי משחק",
                "target_score": "יעד ניצחון",
                "round_five": "עיגול אוטומטי ל-5",
                "wake_word_req": "דרוש מילת התעוררות",
                "wake_word": "מילת התעוררות",
                "sec_custom_cmd": "פקודות קוליות מותאמות אישית",
                "cmd_phrase": "מילת פקודה (למשל: דאבל)",
                "add_cmd": "הוסף פקודה",
                "win_title": "🏆 ניצחון!",
                "tie_msg": "תיקו בנקודות!"
            ]
            return dict[key] ?? key
        case .ru:
            let dict: [String: String] = [
                "title": "🎲 Голосовое Домино",
                "series_balance": "Счёт серии",
                "reset_series": "Сброс серии",
                "reset_series_confirm": "Сбросить счёт побед и общие очки серии?",
                "cancel": "Отмена",
                "confirm": "Сбросить",
                "start_game": "Начать игру (Полный экран)",
                "exit_fullscreen": "Выход",
                "read_score": "Озвучить счёт",
                "read_series": "Счёт серии",
                "total_series_pts": "Всего очков за серию",
                "starter_now": "Сейчас ходит:",
                "next_starter": "Передать ход",
                "mic_on": "Микрофон включён (пауза)",
                "mic_off": "Включить голосовой ввод",
                "mic_prompt": "Нажмите для включения микрофона...",
                "undo": "Отменить ход",
                "new_game": "Новая игра",
                "history": "История очков",
                "settings": "Настройки",
                "close": "Закрыть",
                "sec_players": "Игроки и порядок хода",
                "player_count": "Количество игроков",
                "drag_hint": "Перетащите строки для изменения порядка игроков",
                "clockwise_toggle": "Порядок по часовой стрелке",
                "saved_names": "Сохранённые имена игроков",
                "add_name": "Добавить имя...",
                "sec_audio": "Звук и озвучка",
                "voice_feedback": "Голосовая озвучка",
                "speech_vol": "Громкость речи (отдельно)",
                "duck_music": "Приглушать музыку (YouTube) при речи",
                "announce_50": "Озвучивать каждые 50 очков",
                "trumpet_win": "Фанфары при победе",
                "sec_design": "Дизайн, язык и экран",
                "language": "Язык интерфейса и речи",
                "dark_mode": "Тёмная тема",
                "custom_bg": "Свой цвет фона",
                "pick_bg": "Выбрать цвет фона",
                "tile_scale": "Размер карточек на полном экране",
                "sec_rules": "Правила игры",
                "target_score": "Очки для победы",
                "round_five": "Округление до 5",
                "wake_word_req": "Требовать слово активации",
                "wake_word": "Слово активации",
                "sec_custom_cmd": "Свои голосовые команды",
                "cmd_phrase": "Фраза (напр. дубль)",
                "add_cmd": "Добавить команду",
                "win_title": "🏆 Победа!",
                "tie_msg": "Ничья по очкам!"
            ]
            return dict[key] ?? key
        case .en:
            let dict: [String: String] = [
                "title": "🎲 Domino Voice",
                "series_balance": "Series Score",
                "reset_series": "Reset Series",
                "reset_series_confirm": "Reset evening series wins and total points?",
                "cancel": "Cancel",
                "confirm": "Reset",
                "start_game": "Start Game (Full Screen)",
                "exit_fullscreen": "Exit",
                "read_score": "Read Score",
                "read_series": "Read Series",
                "total_series_pts": "Total Series Points",
                "starter_now": "Starts now:",
                "next_starter": "Next Starter",
                "mic_on": "Listening (Tap to Pause)",
                "mic_off": "Start Voice Listening",
                "mic_prompt": "Tap to enable microphone...",
                "undo": "Undo",
                "new_game": "New Game",
                "history": "Score History",
                "settings": "Settings",
                "close": "Close",
                "sec_players": "Players & Turn Order",
                "player_count": "Number of Players",
                "drag_hint": "Drag rows to reorder players around the table",
                "clockwise_toggle": "Clockwise turn order",
                "saved_names": "Saved Player Names",
                "add_name": "Add new name...",
                "sec_audio": "Audio & Voice",
                "voice_feedback": "Voice Feedback",
                "speech_vol": "Speech Volume (Independent)",
                "duck_music": "Lower Music (YouTube) While Speaking",
                "announce_50": "Auto-announce every 50 points",
                "trumpet_win": "Victory Trumpet Fanfare",
                "sec_design": "Design, Language & Screen",
                "language": "Interface & Voice Language",
                "dark_mode": "Dark Mode",
                "custom_bg": "Custom Background Color",
                "pick_bg": "Pick Background Color",
                "tile_scale": "Full Screen Tile Scale",
                "sec_rules": "Game Rules",
                "target_score": "Target Score",
                "round_five": "Round to nearest 5",
                "wake_word_req": "Require Wake Word",
                "wake_word": "Wake Word",
                "sec_custom_cmd": "Custom Voice Commands",
                "cmd_phrase": "Command phrase (e.g. double)",
                "add_cmd": "Add Command",
                "win_title": "🏆 Victory!",
                "tie_msg": "It's a tie!"
            ]
            return dict[key] ?? key
        }
    }
    
    // הזזת שחקן בגרירה
    func movePlayer(from source: IndexSet, to destination: Int) {
        let count = playerCount
        var subNames = Array(names.prefix(count))
        var subScores = Array(scores.prefix(count))
        var subWins = Array(seriesWins.prefix(count))
        var subTotals = Array(seriesTotalPoints.prefix(count))
        var subColors = Array(playerColors.prefix(count))
        
        let currentStarterName = names[starterIndex]
        
        subNames.move(fromOffsets: source, toOffset: destination)
        subScores.move(fromOffsets: source, toOffset: destination)
        subWins.move(fromOffsets: source, toOffset: destination)
        subTotals.move(fromOffsets: source, toOffset: destination)
        subColors.move(fromOffsets: source, toOffset: destination)
        
        for i in 0..<count {
            names[i] = subNames[i]
            scores[i] = subScores[i]
            seriesWins[i] = subWins[i]
            seriesTotalPoints[i] = subTotals[i]
            playerColors[i] = subColors[i]
        }
        
        if let newIdx = subNames.firstIndex(of: currentStarterName) {
            starterIndex = newIdx
        }
    }
    
    // העברת שרביט ההתחלה עם כיוון השעון (או נגד)
    func advanceStarter() {
        guard playerCount > 0 else { return }
        if isClockwise {
            starterIndex = (starterIndex + 1) % playerCount
        } else {
            starterIndex = (starterIndex - 1 + playerCount) % playerCount
        }
        let nextName = names[starterIndex]
        switch language {
        case .he: speak("עכשיו התור להתחיל של \(nextName)")
        case .ru: speak("Сейчас очередь ходить у \(nextName)")
        case .en: speak("Now it is \(nextName)'s turn to start")
        }
    }
    
    func setStarter(index: Int) {
        guard index >= 0 && index < playerCount else { return }
        starterIndex = index
        let nextName = names[starterIndex]
        switch language {
        case .he: speak("עכשיו התור להתחיל של \(nextName)")
        case .ru: speak("Сейчас очередь ходить у \(nextName)")
        case .en: speak("Now it is \(nextName)'s turn to start")
        }
    }
    
    // הקראת ניקוד נוכחי בלבד
    func speakCurrentScoresOnly() {
        let activeScores = Array(scores.prefix(playerCount))
        let allEqual = Set(activeScores).count == 1 && activeScores.first != nil
        
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(names[i]) \(scores[i])")
        }
        let summary = parts.joined(separator: ", ")
        
        if allEqual && (activeScores.first ?? 0) > 0 {
            switch language {
            case .he: speak("תיקו! \(summary)")
            case .ru: speak("Ничья! \(summary)")
            case .en: speak("It's a tie! \(summary)")
            }
        } else {
            switch language {
            case .he: speak("מצב הניקוד: \(summary)")
            case .ru: speak("Текущий счёт: \(summary)")
            case .en: speak("Current score: \(summary)")
            }
        }
    }
    
    // הקראת מאזן סדרה נפרדת
    func speakSeriesBalanceOnly() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(names[i]) \(seriesWins[i])")
        }
        let summary = parts.joined(separator: ", ")
        switch language {
        case .he: speak("מאזן הסדרה הערב: \(summary)")
        case .ru: speak("Счёт серии за вечер: \(summary)")
        case .en: speak("Evening series score: \(summary)")
        }
    }
    
    // הקראת סך כל הנקודות בסדרה
    func speakSeriesTotalPoints() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(names[i]) \(seriesTotalPoints[i])")
        }
        let summary = parts.joined(separator: ", ")
        switch language {
        case .he: speak("סך כל הנקודות בסדרה: \(summary)")
        case .ru: speak("Всего очков за серию: \(summary)")
        case .en: speak("Total points in the series: \(summary)")
        }
    }
    
    func resetSeriesAll() {
        for i in 0..<4 {
            seriesWins[i] = 0
            seriesTotalPoints[i] = 0
        }
        switch language {
        case .he: speak("מאזן הסדרה אופס")
        case .ru: speak("Счёт серии сброшен")
        case .en: speak("Series score reset")
        }
    }
    
    func playVictoryFanfare() {
        guard playTrumpetOnWin else { return }
        AudioServicesPlaySystemSound(1025)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            AudioServicesPlaySystemSound(1335)
        }
    }
    
    func explainSetting(_ text: String) {
        speak(text)
    }
    
    // ניהול אודיו
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckMusicDuringSpeech {
                opts.insert(.duckOthers)
            } else {
                opts.insert(.mixWithOthers)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            print("Audio error: \(error)")
        }
    }
    
    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }
    
    func startListening() {
        if audioEngine.isRunning {
            stopListeningInternal(keepFlag: true)
        }
        setupRecognizer()
        configureAudioSession()
        lastProcessedText = ""
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            if !self.isSpeakingNow {
                self.recognitionRequest?.append(buffer)
            }
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.transcript = self.tr("mic_on")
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
    
    private func stopListeningInternal(keepFlag: Bool) {
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        if !keepFlag {
            isListening = false
            isAwake = false
            transcript = tr("mic_prompt")
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    
    func stopListening() {
        stopListeningInternal(keepFlag: false)
    }
    
    private func restartLoopIfNeeded() {
        guard isListening else { return }
        stopListeningInternal(keepFlag: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if self.isListening && !self.isSpeakingNow {
                self.startListening()
            }
        }
    }
    
    func handleSpeech(_ rawText: String) {
        guard rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        
        var text = rawText.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "׳", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        let wake = wakeWord.lowercased()
        if requireWakeWord {
            if text.contains(wake) || text.contains("דומינה") || text.contains("domino") || text.contains("домино") {
                isAwake = true
                text = text.replacingOccurrences(of: wake, with: "")
                           .replacingOccurrences(of: "דומינה", with: "")
                           .trimmingCharacters(in: .whitespaces)
            } else if !isAwake {
                return
            }
        }
        
        if text.contains("מה הניקוד") || text.contains("כמה כמה") || text.contains("תוצאה") || text.contains("счет") || text.contains("счёт") || text.contains("score") {
            speakCurrentScoresOnly()
            return
        }
        
        if text.contains("מאזן") || text.contains("סדרה") || text.contains("серия") || text.contains("series") {
            speakSeriesBalanceOnly()
            return
        }
        
        if text.contains("הבא") || text.contains("תור") || text.contains("следующий") || text.contains("next") {
            advanceStarter()
            return
        }
        
        if text.contains("בטל") || text.contains("מחק") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            return
        }
        
        // זיהוי שחקן
        var detectedIdx: Int? = nil
        for i in 0..<playerCount {
            let cleanName = names[i].lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
            let words = cleanName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!cleanName.isEmpty && text.contains(cleanName)) || words.contains(where: { text.contains($0) }) {
                detectedIdx = i
                break
            }
        }
        
        if detectedIdx == nil {
            if text.contains("זוג א") || text.contains("ראשון") || text.contains("первый") || text.contains("first") || text.contains("team a") {
                detectedIdx = 0
            } else if text.contains("זוג ב") || text.contains("שני") || text.contains("второй") || text.contains("second") || text.contains("team b") {
                detectedIdx = 1
            } else if playerCount >= 3 && (text.contains("שלישי") || text.contains("третий") || text.contains("third")) {
                detectedIdx = 2
            } else if playerCount >= 4 && (text.contains("רביעי") || text.contains("четвертый") || text.contains("fourth")) {
                detectedIdx = 3
            }
        }
        
        // בדיקת פקודות מותאמות אישית
        var points = 0
        for (phrase, pts) in customCommands {
            if !phrase.isEmpty && text.contains(phrase.lowercased()) {
                points = pts
                break
            }
        }
        
        // חילוץ מספר
        if points == 0 {
            let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
            if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
                points = valid
            } else {
                let wordsMap: [(String, Int)] = [
                    ("חמש עשרה", 15), ("עשרים וחמש", 25), ("שלושים וחמש", 35),
                    ("חמש", 5), ("עשר", 10), ("עשרים", 20), ("שלושים", 30), ("ארבעים", 40), ("חמישים", 50),
                    ("пять", 5), ("десять", 10), ("пятнадцать", 15), ("двадцать", 20), ("тридцать", 30), ("сорок", 40),
                    ("five", 5), ("ten", 10), ("fifteen", 15), ("twenty", 20), ("thirty", 30), ("forty", 40)
                ]
                for (w, v) in wordsMap {
                    if text.contains(w) { points = v; break }
                }
            }
        }
        
        if let idx = detectedIdx, points > 0 {
            addScore(index: idx, rawPoints: points, note: "(קולי)")
        }
    }
    
    func addScore(index: Int, rawPoints: Int, note: String = "") {
        guard index >= 0 && index < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let oldScore = scores[index]
        let newScore = oldScore + finalPts
        scores[index] = newScore
        seriesTotalPoints[index] += finalPts
        
        let pName = names[index]
        history.insert(ScoreEntry(teamName: pName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        // בדיקת ניצחון
        if newScore >= targetScore {
            winnerName = pName
            seriesWins[index] += 1
            playVictoryFanfare()
            switch language {
            case .he: speak("ניצחון ל\(pName) עם \(newScore) נקודות!")
            case .ru: speak("Победа \(pName) со счётом \(newScore)!")
            case .en: speak("Victory for \(pName) with \(newScore) points!")
            }
            showWinAlert = true
            return
        }
        
        // בדיקת חציית מדרגת 50 נקודות
        let oldMilestone = oldScore / 50
        let newMilestone = newScore / 50
        if announceFiftyMilestones && newMilestone > oldMilestone {
            let milestoneVal = newMilestone * 50
            switch language {
            case .he: speak("נוספו \(finalPts) ל\(pName). \(pName) עברו את ה-\(milestoneVal) ועומדים על \(newScore)")
            case .ru: speak("Плюс \(finalPts) для \(pName). Перешли \(milestoneVal), всего \(newScore)")
            case .en: speak("Added \(finalPts) to \(pName). Passed \(milestoneVal), now at \(newScore)")
            }
        } else {
            switch language {
            case .he: speak("נוספו \(finalPts) ל\(pName)")
            case .ru: speak("Плюс \(finalPts) для \(pName)")
            case .en: speak("Added \(finalPts) to \(pName)")
            }
        }
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if let idx = names.firstIndex(of: last.teamName) {
            scores[idx] = max(0, scores[idx] - last.points)
            seriesTotalPoints[idx] = max(0, seriesTotalPoints[idx] - last.points)
        }
        switch language {
        case .he: speak("בוטל מהלך אחרון")
        case .ru: speak("Последний ход отменён")
        case .en: speak("Last move undone")
        }
    }
    
    func resetCurrentGame() {
        for i in 0..<4 { scores[i] = 0 }
        history.removeAll()
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        isSpeakingNow = true
        configureAudioSession()
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechLocale)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        utterance.preUtteranceDelay = 0.15
        synthesizer.speak(utterance)
        
        let estDuration = max(1.4, Double(message.count) * 0.085)
        DispatchQueue.main.asyncAfter(deadline: .now() + estDuration) {
            self.isSpeakingNow = false
            if self.isListening {
                self.restartLoopIfNeeded()
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    
    var bgColor: Color {
        if vm.useCustomBgColor {
            return vm.customBgColor
        }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    var cardBgColor: Color {
        vm.isDarkMode ? Color(white: 0.14) : Color.white
    }
    
    var primaryTextColor: Color {
        vm.isDarkMode ? .white : .black
    }
    
    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()
            
            if vm.isFullScreenGame {
                fullScreenGameView
            } else {
                mainDashboardView
            }
        }
        .environment(\.layoutDirection, vm.language.layoutDirection)
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
        .alert(vm.tr("win_title"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("new_game")) { vm.resetCurrentGame() }
        } message: {
            Text("\(vm.winnerName) - \(vm.targetScore)")
        }
        .alert(vm.tr("reset_series_confirm"), isPresented: $vm.showResetSeriesAlert) {
            Button(vm.tr("cancel"), role: .cancel) {}
            Button(vm.tr("confirm"), role: .destructive) { vm.resetSeriesAll() }
        }
    }
    
    // תצוגת מסך מלא מותאמת לגודל המסך ללא גלילה
    var fullScreenGameView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let colsCount = (vm.playerCount == 2 && isLandscape) ? 2 : (vm.playerCount <= 2 ? 1 : 2)
            let rowsCount = Int(ceil(Double(vm.playerCount) / Double(colsCount)))
            let headerHeight: CGFloat = 46
            let availableHeight = max(200, geo.size.height - headerHeight - 24)
            let tileHeight = (availableHeight / CGFloat(rowsCount)) - 10
            let scale = CGFloat(vm.fullScreenScale)
            
            VStack(spacing: 8) {
                // סרגל עליון קומפקטי
                HStack(spacing: 8) {
                    Button(action: { vm.isFullScreenGame = false }) {
                        Label(vm.tr("exit_fullscreen"), systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { vm.advanceStarter() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                            Text("\(vm.names[vm.starterIndex])")
                                .lineLimit(1)
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.yellow.opacity(0.25))
                        .foregroundColor(primaryTextColor)
                        .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.speakCurrentScoresOnly() }) {
                        Label(vm.tr("read_score"), systemImage: "speaker.wave.2.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: colsCount)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        fullScreenPlayerCard(index: idx, height: tileHeight, scale: scale)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
    }
    
    func fullScreenPlayerCard(index: Int, height: CGFloat, scale: CGFloat) -> some View {
        let isStarter = (vm.starterIndex == index)
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                if isStarter {
                    Image(systemName: "star.fill")
                        .foregroundColor(.yellow)
                        .font(.caption)
                }
                Text(vm.names[index])
                    .font(.system(size: 18 * scale, weight: .bold))
                    .foregroundColor(primaryTextColor)
                    .lineLimit(1)
            }
            
            Text("\(vm.scores[index])")
                .font(.system(size: min(height * 0.36, 56 * scale), weight: .heavy))
                .foregroundColor(vm.playerColors[index])
                .minimumScaleFactor(0.5)
            
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(index: index, rawPoints: pts)
                    }
                    .font(.system(size: 13 * scale, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, max(4, height * 0.04))
                    .background(vm.playerColors[index].opacity(0.22))
                    .foregroundColor(primaryTextColor)
                    .cornerRadius(6)
                }
            }
        }
        .padding(8)
        .frame(height: height)
        .background(cardBgColor)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : vm.playerColors[index].opacity(0.6), lineWidth: isStarter ? 3 : 1.5)
        )
    }
    
    // מסך ניהול ראשי
    var mainDashboardView: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // כפתור התחל משחק (מסך מלא)
                    Button(action: { vm.isFullScreenGame = true }) {
                        HStack {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                            Text(vm.tr("start_game"))
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    
                    // מאזן הערב + סך נקודות + איפוס סדרה
                    VStack(spacing: 8) {
                        HStack {
                            Text("🏆 \(vm.tr("series_balance")):")
                                .font(.headline)
                            Spacer()
                            Button(action: { vm.speakSeriesBalanceOnly() }) {
                                Image(systemName: "speaker.wave.2.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(.blue)
                            }
                            Button(vm.tr("reset_series")) {
                                vm.showResetSeriesAlert = true
                            }
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.2))
                            .foregroundColor(.red)
                            .cornerRadius(8)
                        }
                        
                        HStack {
                            ForEach(0..<vm.playerCount, id: \.self) { i in
                                VStack(spacing: 2) {
                                    Text(vm.names[i]).font(.caption).lineLimit(1)
                                    Text("\(vm.seriesWins[i])").font(.title3.bold()).foregroundColor(vm.playerColors[i])
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        
                        Divider()
                        
                        HStack {
                            Button(action: { vm.speakSeriesTotalPoints() }) {
                                Label(vm.tr("total_series_pts"), systemImage: "sum")
                                    .font(.caption.bold())
                            }
                            Spacer()
                            ForEach(0..<vm.playerCount, id: \.self) { i in
                                Text("\(vm.seriesTotalPoints[i])")
                                    .font(.caption.bold())
                                    .foregroundColor(.secondary)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding()
                    .background(cardBgColor)
                    .cornerRadius(14)
                    
                    // שרביט התחלה (תור פתיחה)
                    HStack {
                        Image(systemName: "star.circle.fill")
                            .foregroundColor(.yellow)
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vm.tr("starter_now"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(vm.names[vm.starterIndex])
                                .font(.headline)
                        }
                        Spacer()
                        Button(action: { vm.advanceStarter() }) {
                            Label(vm.tr("next_starter"), systemImage: vm.isClockwise ? "arrow.clockwise" : "arrow.counterclockwise")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.yellow.opacity(0.25))
                                .foregroundColor(primaryTextColor)
                                .cornerRadius(10)
                        }
                    }
                    .padding(12)
                    .background(cardBgColor)
                    .cornerRadius(14)
                    
                    // כרטיסי שחקנים (2, 3 או 4)
                    let cols = vm.playerCount <= 2 ? [GridItem(.flexible()), GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible())]
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(0..<vm.playerCount, id: \.self) { idx in
                            playerCard(index: idx)
                        }
                    }
                    
                    // הקראת ניקוד נוכחי (בנפרד) + שליטה קולית
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button(action: { vm.speakCurrentScoresOnly() }) {
                                Label(vm.tr("read_score"), systemImage: "speaker.wave.3.fill")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(12)
                                    .background(Color.indigo)
                                    .foregroundColor(.white)
                                    .cornerRadius(12)
                            }
                            
                            Button(action: { vm.speakSeriesBalanceOnly() }) {
                                Label(vm.tr("read_series"), systemImage: "trophy.fill")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(12)
                                    .background(Color.teal)
                                    .foregroundColor(.white)
                                    .cornerRadius(12)
                            }
                        }
                        
                        Button(action: { vm.toggleListening() }) {
                            HStack {
                                Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                Text(vm.isListening ? vm.tr("mic_on") : vm.tr("mic_off"))
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(vm.isListening ? Color.green : Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        
                        if !vm.transcript.isEmpty {
                            Text(vm.transcript)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding()
                    .background(cardBgColor)
                    .cornerRadius(14)
                    
                    // ביטול מהלך ומשחק חדש
                    HStack(spacing: 12) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .fontWeight(.bold)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.resetCurrentGame() }) {
                            Label(vm.tr("new_game"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.red)
                                .foregroundColor(.white)
                                .fontWeight(.bold)
                                .cornerRadius(12)
                        }
                    }
                    
                    // היסטוריית ניקוד
                    VStack(alignment: .leading, spacing: 6) {
                        Text("📜 \(vm.tr("history"))")
                            .font(.headline)
                        ForEach(vm.history) { item in
                            HStack {
                                Text("\(item.teamName): +\(item.points)")
                                Spacer()
                                Text(item.note).font(.caption).foregroundColor(.secondary)
                            }
                            Divider()
                        }
                    }
                    .padding()
                    .background(cardBgColor)
                    .cornerRadius(14)
                }
                .padding()
            }
            .background(bgColor.ignoresSafeArea())
            .navigationTitle(vm.tr("title"))
            .toolbar {
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
    
    func playerCard(index: Int) -> some View {
        let isStarter = (vm.starterIndex == index)
        return VStack(spacing: 8) {
            HStack(spacing: 4) {
                Button(action: { vm.setStarter(index: index) }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .foregroundColor(isStarter ? .yellow : .gray)
                        .font(.caption)
                }
                
                TextField("", text: $vm.names[index])
                    .multilineTextAlignment(.center)
                    .font(.subheadline.bold())
                    .padding(4)
                    .background(Color.gray.opacity(0.15))
                    .cornerRadius(6)
                
                Menu {
                    ForEach(vm.savedNames, id: \.self) { saved in
                        Button(saved) {
                            vm.names[index] = saved
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle.fill")
                        .foregroundColor(vm.playerColors[index])
                }
            }
            
            Text("\(vm.scores[index])")
                .font(.system(size: 42, weight: .heavy))
                .foregroundColor(vm.playerColors[index])
            
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(index: index, rawPoints: pts)
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(vm.playerColors[index].opacity(0.18))
                    .foregroundColor(primaryTextColor)
                    .cornerRadius(6)
                }
            }
        }
        .padding(10)
        .background(cardBgColor)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : vm.playerColors[index].opacity(0.5), lineWidth: isStarter ? 2.5 : 1.5)
        )
    }
    
    // מסך הגדרות מלא עם גרירת שחקנים, מחיקת שמות והסבר קולי
    var settingsSheet: some View {
        NavigationView {
            Form {
                // 1. משתתפים וסידור בגרירה
                Section(header: Text(vm.tr("sec_players")), footer: Text(vm.tr("drag_hint"))) {
                    Picker(vm.tr("player_count"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    
                    Toggle(vm.tr("clockwise_toggle"), isOn: $vm.isClockwise)
                    
                    ForEach(0..<vm.playerCount, id: \.self) { i in
                        HStack {
                            Image(systemName: "line.3.horizontal")
                                .foregroundColor(.secondary)
                            Text("\(i + 1).")
                                .foregroundColor(.secondary)
                            TextField("", text: $vm.names[i])
                            ColorPicker("", selection: $vm.playerColors[i])
                                .labelsHidden()
                        }
                    }
                    .onMove(perform: vm.movePlayer)
                }
                
                // 2. רשימת שמות שמורים + מחיקה
                Section(header: Text(vm.tr("saved_names"))) {
                    HStack {
                        TextField(vm.tr("add_name"), text: $vm.newSavedNameInput)
                        Button(action: {
                            let clean = vm.newSavedNameInput.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty && !vm.savedNames.contains(clean) {
                                vm.savedNames.append(clean)
                                vm.newSavedNameInput = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundColor(.green)
                        }
                    }
                    
                    ForEach(vm.savedNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(action: {
                                vm.savedNames.removeAll { $0 == name }
                            }) {
                                Image(systemName: "trash.fill")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(BorderlessButtonStyle())
                        }
                    }
                    .onDelete { idxSet in
                        vm.savedNames.remove(atOffsets: idxSet)
                    }
                }
                
                // 3. שמע והקראה קולית + לחצני הסבר קולי
                Section(header: Text(vm.tr("sec_audio"))) {
                    HStack {
                        Toggle(vm.tr("voice_feedback"), isOn: $vm.voiceFeedback)
                        Button(action: { vm.explainSetting("הפעלה או כיבוי של ההקראה הקולית ברמקול") }) {
                            Image(systemName: "speaker.wave.2.circle.fill").foregroundColor(.blue)
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                    
                    VStack(alignment: .leading) {
                        HStack {
                            Text("\(vm.tr("speech_vol")): \(Int(vm.speechVolume * 100))%")
                            Spacer()
                            Button(action: { vm.explainSetting("שליטה בעוצמת הקול של ההקראה בנפרד מווליום המוזיקה בטלפון") }) {
                                Image(systemName: "speaker.wave.2.circle.fill").foregroundColor(.blue)
                            }.buttonStyle(BorderlessButtonStyle())
                        }
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.1)
                    }
                    
                    HStack {
                        Toggle(vm.tr("duck_music"), isOn: $vm.duckMusicDuringSpeech)
                        Button(action: { vm.explainSetting("מנמיך מעט את המוזיקה ביוטיוב בזמן ההקראה ומחזיר מיד בסיום") }) {
                            Image(systemName: "speaker.wave.2.circle.fill").foregroundColor(.blue)
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                    
                    HStack {
                        Toggle(vm.tr("announce_50"), isOn: $vm.announceFiftyMilestones)
                        Button(action: { vm.explainSetting("מכריז אוטומטית בכל פעם ששחקן או זוג חוצים כפולה של חמישים נקודות") }) {
                            Image(systemName: "speaker.wave.2.circle.fill").foregroundColor(.blue)
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                    
                    HStack {
                        Toggle(vm.tr("trumpet_win"), isOn: $vm.playTrumpetOnWin)
                        Button(action: { vm.explainSetting("משמיע תרועת חצוצרות ניצחון כשאחד המשתתפים מגיע ליעד") }) {
                            Image(systemName: "speaker.wave.2.circle.fill").foregroundColor(.blue)
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                }
                
                // 4. עיצוב, שפה וגודל משבצות
                Section(header: Text(vm.tr("sec_design"))) {
                    Picker(vm.tr("language"), selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .onChange(of: vm.language) { _ in
                        vm.setupRecognizer()
                    }
                    
                    Toggle(vm.tr("dark_mode"), isOn: $vm.isDarkMode)
                    Toggle(vm.tr("custom_bg"), isOn: $vm.useCustomBgColor)
                    if vm.useCustomBgColor {
                        ColorPicker(vm.tr("pick_bg"), selection: $vm.customBgColor)
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("tile_scale")): \(Int(vm.fullScreenScale * 100))%")
                        Slider(value: $vm.fullScreenScale, in: 0.75...1.35, step: 0.05)
                    }
                }
                
                // 5. חוקי משחק ופקודות אישיות
                Section(header: Text(vm.tr("sec_rules"))) {
                    Stepper("\(vm.tr("target_score")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("round_five"), isOn: $vm.roundToFive)
                    Toggle(vm.tr("wake_word_req"), isOn: $vm.requireWakeWord)
                    if vm.requireWakeWord {
                        TextField(vm.tr("wake_word"), text: $vm.wakeWord)
                    }
                }
                
                Section(header: Text(vm.tr("sec_custom_cmd"))) {
                    HStack {
                        TextField(vm.tr("cmd_phrase"), text: $vm.newCmdPhrase)
                        Stepper("+\(vm.newCmdPoints)", value: $vm.newCmdPoints, in: 5...100, step: 5)
                        Button(action: {
                            let clean = vm.newCmdPhrase.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty {
                                vm.customCommands[clean] = vm.newCmdPoints
                                vm.newCmdPhrase = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill").foregroundColor(.green)
                        }
                    }
                    ForEach(Array(vm.customCommands.keys.sorted()), id: \.self) { key in
                        HStack {
                            Text(key)
                            Spacer()
                            Text("+\(vm.customCommands[key] ?? 0)")
                            Button(action: { vm.customCommands.removeValue(forKey: key) }) {
                                Image(systemName: "trash").foregroundColor(.red)
                            }.buttonStyle(BorderlessButtonStyle())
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
        .environment(\.layoutDirection, vm.language.layoutDirection)
    }
}
