import SwiftUI
import Speech
import AVFoundation
import AudioToolbox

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
    var localeId: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
    var isRTL: Bool { self == .he }
}

struct PlayerSlot: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var score: Int = 0
    var seriesWins: Int = 0
    var seriesTotalPoints: Int = 0
    var colorHex: String
}

struct ScoreEntry: Identifiable, Codable {
    var id = UUID()
    let playerIndex: Int
    let playerName: String
    let points: Int
    let note: String
}

struct CustomVoiceCommand: Identifiable, Codable {
    var id = UUID()
    var phrase: String
    var actionType: String // "add", "undo", "reset", "readScore"
    var points: Int
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
    
    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0; var g: CGFloat = 0; var b: CGFloat = 0; var a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    @Published var language: AppLanguage = .he
    @Published var playerCount: Int = 2 {
        didSet { adjustPlayersForCount() }
    }
    @Published var players: [PlayerSlot] = [
        PlayerSlot(name: "זוג א׳", colorHex: "2563EB"),
        PlayerSlot(name: "זוג ב׳", colorHex: "16A34A"),
        PlayerSlot(name: "שחקן 3", colorHex: "D97706"),
        PlayerSlot(name: "שחקן 4", colorHex: "9333EA")
    ]
    @Published var starterIndex: Int = 0
    @Published var history: [ScoreEntry] = []
    @Published var savedNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי"]
    @Published var customCommands: [CustomVoiceCommand] = []
    
    // הגדרות משחק ושמע
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var announceEvery50: Bool = true
    @Published var roundToFive: Bool = true
    @Published var speechVolume: Float = 1.0
    @Published var duckMusicOnSpeech: Bool = true
    
    // הגדרות תצוגה ומסך מלא
    @Published var isDarkMode: Bool = true
    @Published var useCustomBg: Bool = false
    @Published var customBgHex: String = "0F172A"
    @Published var isFullScreenGame: Bool = false
    @Published var fullScreenTileScale: Double = 1.0
    
    // מצב מיקרופון והתראות
    @Published var isListening: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    @Published var showResetSeriesConfirm: Bool = false
    
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var isSpeakingPause: Bool = false
    
    override init() {
        super.init()
        setupRecognizer()
        requestPermissions()
    }
    
    func tr(_ key: String) -> String {
        let dict: [String: [AppLanguage: String]] = [
            "appTitle": [.he: "🎲 דומינו קולי", .ru: "🎲 Голосовое Домино", .en: "🎲 Domino Voice"],
            "startGame": [.he: "התחל משחק (מסך מלא)", .ru: "Начать игру (Полный экран)", .en: "Start Game (Full Screen)"],
            "exitFull": [.he: "יציאה", .ru: "Выход", .en: "Exit"],
            "readScore": [.he: "הקרא ניקוד", .ru: "Озвучить счёт", .en: "Read Score"],
            "readSeries": [.he: "הקרא מאזן סדרה", .ru: "Баланс серии", .en: "Read Series"],
            "totalSeriesPts": [.he: "סך נקודות בסדרה", .ru: "Всего очков в серии", .en: "Total Series Points"],
            "resetSeries": [.he: "אפס סדרה", .ru: "Сбросить серию", .en: "Reset Series"],
            "resetSeriesQ": [.he: "לאפס את מאזן הניצחונות והנקודות בסדרה?", .ru: "Сбросить счёт и очки серии?", .en: "Reset series wins and total points?"],
            "cancel": [.he: "ביטול", .ru: "Отмена", .en: "Cancel"],
            "confirm": [.he: "אישור", .ru: "Подтвердить", .en: "Confirm"],
            "starter": [.he: "מתחיל:", .ru: "Начинает:", .en: "Starter:"],
            "nextStarter": [.he: "העבר תור התחלה", .ru: "Следующий ход", .en: "Next Starter"],
            "listenOn": [.he: "האזנה פעילה (לחץ לעצירה)", .ru: "Слушаю (нажмите для паузы)", .en: "Listening (Tap to pause)"],
            "listenOff": [.he: "הפעל האזנה קולית", .ru: "Включить голос", .en: "Start Voice Listening"],
            "undo": [.he: "בטל מהלך", .ru: "Отменить ход", .en: "Undo"],
            "newGame": [.he: "משחק חדש", .ru: "Новая игра", .en: "New Game"],
            "history": [.he: "היסטוריית ניקוד", .ru: "История очков", .en: "Score History"],
            "settings": [.he: "הגדרות", .ru: "Настройки", .en: "Settings"],
            "close": [.he: "סגור", .ru: "Закрыть", .en: "Close"],
            "playersSection": [.he: "משתתפים וסדר משחק", .ru: "Игроки и порядок", .en: "Players & Order"],
            "playerCount": [.he: "מספר משתתפים", .ru: "Количество игроков", .en: "Player Count"],
            "dragHint": [.he: "גרור לשינוי סדר השחקנים:", .ru: "Перетащите для порядка:", .en: "Drag to reorder players:"],
            "savedNames": [.he: "רשימת שמות שמורה", .ru: "Сохранённые имена", .en: "Saved Names"],
            "addNamePlaceholder": [.he: "הוסף שם חדש...", .ru: "Добавить имя...", .en: "Add new name..."],
            "audioSection": [.he: "שמע והקראה", .ru: "Звук и озвучка", .en: "Audio & Speech"],
            "voiceFeedback": [.he: "הקראה קולית", .ru: "Голосовая озвучка", .en: "Voice Feedback"],
            "speechVol": [.he: "עוצמת הקראה (נפרדת)", .ru: "Громкость речи", .en: "Speech Volume"],
            "duckMusic": [.he: "הנמך מוזיקה בזמן הקראה", .ru: "Приглушать музыку", .en: "Duck Music on Speech"],
            "every50": [.he: "עדכון אוטומטי כל 50 נקודות", .ru: "Автоотчёт каждые 50 очков", .en: "Auto-announce every 50 pts"],
            "displaySection": [.he: "תצוגה ומסך מלא", .ru: "Экран и цвета", .en: "Display & Full Screen"],
            "darkMode": [.he: "מצב לילה (רקע כהה)", .ru: "Тёмная тема", .en: "Dark Mode"],
            "customBg": [.he: "צבע רקע מותאם אישית", .ru: "Свой цвет фона", .en: "Custom Background Color"],
            "pickBg": [.he: "בחר צבע רקע", .ru: "Выбрать цвет фона", .en: "Pick Background Color"],
            "tileScale": [.he: "גודל משבצות במסך מלא", .ru: "Размер плиток", .en: "Full Screen Tile Size"],
            "rulesSection": [.he: "חוקי משחק ושפה", .ru: "Правила и язык", .en: "Rules & Language"],
            "targetScore": [.he: "יעד ניצחון:", .ru: "Цель игры:", .en: "Target Score:"],
            "roundFive": [.he: "עיגול אוטומטי ל-5", .ru: "Округление до 5", .en: "Round to 5"],
            "language": [.he: "שפה / Язык / Language", .ru: "Язык / Language", .en: "Language"],
            "customCmds": [.he: "פקודות קוליות אישיות", .ru: "Свои голосовые команды", .en: "Custom Voice Commands"],
            "winTitle": [.he: "🏆 ניצחון!", .ru: "🏆 Победа!", .en: "🏆 Victory!"],
            "tieTitle": [.he: "🤝 תיקו!", .ru: "🤝 Ничья!", .en: "🤝 Tie Game!"]
        ]
        return dict[key]?[language] ?? key
    }
    
    func setupRecognizer() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeId))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    private func adjustPlayersForCount() {
        let defaults = ["זוג א׳", "זוג ב׳", "שחקן 3", "שחקן 4"]
        let colors = ["2563EB", "16A34A", "D97706", "9333EA"]
        while players.count < playerCount {
            let idx = players.count
            players.append(PlayerSlot(name: defaults[idx % 4], colorHex: colors[idx % 4]))
        }
        if starterIndex >= playerCount { starterIndex = 0 }
    }
    
    var activePlayers: [PlayerSlot] {
        Array(players.prefix(playerCount))
    }
    
    func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckMusicOnSpeech { opts.insert(.duckOthers) }
            else { opts.insert(.mixWithOthers) }
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
    }
    
    func toggleListening() {
        if isListening { stopListening() } else { startListening() }
    }
    
    func startListening() {
        if audioEngine.isRunning { stopListening() }
        setupRecognizer()
        configureAudioSession()
        lastProcessedText = ""
        isSpeakingPause = false
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            if !self.isSpeakingPause {
                self.recognitionRequest?.append(buffer)
            }
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.transcript = self.language == .he ? "מאזין לפקודות..." : (self.language == .ru ? "Слушаю команды..." : "Listening for commands...")
            }
        } catch {
            return
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result, !self.isSpeakingPause {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.transcript = text
                    if result.isFinal {
                        self.commandTimer?.invalidate()
                        self.handleSpeech(text)
                        self.restartLoop()
                    } else {
                        self.commandTimer?.invalidate()
                        self.commandTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                            DispatchQueue.main.async {
                                if self.isListening && !text.isEmpty && text != self.lastProcessedText {
                                    self.handleSpeech(text)
                                    self.restartLoop()
                                }
                            }
                        }
                    }
                }
            }
            if error != nil {
                DispatchQueue.main.async { self.restartLoop() }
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
    
    private func restartLoop() {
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
        guard rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        let clean = rawText.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "׳", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        for cmd in customCommands {
            if !cmd.phrase.isEmpty && clean.contains(cmd.phrase.lowercased()) {
                if cmd.actionType == "undo" { undoLast(); return }
                if cmd.actionType == "reset" { resetCurrentGame(); return }
                if cmd.actionType == "readScore" { announceCurrentScoreOnly(); return }
                if cmd.actionType == "add" {
                    addScore(playerIndex: 0, rawPoints: cmd.points, note: "(פקודה אישית)")
                    return
                }
            }
        }
        
        if clean.contains("מה הניקוד") || clean.contains("תוצאה") || clean.contains("כמה כמה") || clean.contains("счёт") || clean.contains("score") {
            announceCurrentScoreOnly()
            return
        }
        if clean.contains("מאזן") || clean.contains("סדרה") || clean.contains("серия") || clean.contains("series") {
            announceSeriesBalanceOnly()
            return
        }
        if clean.contains("העבר תור") || clean.contains("תור הבא") || clean.contains("следующий") || clean.contains("next turn") {
            advanceStarter()
            return
        }
        if clean.contains("בטל") || clean.contains("отмена") || clean.contains("undo") {
            undoLast()
            return
        }
        
        var targetIdx: Int? = nil
        for i in 0..<playerCount {
            let pName = players[i].name.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
            let words = pName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!pName.isEmpty && clean.contains(pName)) || words.contains(where: { clean.contains($0) }) {
                targetIdx = i
                break
            }
        }
        
        if targetIdx == nil {
            if clean.contains("זוג א") || clean.contains("ראשון") || clean.contains("перв") || clean.contains("first") { targetIdx = 0 }
            else if clean.contains("זוג ב") || clean.contains("שני") || clean.contains("втор") || clean.contains("second") { targetIdx = 1 }
            else if playerCount >= 3 && (clean.contains("שלישי") || clean.contains("трет") || clean.contains("third")) { targetIdx = 2 }
            else if playerCount >= 4 && (clean.contains("רביעי") || clean.contains("четверт") || clean.contains("fourth")) { targetIdx = 3 }
        }
        
        let digits = clean.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        var pts = digits.filter { $0 >= 3 && $0 <= 180 }.last ?? 0
        if pts == 0 {
            let wordsMap: [(String, Int)] = [
                ("ארבעים", 40), ("שלושים וחמש", 35), ("שלושים", 30), ("עשרים וחמש", 25),
                ("עשרים", 20), ("חמש עשרה", 15), ("עשר", 10), ("חמש", 5),
                ("сорок", 40), ("тридцать пять", 35), ("тридцать", 30), ("двадцать пять", 25),
                ("двадцать", 20), ("пятнадцать", 15), ("десять", 10), ("пять", 5),
                ("forty", 40), ("thirty five", 35), ("thirty", 30), ("twenty five", 25),
                ("twenty", 20), ("fifteen", 15), ("ten", 10), ("five", 5)
            ]
            for (w, v) in wordsMap {
                if clean.contains(w) { pts = v; break }
            }
        }
        
        if let idx = targetIdx, pts > 0 {
            addScore(playerIndex: idx, rawPoints: pts, note: "(קולי)")
        }
    }
    
    func addScore(playerIndex: Int, rawPoints: Int, note: String = "") {
        guard playerIndex < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let oldScore = players[playerIndex].score
        let newScore = oldScore + finalPts
        players[playerIndex].score = newScore
        players[playerIndex].seriesTotalPoints += finalPts
        
        let pName = players[playerIndex].name
        history.insert(ScoreEntry(playerIndex: playerIndex, playerName: pName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        if newScore >= targetScore {
            let maxScore = activePlayers.map { $0.score }.max() ?? newScore
            let topPlayers = activePlayers.filter { $0.score == maxScore }
            if topPlayers.count > 1 && playerCount == 2 {
                speak(language == .he ? "תיקו! שתי הקבוצות הגיעו ל-\(maxScore) נקודות" : (language == .ru ? "Ничья! У обеих команд \(maxScore) очков" : "Tie game at \(maxScore) points"))
            } else {
                playVictoryFanfare()
                if let winIdx = activePlayers.firstIndex(where: { $0.score == maxScore }) {
                    players[winIdx].seriesWins += 1
                    winnerName = players[winIdx].name
                }
                speak(language == .he ? "ניצחון ל\(winnerName) עם \(maxScore) נקודות!" : (language == .ru ? "Победа \(winnerName) со счётом \(maxScore)!" : "\(winnerName) wins with \(maxScore) points!"))
                showWinAlert = true
            }
            return
        }
        
        // בדיקת חציית מדרגת 50 נקודות
        let crossed50 = (newScore / 50) > (oldScore / 50)
        if announceEvery50 && crossed50 {
            let milestone = (newScore / 50) * 50
            let summary = activePlayers.map { "\($0.name) \($0.score)" }.joined(separator: ", ")
            if language == .he {
                speak("נוספו \(finalPts) ל\(pName). \(pName) חצו \(milestone) נקודות. מצב הנקודות: \(summary)")
            } else if language == .ru {
                speak("Плюс \(finalPts) для \(pName). Пройден рубеж \(milestone). Счёт: \(summary)")
            } else {
                speak("Added \(finalPts) to \(pName). Passed \(milestone). Score: \(summary)")
            }
        } else {
            if language == .he {
                speak("נוספו \(finalPts) נקודות ל\(pName)")
            } else if language == .ru {
                speak("Плюс \(finalPts) очков для \(pName)")
            } else {
                speak("Added \(finalPts) points to \(pName)")
            }
        }
    }
    
    // הקראת ניקוד נוכחי בלבד (ללא מאזן סדרה)
    func announceCurrentScoreOnly() {
        let summary = activePlayers.map { "\($0.name): \($0.score)" }.joined(separator: ". ")
        if language == .he {
            speak("הניקוד הנוכחי הוא: \(summary)")
        } else if language == .ru {
            speak("Текущий счёт: \(summary)")
        } else {
            speak("Current score: \(summary)")
        }
    }
    
    // הקראת מאזן סדרה בלבד (כפתור נפרד)
    func announceSeriesBalanceOnly() {
        let summary = activePlayers.map { "\($0.name): \($0.seriesWins)" }.joined(separator: ". ")
        if language == .he {
            speak("מאזן הסדרה הוא: \(summary)")
        } else if language == .ru {
            speak("Баланс серии: \(summary)")
        } else {
            speak("Series balance: \(summary)")
        }
    }
    
    // הקראת סך כל הנקודות שנצברו בסדרה
    func announceTotalSeriesPoints() {
        let summary = activePlayers.map { "\($0.name): \($0.seriesTotalPoints)" }.joined(separator: ". ")
        if language == .he {
            speak("סך כל הנקודות בסדרה: \(summary)")
        } else if language == .ru {
            speak("Всего очков за серию: \(summary)")
        } else {
            speak("Total series points: \(summary)")
        }
    }
    
    func advanceStarter() {
        starterIndex = (starterIndex + 1) % playerCount
        let nextName = players[starterIndex].name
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
        if last.playerIndex < players.count {
            players[last.playerIndex].score = max(0, players[last.playerIndex].score - last.points)
            players[last.playerIndex].seriesTotalPoints = max(0, players[last.playerIndex].seriesTotalPoints - last.points)
        }
        speak(language == .he ? "בוטל מהלך אחרון" : (language == .ru ? "Последний ход отменён" : "Last move undone"))
    }
    
    func resetCurrentGame() {
        for i in 0..<players.count { players[i].score = 0 }
        history.removeAll()
    }
    
    func resetSeries() {
        for i in 0..<players.count {
            players[i].seriesWins = 0
            players[i].seriesTotalPoints = 0
        }
        resetCurrentGame()
        speak(language == .he ? "הסדרה אופסה" : (language == .ru ? "Серия сброшена" : "Series reset"))
    }
    
    func playVictoryFanfare() {
        AudioServicesPlaySystemSound(1025)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            AudioServicesPlaySystemSound(1025)
        }
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        isSpeakingPause = true
        configureAudioSession()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: language.localeId)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        utterance.preUtteranceDelay = 0.15
        synthesizer.speak(utterance)
        
        let estDuration = max(1.6, Double(message.count) * 0.085)
        DispatchQueue.main.asyncAfter(deadline: .now() + estDuration) {
            self.isSpeakingPause = false
            self.lastProcessedText = ""
        }
    }
    
    var backgroundColor: Color {
        if useCustomBg { return Color(hex: customBgHex) }
        return isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var newSavedName = ""
    @State private var newCmdPhrase = ""
    @State private var newCmdPoints = 10
    @State private var showTotalSeriesAlert = false
    
    var body: some View {
        Group {
            if vm.isFullScreenGame {
                fullScreenGameView
            } else {
                mainDashboardView
            }
        }
        .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .alert(vm.tr("winTitle"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("newGame")) { vm.resetCurrentGame() }
        } message: {
            Text("\(vm.winnerName) - \(vm.targetScore)")
        }
        .alert(vm.tr("resetSeries"), isPresented: $vm.showResetSeriesConfirm) {
            Button(vm.tr("cancel"), role: .cancel) {}
            Button(vm.tr("confirm"), role: .destructive) { vm.resetSeries() }
        } message: {
            Text(vm.tr("resetSeriesQ"))
        }
        .alert(vm.tr("totalSeriesPts"), isPresented: $showTotalSeriesAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.activePlayers.map { "\($0.name): \($0.seriesTotalPoints)" }.joined(separator: "
"))
        }
    }
    
    // MARK: - מסך משחק מלא מותאם אוטומטית לגודל המסך
    var fullScreenGameView: some View {
        GeometryReader { geo in
            let cols = vm.playerCount == 2 ? (geo.size.width > geo.size.height ? 2 : 1) : 2
            let rows = Int(ceil(Double(vm.playerCount) / Double(cols)))
            let headerH: CGFloat = 44
            let availH = max(200, geo.size.height - headerH - 24)
            let tileH = (availH / CGFloat(rows)) - 10
            let scale = CGFloat(vm.fullScreenTileScale)
            
            ZStack {
                vm.backgroundColor.ignoresSafeArea()
                VStack(spacing: 8) {
                    // סרגל עליון קומפקטי עם לחצנים קטנים
                    HStack(spacing: 8) {
                        Button(action: { vm.isFullScreenGame = false }) {
                            Label(vm.tr("exitFull"), systemImage: "xmark.circle.fill")
                                .font(.caption2.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.red.opacity(0.85))
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                        
                        Spacer()
                        
                        Button(action: { vm.announceCurrentScoreOnly() }) {
                            Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                                .font(.caption2.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.blue)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                        
                        Button(action: { vm.announceSeriesBalanceOnly() }) {
                            Label(vm.tr("readSeries"), systemImage: "trophy.fill")
                                .font(.caption2.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.purple)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                        
                        Button(action: { vm.advanceStarter() }) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption2.bold())
                                .padding(6)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .cornerRadius(8)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    
                    // רשת משבצות מותאמת למסך מלא
                    let gridCols = Array(repeating: GridItem(.flexible(), spacing: 10), count: cols)
                    LazyVGrid(columns: gridCols, spacing: 10) {
                        ForEach(0..<vm.playerCount, id: \.self) { idx in
                            let p = vm.players[idx]
                            let pColor = Color(hex: p.colorHex)
                            let isStarter = (idx == vm.starterIndex)
                            
                            VStack(spacing: 4 * scale) {
                                HStack {
                                    if isStarter {
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundColor(.yellow)
                                    }
                                    Text(p.name)
                                        .font(.system(size: 18 * scale, weight: .bold))
                                        .lineLimit(1)
                                }
                                
                                Text("\(p.score)")
                                    .font(.system(size: min(56, tileH * 0.34) * scale, weight: .heavy))
                                    .foregroundColor(pColor)
                                    .minimumScaleFactor(0.5)
                                
                                // כפתורי +5 עד +40 מותאמים לגודל המשבצת
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                                    ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                                        Button("+\(pts)") {
                                            vm.addScore(playerIndex: idx, rawPoints: pts)
                                        }
                                        .font(.system(size: 12 * scale, weight: .bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, max(4, (tileH * 0.04) * scale))
                                        .background(pColor.opacity(0.22))
                                        .cornerRadius(6)
                                    }
                                }
                            }
                            .padding(8)
                            .frame(height: max(120, tileH))
                            .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                            .cornerRadius(14)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(isStarter ? Color.yellow : pColor, lineWidth: isStarter ? 3 : 2)
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }
        }
    }
    
    // MARK: - מסך ראשי
    var mainDashboardView: some View {
        NavigationView {
            ZStack {
                vm.backgroundColor.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        // כפתור התחל משחק (מסך מלא)
                        Button(action: { vm.isFullScreenGame = true }) {
                            HStack {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                Text(vm.tr("startGame")).fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        
                        // סרגל מאזן סדרה ותור התחלה
                        VStack(spacing: 8) {
                            HStack {
                                Text("🏆 " + vm.activePlayers.map { "\($0.name): \($0.seriesWins)" }.joined(separator: " | "))
                                    .font(.subheadline.bold())
                                Spacer()
                                Button(vm.tr("resetSeries")) {
                                    vm.showResetSeriesConfirm = true
                                }
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.red.opacity(0.2))
                                .foregroundColor(.red)
                                .cornerRadius(8)
                            }
                            
                            Divider()
                            
                            HStack {
                                Text("🎲 \(vm.tr("starter")) \(vm.players[vm.starterIndex].name)")
                                    .font(.caption.bold())
                                    .foregroundColor(.yellow)
                                Spacer()
                                Button(action: { vm.advanceStarter() }) {
                                    Label(vm.tr("nextStarter"), systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color.orange)
                                        .foregroundColor(.black)
                                        .cornerRadius(8)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(UIColor.secondarySystemBackground))
                        .cornerRadius(14)
                        
                        // כרטיסי שחקנים / קבוצות
                        let cols = vm.playerCount == 2 ? 2 : 2
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: cols), spacing: 10) {
                            ForEach(0..<vm.playerCount, id: \.self) { idx in
                                playerCard(index: idx)
                            }
                        }
                        
                        // לחצני הקראה נפרדים (ניקוד נוכחי / מאזן סדרה / סך נקודות סדרה)
                        HStack(spacing: 8) {
                            Button(action: { vm.announceCurrentScoreOnly() }) {
                                Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                            }
                            
                            Button(action: { vm.announceSeriesBalanceOnly() }) {
                                Label(vm.tr("readSeries"), systemImage: "trophy.fill")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.purple)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                            }
                            
                            Button(action: {
                                vm.announceTotalSeriesPoints()
                                showTotalSeriesAlert = true
                            }) {
                                Label(vm.tr("totalSeriesPts"), systemImage: "sum")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.teal)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                            }
                        }
                        
                        // שליטה קולית
                        VStack(spacing: 8) {
                            Button(action: { vm.toggleListening() }) {
                                HStack {
                                    Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                    Text(vm.isListening ? vm.tr("listenOn") : vm.tr("listenOff"))
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(12)
                                .background(vm.isListening ? Color.green : Color.indigo)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                            }
                            
                            if !vm.transcript.isEmpty {
                                Text(vm.transcript)
                                    .font(.caption)
                                    .frame(maxWidth: .infinity)
                                    .padding(8)
                                    .background(Color.black.opacity(0.2))
                                    .cornerRadius(8)
                            }
                        }
                        .padding(12)
                        .background(Color(UIColor.secondarySystemBackground))
                        .cornerRadius(14)
                        
                        // ביטול מהלך ומשחק חדש
                        HStack(spacing: 10) {
                            Button(action: { vm.undoLast() }) {
                                Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                                    .frame(maxWidth: .infinity)
                                    .padding(12)
                                    .background(Color.orange)
                                    .foregroundColor(.black)
                                    .fontWeight(.bold)
                                    .cornerRadius(12)
                            }
                            
                            Button(action: { vm.resetCurrentGame() }) {
                                Label(vm.tr("newGame"), systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                                    .padding(12)
                                    .background(Color.red)
                                    .foregroundColor(.white)
                                    .fontWeight(.bold)
                                    .cornerRadius(12)
                            }
                        }
                        
                        // היסטוריה
                        VStack(alignment: .leading, spacing: 6) {
                            Text("📜 " + vm.tr("history")).font(.headline)
                            ForEach(vm.history.prefix(15)) { item in
                                HStack {
                                    Text("\(item.playerName): +\(item.points)")
                                    Spacer()
                                    Text(item.note).font(.caption).foregroundColor(.secondary)
                                }
                                Divider()
                            }
                        }
                        .padding(12)
                        .background(Color(UIColor.secondarySystemBackground))
                        .cornerRadius(14)
                    }
                    .padding()
                }
            }
            .navigationTitle(vm.tr("appTitle"))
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
    
    func playerCard(index: Int) -> some View {
        let pColor = Color(hex: vm.players[index].colorHex)
        let isStarter = (index == vm.starterIndex)
        
        return VStack(spacing: 8) {
            HStack(spacing: 4) {
                if isStarter {
                    Image(systemName: "star.fill").font(.caption2).foregroundColor(.yellow)
                }
                TextField("", text: $vm.players[index].name)
                    .multilineTextAlignment(.center)
                    .font(.subheadline.bold())
                    .padding(4)
                    .background(Color.black.opacity(0.15))
                    .cornerRadius(6)
                
                Menu {
                    ForEach(vm.savedNames, id: \.self) { saved in
                        Button(saved) { vm.players[index].name = saved }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle.fill")
                        .foregroundColor(pColor)
                }
            }
            
            Text("\(vm.players[index].score)")
                .font(.system(size: 42, weight: .heavy))
                .foregroundColor(pColor)
            
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(playerIndex: index, rawPoints: pts)
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(pColor.opacity(0.2))
                    .cornerRadius(6)
                }
            }
        }
        .padding(10)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : pColor.opacity(0.6), lineWidth: isStarter ? 2.5 : 1.5)
        )
    }
    
    // MARK: - תפריט הגדרות מלא כולל מחיקת שמות והסבר קולי
    var settingsSheet: some View {
        NavigationView {
            Form {
                // 1. משתתפים, גרירה וצבעים
                Section(header: HStack {
                    Text(vm.tr("playersSection"))
                    Spacer()
                    helpVoiceButton("כאן בוחרים כמה משתתפים משחקים, משנים צבע לכל משתתף, וגוררים לשינוי סדר השחקנים סביב השולחן")
                }) {
                    Picker(vm.tr("playerCount"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    
                    Text(vm.tr("dragHint")).font(.caption).foregroundColor(.secondary)
                    
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                            TextField("", text: $vm.players[idx].name)
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: vm.players[idx].colorHex) },
                                set: { vm.players[idx].colorHex = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { indices, newOffset in
                        vm.players.move(fromOffsets: indices, toOffset: newOffset)
                    }
                }
                
                // 2. רשימת שמות שמורה עם אפשרות מחיקה
                Section(header: HStack {
                    Text(vm.tr("savedNames"))
                    Spacer()
                    helpVoiceButton("כאן מוסיפים או מוחקים שמות קבועים כדי לבחור אותם בלחיצה מהירה במסך הראשי")
                }) {
                    HStack {
                        TextField(vm.tr("addNamePlaceholder"), text: $newSavedName)
                        Button(action: {
                            let trimmed = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !vm.savedNames.contains(trimmed) {
                                vm.savedNames.append(trimmed)
                                newSavedName = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill").foregroundColor(.green)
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
                    .onDelete { offsets in
                        vm.savedNames.remove(atOffsets: offsets)
                    }
                }
                
                // 3. שמע, ווליום נפרד ומוזיקה
                Section(header: HStack {
                    Text(vm.tr("audioSection"))
                    Spacer()
                    helpVoiceButton("כאן שולטים בווליום ההקראה בנפרד מווליום הטלפון, ובהנמכת המוזיקה בזמן הקראה")
                }) {
                    Toggle(vm.tr("voiceFeedback"), isOn: $vm.voiceFeedback)
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("speechVol")): \(Int(vm.speechVolume * 100))%")
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.1)
                    }
                    
                    Toggle(vm.tr("duckMusic"), isOn: $vm.duckMusicOnSpeech)
                    Toggle(vm.tr("every50"), isOn: $vm.announceEvery50)
                }
                
                // 4. תצוגה, צבעי רקע וגודל משבצות במסך מלא
                Section(header: HStack {
                    Text(vm.tr("displaySection"))
                    Spacer()
                    helpVoiceButton("כאן מחליפים בין מצב לילה ליום, בוחרים צבע רקע חופשי, ומשנים את גודל המשבצות במסך המלא")
                }) {
                    Toggle(vm.tr("darkMode"), isOn: $vm.isDarkMode)
                    Toggle(vm.tr("customBg"), isOn: $vm.useCustomBg)
                    if vm.useCustomBg {
                        ColorPicker(vm.tr("pickBg"), selection: Binding(
                            get: { Color(hex: vm.customBgHex) },
                            set: { vm.customBgHex = $0.toHex() }
                        ))
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("tileScale")): \(Int(vm.fullScreenTileScale * 100))%")
                        Slider(value: $vm.fullScreenTileScale, in: 0.75...1.35, step: 0.05)
                    }
                }
                
                // 5. חוקי משחק ושפה
                Section(header: HStack {
                    Text(vm.tr("rulesSection"))
                    Spacer()
                    helpVoiceButton("כאן מגדירים את יעד הניצחון, עיגול לכפולות של חמש, ושפת הממשק וההקראה")
                }) {
                    Stepper("\(vm.tr("targetScore")) \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("roundFive"), isOn: $vm.roundToFive)
                    Picker(vm.tr("language"), selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .onChange(of: vm.language) { _ in vm.setupRecognizer() }
                }
                
                // 6. פקודות קוליות אישיות
                Section(header: Text(vm.tr("customCmds"))) {
                    HStack {
                        TextField("מילת פקודה", text: $newCmdPhrase)
                        Stepper("+\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                        Button(action: {
                            if !newCmdPhrase.isEmpty {
                                vm.customCommands.append(CustomVoiceCommand(phrase: newCmdPhrase, actionType: "add", points: newCmdPoints))
                                newCmdPhrase = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill").foregroundColor(.blue)
                        }
                    }
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text(""\(cmd.phrase)" -> +\(cmd.points)")
                            Spacer()
                            Button(action: { vm.customCommands.removeAll { $0.id == cmd.id } }) {
                                Image(systemName: "trash").foregroundColor(.red)
                            }
                            .buttonStyle(BorderlessButtonStyle())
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
    
    func helpVoiceButton(_ text: String) -> some View {
        Button(action: { vm.speak(text) }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .foregroundColor(.blue)
                .font(.body)
        }
    }
}
