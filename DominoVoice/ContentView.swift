import SwiftUI
import Speech
import AVFoundation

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
    var localeIdentifier: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
}

struct ScoreEntry: Identifiable, Codable {
    let id: UUID
    let playerIndex: Int
    let playerName: String
    let points: Int
    let note: String
    
    init(playerIndex: Int, playerName: String, points: Int, note: String) {
        self.id = UUID()
        self.playerIndex = playerIndex
        self.playerName = playerName
        self.points = points
        self.note = note
    }
}

struct CustomVoiceCommand: Identifiable, Codable, Equatable {
    let id: UUID
    var phrase: String
    var points: Int
    var isReset: Bool
    
    init(phrase: String, points: Int, isReset: Bool = false) {
        self.id = UUID()
        self.phrase = phrase
        self.points = points
        self.isReset = isReset
    }
}

struct PlayerState: Identifiable, Codable {
    let id: UUID
    var name: String
    var score: Int
    var seriesWins: Int
    var seriesTotalPoints: Int
    var colorHex: String
    
    init(name: String, colorHex: String) {
        self.id = UUID()
        self.name = name
        self.score = 0
        self.seriesWins = 0
        self.seriesTotalPoints = 0
        self.colorHex = colorHex
    }
}

extension Color {
    init(hex: String) {
        let hexClean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hexClean).scanHexInt64(&int)
        let r, g, b: UInt64
        switch hexClean.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 122, 255)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
    
    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    @Published var language: AppLanguage = .he {
        didSet { setupSpeechRecognizer() }
    }
    
    @Published var playerCount: Int = 2 {
        didSet {
            if starterIndex >= playerCount { starterIndex = nil }
        }
    }
    
    // סדר השחקנים סביב השולחן:
    // עבור 4 שחקנים: 0=ימין למעלה, 1=שמאל למעלה, 2=שמאל למטה, 3=ימין למטה (מעבר עם כיוון השעון 0 -> 1 -> 2 -> 3 -> 0)
    @Published var players: [PlayerState] = [
        PlayerState(name: "זוג א׳", colorHex: "007AFF"),
        PlayerState(name: "זוג ב׳", colorHex: "34C759"),
        PlayerState(name: "שחקן 3", colorHex: "FF9500"),
        PlayerState(name: "שחקן 4", colorHex: "AF52DE")
    ]
    
    @Published var savedNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי", "דני", "יוסי"]
    @Published var history: [ScoreEntry] = []
    
    // שרביט התחלה (nil בתחילת משחקון עד לבחירת פותח ה-5:5)
    @Published var starterIndex: Int? = nil
    @Published var clockwiseOrder: Bool = true
    
    // הגדרות משחק וצבעים
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var announceEvery50: Bool = true
    @Published var roundToFive: Bool = true
    @Published var speechVolume: Float = 1.0
    @Published var duckMusicOnSpeak: Bool = true
    
    @Published var isDarkTheme: Bool = true
    @Published var useCustomBgColor: Bool = false
    @Published var customBgColor: Color = Color(hex: "101820")
    @Published var fullScreenScale: Double = 1.0
    @Published var isFullScreenGame: Bool = false
    
    // פקודות קוליות מותאמות אישית
    @Published var customCommands: [CustomVoiceCommand] = [
        CustomVoiceCommand(phrase: "דאבל", points: 20, isReset: false),
        CustomVoiceCommand(phrase: "סגירה", points: 30, isReset: false)
    ]
    
    // מצב שמע וזיהוי דיבור
    @Published var isListening: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var isSpeakingNow: Bool = false
    
    override init() {
        super.init()
        setupSpeechRecognizer()
        requestPermissions()
    }
    
    func tr(_ key: String) -> String {
        switch language {
        case .he:
            switch key {
            case "title": return "🎲 דומינו קולי"
            case "start_game": return "התחל משחק (מסך מלא)"
            case "exit_full": return "יציאה"
            case "new_round": return "סבב חדש"
            case "select_starter_hint": return "בחר פותח (5:5)"
            case "starter_badge": return "פותח"
            case "read_score": return "הקרא ניקוד"
            case "read_series": return "הקרא מאזן סדרה"
            case "total_series_pts": return "סך נקודות בסדרה"
            case "reset_series": return "אפס סדרה"
            case "reset_series_confirm": return "לאפס את מאזן הסדרה וסך הנקודות?"
            case "cancel": return "ביטול"
            case "confirm": return "אישור"
            case "series_balance": return "🏆 מאזן סדרה"
            case "mic_on": return "האזנה פעילה (לחץ להשהיה)"
            case "mic_off": return "הפעל האזנה קולית"
            case "undo": return "בטל מהלך"
            case "new_game": return "משחקון חדש"
            case "history": return "📜 היסטוריית ניקוד"
            case "settings": return "הגדרות"
            case "close": return "סגור"
            case "lang_sec": return "שפה / Language / Язык"
            case "players_sec": return "משתתפים וסדר ישיבה (גרור לסידור)"
            case "player_count": return "כמות משתתפים"
            case "clockwise": return "העברת תור עם כיוון השעון"
            case "saved_names_sec": return "רשימת שמות שמורה (הוספה ומחיקה)"
            case "add_name_placeholder": return "הקלד שם להוספה..."
            case "add": return "הוסף"
            case "audio_sec": return "הקראה וווליום"
            case "voice_on": return "הקראה קולית פעילה"
            case "speech_vol": return "עוצמת הקראה (נפרד מהטלפון)"
            case "duck_music": return "הנמך מוזיקה (YouTube) בזמן הקראה"
            case "announce_50": return "עדכון קולי כל 50 נקודות"
            case "rules_sec": return "חוקי משחק ותצוגה"
            case "target_score": return "יעד ניצחון"
            case "round_5": return "עיגול אוטומטי לכפולות 5"
            case "dark_mode": return "מצב כהה (רקע שחור)"
            case "custom_bg": return "צבע רקע מותאם אישית"
            case "pick_bg": return "בחר צבע רקע"
            case "full_scale": return "גודל משבצות במסך מלא"
            case "custom_cmd_sec": return "פקודות קוליות מותאמות אישית"
            case "victory_title": return "🏆 ניצחון!"
            default: return key
            }
        case .ru:
            switch key {
            case "title": return "🎲 Домино Голос"
            case "start_game": return "Начать игру (Полный экран)"
            case "exit_full": return "Выход"
            case "new_round": return "Новый раунд"
            case "select_starter_hint": return "Кто ходит (5:5)"
            case "starter_badge": return "Ходит"
            case "read_score": return "Озвучить счёт"
            case "read_series": return "Счёт серии"
            case "total_series_pts": return "Всего очков в серии"
            case "reset_series": return "Сброс серии"
            case "reset_series_confirm": return "Сбросить счёт серии и общие очки?"
            case "cancel": return "Отмена"
            case "confirm": return "Да"
            case "series_balance": return "🏆 Счёт серии"
            case "mic_on": return "Микрофон активен (пауза)"
            case "mic_off": return "Включить голосовой ввод"
            case "undo": return "Отменить ход"
            case "new_game": return "Новая партия"
            case "history": return "📜 История очков"
            case "settings": return "Настройки"
            case "close": return "Закрыть"
            case "lang_sec": return "Язык / Language / שפה"
            case "players_sec": return "Игроки и порядок (перетащите)"
            case "player_count": return "Количество игроков"
            case "clockwise": return "Передача хода по часовой стрелке"
            case "saved_names_sec": return "Сохранённые имена"
            case "add_name_placeholder": return "Введите имя..."
            case "add": return "Добавить"
            case "audio_sec": return "Озвучка и громкость"
            case "voice_on": return "Голосовая озвучка"
            case "speech_vol": return "Громкость речи (отдельно)"
            case "duck_music": return "Приглушать музыку при озвучке"
            case "announce_50": return "Озвучивать каждые 50 очков"
            case "rules_sec": return "Правила и экран"
            case "target_score": return "Цель игры"
            case "round_5": return "Округлять до 5"
            case "dark_mode": return "Тёмная тема"
            case "custom_bg": return "Свой цвет фона"
            case "pick_bg": return "Выбрать цвет фона"
            case "full_scale": return "Размер карточек на полном экране"
            case "custom_cmd_sec": return "Свои голосовые команды"
            case "victory_title": return "🏆 Победа!"
            default: return key
            }
        case .en:
            switch key {
            case "title": return "🎲 Domino Voice"
            case "start_game": return "Start Game (Full Screen)"
            case "exit_full": return "Exit"
            case "new_round": return "New Round"
            case "select_starter_hint": return "Pick Starter (5:5)"
            case "starter_badge": return "Starts"
            case "read_score": return "Read Score"
            case "read_series": return "Read Series"
            case "total_series_pts": return "Total Series Points"
            case "reset_series": return "Reset Series"
            case "reset_series_confirm": return "Reset series wins and total points?"
            case "cancel": return "Cancel"
            case "confirm": return "Confirm"
            case "series_balance": return "🏆 Series Balance"
            case "mic_on": return "Listening (Tap to Pause)"
            case "mic_off": return "Start Voice Listening"
            case "undo": return "Undo"
            case "new_game": return "New Game"
            case "history": return "📜 Score History"
            case "settings": return "Settings"
            case "close": return "Close"
            case "lang_sec": return "Language / שפה / Язык"
            case "players_sec": return "Players & Seating Order (Drag)"
            case "player_count": return "Number of Players"
            case "clockwise": return "Pass turn clockwise"
            case "saved_names_sec": return "Saved Player Names"
            case "add_name_placeholder": return "Enter name..."
            case "add": return "Add"
            case "audio_sec": return "Voice & Volume"
            case "voice_on": return "Voice Feedback"
            case "speech_vol": return "Speech Volume (Independent)"
            case "duck_music": return "Duck Music (YouTube) When Speaking"
            case "announce_50": return "Announce Every 50 Points"
            case "rules_sec": return "Game Rules & Display"
            case "target_score": return "Target Score"
            case "round_5": return "Round to Multiples of 5"
            case "dark_mode": return "Dark Theme"
            case "custom_bg": return "Custom Background Color"
            case "pick_bg": return "Pick Background Color"
            case "full_scale": return "Full Screen Card Scale"
            case "custom_cmd_sec": return "Custom Voice Commands"
            case "victory_title": return "🏆 Victory!"
            default: return key
            }
        }
    }
    
    func setupSpeechRecognizer() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeIdentifier))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    // ניהול שרביט ההתחלה: בחירת פותח (5:5) והעברת תור לפי הסדר סביב השולחן
    func setStarter(index: Int) {
        guard index >= 0 && index < playerCount else { return }
        starterIndex = index
        let name = players[index].name
        switch language {
        case .he: speak("עכשיו התור להתחיל של \(name)")
        case .ru: speak("Сейчас ходит \(name)")
        case .en: speak("Now it is \(name)'s turn to start")
        }
    }
    
    func advanceStarterNextRound() {
        guard playerCount > 0 else { return }
        if let current = starterIndex {
            let next: Int
            if clockwiseOrder {
                next = (current + 1) % playerCount
            } else {
                next = (current - 1 + playerCount) % playerCount
            }
            setStarter(index: next)
        } else {
            setStarter(index: 0)
        }
    }
    
    func addScore(playerIndex: Int, rawPoints: Int, note: String = "") {
        guard playerIndex >= 0 && playerIndex < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let oldScore = players[playerIndex].score
        let newScore = oldScore + finalPts
        players[playerIndex].score = newScore
        players[playerIndex].seriesTotalPoints += finalPts
        
        let pName = players[playerIndex].name
        history.insert(ScoreEntry(playerIndex: playerIndex, playerName: pName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        // בדיקת חציית מדרגת 50 נקודות
        let oldMilestone = oldScore / 50
        let newMilestone = newScore / 50
        let crossedFifty = announceEvery50 && (newMilestone > oldMilestone) && (newScore < targetScore)
        
        // בדיקת תיקו
        let activeScores = players.prefix(playerCount).map { $0.score }
        let isTie = (playerCount == 2 && activeScores[0] == activeScores[1] && activeScores[0] > 0) ||
                    (playerCount > 2 && activeScores.filter({ $0 == newScore }).count > 1 && newScore > 0)
        
        if newScore >= targetScore {
            players[playerIndex].seriesWins += 1
            winnerName = pName
            playVictoryFanfare()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                switch self.language {
                case .he: self.speak("ניצחון ל\(pName) עם \(newScore) נקודות!")
                case .ru: self.speak("Победа! \(pName) набрал \(newScore) очков!")
                case .en: self.speak("Victory for \(pName) with \(newScore) points!")
                }
            }
            showWinAlert = true
        } else if crossedFifty {
            let milestoneVal = newMilestone * 50
            switch language {
            case .he: speak("נוספו \(finalPts) ל\(pName). \(pName) עברו את \(milestoneVal) הנקודות! \(buildCurrentScoreSentence())")
            case .ru: speak("Плюс \(finalPts) для \(pName). Пройдено \(milestoneVal) очков! \(buildCurrentScoreSentence())")
            case .en: speak("Added \(finalPts) to \(pName). \(pName) passed \(milestoneVal) points! \(buildCurrentScoreSentence())")
            }
        } else if isTie {
            switch language {
            case .he: speak("נוספו \(finalPts) ל\(pName). תיקו! \(newScore) נקודות")
            case .ru: speak("Плюс \(finalPts) для \(pName). Ничья! \(newScore) очков")
            case .en: speak("Added \(finalPts) to \(pName). It's a tie at \(newScore) points")
            }
        } else {
            switch language {
            case .he: speak("נוספו \(finalPts) ל\(pName)")
            case .ru: speak("Плюс \(finalPts) для \(pName)")
            case .en: speak("Added \(finalPts) to \(pName)")
            }
        }
    }
    
    func buildCurrentScoreSentence() -> String {
        let active = Array(players.prefix(playerCount))
        switch language {
        case .he:
            return active.map { "\($0.name): \($0.score)" }.joined(separator: ", ")
        case .ru:
            return active.map { "\($0.name): \($0.score)" }.joined(separator: ", ")
        case .en:
            return active.map { "\($0.name): \($0.score)" }.joined(separator: ", ")
        }
    }
    
    func speakCurrentScoresOnly() {
        let active = Array(players.prefix(playerCount))
        if playerCount == 2 && active[0].score == active[1].score {
            switch language {
            case .he: speak("מצב הניקוד: תיקו \(active[0].score)")
            case .ru: speak("Текущий счёт: ничья \(active[0].score)")
            case .en: speak("Current score: tied at \(active[0].score)")
            }
            return
        }
        switch language {
        case .he: speak("מצב הניקוד: \(buildCurrentScoreSentence())")
        case .ru: speak("Текущий счёт: \(buildCurrentScoreSentence())")
        case .en: speak("Current score: \(buildCurrentScoreSentence())")
        }
    }
    
    func speakSeriesBalanceOnly() {
        let active = Array(players.prefix(playerCount))
        let summary = active.map { "\($0.name): \($0.seriesWins)" }.joined(separator: ", ")
        switch language {
        case .he: speak("מאזן הסדרה: \(summary)")
        case .ru: speak("Счёт серии: \(summary)")
        case .en: speak("Series balance: \(summary)")
        }
    }
    
    func speakTotalSeriesPoints() {
        let active = Array(players.prefix(playerCount))
        let summary = active.map { "\($0.name): \($0.seriesTotalPoints)" }.joined(separator: ", ")
        switch language {
        case .he: speak("סך כל הנקודות בסדרה: \(summary)")
        case .ru: speak("Всего очков за серию: \(summary)")
        case .en: speak("Total points in series: \(summary)")
        }
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if last.playerIndex < players.count {
            players[last.playerIndex].score = max(0, players[last.playerIndex].score - last.points)
            players[last.playerIndex].seriesTotalPoints = max(0, players[last.playerIndex].seriesTotalPoints - last.points)
        }
        switch language {
        case .he: speak("בוטל מהלך אחרון")
        case .ru: speak("Последний ход отменён")
        case .en: speak("Last move undone")
        }
    }
    
    func resetCurrentGame() {
        for i in 0..<players.count {
            players[i].score = 0
        }
        history.removeAll()
        starterIndex = nil
    }
    
    func resetEntireSeries() {
        resetCurrentGame()
        for i in 0..<players.count {
            players[i].seriesWins = 0
            players[i].seriesTotalPoints = 0
        }
        switch language {
        case .he: speak("הסדרה אופסה")
        case .ru: speak("Серия сброшена")
        case .en: speak("Series reset")
        }
    }
    
    // יצירת תרועת חצוצרות ניצחון סינתטית נקייה (ללא תלות בקבצי אודיו חיצוניים)
    func playVictoryFanfare() {
        let sampleRate: Double = 44100
        let notes: [(freq: Double, dur: Double)] = [
            (523.25, 0.14), (659.25, 0.14), (783.99, 0.14), (1046.50, 0.42)
        ]
        var pcmData = Data()
        for note in notes {
            let frames = Int(sampleRate * note.dur)
            for i in 0..<frames {
                let t = Double(i) / sampleRate
                let env = min(1.0, Double(i) / 400.0) * max(0.0, 1.0 - (t / note.dur) * 0.3)
                let wave = sin(2.0 * .pi * note.freq * t) + 0.4 * sin(4.0 * .pi * note.freq * t)
                let sample = Int16(max(-32767, min(32767, wave * 12000.0 * Double(speechVolume) * env)))
                var le = sample.littleEndian
                pcmData.append(Data(bytes: &le, count: 2))
            }
        }
        var wav = Data()
        let dataSize = UInt32(pcmData.count)
        let fileSize = dataSize + 36
        wav.append("RIFF".data(using: .ascii)!)
        var fs = fileSize.littleEndian; wav.append(Data(bytes: &fs, count: 4))
        wav.append("WAVEfmt ".data(using: .ascii)!)
        var fmtLen: UInt32 = 16; fmtLen = fmtLen.littleEndian; wav.append(Data(bytes: &fmtLen, count: 4))
        var audioFmt: UInt16 = 1; audioFmt = audioFmt.littleEndian; wav.append(Data(bytes: &audioFmt, count: 2))
        var channels: UInt16 = 1; channels = channels.littleEndian; wav.append(Data(bytes: &channels, count: 2))
        var sr = UInt32(sampleRate).littleEndian; wav.append(Data(bytes: &sr, count: 4))
        var byteRate = UInt32(sampleRate * 2).littleEndian; wav.append(Data(bytes: &byteRate, count: 4))
        var blockAlign: UInt16 = 2; blockAlign = blockAlign.littleEndian; wav.append(Data(bytes: &blockAlign, count: 2))
        var bitsPerSample: UInt16 = 16; bitsPerSample = bitsPerSample.littleEndian; wav.append(Data(bytes: &bitsPerSample, count: 2))
        wav.append("data".data(using: .ascii)!)
        var ds = dataSize.littleEndian; wav.append(Data(bytes: &ds, count: 4))
        wav.append(pcmData)
        
        do {
            audioPlayer = try AVAudioPlayer(data: wav)
            audioPlayer?.volume = speechVolume
            audioPlayer?.play()
        } catch {}
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        isSpeakingNow = true
        if audioEngine.isRunning {
            audioEngine.pause()
        }
        
        let session = AVAudioSession.sharedInstance()
        do {
            let opts: AVAudioSession.CategoryOptions = duckMusicOnSpeak ? [.defaultToSpeaker, .duckOthers] : [.defaultToSpeaker, .mixWithOthers]
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: language.localeIdentifier)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        utterance.preUtteranceDelay = 0.1
        synthesizer.speak(utterance)
        
        let estDuration = max(1.3, Double(message.count) * 0.085)
        DispatchQueue.main.asyncAfter(deadline: .now() + estDuration) {
            self.isSpeakingNow = false
            self.lastProcessedText = ""
            if self.isListening {
                try? self.audioEngine.start()
            } else if self.duckMusicOnSpeak {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }
    
    // זיהוי דיבור
    func toggleListening() {
        if isListening { stopListening() } else { startListening() }
    }
    
    func startListening() {
        if audioEngine.isRunning { stopListening() }
        let session = AVAudioSession.sharedInstance()
        do {
            let opts: AVAudioSession.CategoryOptions = duckMusicOnSpeak ? [.defaultToSpeaker, .duckOthers, .allowBluetooth] : [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
        lastProcessedText = ""
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            if !self.isSpeakingNow {
                self.recognitionRequest?.append(buffer)
            }
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            isListening = true
            transcript = language == .he ? "מאזין לפקודה..." : (language == .ru ? "Слушаю..." : "Listening...")
        } catch {
            transcript = "Mic Error"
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
                DispatchQueue.main.async { self.restartLoopIfNeeded() }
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if self.isListening { self.startListening() }
        }
    }
    
    func handleSpeech(_ rawText: String) {
        guard !isSpeakingNow, rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        let text = rawText.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        
        if text.contains("ניקוד") || text.contains("תוצאה") || text.contains("כמה כמה") || text.contains("счет") || text.contains("счёт") || text.contains("score") {
            speakCurrentScoresOnly()
            return
        }
        if text.contains("סדרה") || text.contains("серия") || text.contains("series") {
            speakSeriesBalanceOnly()
            return
        }
        if text.contains("סבב חדש") || text.contains("תור הבא") || text.contains("следующий") || text.contains("next round") {
            advanceStarterNextRound()
            return
        }
        if text.contains("בטל") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            return
        }
        
        // זיהוי שחקן
        var targetIdx: Int? = nil
        for i in 0..<playerCount {
            let pName = players[i].name.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
            let words = pName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!pName.isEmpty && text.contains(pName)) || words.contains(where: { text.contains($0) }) {
                targetIdx = i
                break
            }
        }
        if targetIdx == nil {
            if text.contains("זוג א") || text.contains("ראשון") || text.contains("первый") || text.contains("first") { targetIdx = 0 }
            else if text.contains("זוג ב") || text.contains("שני") || text.contains("второй") || text.contains("second") { targetIdx = 1 }
            else if playerCount >= 3 && (text.contains("שלישי") || text.contains("третий") || text.contains("third")) { targetIdx = 2 }
            else if playerCount >= 4 && (text.contains("רביעי") || text.contains("четвертый") || text.contains("fourth")) { targetIdx = 3 }
        }
        
        // בדיקת פקודות מותאמות אישית
        for cmd in customCommands {
            if !cmd.phrase.isEmpty && text.contains(cmd.phrase.lowercased()) {
                if cmd.isReset {
                    resetCurrentGame()
                    return
                } else if let idx = targetIdx {
                    addScore(playerIndex: idx, rawPoints: cmd.points, note: "(\(cmd.phrase))")
                    return
                }
            }
        }
        
        // חילוץ נקודות
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let idx = targetIdx, let pts = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
            addScore(playerIndex: idx, rawPoints: pts, note: "(קולי)")
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var showResetSeriesAlert = false
    @State private var showTotalSeriesSheet = false
    
    var bgColor: Color {
        if vm.useCustomBgColor { return vm.customBgColor }
        return vm.isDarkTheme ? Color.black : Color(UIColor.systemGroupedBackground)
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
        .preferredColorScheme(vm.isDarkTheme ? .dark : .light)
        .environment(\.layoutDirection, vm.language == .he ? .rightToLeft : .leftToRight)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .sheet(isPresented: $showSettings) {
            SettingsView(vm: vm)
        }
        .alert(vm.tr("victory_title"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("new_game")) { vm.resetCurrentGame() }
        } message: {
            Text(vm.winnerName)
        }
        .alert(vm.tr("reset_series"), isPresented: $showResetSeriesAlert) {
            Button(vm.tr("cancel"), role: .cancel) {}
            Button(vm.tr("confirm"), role: .destructive) { vm.resetEntireSeries() }
        } message: {
            Text(vm.tr("reset_series_confirm"))
        }
        .alert(vm.tr("total_series_pts"), isPresented: $showTotalSeriesSheet) {
            Button(vm.tr("close"), role: .cancel) {}
        } message: {
            Text(vm.players.prefix(vm.playerCount).map { "\($0.name): \($0.seriesTotalPoints)" }.joined(separator: "\n"))
        }
    }
    
    // פריסת שחקנים לפי סדר שעון אמיתי על המסך:
    // ב-4 שחקנים: שורה עליונה [0 (ימין), 1 (שמאל)], שורה תחתונה [3 (ימין), 2 (שמאל)] -> מעבר 0 -> 1 -> 2 -> 3 הולך בדיוק עם כיוון השעון!
    // ב-3 שחקנים: שורה עליונה [0 (ימין), 1 (שמאל)], שורה תחתונה [2 (מרכז)] -> מעבר 0 -> 1 -> 2 הולך בדיוק עם כיוון השעון!
    @ViewBuilder
    func clockwiseTableGrid(compact: Bool, cardHeight: CGFloat? = nil) -> some View {
        if vm.playerCount == 2 {
            HStack(spacing: 10) {
                playerCard(index: 0, compact: compact, fixedHeight: cardHeight)
                playerCard(index: 1, compact: compact, fixedHeight: cardHeight)
            }
        } else if vm.playerCount == 3 {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    playerCard(index: 0, compact: compact, fixedHeight: cardHeight)
                    playerCard(index: 1, compact: compact, fixedHeight: cardHeight)
                }
                playerCard(index: 2, compact: compact, fixedHeight: cardHeight)
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    playerCard(index: 0, compact: compact, fixedHeight: cardHeight)
                    playerCard(index: 1, compact: compact, fixedHeight: cardHeight)
                }
                HStack(spacing: 10) {
                    playerCard(index: 3, compact: compact, fixedHeight: cardHeight)
                    playerCard(index: 2, compact: compact, fixedHeight: cardHeight)
                }
            }
        }
    }
    
    var mainDashboardView: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 12) {
                    // כפתור התחל משחק (מסך מלא)
                    Button(action: { vm.isFullScreenGame = true }) {
                        HStack {
                            Image(systemName: "play.fill")
                            Text(vm.tr("start_game"))
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    
                    // סרגל מאזן סדרה + כפתורי סדרה
                    VStack(spacing: 8) {
                        HStack {
                            Text(vm.tr("series_balance"))
                                .font(.subheadline).bold()
                            Spacer()
                            ForEach(0..<vm.playerCount, id: \.self) { i in
                                Text("\(vm.players[i].name): \(vm.players[i].seriesWins)")
                                    .font(.caption).bold()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: vm.players[i].colorHex).opacity(0.25))
                                    .cornerRadius(6)
                            }
                        }
                        
                        HStack(spacing: 8) {
                            Button(action: { vm.speakSeriesBalanceOnly() }) {
                                Label(vm.tr("read_series"), systemImage: "speaker.wave.2.fill")
                                    .font(.caption).bold()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.blue.opacity(0.2))
                                    .cornerRadius(8)
                            }
                            
                            Button(action: {
                                showTotalSeriesSheet = true
                                vm.speakTotalSeriesPoints()
                            }) {
                                Label(vm.tr("total_series_pts"), systemImage: "sum")
                                    .font(.caption).bold()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.purple.opacity(0.2))
                                    .cornerRadius(8)
                            }
                            
                            Button(action: { showResetSeriesAlert = true }) {
                                Text(vm.tr("reset_series"))
                                    .font(.caption).bold()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(Color.red.opacity(0.25))
                                    .foregroundColor(.red)
                                    .cornerRadius(8)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
                    .cornerRadius(12)
                    
                    // סרגל שרביט התחלה וסבב חדש
                    HStack(spacing: 8) {
                        if let starter = vm.starterIndex, starter < vm.playerCount {
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill").foregroundColor(.yellow)
                                Text("\(vm.tr("starter_badge")): \(vm.players[starter].name)")
                                    .font(.subheadline).bold()
                            }
                        } else {
                            Text(vm.tr("select_starter_hint"))
                                .font(.caption)
                                .foregroundColor(.orange)
                        }
                        Spacer()
                        Button(action: { vm.advanceStarterNextRound() }) {
                            Label(vm.tr("new_round"), systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption).bold()
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.yellow.opacity(0.25))
                                .foregroundColor(.primary)
                                .cornerRadius(8)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
                    .cornerRadius(10)
                    
                    // לוח ניקוד מסודר לפי כיוון השעון
                    clockwiseTableGrid(compact: false)
                    
                    // הקראת ניקוד נוכחי + מיקרופון
                    HStack(spacing: 8) {
                        Button(action: { vm.speakCurrentScoresOnly() }) {
                            Label(vm.tr("read_score"), systemImage: "speaker.wave.3.fill")
                                .font(.subheadline).bold()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.indigo)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.toggleListening() }) {
                            HStack {
                                Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                Text(vm.isListening ? vm.tr("mic_on") : vm.tr("mic_off"))
                                    .font(.subheadline).bold()
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(vm.isListening ? Color.green : Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                    }
                    
                    if vm.isListening && !vm.transcript.isEmpty {
                        Text(vm.transcript)
                            .font(.caption)
                            .padding(8)
                            .frame(maxWidth: .infinity)
                            .background(Color.black.opacity(0.25))
                            .cornerRadius(8)
                    }
                    
                    // ביטול מהלך ומשחקון חדש
                    HStack(spacing: 10) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                .font(.subheadline).bold()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .cornerRadius(10)
                        }
                        
                        Button(action: { vm.resetCurrentGame() }) {
                            Label(vm.tr("new_game"), systemImage: "arrow.clockwise")
                                .font(.subheadline).bold()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                    }
                    
                    // היסטוריה
                    if !vm.history.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(vm.tr("history")).font(.subheadline).bold()
                            ForEach(vm.history.prefix(15)) { item in
                                HStack {
                                    Text("\(item.playerName): +\(item.points)")
                                        .font(.caption)
                                    Spacer()
                                    Text(item.note).font(.caption2).foregroundColor(.secondary)
                                }
                                Divider()
                            }
                        }
                        .padding(10)
                        .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
                        .cornerRadius(12)
                    }
                }
                .padding(12)
            }
            .navigationTitle(vm.tr("title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape.fill")
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { vm.isDarkTheme.toggle() }) {
                        Image(systemName: vm.isDarkTheme ? "sun.max.fill" : "moon.fill")
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
    
    // תצוגת מסך מלא מותאמת לגובה המסך וללא גלילה
    var fullScreenGameView: some View {
        GeometryReader { geo in
            let rows: CGFloat = vm.playerCount == 2 ? 1 : 2
            let topBarHeight: CGFloat = 44
            let availableHeight = max(220, (geo.size.height - topBarHeight - 28) / rows) * CGFloat(vm.fullScreenScale)
            
            VStack(spacing: 8) {
                // שורה עליונה קומפקטית: יציאה, סבב חדש, הקרא ניקוד
                HStack(spacing: 8) {
                    Button(action: { vm.isFullScreenGame = false }) {
                        Label(vm.tr("exit_full"), systemImage: "xmark.circle.fill")
                            .font(.caption).bold()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { vm.advanceStarterNextRound() }) {
                        Label(vm.tr("new_round"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption).bold()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.yellow.opacity(0.9))
                            .foregroundColor(.black)
                            .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.speakCurrentScoresOnly() }) {
                        Label(vm.tr("read_score"), systemImage: "speaker.wave.2.fill")
                            .font(.caption).bold()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.indigo)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                
                clockwiseTableGrid(compact: true, cardHeight: availableHeight)
                    .padding(.horizontal, 10)
                
                Spacer(minLength: 0)
            }
        }
    }
    
    func playerCard(index: Int, compact: Bool, fixedHeight: CGFloat? = nil) -> some View {
        let p = vm.players[index]
        let pColor = Color(hex: p.colorHex)
        let isStarter = (vm.starterIndex == index)
        let pointsList = [5, 10, 15, 20, 25, 30, 35, 40]
        
        return VStack(spacing: compact ? 4 : 8) {
            // שורת שם + בחירה מהירה + סימון שרביט התחלה (5:5)
            HStack(spacing: 4) {
                Button(action: { vm.setStarter(index: index) }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(compact ? .caption : .subheadline)
                        .foregroundColor(isStarter ? .yellow : .gray)
                }
                
                TextField("", text: Binding(
                    get: { vm.players[index].name },
                    set: { vm.players[index].name = $0 }
                ))
                .font(compact ? .subheadline.bold() : .headline)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                
                if !vm.savedNames.isEmpty {
                    Menu {
                        ForEach(vm.savedNames, id: \.self) { saved in
                            Button(saved) { vm.players[index].name = saved }
                        }
                    } label: {
                        Image(systemName: "list.bullet.circle")
                            .font(compact ? .caption : .subheadline)
                            .foregroundColor(pColor)
                    }
                }
            }
            
            // ניקוד גדול
            Text("\(p.score)")
                .font(.system(size: compact ? CGFloat(44 * vm.fullScreenScale) : 46, weight: .heavy, design: .rounded))
                .foregroundColor(pColor)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            
            // כפתורי ניקוד מ-5 עד 40 בכפולות של 5 (2 שורות של 4 כפתורים)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(pointsList, id: \.self) { pts in
                    Button(action: { vm.addScore(playerIndex: index, rawPoints: pts) }) {
                        Text("+\(pts)")
                            .font(.system(size: compact ? 13 : 14, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, compact ? 5 : 7)
                            .background(pColor.opacity(0.2))
                            .foregroundColor(.primary)
                            .cornerRadius(6)
                    }
                }
            }
        }
        .padding(compact ? 8 : 10)
        .frame(maxWidth: .infinity)
        .frame(height: fixedHeight)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.88))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : pColor.opacity(0.55), lineWidth: isStarter ? 3 : 1.5)
        )
    }
}

struct SettingsView: View {
    @ObservedObject var vm: DominoViewModel
    @Environment(\.dismiss) var dismiss
    @State private var newSavedName: String = ""
    @State private var newCmdPhrase: String = ""
    @State private var newCmdPoints: Int = 20
    
    var body: some View {
        NavigationView {
            Form {
                // בחירת שפה
                Section(header: Text(vm.tr("lang_sec"))) {
                    Picker("", selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                }
                
                // משתתפים וסדר ישיבה בגרירה + צבעים
                Section(header: Text(vm.tr("players_sec"))) {
                    Picker(vm.tr("player_count"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    
                    Toggle(vm.tr("clockwise"), isOn: $vm.clockwiseOrder)
                    
                    ForEach(0..<vm.players.count, id: \.self) { idx in
                        HStack {
                            Text("\(idx + 1).")
                                .font(.caption).bold()
                                .foregroundColor(.secondary)
                            TextField("", text: $vm.players[idx].name)
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: vm.players[idx].colorHex) },
                                set: { vm.players[idx].colorHex = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { from, to in
                        vm.players.move(fromOffsets: from, toOffset: to)
                    }
                }
                
                // רשימת שמות שמורה + מחיקה
                Section(header: Text(vm.tr("saved_names_sec"))) {
                    HStack {
                        TextField(vm.tr("add_name_placeholder"), text: $newSavedName)
                        Button(vm.tr("add")) {
                            let clean = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty && !vm.savedNames.contains(clean) {
                                vm.savedNames.append(clean)
                                newSavedName = ""
                            }
                        }
                        .disabled(newSavedName.trimmingCharacters(in: .whitespaces).isEmpty)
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
                    .onDelete { offsets in
                        vm.savedNames.remove(atOffsets: offsets)
                    }
                }
                
                // ווליום והקראה (עם כפתור הסבר קולי)
                Section(header: Text(vm.tr("audio_sec"))) {
                    HStack {
                        Toggle(vm.tr("voice_on"), isOn: $vm.voiceFeedback)
                        helpButton("הפעלה או כיבוי של ההקראה הקולית ברמקול")
                    }
                    
                    VStack(alignment: .leading) {
                        HStack {
                            Text("\(vm.tr("speech_vol")): \(Int(vm.speechVolume * 100))%")
                            Spacer()
                            helpButton("שליטה בעוצמת הקול של הקראת הנקודות בנפרד מווליום המוזיקה בטלפון")
                        }
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    
                    HStack {
                        Toggle(vm.tr("duck_music"), isOn: $vm.duckMusicOnSpeak)
                        helpButton("מנמיך מעט את המוזיקה ביוטיוב בזמן ההקראה ומחזיר אותה מיד לאחר מכן")
                    }
                    
                    HStack {
                        Toggle(vm.tr("announce_50"), isOn: $vm.announceEvery50)
                        helpButton("מקריא אוטומטית עדכון מצב בכל פעם שאחד השחקנים חוצה כפולה של 50 נקודות")
                    }
                }
                
                // חוקי משחק ותצוגה
                Section(header: Text(vm.tr("rules_sec"))) {
                    Stepper("\(vm.tr("target_score")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("round_5"), isOn: $vm.roundToFive)
                    Toggle(vm.tr("dark_mode"), isOn: $vm.isDarkTheme)
                    Toggle(vm.tr("custom_bg"), isOn: $vm.useCustomBgColor)
                    if vm.useCustomBgColor {
                        ColorPicker(vm.tr("pick_bg"), selection: $vm.customBgColor)
                    }
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("full_scale")): \(Int(vm.fullScreenScale * 100))%")
                        Slider(value: $vm.fullScreenScale, in: 0.75...1.25, step: 0.05)
                    }
                }
                
                // פקודות קוליות מותאמות אישית
                Section(header: Text(vm.tr("custom_cmd_sec"))) {
                    HStack {
                        TextField("מילה / ביטוי", text: $newCmdPhrase)
                        Stepper("+\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                        Button(vm.tr("add")) {
                            let clean = newCmdPhrase.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty {
                                vm.customCommands.append(CustomVoiceCommand(phrase: clean, points: newCmdPoints))
                                newCmdPhrase = ""
                            }
                        }
                    }
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text("\(cmd.phrase) (+\(cmd.points))")
                            Spacer()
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
                Button(vm.tr("close")) { dismiss() }
            }
        }
        .environment(\.layoutDirection, vm.language == .he ? .rightToLeft : .leftToRight)
    }
    
    func helpButton(_ text: String) -> some View {
        Button(action: { vm.speak(text) }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .foregroundColor(.blue)
        }
        .buttonStyle(BorderlessButtonStyle())
    }
}
