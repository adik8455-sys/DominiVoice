import SwiftUI
import Speech
import AVFoundation

struct PlayerModel: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var score: Int = 0
    var seriesWins: Int = 0
    var totalSeriesPoints: Int = 0
    var colorHex: String
}

struct ScoreEntry: Identifiable, Codable {
    var id: UUID = UUID()
    let playerName: String
    let points: Int
    let note: String
}

struct CustomVoiceCommand: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var phrase: String
    var actionType: String
    var points: Int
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
    var speechLocale: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
    var isRTL: Bool { self == .he }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
    func toHex() -> String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate, AVSpeechSynthesizerDelegate {
    @Published var players: [PlayerModel] = [
        PlayerModel(name: "זוג א׳", colorHex: "2563EB"),
        PlayerModel(name: "זוג ב׳", colorHex: "16A34A"),
        PlayerModel(name: "שחקן 3", colorHex: "EA580C"),
        PlayerModel(name: "שחקן 4", colorHex: "9333EA")
    ]
    @Published var playerCount: Int = 2
    @Published var starterIndex: Int = 0
    @Published var history: [ScoreEntry] = []

    @Published var language: AppLanguage = .he
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var speechVolume: Float = 1.0
    @Published var duckMusicOnSpeak: Bool = true
    @Published var roundToFive: Bool = true
    @Published var announceEvery50: Bool = true
    @Published var announceSeriesEveryRound: Bool = true
    @Published var requireWakeWord: Bool = false
    @Published var wakeWord: String = "דומינו"

    @Published var isDarkTheme: Bool = true
    @Published var useCustomBg: Bool = false
    @Published var customBgHex: String = "111827"

    @Published var savedNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי", "דני", "יוסי"]
    @Published var customCommands: [CustomVoiceCommand] = [
        CustomVoiceCommand(phrase: "דאבל", actionType: "add", points: 20),
        CustomVoiceCommand(phrase: "סגירה", actionType: "add", points: 30)
    ]

    @Published var isListening: Bool = false
    @Published var isSpeakingNow: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var alertTitle: String = ""
    @Published var alertMessage: String = ""

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var toneEngine: AVAudioEngine?
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var announcedMilestones: [UUID: Int] = [:]

    override init() {
        super.init()
        synthesizer.delegate = self
        setupRecognizer()
        requestPermissions()
        transcript = tr("tap_mic")
    }

    func tr(_ key: String) -> String {
        let dict: [String: [AppLanguage: String]] = [
            "app_title": [.he: "🎲 דומינו קולי", .ru: "🎲 Домино Голос", .en: "🎲 Domino Voice"],
            "start_game": [.he: "▶ התחל משחק (מסך מלא)", .ru: "▶ Начать игру (Полный экран)", .en: "▶ Start Game (Full Screen)"],
            "exit_full": [.he: "יציאה", .ru: "Выход", .en: "Exit"],
            "series_balance": [.he: "🏆 מאזן סדרה", .ru: "🏆 Счёт серии", .en: "🏆 Series Score"],
            "total_series_pts": [.he: "∑ סך נקודות בסדרה", .ru: "∑ Всего очков в серии", .en: "∑ Total Series Points"],
            "reset_series": [.he: "אפס סדרה", .ru: "Сброс серии", .en: "Reset Series"],
            "reset_series_confirm": [.he: "לאפס את כל מאזן הסדרה והניצחונות?", .ru: "Сбросить счёт серии и победы?", .en: "Reset all series wins and points?"],
            "confirm": [.he: "אישור", .ru: "Да", .en: "Confirm"],
            "cancel": [.he: "ביטול", .ru: "Отмена", .en: "Cancel"],
            "starter_label": [.he: "מתחיל:", .ru: "Начинает:", .en: "Starter:"],
            "next_starter": [.he: "העבר תור התחלה ↻", .ru: "Следующий ход ↻", .en: "Next Starter ↻"],
            "read_score": [.he: "🔊 הקרא ניקוד", .ru: "🔊 Озвучить счёт", .en: "🔊 Read Score"],
            "mic_on": [.he: "האזנה פעילה (לחץ להשהיה)", .ru: "Микрофон активен (пауза)", .en: "Listening (Tap to Pause)"],
            "mic_off": [.he: "הפעל האזנה קולית", .ru: "Включить голос", .en: "Start Voice Listening"],
            "tap_mic": [.he: "לחץ על המיקרופון או על הנקודות...", .ru: "Нажмите микрофон или очки...", .en: "Tap mic or score buttons..."],
            "undo": [.he: "בטל מהלך", .ru: "Отменить ход", .en: "Undo"],
            "new_game": [.he: "סיבוב חדש", .ru: "Новый раунд", .en: "New Round"],
            "history": [.he: "📜 היסטוריית ניקוד", .ru: "📜 История очков", .en: "📜 Score History"],
            "settings": [.he: "הגדרות", .ru: "Настройки", .en: "Settings"],
            "close": [.he: "סגור", .ru: "Закрыть", .en: "Close"],
            "sec_players": [.he: "משתתפים וסדר שולחן (גרור לשינוי)", .ru: "Игроки и порядок (перетащите)", .en: "Players & Order (Drag to Reorder)"],
            "player_count": [.he: "כמות משתתפים", .ru: "Количество игроков", .en: "Player Count"],
            "saved_names": [.he: "רשימת שמות שמורה", .ru: "Сохранённые имена", .en: "Saved Names"],
            "add_name": [.he: "הוסף שם לרשימה...", .ru: "Добавить имя...", .en: "Add name..."],
            "sec_audio": [.he: "שמע, ווליום והקראה", .ru: "Звук, громкость и речь", .en: "Audio, Volume & Speech"],
            "voice_feedback": [.he: "הקראה קולית ברמקול", .ru: "Голосовая озвучка", .en: "Voice Feedback"],
            "speech_vol": [.he: "עוצמת הקראה (נפרד מהטלפון)", .ru: "Громкость речи (отдельно)", .en: "Speech Volume (Independent)"],
            "duck_music": [.he: "הנמך מוזיקה (YouTube) בזמן הקראה", .ru: "Приглушать музыку при речи", .en: "Duck Music During Speech"],
            "announce_50": [.he: "עדכון קולי כל 50 נקודות", .ru: "Озвучка каждые 50 очков", .en: "Announce Every 50 Points"],
            "announce_series": [.he: "הקראת מאזן סדרה בכל סיבוב", .ru: "Озвучка серии каждый ход", .en: "Announce Series Each Turn"],
            "test_speaker": [.he: "🔊 בדוק רמקול וחצוצרות", .ru: "🔊 Тест звука и фанфар", .en: "🔊 Test Speaker & Fanfare"],
            "sec_rules": [.he: "חוקי משחק ושפה", .ru: "Правила игры и язык", .en: "Game Rules & Language"],
            "language": [.he: "שפת אפליקציה ודיבור", .ru: "Язык приложения и речи", .en: "App & Speech Language"],
            "target_score": [.he: "יעד ניצחון", .ru: "Цель победы", .en: "Target Score"],
            "round_five": [.he: "עיגול אוטומטי ל-5", .ru: "Округление до 5", .en: "Round to Nearest 5"],
            "wake_word_toggle": [.he: "דרוש מילת התעוררות", .ru: "Требовать слово активации", .en: "Require Wake Word"],
            "wake_word": [.he: "מילת התעוררות", .ru: "Слово активации", .en: "Wake Word"],
            "sec_theme": [.he: "עיצוב וצבעי רקע", .ru: "Тема и цвета фона", .en: "Theme & Background Colors"],
            "dark_mode": [.he: "מצב לילה (רקע כהה)", .ru: "Тёмная тема", .en: "Dark Mode"],
            "custom_bg_toggle": [.he: "צבע רקע מותאם אישית", .ru: "Свой цвет фона", .en: "Custom Background Color"],
            "pick_bg_color": [.he: "בחר צבע רקע", .ru: "Выберите цвет фона", .en: "Pick Background Color"],
            "sec_commands": [.he: "פקודות קוליות אישיות", .ru: "Свои голосовые команды", .en: "Custom Voice Commands"],
            "cmd_phrase": [.he: "מילת פקודה...", .ru: "Команда...", .en: "Command phrase..."],
            "add": [.he: "הוסף", .ru: "Добавить", .en: "Add"]
        ]
        return dict[key]?[language] ?? key
    }

    var activePlayers: [PlayerModel] {
        Array(players.prefix(playerCount))
    }

    func setupRecognizer() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocale))
        speechRecognizer?.delegate = self
    }

    func changeLanguage(_ newLang: AppLanguage) {
        let wasListening = isListening
        if wasListening { stopListening() }
        language = newLang
        setupRecognizer()
        transcript = tr("tap_mic")
        if wasListening { startListening() }
    }

    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }

    private func configureAudioSession(listening: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            let opts: AVAudioSession.CategoryOptions = duckMusicOnSpeak
                ? [.defaultToSpeaker, .duckOthers, .allowBluetooth]
                : [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
            if listening {
                try session.setCategory(.playAndRecord, mode: .default, options: opts)
            } else {
                try session.setCategory(.playback, mode: .default, options: opts)
            }
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
    }

    func toggleListening() {
        if isListening { stopListening() } else { startListening() }
    }

    func startListening() {
        if audioEngine.isRunning { stopAudioEngineOnly() }
        configureAudioSession(listening: true)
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
                self.transcript = self.tr("mic_on")
            }
        } catch {
            return
        }

        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if self.isSpeakingNow { return }
            if let result = result {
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

    private func stopAudioEngineOnly() {
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    func stopListening() {
        stopAudioEngineOnly()
        isListening = false
        transcript = tr("tap_mic")
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func restartLoopIfNeeded() {
        guard isListening && !isSpeakingNow else { return }
        stopAudioEngineOnly()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if self.isListening && !self.isSpeakingNow {
                self.startListening()
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
            if self.isListening {
                self.restartLoopIfNeeded()
            } else {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
        }
    }

    func speak(_ message: String) {
        guard voiceFeedback else { return }
        if isListening {
            stopAudioEngineOnly()
        }
        isSpeakingNow = true
        configureAudioSession(listening: false)

        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechLocale)
        utterance.rate = 0.50
        utterance.volume = max(0.05, min(1.0, speechVolume))
        utterance.preUtteranceDelay = 0.15
        synthesizer.speak(utterance)
    }

    func playTrumpetFanfare() {
        let notes: [(Float, Double)] = [(523.25, 0.14), (659.25, 0.14), (783.99, 0.14), (1046.50, 0.42)]
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            player.play()
            for (freq, dur) in notes {
                let frameCount = AVAudioFrameCount(44100 * dur)
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
                buffer.frameLength = frameCount
                let data = buffer.floatChannelData![0]
                for i in 0..<Int(frameCount) {
                    let t = Float(i) / 44100.0
                    let env = min(1.0, t * 40.0) * max(0.0, 1.0 - (t / Float(dur)) * 0.4)
                    let brass = sin(2.0 * .pi * freq * t) + 0.5 * sin(4.0 * .pi * freq * t) + 0.25 * sin(6.0 * .pi * freq * t)
                    data[i] = brass * 0.25 * env * speechVolume
                }
                player.scheduleBuffer(buffer, completionHandler: nil)
            }
            self.toneEngine = engine
        } catch {}
    }

    func handleSpeech(_ rawText: String) {
        guard rawText != lastProcessedText else { return }
        lastProcessedText = rawText

        var text = rawText.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "׳", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if requireWakeWord {
            let wake = wakeWord.lowercased()
            if text.contains(wake) {
                text = text.replacingOccurrences(of: wake, with: "").trimmingCharacters(in: .whitespaces)
            } else {
                return
            }
        }

        if text.contains("מה הניקוד") || text.contains("כמה כמה") || text.contains("תוצאה") || text.contains("счёт") || text.contains("score") {
            readCurrentScore()
            return
        }

        if text.contains("תור") || text.contains("מתחיל") || text.contains("следующий") || text.contains("next") {
            advanceStarter()
            return
        }

        if text.contains("בטל") || text.contains("מחק") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            return
        }

        for cmd in customCommands {
            if !cmd.phrase.isEmpty && text.contains(cmd.phrase.lowercased()) {
                if let idx = detectPlayerIndex(from: text) {
                    addScore(playerIndex: idx, rawPoints: cmd.points, note: "(\(cmd.phrase))")
                    return
                }
            }
        }

        let (smartIdx, smartPts) = extractPlayerAndPoints(from: text)
        if let idx = smartIdx, smartPts > 0 {
            addScore(playerIndex: idx, rawPoints: smartPts, note: "(קולי)")
        }
    }

    private func detectPlayerIndex(from text: String) -> Int? {
        for i in 0..<playerCount {
            let pName = players[i].name.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
            let words = pName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!pName.isEmpty && text.contains(pName)) || words.contains(where: { text.contains($0) }) {
                return i
            }
        }
        if text.contains("זוג א") || text.contains("ראשון") || text.contains("первый") || text.contains("first") || text.contains("שחקן 1") { return 0 }
        if text.contains("זוג ב") || text.contains("שני") || text.contains("второй") || text.contains("second") || text.contains("שחקן 2") { return min(1, playerCount - 1) }
        if playerCount >= 3 && (text.contains("שלישי") || text.contains("третий") || text.contains("third") || text.contains("שחקן 3")) { return 2 }
        if playerCount >= 4 && (text.contains("רביעי") || text.contains("четвертый") || text.contains("fourth") || text.contains("שחקן 4")) { return 3 }
        return nil
    }

    private func extractPlayerAndPoints(from text: String) -> (Int?, Int) {
        let idx = detectPlayerIndex(from: text)
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
            return (idx, valid)
        }
        let wordsMap: [(String, Int)] = [
            ("חמש עשרה", 15), ("עשרים וחמש", 25), ("שלושים וחמש", 35), ("ארבעים וחמש", 45),
            ("חמש", 5), ("עשר", 10), ("עשרים", 20), ("שלושים", 30), ("ארבעים", 40), ("חמישים", 50),
            ("пять", 5), ("десять", 10), ("пятнадцать", 15), ("двадцать", 20), ("тридцать", 30), ("сорок", 40),
            ("five", 5), ("ten", 10), ("fifteen", 15), ("twenty", 20), ("thirty", 30), ("forty", 40)
        ]
        for (w, v) in wordsMap {
            if text.contains(w) { return (idx, v) }
        }
        return (idx, 0)
    }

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

        let active = activePlayers
        let maxScore = active.map { $0.score }.max() ?? 0
        let leaders = active.filter { $0.score == maxScore }

        if maxScore >= targetScore {
            if leaders.count > 1 {
                let names = leaders.map { $0.name }.joined(separator: " ו")
                let tieMsg = language == .he ? "תיקו! \(names) בשוויון \(maxScore) נקודות!" :
                             (language == .ru ? "Ничья! \(names) по \(maxScore) очков!" : "It's a tie! \(names) at \(maxScore) points!")
                alertTitle = language == .he ? "🤝 תיקו!" : (language == .ru ? "🤝 Ничья!" : "🤝 Tie!")
                alertMessage = tieMsg
                speak(tieMsg)
                showWinAlert = true
            } else if let winner = leaders.first {
                players[playerIndex].seriesWins += 1
                playTrumpetFanfare()
                let seriesStr = activePlayers.map { "\($0.name) \($0.seriesWins)" }.joined(separator: ", ")
                let winMsg = language == .he ? "ניצחון ל\(winner.name) עם \(winner.score) נקודות! מאזן הסדרה: \(seriesStr)" :
                             (language == .ru ? "Победа \(winner.name) со счётом \(winner.score)! Счёт серии: \(seriesStr)" :
                              "\(winner.name) wins with \(winner.score) points! Series: \(seriesStr)")
                alertTitle = language == .he ? "🏆 ניצחון!" : (language == .ru ? "🏆 Победа!" : "🏆 Victory!")
                alertMessage = winMsg
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                    self.speak(winMsg)
                }
                showWinAlert = true
            }
            return
        }

        let oldMilestone = oldScore / 50
        let newMilestone = newScore / 50
        var speechParts: [String] = []

        if language == .he {
            speechParts.append("נוספו \(finalPts) נקודות ל\(pName)")
            if announceEvery50 && newMilestone > oldMilestone {
                speechParts.append("\(pName) עברו את \(newMilestone * 50) נקודות")
            }
            if active.count >= 2 && active.allSatisfy({ $0.score == newScore }) {
                speechParts.append("תיקו \(newScore)")
            }
            if announceSeriesEveryRound {
                let sText = activePlayers.map { "\($0.name) \($0.seriesWins)" }.joined(separator: " לעומת ")
                speechParts.append("מאזן סדרה \(sText)")
            }
        } else if language == .ru {
            speechParts.append("Плюс \(finalPts) для \(pName)")
            if announceEvery50 && newMilestone > oldMilestone {
                speechParts.append("\(pName) прошли \(newMilestone * 50) очков")
            }
            if announceSeriesEveryRound {
                let sText = activePlayers.map { "\($0.name) \($0.seriesWins)" }.joined(separator: " на ")
                speechParts.append("Счёт серии \(sText)")
            }
        } else {
            speechParts.append("Added \(finalPts) to \(pName)")
            if announceEvery50 && newMilestone > oldMilestone {
                speechParts.append("\(pName) passed \(newMilestone * 50) points")
            }
            if announceSeriesEveryRound {
                let sText = activePlayers.map { "\($0.name) \($0.seriesWins)" }.joined(separator: " to ")
                speechParts.append("Series \(sText)")
            }
        }

        speak(speechParts.joined(separator: ". "))
    }

    func readCurrentScore() {
        let scoresText = activePlayers.map { "\($0.name): \($0.score)" }.joined(separator: ", ")
        let seriesText = activePlayers.map { "\($0.name): \($0.seriesWins)" }.joined(separator: ", ")
        if language == .he {
            speak("מצב הנקודות: \(scoresText). מאזן הסדרה: \(seriesText)")
        } else if language == .ru {
            speak("Текущий счёт: \(scoresText). Счёт серии: \(seriesText)")
        } else {
            speak("Current score: \(scoresText). Series: \(seriesText)")
        }
    }

    func readTotalSeriesPoints() {
        let totalsText = activePlayers.map { "\($0.name): \($0.totalSeriesPoints)" }.joined(separator: ", ")
        if language == .he {
            speak("סך כל הנקודות שנצברו בסדרה: \(totalsText)")
        } else if language == .ru {
            speak("Всего очков за серию: \(totalsText)")
        } else {
            speak("Total accumulated series points: \(totalsText)")
        }
    }

    func advanceStarter() {
        starterIndex = (starterIndex + 1) % playerCount
        let nextName = players[starterIndex].name
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if language == .he {
            speak("עכשיו התור להתחיל של \(nextName)")
        } else if language == .ru {
            speak("Сейчас очередь начинать у \(nextName)")
        } else {
            speak("Now it is \(nextName)'s turn to start")
        }
    }

    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if let idx = players.firstIndex(where: { $0.name == last.playerName }) {
            players[idx].score = max(0, players[idx].score - last.points)
            players[idx].totalSeriesPoints = max(0, players[idx].totalSeriesPoints - last.points)
        }
        speak(language == .he ? "בוטל מהלך אחרון" : (language == .ru ? "Ход отменён" : "Last move undone"))
    }

    func resetCurrentRound() {
        for i in 0..<players.count { players[i].score = 0 }
        history.removeAll()
        announcedMilestones.removeAll()
    }

    func resetEntireSeries() {
        resetCurrentRound()
        for i in 0..<players.count {
            players[i].seriesWins = 0
            players[i].totalSeriesPoints = 0
        }
        starterIndex = 0
        speak(language == .he ? "הסדרה אופסה" : (language == .ru ? "Серия сброшена" : "Series reset"))
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var isFullScreenGame = false
    @State private var showResetSeriesAlert = false
    @State private var showTotalPointsSheet = false
    @State private var newSavedName = ""
    @State private var newCmdPhrase = ""
    @State private var newCmdPoints = 20

    var appBackground: Color {
        if vm.useCustomBg { return Color(hex: vm.customBgHex) }
        return vm.isDarkTheme ? Color.black : Color(UIColor.systemGroupedBackground)
    }

    var body: some View {
        ZStack {
            appBackground.ignoresSafeArea()
            if isFullScreenGame {
                fullScreenGameView
            } else {
                mainDashboardView
            }
        }
        .preferredColorScheme(vm.isDarkTheme ? .dark : .light)
        .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .sheet(isPresented: $showSettings) { settingsView }
        .alert(vm.alertTitle, isPresented: $vm.showWinAlert) {
            Button(vm.tr("new_game")) { vm.resetCurrentRound() }
        } message: {
            Text(vm.alertMessage)
        }
        .alert(vm.tr("reset_series_confirm"), isPresented: $showResetSeriesAlert) {
            Button(vm.tr("confirm"), role: .destructive) { vm.resetEntireSeries() }
            Button(vm.tr("cancel"), role: .cancel) {}
        }
        .alert(vm.tr("total_series_pts"), isPresented: $showTotalPointsSheet) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.activePlayers.map { "\($0.name): \($0.totalSeriesPoints)" }.joined(separator: "\n"))
        }
    }

    var mainDashboardView: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 12) {
                    // כפתור התחל משחק + מאזן סדרה
                    Button(action: { isFullScreenGame = true }) {
                        Text(vm.tr("start_game"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }

                    // סרגל מאזן סדרה וסך נקודות
                    VStack(spacing: 8) {
                        HStack {
                            Text(vm.tr("series_balance"))
                                .font(.subheadline.bold())
                            Spacer()
                            Button(vm.tr("total_series_pts")) {
                                vm.readTotalSeriesPoints()
                                showTotalPointsSheet = true
                            }
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.blue.opacity(0.2))
                            .cornerRadius(8)

                            Button(vm.tr("reset_series")) {
                                showResetSeriesAlert = true
                            }
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.2))
                            .foregroundColor(.red)
                            .cornerRadius(8)
                        }

                        HStack(spacing: 12) {
                            ForEach(0..<vm.playerCount, id: \.self) { idx in
                                VStack(spacing: 2) {
                                    Text(vm.players[idx].name)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Text("\(vm.players[idx].seriesWins)")
                                        .font(.title3.bold())
                                        .foregroundColor(Color(hex: vm.players[idx].colorHex))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.06))
                                .cornerRadius(8)
                            }
                        }

                        // שרביט התחלה
                        HStack {
                            Image(systemName: "flag.fill").foregroundColor(.orange)
                            Text("\(vm.tr("starter_label")) \(vm.players[vm.starterIndex % vm.playerCount].name)")
                                .font(.subheadline.bold())
                            Spacer()
                            Button(vm.tr("next_starter")) {
                                vm.advanceStarter()
                            }
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.orange)
                            .foregroundColor(.black)
                            .cornerRadius(8)
                        }
                    }
                    .padding(12)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                    .cornerRadius(14)

                    // כרטיסי שחקנים
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(0..<vm.playerCount, id: \.self) { idx in
                            playerCard(index: idx, compact: false)
                        }
                    }

                    // שליטה קולית והקראת ניקוד
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Button(action: { vm.toggleListening() }) {
                                HStack {
                                    Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                    Text(vm.isListening ? vm.tr("mic_on") : vm.tr("mic_off"))
                                        .font(.subheadline.bold())
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(vm.isListening ? Color.green : Color.blue)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                            }

                            Button(action: { vm.readCurrentScore() }) {
                                Text(vm.tr("read_score"))
                                    .font(.subheadline.bold())
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 12)
                                    .background(Color.purple)
                                    .foregroundColor(.white)
                                    .cornerRadius(12)
                            }
                        }

                        Text(vm.transcript)
                            .font(.caption)
                            .frame(maxWidth: .infinity)
                            .padding(8)
                            .background(Color.primary.opacity(0.08))
                            .cornerRadius(8)
                    }
                    .padding(12)
                    .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                    .cornerRadius(14)

                    // פעולות מהירות
                    HStack(spacing: 10) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .font(.subheadline.bold())
                                .cornerRadius(10)
                        }
                        Button(action: { vm.resetCurrentRound() }) {
                            Label(vm.tr("new_game"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .font(.subheadline.bold())
                                .cornerRadius(10)
                        }
                    }

                    // היסטוריה
                    if !vm.history.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(vm.tr("history")).font(.subheadline.bold())
                            ForEach(vm.history.prefix(8)) { item in
                                HStack {
                                    Text("\(item.playerName): +\(item.points)")
                                        .font(.caption)
                                    Spacer()
                                    Text(item.note).font(.caption2).foregroundColor(.secondary)
                                }
                                Divider()
                            }
                        }
                        .padding(12)
                        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                        .cornerRadius(14)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
            .background(appBackground)
            .navigationTitle(vm.tr("app_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button(action: {
                            vm.useCustomBg = false
                            vm.isDarkTheme.toggle()
                        }) {
                            Image(systemName: vm.isDarkTheme ? "sun.max.fill" : "moon.fill")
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

    var fullScreenGameView: some View {
        VStack(spacing: 8) {
            // סרגל עליון קומפקטי וקטן במיוחד
            HStack(spacing: 8) {
                Button(action: { isFullScreenGame = false }) {
                    Label(vm.tr("exit_full"), systemImage: "xmark.circle")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.8))
                        .foregroundColor(.white)
                        .cornerRadius(6)
                }

                Spacer()

                Button(action: { vm.advanceStarter() }) {
                    Text("🚩 \(vm.players[vm.starterIndex % vm.playerCount].name)")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.85))
                        .foregroundColor(.black)
                        .cornerRadius(6)
                }

                Button(action: { vm.readCurrentScore() }) {
                    Text(vm.tr("read_score"))
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.purple.opacity(0.85))
                        .foregroundColor(.white)
                        .cornerRadius(6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            // כרטיסי שחקנים פרוסים על כל המסך
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(0..<vm.playerCount, id: \.self) { idx in
                    playerCard(index: idx, compact: true)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxHeight: .infinity)
        }
    }

    func playerCard(index: Int, compact: Bool) -> some View {
        let pColor = Color(hex: vm.players[index].colorHex)
        let isStarter = (vm.starterIndex % vm.playerCount) == index
        let pointButtons = [5, 10, 15, 20, 25, 30, 35, 40]

        return VStack(spacing: compact ? 6 : 8) {
            HStack(spacing: 4) {
                if isStarter {
                    Image(systemName: "flag.fill")
                        .font(.caption2)
                        .foregroundColor(.orange)
                }
                TextField("", text: $vm.players[index].name)
                    .multilineTextAlignment(.center)
                    .font(compact ? .headline : .subheadline.bold())
                    .lineLimit(1)

                Menu {
                    ForEach(vm.savedNames, id: \.self) { saved in
                        Button(saved) { vm.players[index].name = saved }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.08))
            .cornerRadius(8)

            Text("\(vm.players[index].score)")
                .font(.system(size: compact ? 54 : 42, weight: .heavy))
                .foregroundColor(pColor)
                .minimumScaleFactor(0.6)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(pointButtons, id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(playerIndex: index, rawPoints: pts)
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, compact ? 9 : 7)
                    .background(pColor.opacity(0.18))
                    .foregroundColor(.primary)
                    .cornerRadius(6)
                }
            }
        }
        .padding(8)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.92))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.orange : pColor.opacity(0.6), lineWidth: isStarter ? 2.5 : 1.5)
        )
    }

    func helpSpeakButton(_ explanationHe: String, _ explanationRu: String, _ explanationEn: String) -> some View {
        Button(action: {
            let msg = vm.language == .he ? explanationHe : (vm.language == .ru ? explanationRu : explanationEn)
            vm.speak(msg)
        }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .foregroundColor(.blue)
                .font(.title3)
        }
        .buttonStyle(BorderlessButtonStyle())
    }

    var settingsView: some View {
        NavigationView {
            Form {
                Section(header: Text(vm.tr("sec_players"))) {
                    HStack {
                        Picker(vm.tr("player_count"), selection: $vm.playerCount) {
                            Text("2").tag(2)
                            Text("3").tag(3)
                            Text("4").tag(4)
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        helpSpeakButton("בחירת כמות משתתפים במשחק: שניים, שלושה או ארבעה",
                                        "Выбор количества игроков: два, три или четыре",
                                        "Select number of players: two, three, or four")
                    }

                    ForEach($vm.players) { $player in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                            TextField("", text: $player.name)
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: player.colorHex) },
                                set: { player.colorHex = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { indices, newOffset in
                        vm.players.move(fromOffsets: indices, toOffset: newOffset)
                    }

                    HStack {
                        TextField(vm.tr("add_name"), text: $newSavedName)
                        Button(vm.tr("add")) {
                            let clean = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty && !vm.savedNames.contains(clean) {
                                vm.savedNames.append(clean)
                                newSavedName = ""
                            }
                        }
                    }
                }

                Section(header: Text(vm.tr("sec_audio"))) {
                    HStack {
                        Toggle(vm.tr("voice_feedback"), isOn: $vm.voiceFeedback)
                        helpSpeakButton("הפעלה או כיבוי של ההקראה הקולית ברמקול",
                                        "Включение или выключение голосовой озвучки",
                                        "Turn voice announcements on or off")
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("\(vm.tr("speech_vol")): \(Int(vm.speechVolume * 100))%")
                            Spacer()
                            helpSpeakButton("שליטה נפרדת בעוצמת ההקראה מבלי לשנות את ווליום הטלפון",
                                            "Отдельная регулировка громкости речи без изменения громкости телефона",
                                            "Adjust speech volume independently from phone media volume")
                        }
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                    }

                    HStack {
                        Toggle(vm.tr("duck_music"), isOn: $vm.duckMusicOnSpeak)
                        helpSpeakButton("מנמיך מעט את המוזיקה ביוטיוב בזמן שהאפליקציה מקריאה ניקוד",
                                        "Приглушает музыку на Ютуб во время озвучивания счёта",
                                        "Lowers background music slightly while speaking")
                    }

                    HStack {
                        Toggle(vm.tr("announce_50"), isOn: $vm.announceEvery50)
                        helpSpeakButton("מכריז אוטומטית בכל פעם שקבוצה חוצה חמישים, מאה או מאה וחמישים נקודות",
                                        "Автоматически объявляет каждые пятьдесят очков",
                                        "Automatically announces every fifty point milestone")
                    }

                    HStack {
                        Toggle(vm.tr("announce_series"), isOn: $vm.announceSeriesEveryRound)
                        helpSpeakButton("מקריא את מאזן הניצחונות בסדרה בסיום כל תור",
                                        "Озвучивает счёт серии после каждого хода",
                                        "Reads the series score after every turn")
                    }

                    Button(vm.tr("test_speaker")) {
                        vm.playTrumpetFanfare()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                            vm.speak(vm.language == .he ? "בדיקת עוצמת הקראה נפרדת" :
                                     (vm.language == .ru ? "Проверка отдельной громкости речи" : "Testing independent speech volume"))
                        }
                    }
                }

                Section(header: Text(vm.tr("sec_rules"))) {
                    HStack {
                        Picker(vm.tr("language"), selection: Binding(
                            get: { vm.language },
                            set: { vm.changeLanguage($0) }
                        )) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.displayName).tag(lang)
                            }
                        }
                        helpSpeakButton("מחליף את שפת המסך, שפת ההקראה ושפת המיקרופון",
                                        "Меняет язык интерфейса, озвучки и микрофона",
                                        "Changes app language, speech, and voice recognition")
                    }

                    HStack {
                        Stepper("\(vm.tr("target_score")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                        helpSpeakButton("קובע את יעד הנקודות לניצחון במשחק",
                                        "Устанавливает целевое количество очков для победы",
                                        "Sets target points required to win")
                    }

                    HStack {
                        Toggle(vm.tr("round_five"), isOn: $vm.roundToFive)
                        helpSpeakButton("מעגל אוטומטית כל ניקוד לכפולות של חמש",
                                        "Автоматически округляет очки до кратных пяти",
                                        "Automatically rounds points to multiples of five")
                    }

                    HStack {
                        Toggle(vm.tr("wake_word_toggle"), isOn: $vm.requireWakeWord)
                        helpSpeakButton("כאשר פעיל, יש לומר את מילת ההתעוררות לפני הפקודה",
                                        "Когда включено, нужно сказать слово активации перед командой",
                                        "When enabled, say the wake word before a command")
                    }
                    if vm.requireWakeWord {
                        TextField(vm.tr("wake_word"), text: $vm.wakeWord)
                    }
                }

                Section(header: Text(vm.tr("sec_theme"))) {
                    Toggle(vm.tr("dark_mode"), isOn: $vm.isDarkTheme)
                    Toggle(vm.tr("custom_bg_toggle"), isOn: $vm.useCustomBg)
                    if vm.useCustomBg {
                        ColorPicker(vm.tr("pick_bg_color"), selection: Binding(
                            get: { Color(hex: vm.customBgHex) },
                            set: { vm.customBgHex = $0.toHex() }
                        ))
                    }
                }

                Section(header: Text(vm.tr("sec_commands"))) {
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text(cmd.phrase)
                            Spacer()
                            Text("+\(cmd.points)").foregroundColor(.secondary)
                        }
                    }
                    .onDelete { idx in vm.customCommands.remove(atOffsets: idx) }

                    HStack {
                        TextField(vm.tr("cmd_phrase"), text: $newCmdPhrase)
                        Stepper("+\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                        Button(vm.tr("add")) {
                            let clean = newCmdPhrase.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty {
                                vm.customCommands.append(CustomVoiceCommand(phrase: clean, actionType: "add", points: newCmdPoints))
                                newCmdPhrase = ""
                            }
                        }
                    }
                }
            }
            .navigationTitle(vm.tr("settings"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(vm.tr("close")) { showSettings = false }
                }
            }
        }
        .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
    }
}
