import SwiftUI
import Speech
import AVFoundation

struct PlayerModel: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var score: Int = 0
    var seriesWins: Int = 0
    var totalSeriesPoints: Int = 0
    var colorHex: String
}

struct ScoreEntry: Identifiable, Codable {
    var id = UUID()
    var playerName: String
    var points: Int
    var note: String
}

struct CustomVoiceCommand: Identifiable, Codable {
    var id = UUID()
    var trigger: String
    var points: Int
    var targetIndex: Int // -1 = reset, 0..3 = player index
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: UInt64
        switch hex.count {
        case 6:
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (59, 130, 246)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

    func toHex() -> String {
        let uic = UIColor(self)
        guard let components = uic.cgColor.components, components.count >= 3 else {
            return "#3B82F6"
        }
        let r = Float(components[0])
        let g = Float(components[1])
        let b = Float(components[2])
        return String(format: "#%02lX%02lX%02lX", lroundf(r * 255), lroundf(g * 255), lroundf(b * 255))
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate, AVSpeechSynthesizerDelegate {
    @Published var players: [PlayerModel] = [
        PlayerModel(name: "זוג א׳", colorHex: "#3B82F6"),
        PlayerModel(name: "זוג ב׳", colorHex: "#10B981"),
        PlayerModel(name: "שחקן 3", colorHex: "#F59E0B"),
        PlayerModel(name: "שחקן 4", colorHex: "#EC4899")
    ]
    @Published var playerCount: Int = 2
    @Published var history: [ScoreEntry] = []
    @Published var starterIndex: Int = 0
    
    // הגדרות
    @Published var language: String = "he" // he, ru, en
    @Published var targetScore: Int = 180
    @Published var roundToFive: Bool = true
    @Published var voiceFeedback: Bool = true
    @Published var speechVolume: Float = 1.0 // שליטה נפרדת על עוצמת ההקראה
    @Published var announceEvery50: Bool = true
    @Published var announceSeriesEveryRound: Bool = true
    @Published var playTrumpetOnWin: Bool = true
    @Published var requireWakeWord: Bool = false
    @Published var wakeWord: String = "דומינו"
    
    // עיצוב וצבעים
    @Published var isDarkMode: Bool = true
    @Published var useCustomBg: Bool = false
    @Published var customBgHex: String = "#0F172A"
    
    // רשימות שמורות ופקודות מותאמות
    @Published var savedRoster: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי"]
    @Published var customCommands: [CustomVoiceCommand] = []
    
    // מצב מערכת וקול
    @Published var isListening: Bool = false
    @Published var isSpeakingNow: Bool = false
    @Published var transcript: String = ""
    @Published var isFullScreen: Bool = false
    @Published var showWinAlert: Bool = false
    @Published var winnerText: String = ""
    @Published var showSeriesTotalsAlert: Bool = false
    
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    
    var activePlayers: [PlayerModel] {
        Array(players.prefix(playerCount))
    }
    
    override init() {
        super.init()
        synthesizer.delegate = self
        loadState()
        updateSpeechLocale()
        requestPermissions()
    }
    
    func tr(_ key: String) -> String {
        let dict: [String: [String: String]] = [
            "app_title": ["he": "דומינו קולי", "ru": "Голосовое Домино", "en": "Voice Domino"],
            "start_game": ["he": "התחל משחק", "ru": "Начать игру", "en": "Start Game"],
            "exit_fs": ["he": "יציאה", "ru": "Выход", "en": "Exit"],
            "read_score": ["he": "הקרא ניקוד", "ru": "Озвучить счёт", "en": "Read Score"],
            "series_balance": ["he": "מאזן סדרה", "ru": "Счёт серии", "en": "Series Score"],
            "series_totals": ["he": "סך נקודות בסדרה", "ru": "Всего очков", "en": "Series Totals"],
            "reset_series": ["he": "אפס סדרה", "ru": "Сброс серии", "en": "Reset Series"],
            "reset_series_confirm": ["he": "לאפס את מאזן הניצחונות ואת סך כל הנקודות בסדרה?", "ru": "Сбросить счёт серии и все очки?", "en": "Reset series wins and total points?"],
            "confirm": ["he": "אישור", "ru": "Да", "en": "Confirm"],
            "cancel": ["he": "ביטול", "ru": "Отмена", "en": "Cancel"],
            "starter": ["he": "מתחיל", "ru": "Ходит", "en": "Starts"],
            "next_starter": ["he": "העבר תור התחלה", "ru": "Следующий ход", "en": "Next Starter"],
            "mic_start": ["he": "הפעל האזנה קולית", "ru": "Включить голос", "en": "Start Listening"],
            "mic_stop": ["he": "האזנה פעילה (השהה)", "ru": "Слушаю (Пауза)", "en": "Listening (Pause)"],
            "undo": ["he": "בטל מהלך", "ru": "Отменить", "en": "Undo"],
            "new_game": ["he": "משחק חדש", "ru": "Новая игра", "en": "New Game"],
            "history": ["he": "היסטוריית ניקוד", "ru": "История очков", "en": "Score History"],
            "settings": ["he": "הגדרות", "ru": "Настройки", "en": "Settings"],
            "close": ["he": "סגור", "ru": "Закрыть", "en": "Close"],
            "sec_players": ["he": "משתתפים וסדר משחק (גרור לשינוי)", "ru": "Игроки и порядок (перетащите)", "en": "Players & Order (Drag)"],
            "player_count": ["he": "מספר משתתפים", "ru": "Количество игроков", "en": "Player Count"],
            "starter_select": ["he": "מתחיל ראשון", "ru": "Первый ход", "en": "First Starter"],
            "sec_audio": ["he": "שמע, הקראה וחצוצרות", "ru": "Звук и озвучка", "en": "Audio & Speech"],
            "voice_feedback": ["he": "הקראה קולית ברמקול", "ru": "Голосовая озвучка", "en": "Voice Feedback"],
            "speech_vol": ["he": "ווליום הקראה (נפרד מהטלפון)", "ru": "Громкость речи", "en": "Speech Volume"],
            "test_speaker": ["he": "בדוק עוצמת הקראה", "ru": "Проверить звук", "en": "Test Speech"],
            "announce_50": ["he": "עדכון אוטומטי כל 50 נקודות", "ru": "Озвучивать каждые 50 очков", "en": "Announce every 50 pts"],
            "announce_round": ["he": "הקרא מאזן סדרה בכל סיבוב", "ru": "Счёт серии каждый раунд", "en": "Read series every round"],
            "win_trumpet": ["he": "חצוצרות ניצחון בסיום", "ru": "Фанфары при победе", "en": "Victory Trumpet"],
            "sec_voice": ["he": "זיהוי קולי ופקודות", "ru": "Голосовое управление", "en": "Voice Control"],
            "wake_req": ["he": "דרוש מילת התעוררות", "ru": "Слово активации", "en": "Require Wake Word"],
            "wake_word": ["he": "מילת התעוררות", "ru": "Слово", "en": "Wake Word"],
            "sec_rules": ["he": "חוקי משחק ושפה", "ru": "Правила и язык", "en": "Rules & Language"],
            "language": ["he": "שפה", "ru": "Язык", "en": "Language"],
            "target_score": ["he": "יעד ניצחון", "ru": "Цель очков", "en": "Target Score"],
            "round_5": ["he": "עיגול אוטומטי ל-5", "ru": "Округлять до 5", "en": "Round to 5"],
            "sec_theme": ["he": "עיצוב וצבעי רקע", "ru": "Цвета и фон", "en": "Theme & Colors"],
            "dark_mode": ["he": "מצב לילה (רקע כהה)", "ru": "Тёмная тема", "en": "Dark Mode"],
            "custom_bg": ["he": "צבע רקע מותאם אישית", "ru": "Свой цвет фона", "en": "Custom Background"],
            "pick_bg": ["he": "בחר צבע רקע", "ru": "Выбрать цвет фона", "en": "Pick Background"],
            "sec_roster": ["he": "רשימת שמות שמורה", "ru": "Сохранённые имена", "en": "Saved Roster"],
            "add_name": ["he": "הוסף שם חדש...", "ru": "Добавить имя...", "en": "Add name..."],
            "sec_custom_cmd": ["he": "פקודות קוליות אישיות", "ru": "Свои голосовые команды", "en": "Custom Voice Commands"],
            "win_title": ["he": "ניצחון!", "ru": "Победа!", "en": "Victory!"]
        ]
        return dict[key]?[language] ?? dict[key]?["he"] ?? key
    }
    
    func helpText(for key: String) -> String {
        let helps: [String: [String: String]] = [
            "player_count": ["he": "בחר אם לשחק בשני זוגות, שלושה שחקנים או ארבעה שחקנים בנפרד.", "ru": "Выберите игру на 2, 3 или 4 игроков.", "en": "Choose between 2, 3, or 4 separate players."],
            "order": ["he": "גרור את השמות למעלה או למטה כדי לקבוע את סדר הישיבה עם כיוון השעון.", "ru": "Перетащите имена для установки порядка хода по часовой стрелке.", "en": "Drag names up or down to set clockwise seating order."],
            "speech_vol": ["he": "מכוון את עוצמת הקול של ההקראה בלבד, מבלי לשנות את עוצמת המוזיקה או הצלצול בטלפון.", "ru": "Регулирует громкость только голоса приложения, не меняя громкость телефона.", "en": "Adjusts speech volume independently from phone media volume."],
            "announce_50": ["he": "כאשר שחקן עובר חמישים, מאה או מאה וחמישים נקודות, האפליקציה תכריז על כך אוטומטית.", "ru": "Автоматическое оповещение при достижении 50, 100 и 150 очков.", "en": "Automatically announces when a player crosses 50, 100, or 150 points."],
            "announce_round": ["he": "בסיום כל סיבוב ניקוד, האפליקציה תקריא גם את מצב הניצחונות בסדרה.", "ru": "В конце каждого раунда озвучивается общий счёт серии.", "en": "Reads the current series score after every scoring round."],
            "win_trumpet": ["he": "משמיע תרועת חצוצרות חגיגית ברגע שאחד המשתתפים מגיע ליעד הניצחון.", "ru": "Проигрывает победные фанфары при достижении цели.", "en": "Plays a victory trumpet fanfare when someone wins."],
            "custom_bg": ["he": "מאפשר לבחור כל צבע רקע שתרצה במקום שחור או לבן.", "ru": "Позволяет выбрать любой цвет фона экрана.", "en": "Lets you pick any custom background color."]
        ]
        return helps[key]?[language] ?? helps[key]?["he"] ?? ""
    }
    
    func updateSpeechLocale() {
        let localeId = language == "ru" ? "ru-RU" : (language == "en" ? "en-US" : "he-IL")
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    // שמירה וטעינה
    func saveState() {
        let defaults = UserDefaults.standard
        if let encodedPlayers = try? JSONEncoder().encode(players) { defaults.set(encodedPlayers, forKey: "dv_players") }
        if let encodedHistory = try? JSONEncoder().encode(history) { defaults.set(encodedHistory, forKey: "dv_history") }
        if let encodedCmds = try? JSONEncoder().encode(customCommands) { defaults.set(encodedCmds, forKey: "dv_cmds") }
        defaults.set(playerCount, forKey: "dv_playerCount")
        defaults.set(starterIndex, forKey: "dv_starterIndex")
        defaults.set(language, forKey: "dv_language")
        defaults.set(targetScore, forKey: "dv_targetScore")
        defaults.set(roundToFive, forKey: "dv_roundToFive")
        defaults.set(voiceFeedback, forKey: "dv_voiceFeedback")
        defaults.set(speechVolume, forKey: "dv_speechVolume")
        defaults.set(announceEvery50, forKey: "dv_announce50")
        defaults.set(announceSeriesEveryRound, forKey: "dv_announceRound")
        defaults.set(playTrumpetOnWin, forKey: "dv_trumpet")
        defaults.set(requireWakeWord, forKey: "dv_wakeReq")
        defaults.set(wakeWord, forKey: "dv_wakeWord")
        defaults.set(isDarkMode, forKey: "dv_dark")
        defaults.set(useCustomBg, forKey: "dv_useCustomBg")
        defaults.set(customBgHex, forKey: "dv_customBgHex")
        defaults.set(savedRoster, forKey: "dv_roster")
    }
    
    func loadState() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "dv_players"), let decoded = try? JSONDecoder().decode([PlayerModel].self, from: data), decoded.count == 4 {
            players = decoded
        }
        if let data = defaults.data(forKey: "dv_history"), let decoded = try? JSONDecoder().decode([ScoreEntry].self, from: data) {
            history = decoded
        }
        if let data = defaults.data(forKey: "dv_cmds"), let decoded = try? JSONDecoder().decode([CustomVoiceCommand].self, from: data) {
            customCommands = decoded
        }
        if defaults.object(forKey: "dv_playerCount") != nil { playerCount = defaults.integer(forKey: "dv_playerCount") }
        starterIndex = defaults.integer(forKey: "dv_starterIndex")
        if let lang = defaults.string(forKey: "dv_language") { language = lang }
        if defaults.object(forKey: "dv_targetScore") != nil { targetScore = defaults.integer(forKey: "dv_targetScore") }
        if defaults.object(forKey: "dv_roundToFive") != nil { roundToFive = defaults.bool(forKey: "dv_roundToFive") }
        if defaults.object(forKey: "dv_voiceFeedback") != nil { voiceFeedback = defaults.bool(forKey: "dv_voiceFeedback") }
        if defaults.object(forKey: "dv_speechVolume") != nil { speechVolume = defaults.float(forKey: "dv_speechVolume") }
        if defaults.object(forKey: "dv_announce50") != nil { announceEvery50 = defaults.bool(forKey: "dv_announce50") }
        if defaults.object(forKey: "dv_announceRound") != nil { announceSeriesEveryRound = defaults.bool(forKey: "dv_announceRound") }
        if defaults.object(forKey: "dv_trumpet") != nil { playTrumpetOnWin = defaults.bool(forKey: "dv_trumpet") }
        requireWakeWord = defaults.bool(forKey: "dv_wakeReq")
        if let ww = defaults.string(forKey: "dv_wakeWord") { wakeWord = ww }
        if defaults.object(forKey: "dv_dark") != nil { isDarkMode = defaults.bool(forKey: "dv_dark") }
        useCustomBg = defaults.bool(forKey: "dv_useCustomBg")
        if let bg = defaults.string(forKey: "dv_customBgHex") { customBgHex = bg }
        if let roster = defaults.stringArray(forKey: "dv_roster") { savedRoster = roster }
    }
    
    // ניהול תור התחלה (שרביט הפתיחה)
    func advanceStarter() {
        starterIndex = (starterIndex + 1) % playerCount
        let currentName = players[starterIndex].name
        saveState()
        let msg: String
        if language == "ru" {
            msg = "Сейчас очередь начинать у \(currentName)"
        } else if language == "en" {
            msg = "Now it is \(currentName)'s turn to start"
        } else {
            msg = "עכשיו התור להתחיל של \(currentName)"
        }
        speak(msg)
    }
    
    // איפוס סדרה מלא
    func resetSeries() {
        for i in 0..<players.count {
            players[i].seriesWins = 0
            players[i].totalSeriesPoints = 0
        }
        saveState()
        let msg = language == "ru" ? "Серия сброшена" : (language == "en" ? "Series reset" : "הסדרה אופסה")
        speak(msg)
    }
    
    // הוספת ניקוד
    func addScore(playerIndex: Int, rawPoints: Int, note: String = "") {
        guard playerIndex >= 0 && playerIndex < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let oldScore = players[playerIndex].score
        players[playerIndex].score += finalPts
        players[playerIndex].totalSeriesPoints += finalPts
        let newScore = players[playerIndex].score
        let pName = players[playerIndex].name
        
        history.insert(ScoreEntry(playerName: pName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        // בדיקת ניצחון
        if newScore >= targetScore {
            players[playerIndex].seriesWins += 1
            winnerText = pName
            saveState()
            if playTrumpetOnWin {
                playVictoryFanfare()
            }
            let winMsg: String
            if language == "ru" {
                winMsg = "Победа! \(pName) набрали \(newScore) очков. \(seriesStatusSpeech())"
            } else if language == "en" {
                winMsg = "Victory! \(pName) reached \(newScore) points. \(seriesStatusSpeech())"
            } else {
                winMsg = "ניצחון! \(pName) הגיעו ל-\(newScore) נקודות. \(seriesStatusSpeech())"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (playTrumpetOnWin ? 1.4 : 0.1)) {
                self.speak(winMsg)
            }
            showWinAlert = true
            return
        }
        
        // בדיקת תיקו (רק כששני שחקנים/זוגות בשוויון מעל 0)
        let activeScores = activePlayers.map { $0.score }
        let isTie = Set(activeScores).count == 1 && newScore > 0
        
        // בדיקת חציית מדרגת 50 נקודות
        let crossed50 = announceEvery50 && (oldScore / 50 < newScore / 50)
        
        var speechParts: [String] = []
        if language == "ru" {
            speechParts.append("Плюс \(finalPts) для \(pName)")
        } else if language == "en" {
            speechParts.append("Added \(finalPts) to \(pName)")
        } else {
            speechParts.append("נוספו \(finalPts) נקודות ל\(pName)")
        }
        
        if crossed50 {
            let milestone = (newScore / 50) * 50
            if language == "ru" {
                speechParts.append("\(pName) перешли отметку \(milestone) очков! \(allScoresSpeech())")
            } else if language == "en" {
                speechParts.append("\(pName) crossed \(milestone) points! \(allScoresSpeech())")
            } else {
                speechParts.append("עדכון: \(pName) עברו את \(milestone) הנקודות! \(allScoresSpeech())")
            }
        } else if isTie {
            if language == "ru" {
                speechParts.append("Ничья! По \(newScore) очков")
            } else if language == "en" {
                speechParts.append("It is a tie at \(newScore) points!")
            } else {
                speechParts.append("תיקו! \(newScore) נקודות לכל צד")
            }
        }
        
        if announceSeriesEveryRound {
            speechParts.append(seriesStatusSpeech())
        }
        
        saveState()
        speak(speechParts.joined(separator: ". "))
    }
    
    func allScoresSpeech() -> String {
        return activePlayers.map { "\($0.name): \($0.score)" }.joined(separator: ", ")
    }
    
    func seriesStatusSpeech() -> String {
        let prefix = language == "ru" ? "Счёт серии: " : (language == "en" ? "Series score: " : "מאזן הסדרה: ")
        return prefix + activePlayers.map { "\($0.name) \($0.seriesWins)" }.joined(separator: ", ")
    }
    
    func readCurrentStandings() {
        let full = "\(allScoresSpeech()). \(seriesStatusSpeech())"
        speak(full)
    }
    
    func readSeriesTotals() {
        let prefix = language == "ru" ? "Всего очков в серии: " : (language == "en" ? "Total series points: " : "סך כל הנקודות בסדרה: ")
        let msg = prefix + activePlayers.map { "\($0.name) \($0.totalSeriesPoints)" }.joined(separator: ", ")
        speak(msg)
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if let idx = players.firstIndex(where: { $0.name == last.playerName }) {
            players[idx].score = max(0, players[idx].score - last.points)
            players[idx].totalSeriesPoints = max(0, players[idx].totalSeriesPoints - last.points)
        }
        saveState()
        let msg = language == "ru" ? "Последний ход отменён" : (language == "en" ? "Last move undone" : "בוטל מהלך אחרון")
        speak(msg)
    }
    
    func resetCurrentGame() {
        for i in 0..<players.count {
            players[i].score = 0
        }
        history.removeAll()
        saveState()
    }
    
    // צליל חצוצרות ניצחון סינתטי נקי (ללא צורך בקבצי אודיו חיצוניים)
    func playVictoryFanfare() {
        let sampleRate: Double = 44100
        let notes: [(freq: Double, dur: Double)] = [
            (523.25, 0.14), // C5
            (659.25, 0.14), // E5
            (783.99, 0.14), // G5
            (1046.50, 0.55) // C6
        ]
        var samples: [Float] = []
        for note in notes {
            let count = Int(sampleRate * note.dur)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let env = Float(min(1.0, t * 40.0) * max(0.0, 1.0 - (t / note.dur) * 0.4))
                let wave = sin(2.0 * .pi * note.freq * t) + 0.5 * sin(4.0 * .pi * note.freq * t) + 0.25 * sin(6.0 * .pi * note.freq * t)
                samples.append(Float(wave) * 0.28 * env)
            }
        }
        
        let dataSize = samples.count * 2
        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: UInt32(36 + dataSize).littleEndian) { Data($0) })
        wav.append("WAVEfmt ".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt32(44100).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt32(88200).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) })
        wav.append("data".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: UInt32(dataSize).littleEndian) { Data($0) })
        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            let intSample = Int16(clamped * 32767.0)
            wav.append(withUnsafeBytes(of: intSample.littleEndian) { Data($0) })
        }
        
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
            audioPlayer = try AVAudioPlayer(data: wav)
            audioPlayer?.volume = speechVolume
            audioPlayer?.play()
        } catch {}
    }
    
    // הקראה עם שליטת ווליום נפרדת מהטלפון
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        isSpeakingNow = true
        
        if audioEngine.isRunning {
            audioEngine.pause()
        }
        
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetooth])
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        let localeId = language == "ru" ? "ru-RU" : (language == "en" ? "en-US" : "he-IL")
        utterance.voice = AVSpeechSynthesisVoice(language: localeId)
        utterance.rate = 0.50
        utterance.volume = speechVolume // שליטה עצמאית בעוצמת ההקראה בלבד
        utterance.preUtteranceDelay = 0.12
        synthesizer.speak(utterance)
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
            if self.isListening {
                self.restartLoopIfNeeded()
            }
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
        }
    }
    
    // --- זיהוי קולי ---
    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }
    
    func startListening() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        lastProcessedText = ""
        
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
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
                self.transcript = self.language == "ru" ? "Слушаю..." : (self.language == "en" ? "Listening..." : "מאזין...")
            }
        } catch {
            return
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self, !self.isSpeakingNow else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.transcript = text
                    if result.isFinal {
                        self.commandTimer?.invalidate()
                        self.handleSpeech(text)
                        if !self.isSpeakingNow { self.restartLoopIfNeeded() }
                    } else {
                        self.commandTimer?.invalidate()
                        self.commandTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                            DispatchQueue.main.async {
                                if self.isListening && !self.isSpeakingNow && !text.isEmpty && text != self.lastProcessedText {
                                    self.handleSpeech(text)
                                    if !self.isSpeakingNow { self.restartLoopIfNeeded() }
                                }
                            }
                        }
                    }
                }
            }
            if error != nil && !self.isSpeakingNow {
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
        guard isListening && !isSpeakingNow else { return }
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if self.isListening && !self.isSpeakingNow {
                self.startListening()
            }
        }
    }
    
    func handleSpeech(_ rawText: String) {
        guard rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        
        var text = rawText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if requireWakeWord {
            let ww = wakeWord.lowercased()
            if text.contains(ww) {
                text = text.replacingOccurrences(of: ww, with: "").trimmingCharacters(in: .whitespaces)
            } else {
                return
            }
        }
        
        // פקודות מותאמות אישית
        for cmd in customCommands {
            if !cmd.trigger.isEmpty && text.contains(cmd.trigger.lowercased()) {
                if cmd.targetIndex == -1 {
                    resetCurrentGame()
                } else {
                    addScore(playerIndex: cmd.targetIndex, rawPoints: cmd.points, note: "(פקודה אישית)")
                }
                return
            }
        }
        
        // פקודות מערכת
        if text.contains("מה הניקוד") || text.contains("תוצאה") || text.contains("כמה כמה") || text.contains("счёт") || text.contains("score") {
            readCurrentStandings()
            return
        }
        if text.contains("העבר תור") || text.contains("תור הבא") || text.contains("следующий") || text.contains("next turn") {
            advanceStarter()
            return
        }
        if text.contains("בטל") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            return
        }
        
        // חילוץ שחקן וניקוד
        let clean = text.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "׳", with: "")
        var targetIdx: Int? = nil
        
        for (idx, p) in activePlayers.enumerated() {
            let pClean = p.name.lowercased().replacingOccurrences(of: "׳", with: "")
            let words = pClean.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!pClean.isEmpty && clean.contains(pClean)) || words.contains(where: { clean.contains($0) }) {
                targetIdx = idx
                break
            }
        }
        
        if targetIdx == nil {
            if clean.contains("ראשון") || clean.contains("זוג א") || clean.contains("первый") || clean.contains("first") { targetIdx = 0 }
            else if clean.contains("שני") || clean.contains("זוג ב") || clean.contains("второй") || clean.contains("second") { targetIdx = 1 }
            else if (clean.contains("שלישי") || clean.contains("третий") || clean.contains("third")) && playerCount >= 3 { targetIdx = 2 }
            else if (clean.contains("רביעי") || clean.contains("четвёртый") || clean.contains("fourth")) && playerCount >= 4 { targetIdx = 3 }
        }
        
        // תיקון "1005" / "1010"
        var parsedPts = 0
        if clean.contains("1005") || clean.contains("105") { targetIdx = 0; parsedPts = 5 }
        else if clean.contains("1010") || clean.contains("110") { targetIdx = 0; parsedPts = 10 }
        else if clean.contains("1015") || clean.contains("115") { targetIdx = 0; parsedPts = 15 }
        else if clean.contains("1020") || clean.contains("120") { targetIdx = 0; parsedPts = 20 }
        else {
            let digits = clean.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
            if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
                parsedPts = valid
            } else {
                let wordsMap: [(String, Int)] = [
                    ("חמש עשרה", 15), ("עשרים וחמש", 25), ("שלושים וחמש", 35),
                    ("חמש", 5), ("עשר", 10), ("עשרים", 20), ("שלושים", 30), ("ארבעים", 40), ("חמישים", 50)
                ]
                for (w, v) in wordsMap {
                    if clean.contains(w) { parsedPts = v; break }
                }
            }
        }
        
        if let idx = targetIdx, parsedPts > 0 {
            addScore(playerIndex: idx, rawPoints: parsedPts, note: "(קולי)")
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var showResetSeriesConfirm = false
    @State private var newRosterName = ""
    @State private var newCmdTrigger = ""
    @State private var newCmdPoints = 10
    @State private var newCmdTarget = 0
    
    var bgColor: Color {
        if vm.useCustomBg { return Color(hex: vm.customBgHex) }
        return vm.isDarkMode ? Color(UIColor.systemBackground) : Color.white
    }
    
    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()
            
            if vm.isFullScreen {
                fullScreenGameView
            } else {
                mainDashboardView
            }
        }
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .environment(\.layoutDirection, vm.language == "he" ? .rightToLeft : .leftToRight)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .alert(vm.tr("win_title"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("new_game")) { vm.resetCurrentGame() }
        } message: {
            Text("\(vm.winnerText) (\(vm.targetScore))")
        }
        .alert(vm.tr("reset_series"), isPresented: $showResetSeriesConfirm) {
            Button(vm.tr("confirm"), role: .destructive) { vm.resetSeries() }
            Button(vm.tr("cancel"), role: .cancel) {}
        } message: {
            Text(vm.tr("reset_series_confirm"))
        }
        .alert(vm.tr("series_totals"), isPresented: $vm.showSeriesTotalsAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.activePlayers.map { "\($0.name): \($0.totalSeriesPoints)" }.joined(separator: "
"))
        }
        .sheet(isPresented: $showSettings) {
            settingsView
        }
    }
    
    // מסך משחק מלא (כפתורים קטנים ונקיים)
    var fullScreenGameView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            VStack(spacing: 10) {
                // סרגל עליון קומפקטי
                HStack {
                    Button(action: { vm.isFullScreen = false }) {
                        Label(vm.tr("exit_fs"), systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.gray.opacity(0.25))
                            .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.advanceStarter() }) {
                        Label("\(vm.tr("starter")): \(vm.players[vm.starterIndex].name)", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.orange.opacity(0.25))
                            .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.readCurrentStandings() }) {
                        Label(vm.tr("read_score"), systemImage: "speaker.wave.2.fill")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue.opacity(0.25))
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 6)
                
                // כרטיסי ניקוד פרוסים
                let cols = isLandscape ? Array(repeating: GridItem(.flexible(), spacing: 12), count: vm.playerCount)
                                       : Array(repeating: GridItem(.flexible(), spacing: 12), count: vm.playerCount <= 2 ? 2 : 2)
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        playerCard(index: idx, compact: true)
                    }
                }
                .padding(.horizontal)
                .frame(maxHeight: .infinity)
            }
        }
    }
    
    // מסך ראשי
    var mainDashboardView: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    // כפתור התחל משחק + העברת תור התחלה
                    HStack(spacing: 10) {
                        Button(action: { vm.isFullScreen = true }) {
                            Label(vm.tr("start_game"), systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.green)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.advanceStarter() }) {
                            VStack(spacing: 2) {
                                Text(vm.tr("next_starter"))
                                    .font(.caption2)
                                Text("🎲 \(vm.players[vm.starterIndex].name)")
                                    .font(.caption.bold())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.orange.opacity(0.2))
                            .cornerRadius(12)
                        }
                    }
                    
                    // סרגל מאזן סדרה + סך נקודות + איפוס סדרה
                    VStack(spacing: 8) {
                        HStack {
                            Text("🏆 \(vm.tr("series_balance")):")
                                .font(.subheadline.bold())
                            Spacer()
                            ForEach(0..<vm.playerCount, id: \.self) { idx in
                                Text("\(vm.players[idx].name): \(vm.players[idx].seriesWins)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: vm.players[idx].colorHex).opacity(0.2))
                                    .cornerRadius(6)
                            }
                        }
                        
                        HStack(spacing: 8) {
                            Button(action: {
                                vm.readSeriesTotals()
                                vm.showSeriesTotalsAlert = true
                            }) {
                                Label(vm.tr("series_totals"), systemImage: "sum")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.blue.opacity(0.2))
                                    .cornerRadius(8)
                            }
                            
                            Button(action: { showResetSeriesConfirm = true }) {
                                Label(vm.tr("reset_series"), systemImage: "trash")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.red.opacity(0.2))
                                    .foregroundColor(.red)
                                    .cornerRadius(8)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
                    .cornerRadius(14)
                    
                    // לוח ניקוד (2, 3 או 4 משתתפים)
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(0..<vm.playerCount, id: \.self) { idx in
                            playerCard(index: idx, compact: false)
                        }
                    }
                    
                    // שליטה קולית והקראת ניקוד
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button(action: { vm.toggleListening() }) {
                                HStack {
                                    Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                    Text(vm.isListening ? vm.tr("mic_stop") : vm.tr("mic_start"))
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(vm.isListening ? Color.green : Color.blue)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                            }
                            
                            Button(action: { vm.readCurrentStandings() }) {
                                Image(systemName: "speaker.wave.3.fill")
                                    .font(.title2)
                                    .padding()
                                    .background(Color.purple)
                                    .foregroundColor(.white)
                                    .cornerRadius(12)
                            }
                        }
                        
                        if !vm.transcript.isEmpty {
                            Text(vm.transcript)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(8)
                                .background(Color.black.opacity(0.15))
                                .cornerRadius(8)
                        }
                    }
                    .padding(12)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
                    .cornerRadius(14)
                    
                    // ביטול מהלך ומשחק חדש
                    HStack(spacing: 10) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .fontWeight(.bold)
                                .cornerRadius(12)
                        }
                        
                        Button(action: { vm.resetCurrentGame() }) {
                            Label(vm.tr("new_game"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .fontWeight(.bold)
                                .cornerRadius(12)
                        }
                    }
                    
                    // היסטוריה
                    VStack(alignment: .leading, spacing: 6) {
                        Text("📜 \(vm.tr("history"))")
                            .font(.subheadline.bold())
                        ForEach(vm.history.prefix(15)) { item in
                            HStack {
                                Text("\(item.playerName): +\(item.points)")
                                    .font(.caption)
                                Spacer()
                                Text(item.note)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Divider()
                        }
                    }
                    .padding(12)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
                    .cornerRadius(14)
                }
                .padding()
            }
            .navigationTitle("🎲 \(vm.tr("app_title"))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
    
    func playerCard(index: Int, compact: Bool) -> some View {
        let pColor = Color(hex: vm.players[index].colorHex)
        let isStarter = (vm.starterIndex == index)
        
        return VStack(spacing: compact ? 6 : 8) {
            HStack(spacing: 4) {
                if isStarter {
                    Text("🎲")
                        .font(.caption)
                }
                TextField("", text: Binding(
                    get: { vm.players[index].name },
                    set: { vm.players[index].name = $0; vm.saveState() }
                ))
                .multilineTextAlignment(.center)
                .font(compact ? .headline : .subheadline.bold())
                
                if !compact {
                    Menu {
                        ForEach(vm.savedRoster, id: \.self) { savedName in
                            Button(savedName) {
                                vm.players[index].name = savedName
                                vm.saveState()
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet.circle")
                            .foregroundColor(pColor)
                    }
                }
            }
            .padding(5)
            .background(Color.black.opacity(0.15))
            .cornerRadius(8)
            
            Text("\(vm.players[index].score)")
                .font(.system(size: compact ? 54 : 42, weight: .heavy))
                .foregroundColor(pColor)
                .minimumScaleFactor(0.6)
            
            let btnCols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)
            LazyVGrid(columns: btnCols, spacing: 4) {
                ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(playerIndex: index, rawPoints: pts)
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, compact ? 8 : 6)
                    .background(pColor.opacity(0.18))
                    .foregroundColor(.primary)
                    .cornerRadius(6)
                }
            }
        }
        .padding(10)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.orange : pColor.opacity(0.5), lineWidth: isStarter ? 3 : 1.5)
        )
    }
    
    // מסך הגדרות מלא עם כפתורי עזרה קולית וגרירת שחקנים
    var settingsView: some View {
        NavigationView {
            Form {
                // 1. שפה וחוקים
                Section(header: Text(vm.tr("sec_rules"))) {
                    Picker(vm.tr("language"), selection: $vm.language) {
                        Text("עברית").tag("he")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }
                    .onChange(of: vm.language) { _ in
                        vm.updateSpeechLocale()
                        vm.saveState()
                    }
                    
                    Stepper("\(vm.tr("target_score")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                        .onChange(of: vm.targetScore) { _ in vm.saveState() }
                    
                    Toggle(vm.tr("round_5"), isOn: $vm.roundToFive)
                        .onChange(of: vm.roundToFive) { _ in vm.saveState() }
                }
                
                // 2. משתתפים, גרירת סדר ובחירת מתחיל
                Section(header: HStack {
                    Text(vm.tr("sec_players"))
                    Spacer()
                    helpButton("order")
                }) {
                    Picker(vm.tr("player_count"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: vm.playerCount) { _ in
                        if vm.starterIndex >= vm.playerCount { vm.starterIndex = 0 }
                        vm.saveState()
                    }
                    
                    Picker(vm.tr("starter_select"), selection: $vm.starterIndex) {
                        ForEach(0..<vm.playerCount, id: \.self) { idx in
                            Text(vm.players[idx].name).tag(idx)
                        }
                    }
                    .onChange(of: vm.starterIndex) { _ in vm.saveState() }
                    
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        HStack {
                            Image(systemName: "line.3.horizontal")
                                .foregroundColor(.secondary)
                            TextField("", text: Binding(
                                get: { vm.players[idx].name },
                                set: { vm.players[idx].name = $0; vm.saveState() }
                            ))
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: vm.players[idx].colorHex) },
                                set: { vm.players[idx].colorHex = $0.toHex(); vm.saveState() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { from, to in
                        vm.players.move(fromOffsets: from, toOffset: to)
                        vm.saveState()
                    }
                }
                
                // 3. שמע, ווליום נפרד וחצוצרות
                Section(header: HStack {
                    Text(vm.tr("sec_audio"))
                    Spacer()
                    helpButton("speech_vol")
                }) {
                    Toggle(vm.tr("voice_feedback"), isOn: $vm.voiceFeedback)
                        .onChange(of: vm.voiceFeedback) { _ in vm.saveState() }
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("speech_vol")): \(Int(vm.speechVolume * 100))%")
                            .font(.caption)
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                            .onChange(of: vm.speechVolume) { _ in vm.saveState() }
                    }
                    
                    Button("🔊 \(vm.tr("test_speaker"))") {
                        vm.speak(vm.allScoresSpeech())
                    }
                    
                    HStack {
                        Toggle(vm.tr("announce_50"), isOn: $vm.announceEvery50)
                            .onChange(of: vm.announceEvery50) { _ in vm.saveState() }
                        helpButton("announce_50")
                    }
                    
                    HStack {
                        Toggle(vm.tr("announce_round"), isOn: $vm.announceSeriesEveryRound)
                            .onChange(of: vm.announceSeriesEveryRound) { _ in vm.saveState() }
                        helpButton("announce_round")
                    }
                    
                    HStack {
                        Toggle(vm.tr("win_trumpet"), isOn: $vm.playTrumpetOnWin)
                            .onChange(of: vm.playTrumpetOnWin) { _ in vm.saveState() }
                        helpButton("win_trumpet")
                    }
                }
                
                // 4. עיצוב וצבעי רקע
                Section(header: HStack {
                    Text(vm.tr("sec_theme"))
                    Spacer()
                    helpButton("custom_bg")
                }) {
                    Toggle(vm.tr("dark_mode"), isOn: $vm.isDarkMode)
                        .onChange(of: vm.isDarkMode) { _ in vm.saveState() }
                    Toggle(vm.tr("custom_bg"), isOn: $vm.useCustomBg)
                        .onChange(of: vm.useCustomBg) { _ in vm.saveState() }
                    if vm.useCustomBg {
                        ColorPicker(vm.tr("pick_bg"), selection: Binding(
                            get: { Color(hex: vm.customBgHex) },
                            set: { vm.customBgHex = $0.toHex(); vm.saveState() }
                        ))
                    }
                }
                
                // 5. זיהוי קולי ופקודות אישיות
                Section(header: Text(vm.tr("sec_voice"))) {
                    Toggle(vm.tr("wake_req"), isOn: $vm.requireWakeWord)
                        .onChange(of: vm.requireWakeWord) { _ in vm.saveState() }
                    if vm.requireWakeWord {
                        TextField(vm.tr("wake_word"), text: $vm.wakeWord)
                            .onChange(of: vm.wakeWord) { _ in vm.saveState() }
                    }
                }
                
                // 6. רשימת שמות שמורה
                Section(header: Text(vm.tr("sec_roster"))) {
                    HStack {
                        TextField(vm.tr("add_name"), text: $newRosterName)
                        Button("+") {
                            let clean = newRosterName.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty {
                                vm.savedRoster.append(clean)
                                newRosterName = ""
                                vm.saveState()
                            }
                        }
                    }
                    ForEach(vm.savedRoster, id: \.self) { name in
                        Text(name)
                    }
                    .onDelete { idxSet in
                        vm.savedRoster.remove(atOffsets: idxSet)
                        vm.saveState()
                    }
                }
                
                // 7. פקודות קוליות אישיות
                Section(header: Text(vm.tr("sec_custom_cmd"))) {
                    HStack {
                        TextField("מילה (למשל: דאבל)", text: $newCmdTrigger)
                        Stepper("+\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                        Button("+") {
                            if !newCmdTrigger.isEmpty {
                                vm.customCommands.append(CustomVoiceCommand(trigger: newCmdTrigger, points: newCmdPoints, targetIndex: 0))
                                newCmdTrigger = ""
                                vm.saveState()
                            }
                        }
                    }
                    ForEach(vm.customCommands) { cmd in
                        Text(""\(cmd.trigger)" -> +\(cmd.points)")
                    }
                    .onDelete { idxSet in
                        vm.customCommands.remove(atOffsets: idxSet)
                        vm.saveState()
                    }
                }
            }
            .navigationTitle(vm.tr("settings"))
            .environment(\.editMode, .constant(.active))
            .toolbar {
                Button(vm.tr("close")) { showSettings = false }
            }
        }
        .environment(\.layoutDirection, vm.language == "he" ? .rightToLeft : .leftToRight)
    }
    
    func helpButton(_ key: String) -> some View {
        Button(action: { vm.speak(vm.helpText(for: key)) }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .foregroundColor(.blue)
        }
        .buttonStyle(.plain)
    }
}
