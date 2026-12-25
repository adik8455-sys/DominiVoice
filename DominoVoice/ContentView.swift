import SwiftUI
import Speech
import AVFoundation
import MediaPlayer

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
    
    var layoutDirection: LayoutDirection {
        return self == .he ? .rightToLeft : .leftToRight
    }
}

struct ScoreEntry: Identifiable, Codable {
    let id: UUID
    let teamName: String
    let points: Int
    let note: String
    
    init(teamName: String, points: Int, note: String) {
        self.id = UUID()
        self.teamName = teamName
        self.points = points
        self.note = note
    }
}

struct CustomVoiceCommand: Identifiable, Codable {
    let id: UUID
    var phrase: String
    var actionType: String // "addA", "addB", "undo", "reset", "readScore"
    var points: Int
    
    init(phrase: String, actionType: String, points: Int = 0) {
        self.id = UUID()
        self.phrase = phrase
        self.actionType = actionType
        self.points = points
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate, AVSpeechSynthesizerDelegate {
    @Published var language: AppLanguage = .he {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "domino_lang")
            if isListening {
                stopListening()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self.startListening()
                }
            }
        }
    }
    
    @Published var nameA: String = "זוג א׳" { didSet { saveData() } }
    @Published var nameB: String = "זוג ב׳" { didSet { saveData() } }
    @Published var scoreA: Int = 0 { didSet { saveData() } }
    @Published var scoreB: Int = 0 { didSet { saveData() } }
    @Published var seriesA: Int = 0 { didSet { saveData() } }
    @Published var seriesB: Int = 0 { didSet { saveData() } }
    @Published var history: [ScoreEntry] = [] { didSet { saveData() } }
    
    // הגדרות
    @Published var targetScore: Int = 180 { didSet { saveData() } }
    @Published var voiceFeedback: Bool = true { didSet { saveData() } }
    @Published var speechVolume: Float = 1.0 { didSet { saveData() } }
    @Published var roundToFive: Bool = true { didSet { saveData() } }
    @Published var requireWakeWord: Bool = false { didSet { saveData() } }
    @Published var wakeWord: String = "דומינו" { didSet { saveData() } }
    @Published var autoReadInterval: Int = 0 { didSet { saveData() } }
    @Published var isDarkMode: Bool = true { didSet { saveData() } }
    @Published var colorA: Color = .blue
    @Published var colorB: Color = .green
    @Published var customCommands: [CustomVoiceCommand] = [] { didSet { saveCustomCommands() } }
    @Published var savedPlayers: [String] = ["ראשון ושלישי", "שני ורביעי", "זוג א׳", "זוג ב׳"]
    
    // שמע וזיהוי דיבור
    @Published var isListening: Bool = false
    @Published var isAwake: Bool = false
    @Published var transcript: String = ""
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var silenceTimer: Timer?
    private var isSpeakingNow: Bool = false
    private var shouldResumeAfterSpeak: Bool = false
    private var lastHandledCommand: String = ""
    private var lastHandledTime: Date = Date.distantPast
    
    override init() {
        super.init()
        if let savedLang = UserDefaults.standard.string(forKey: "domino_lang"),
           let parsed = AppLanguage(rawValue: savedLang) {
            self.language = parsed
        }
        loadData()
        synthesizer.delegate = self
        requestPermissions()
    }
    
    func tr(_ key: String) -> String {
        switch language {
        case .he:
            switch key {
            case "title": return "🎲 דומינו קולי"
            case "series": return "🏆 מאזן הערב"
            case "resetSeries": return "אפס סדרה"
            case "readScore": return "הקרא ניקוד"
            case "scanTiles": return "סורק אבנים במצלמה"
            case "startListen": return "הפעל האזנה קולית"
            case "stopListen": return "האזנה פעילה (לחץ להשהיה)"
            case "tapMic": return "לחץ להפעלת מיקרופון..."
            case "listeningHint": return "מאזין... אמור שם ומספר (למשל: זוג א 15)"
            case "undo": return "בטל מהלך"
            case "newGame": return "משחק חדש"
            case "history": return "📜 היסטוריית ניקוד"
            case "settings": return "הגדרות"
            case "close": return "סגור"
            case "winTitle": return "🏆 ניצחון!"
            case "teamPlaceholder": return "שם קבוצה"
            default: return key
            }
        case .ru:
            switch key {
            case "title": return "🎲 Домино Голос"
            case "series": return "🏆 Счёт вечера"
            case "resetSeries": return "Сброс серии"
            case "readScore": return "Озвучить счёт"
            case "scanTiles": return "Сканер костяшек"
            case "startListen": return "Включить микрофон"
            case "stopListen": return "Слушаю (нажмите для паузы)"
            case "tapMic": return "Нажмите для голосового ввода..."
            case "listeningHint": return "Слушаю... назовите команду и очки"
            case "undo": return "Отменить ход"
            case "newGame": return "Новая игра"
            case "history": return "📜 История очков"
            case "settings": return "Настройки"
            case "close": return "Закрыть"
            case "winTitle": return "🏆 Победа!"
            case "teamPlaceholder": return "Название команды"
            default: return key
            }
        case .en:
            switch key {
            case "title": return "🎲 Domino Voice"
            case "series": return "🏆 Evening Series"
            case "resetSeries": return "Reset Series"
            case "readScore": return "Read Score"
            case "scanTiles": return "Camera Tile Scanner"
            case "startListen": return "Start Voice Listening"
            case "stopListen": return "Listening Active (Tap to Pause)"
            case "tapMic": return "Tap to start microphone..."
            case "listeningHint": return "Listening... say team and points"
            case "undo": return "Undo"
            case "newGame": return "New Game"
            case "history": return "📜 Score History"
            case "settings": return "Settings"
            case "close": return "Close"
            case "winTitle": return "🏆 Victory!"
            case "teamPlaceholder": return "Team Name"
            default: return key
            }
        }
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    private func configureAudioSession(forSpeaking: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            if forSpeaking {
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try session.setActive(true)
            } else {
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .duckOthers, .allowBluetooth])
                try session.setActive(true, options: .notifyOthersOnDeactivation)
                try session.overrideOutputAudioPort(.speaker)
            }
        } catch {
            print("AudioSession error: \(error)")
        }
    }
    
    func toggleListening() {
        if isListening {
            shouldResumeAfterSpeak = false
            stopListening()
        } else {
            startListening()
        }
    }
    
    func startListening() {
        if isSpeakingNow {
            shouldResumeAfterSpeak = true
            return
        }
        
        stopAudioEngineOnly()
        configureAudioSession(forSpeaking: false)
        
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocale))
        speechRecognizer?.delegate = self
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        if #available(iOS 13, *) {
            recognitionRequest.requiresOnDeviceRecognition = false
        }
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.transcript = self.tr("listeningHint")
            }
        } catch {
            DispatchQueue.main.async {
                self.statusDebug = "Mic error: \(error.localizedDescription)"
            }
            return
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.transcript = text
                    self.silenceTimer?.invalidate()
                    if result.isFinal {
                        self.processSpeechText(text)
                        if self.isListening && !self.isSpeakingNow {
                            self.restartRecognitionSession()
                        }
                    } else {
                        self.silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                            DispatchQueue.main.async {
                                if self.isListening && !self.isSpeakingNow && !text.isEmpty {
                                    self.processSpeechText(text)
                                    if self.isListening && !self.isSpeakingNow {
                                        self.restartRecognitionSession()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if error != nil {
                DispatchQueue.main.async {
                    if self.isListening && !self.isSpeakingNow {
                        self.restartRecognitionSession()
                    }
                }
            }
        }
    }
    
    private func stopAudioEngineOnly() {
        silenceTimer?.invalidate()
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }
    
    func stopListening() {
        stopAudioEngineOnly()
        isListening = false
        isAwake = false
        transcript = tr("tapMic")
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {}
    }
    
    private func restartRecognitionSession() {
        guard isListening && !isSpeakingNow else { return }
        stopAudioEngineOnly()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if self.isListening && !self.isSpeakingNow {
                self.startListening()
            }
        }
    }
    
    func processSpeechText(_ rawText: String) {
        let normalized = rawText.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "׳", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !normalized.isEmpty else { return }
        
        // מניעת כפילות באותה שנייה
        if normalized == lastHandledCommand && Date().timeIntervalSince(lastHandledTime) < 2.2 {
            return
        }
        
        var text = normalized
        let wake = wakeWord.lowercased().trimmingCharacters(in: .whitespaces)
        if requireWakeWord && !wake.isEmpty {
            if text.contains(wake) || text.contains("דומינה") || text.contains("домино") || text.contains("domino") {
                isAwake = true
                text = text.replacingOccurrences(of: wake, with: "")
                           .replacingOccurrences(of: "דומינה", with: "")
                           .replacingOccurrences(of: "домино", with: "")
                           .replacingOccurrences(of: "domino", with: "")
                           .trimmingCharacters(in: .whitespaces)
            } else if !isAwake {
                statusDebug = "ממתין למילת התעוררות: \(wakeWord)"
                return
            }
        }
        
        // 1. בדיקת פקודות מותאמות אישית שהמשתמש הוסיף בהגדרות
        for cmd in customCommands {
            let phrase = cmd.phrase.lowercased().trimmingCharacters(in: .whitespaces)
            if !phrase.isEmpty && text.contains(phrase) {
                lastHandledCommand = normalized
                lastHandledTime = Date()
                isAwake = false
                switch cmd.actionType {
                case "addA": addScore(team: "A", rawPoints: cmd.points, note: "(\(cmd.phrase))")
                case "addB": addScore(team: "B", rawPoints: cmd.points, note: "(\(cmd.phrase))")
                case "undo": undoLast()
                case "reset": resetCurrentGame()
                case "readScore": readCurrentScore()
                default: break
                }
                return
            }
        }
        
        // 2. פקודות מובנות (הקראת ניקוד / ביטול / איפוס)
        if text.contains("מה הניקוד") || text.contains("כמה כמה") || text.contains("תוצאה") ||
           text.contains("какой счёт") || text.contains("счет") || text.contains("what is the score") || text.contains("score") {
            lastHandledCommand = normalized
            lastHandledTime = Date()
            isAwake = false
            readCurrentScore()
            return
        }
        
        if text.contains("בטל") || text.contains("מחק מהלך") || text.contains("отмена") || text.contains("undo") {
            lastHandledCommand = normalized
            lastHandledTime = Date()
            isAwake = false
            undoLast()
            return
        }
        
        if text.contains("משחק חדש") || text.contains("новая игра") || text.contains("new game") {
            lastHandledCommand = normalized
            lastHandledTime = Date()
            isAwake = false
            resetCurrentGame()
            return
        }
        
        // 3. חילוץ קבוצה ונקודות
        let (team, points) = extractTeamAndPoints(from: text)
        if points > 0, let validTeam = team {
            lastHandledCommand = normalized
            lastHandledTime = Date()
            isAwake = false
            statusDebug = "זוהה: \(validTeam == "A" ? nameA : nameB) +\(points)"
            addScore(team: validTeam, rawPoints: points, note: "(קולי)")
        } else if points > 0 {
            statusDebug = "זוהו \(points) נק׳ — ציין שם קבוצה"
        }
    }
    
    private func extractTeamAndPoints(from rawText: String) -> (String?, Int) {
        var text = rawText
        
        // תיקון מספרים מחוברים שנוצרים בתמלול (כגון "זוג א 10" -> "1010" או "110")
        let combinedMap: [(String, String, Int)] = [
            ("1005", "A", 5), ("105", "A", 5),
            ("1010", "A", 10), ("110", "A", 10),
            ("1015", "A", 15), ("115", "A", 15),
            ("1020", "A", 20), ("120", "A", 20),
            ("1025", "A", 25), ("125", "A", 25),
            ("1030", "A", 30), ("130", "A", 30),
            ("1035", "A", 35), ("135", "A", 35),
            ("1040", "A", 40), ("140", "A", 40),
            ("2005", "B", 5), ("205", "B", 5),
            ("2010", "B", 10), ("210", "B", 10),
            ("2015", "B", 15), ("215", "B", 15),
            ("2020", "B", 20), ("220", "B", 20),
            ("2025", "B", 25), ("225", "B", 25),
            ("2030", "B", 30), ("230", "B", 30),
            ("2035", "B", 35), ("235", "B", 35),
            ("2040", "B", 40), ("240", "B", 40)
        ]
        
        if text.contains("זוג") || text.contains("קבוצה") {
            for (pat, tm, pts) in combinedMap {
                if text.contains(pat) {
                    return (tm, pts)
                }
            }
        }
        
        var team: String? = nil
        let nA = nameA.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        let nB = nameB.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        let wordsA = nA.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
        let wordsB = nB.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
        
        // תמיכה בעברית, רוסית ואנגלית + אותיות יחס (לזוג, וזוג)
        let triggersA = ["זוג א", "זוג אלף", "זוג 1", "זוג אחד", "קבוצה א", "קבוצה 1", "ראשון",
                         "команда а", "команда 1", "первая", "первые",
                         "team a", "team 1", "team one", "first"]
        let triggersB = ["זוג ב", "זוג בית", "זוג 2", "זוג שתיים", "קבוצה ב", "קבוצה 2", "שני", "שלישי",
                         "команда б", "команда 2", "вторая", "вторые",
                         "team b", "team 2", "team two", "second"]
        
        if triggersA.contains(where: { text.contains($0) }) ||
           (!nA.isEmpty && text.contains(nA)) ||
           wordsA.contains(where: { text.contains($0) }) {
            team = "A"
        } else if triggersB.contains(where: { text.contains($0) }) ||
                  (!nB.isEmpty && text.contains(nB)) ||
                  wordsB.contains(where: { text.contains($0) }) {
            team = "B"
        }
        
        // הסרת מזהה הקבוצה לפני חילוץ הספרות
        for rem in ["זוג 1", "קבוצה 1", "זוג 2", "קבוצה 2", "команда 1", "команда 2", "team 1", "team 2"] {
            text = text.replacingOccurrences(of: rem, with: "")
        }
        
        // חילוץ ספרות
        let numbers = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let val = numbers.filter({ $0 >= 3 && $0 <= 180 }).last {
            return (team, val)
        }
        
        // חילוץ מספרים במילים (עברית, רוסית, אנגלית)
        let wordNumbers: [(String, Int)] = [
            ("חמש עשרה", 15), ("חמישה עשר", 15), ("עשרים וחמש", 25), ("שלושים וחמש", 35), ("ארבעים וחמש", 45),
            ("חמש", 5), ("חמישה", 5), ("עשר", 10), ("עשרה", 10), ("עשרים", 20),
            ("שלושים", 30), ("ארבעים", 40), ("חמישים", 50), ("שישים", 60), ("שבעים", 70), ("שמונים", 80), ("תשעים", 90), ("מאה", 100),
            ("пятнадцать", 15), ("двадцать пять", 25), ("тридцать пять", 35), ("сорок пять", 45),
            ("пять", 5), ("десять", 10), ("двадцать", 20), ("тридцать", 30), ("сорок", 40), ("пятьдесят", 50),
            ("fifteen", 15), ("twenty five", 25), ("thirty five", 35), ("forty five", 45),
            ("five", 5), ("ten", 10), ("twenty", 20), ("thirty", 30), ("forty", 40), ("fifty", 50)
        ]
        for (w, v) in wordNumbers {
            if text.contains(w) {
                return (team, v)
            }
        }
        
        return (team, 0)
    }
    
    func addScore(team: String, rawPoints: Int, note: String = "") {
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let tName = (team == "A") ? nameA : nameB
        if team == "A" { scoreA += finalPts } else { scoreB += finalPts }
        
        history.insert(ScoreEntry(teamName: tName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        if scoreA >= targetScore || scoreB >= targetScore {
            winnerName = (scoreA >= targetScore) ? nameA : nameB
            if scoreA >= targetScore { seriesA += 1 } else { seriesB += 1 }
            speakWin(winner: winnerName)
            showWinAlert = true
            return
        }
        
        // בדיקת נקודת ניצחון (מרחק 20 ומטה מהיעד)
        let currentTeamScore = (team == "A") ? scoreA : scoreB
        if targetScore - currentTeamScore <= 20 {
            speakGamePoint(teamName: tName, score: currentTeamScore)
        } else if autoReadInterval > 0 && history.count % autoReadInterval == 0 {
            readCurrentScore()
        } else {
            speakAdded(points: finalPts, teamName: tName)
        }
    }
    
    func readCurrentScore() {
        let msg: String
        switch language {
        case .he: msg = "מצב הניקוד: \(nameA) \(scoreA), \(nameB) \(scoreB)"
        case .ru: msg = "Текущий счёт: \(nameA) \(scoreA), \(nameB) \(scoreB)"
        case .en: msg = "Current score: \(nameA) \(scoreA), \(nameB) \(scoreB)"
        }
        speak(msg)
    }
    
    private func speakAdded(points: Int, teamName: String) {
        let msg: String
        switch language {
        case .he: msg = "נוספו \(points) נקודות ל\(teamName)"
        case .ru: msg = "Добавлено \(points) очков команде \(teamName)"
        case .en: msg = "Added \(points) points to \(teamName)"
        }
        speak(msg)
    }
    
    private func speakGamePoint(teamName: String, score: Int) {
        let msg: String
        switch language {
        case .he: msg = "\(teamName) בנקודת ניצחון עם \(score) נקודות"
        case .ru: msg = "\(teamName) на матч-боле, \(score) очков"
        case .en: msg = "\(teamName) at game point with \(score) points"
        }
        speak(msg)
    }
    
    private func speakWin(winner: String) {
        let msg: String
        switch language {
        case .he: msg = "ניצחון ל\(winner)!"
        case .ru: msg = "Победа команды \(winner)!"
        case .en: msg = "Victory for \(winner)!"
        }
        speak(msg)
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if last.teamName == nameA { scoreA = max(0, scoreA - last.points) }
        else { scoreB = max(0, scoreB - last.points) }
        
        let msg: String
        switch language {
        case .he: msg = "בוטל מהלך אחרון"
        case .ru: msg = "Последний ход отменён"
        case .en: msg = "Last move undone"
        }
        speak(msg)
    }
    
    func resetCurrentGame() {
        scoreA = 0
        scoreB = 0
        history.removeAll()
    }
    
    // השהיית מיקרופון בזמן דיבור כדי למנוע לולאה עצמית והגברת עוצמה מלאה
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        
        if isListening {
            shouldResumeAfterSpeak = true
            stopAudioEngineOnly()
        }
        
        isSpeakingNow = true
        configureAudioSession(forSpeaking: true)
        
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechLocale)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        synthesizer.speak(utterance)
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
            if self.shouldResumeAfterSpeak {
                self.shouldResumeAfterSpeak = false
                self.startListening()
            } else if !self.isListening {
                do {
                    try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                } catch {}
            }
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
        }
    }
    
    // שמירה וטעינה
    private func saveData() {
        let d = UserDefaults.standard
        d.set(nameA, forKey: "dv_nameA")
        d.set(nameB, forKey: "dv_nameB")
        d.set(scoreA, forKey: "dv_scoreA")
        d.set(scoreB, forKey: "dv_scoreB")
        d.set(seriesA, forKey: "dv_seriesA")
        d.set(seriesB, forKey: "dv_seriesB")
        d.set(targetScore, forKey: "dv_target")
        d.set(voiceFeedback, forKey: "dv_voice")
        d.set(speechVolume, forKey: "dv_vol")
        d.set(roundToFive, forKey: "dv_round5")
        d.set(requireWakeWord, forKey: "dv_reqWake")
        d.set(wakeWord, forKey: "dv_wakeWord")
        d.set(autoReadInterval, forKey: "dv_autoRead")
        d.set(isDarkMode, forKey: "dv_dark")
        if let encoded = try? JSONEncoder().encode(history) {
            d.set(encoded, forKey: "dv_history")
        }
    }
    
    private func saveCustomCommands() {
        if let encoded = try? JSONEncoder().encode(customCommands) {
            UserDefaults.standard.set(encoded, forKey: "dv_customCmds")
        }
    }
    
    private func loadData() {
        let d = UserDefaults.standard
        if let v = d.string(forKey: "dv_nameA") { nameA = v }
        if let v = d.string(forKey: "dv_nameB") { nameB = v }
        scoreA = d.integer(forKey: "dv_scoreA")
        scoreB = d.integer(forKey: "dv_scoreB")
        seriesA = d.integer(forKey: "dv_seriesA")
        seriesB = d.integer(forKey: "dv_seriesB")
        if d.object(forKey: "dv_target") != nil { targetScore = d.integer(forKey: "dv_target") }
        if d.object(forKey: "dv_voice") != nil { voiceFeedback = d.bool(forKey: "dv_voice") }
        if d.object(forKey: "dv_vol") != nil { speechVolume = d.float(forKey: "dv_vol") }
        if d.object(forKey: "dv_round5") != nil { roundToFive = d.bool(forKey: "dv_round5") }
        if d.object(forKey: "dv_reqWake") != nil { requireWakeWord = d.bool(forKey: "dv_reqWake") }
        if let w = d.string(forKey: "dv_wakeWord") { wakeWord = w }
        autoReadInterval = d.integer(forKey: "dv_autoRead")
        if d.object(forKey: "dv_dark") != nil { isDarkMode = d.bool(forKey: "dv_dark") }
        if let data = d.data(forKey: "dv_history"),
           let decoded = try? JSONDecoder().decode([ScoreEntry].self, from: data) {
            history = decoded
        }
        if let cData = d.data(forKey: "dv_customCmds"),
           let decodedCmds = try? JSONDecoder().decode([CustomVoiceCommand].self, from: cData) {
            customCommands = decodedCmds
        }
    }
}

// --- סורק מצלמה חי אוניברסלי (מזהה נקודות צבעוניות ושחורות/לבנות) ---
class LiveDominoScannerModel: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var detectedPips: Int = 0
    @Published var isTorchOn: Bool = false
    
    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "domino.camera.scanner")
    private var frameCounter = 0
    private var historyBuffer: [Int] = []
    
    override init() {
        super.init()
        setupCamera()
    }
    
    func setupCamera() {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else {
            session.commitConfiguration()
            return
        }
        
        if session.canAddInput(input) { session.addInput(input) }
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        videoOutput.alwaysDiscardsLateVideoFrames = true
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        
        session.commitConfiguration()
    }
    
    func start() {
        queue.async {
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }
    
    func stop() {
        queue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }
    
    func toggleTorch() {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            isTorchOn.toggle()
            device.torchMode = isTorchOn ? .on : .off
            device.unlockForConfiguration()
        } catch {}
    }
    
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frameCounter += 1
        guard frameCounter % 5 == 0,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        
        let count = countDominoPips(in: pixelBuffer)
        DispatchQueue.main.async {
            self.historyBuffer.append(count)
            if self.historyBuffer.count > 5 { self.historyBuffer.removeFirst() }
            let sorted = self.historyBuffer.sorted()
            self.detectedPips = sorted[sorted.count / 2]
        }
    }
    
    // אלגוריתם זיהוי נקודות על אבנים לבנות (נקודות צבעוניות/שחורות) ועל אבנים שחורות (נקודות לבנות/צבעוניות)
    private func countDominoPips(in pixelBuffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return 0 }
        let buffer = baseAddress.assumingMemoryBound(to: UInt8.self)
        
        // סריקה בתוך אזור המסגרת המרכזית (60% מרכזיים של המסך)
        let startX = width / 5
        let endX = width * 4 / 5
        let startY = height / 5
        let endY = height * 4 / 5
        let step = 2
        
        let gridW = (endX - startX) / step
        let gridH = (endY - startY) / step
        guard gridW > 10 && gridH > 10 else { return 0 }
        
        var tileMask = [UInt8](repeating: 0, count: gridW * gridH) // 1 = אבן לבנה, 2 = אבן שחורה
        var pipMask = [Bool](repeating: false, count: gridW * gridH)
        
        // שלב 1: זיהוי משטחי האבנים וזיהוי פיקסלים של נקודות (צבעוניות, כהות או בהירות)
        for gy in 0..<gridH {
            let py = startY + gy * step
            let rowPtr = buffer + py * bytesPerRow
            for gx in 0..<gridW {
                let px = startX + gx * step
                let offset = px * 4
                let b = Int(rowPtr[offset])
                let g = Int(rowPtr[offset + 1])
                let r = Int(rowPtr[offset + 2])
                
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let sat = maxC - minC
                let lum = (r + g + b) / 3
                let idx = gy * gridW + gx
                
                if lum > 185 && sat < 45 {
                    tileMask[idx] = 1 // משטח אבן לבנה
                } else if lum < 55 && sat < 35 {
                    tileMask[idx] = 2 // משטח אבן שחורה
                }
                
                // נקודה צבעונית (כמו בתמונה: צהוב, כתום, כחול, ירוק, אדום)
                if sat > 55 && maxC > 75 {
                    pipMask[idx] = true
                }
            }
        }
        
        // שלב 2: הוספת נקודות שחורות בתוך אבן לבנה ונקודות לבנות בתוך אבן שחורה
        let whiteTiles = tileMask.filter { $0 == 1 }.count
        let blackTiles = tileMask.filter { $0 == 2 }.count
        let isWhiteDominoSet = whiteTiles >= blackTiles
        
        for gy in 2..<(gridH - 2) {
            let py = startY + gy * step
            let rowPtr = buffer + py * bytesPerRow
            for gx in 2..<(gridW - 2) {
                let idx = gy * gridW + gx
                if pipMask[idx] { continue }
                
                let px = startX + gx * step
                let offset = px * 4
                let b = Int(rowPtr[offset])
                let g = Int(rowPtr[offset + 1])
                let r = Int(rowPtr[offset + 2])
                let lum = (r + g + b) / 3
                
                // בדיקה שהפיקסל מוקף באבן ולא ברקע השולחן
                var neighborTileCount = 0
                for dy in [-2, 2] {
                    for dx in [-2, 2] {
                        let nVal = tileMask[(gy + dy) * gridW + (gx + dx)]
                        if (isWhiteDominoSet && nVal == 1) || (!isWhiteDominoSet && nVal == 2) {
                            neighborTileCount += 1
                        }
                    }
                }
                
                if neighborTileCount >= 2 {
                    if isWhiteDominoSet && lum < 85 {
                        pipMask[idx] = true
                    } else if !isWhiteDominoSet && lum > 185 {
                        pipMask[idx] = true
                    }
                }
            }
        }
        
        // שלב 3: ספירת רכיבים קשירים (עיגולים) וסינון הקו הארוך שבאמצע האבן
        var visited = [Bool](repeating: false, count: gridW * gridH)
        var pipCount = 0
        
        for gy in 0..<gridH {
            for gx in 0..<gridW {
                let startIdx = gy * gridW + gx
                if pipMask[startIdx] && !visited[startIdx] {
                    var queuePts = [(gx, gy)]
                    visited[startIdx] = true
                    var minX = gx, maxX = gx, minY = gy, maxY = gy
                    var area = 0
                    var head = 0
                    
                    while head < queuePts.count {
                        let (cx, cy) = queuePts[head]
                        head += 1
                        area += 1
                        if cx < minX { minX = cx }
                        if cx > maxX { maxX = cx }
                        if cy < minY { minY = cy }
                        if cy > maxY { maxY = cy }
                        
                        for dy in -1...1 {
                            for dx in -1...1 {
                                let nx = cx + dx
                                let ny = cy + dy
                                if nx >= 0 && nx < gridW && ny >= 0 && ny < gridH {
                                    let nIdx = ny * gridW + nx
                                    if pipMask[nIdx] && !visited[nIdx] {
                                        visited[nIdx] = true
                                        queuePts.append((nx, ny))
                                    }
                                }
                            }
                        }
                    }
                    
                    let w = Double(maxX - minX + 1)
                    let h = Double(maxY - minY + 1)
                    let aspect = max(w, h) / max(1.0, min(w, h))
                    
                    // עיגול אמיתי: שטח סביר ויחס רוחב-גובה קרוב ל-1 (מסנן את הקו הארוך שבאמצע האבן)
                    if area >= 6 && area <= 350 && aspect < 2.2 {
                        pipCount += 1
                    }
                }
            }
        }
        
        return min(pipCount, 120)
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: UIScreen.main.bounds)
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.frame = view.bounds
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        if let layer = uiView.layer.sublayers?.first as? AVCaptureVideoPreviewLayer {
            layer.frame = uiView.bounds
        }
    }
}

struct LiveScannerSheet: View {
    @ObservedObject var vm: DominoViewModel
    @StateObject private var scanner = LiveDominoScannerModel()
    @Environment(\.dismiss) var dismiss
    @State private var manualAdjust: Int = 0
    @State private var laserOffset: CGFloat = -70
    
    var totalRaw: Int { max(0, scanner.detectedPips + manualAdjust) }
    var totalRounded: Int { vm.roundToFive ? Int((Double(totalRaw) / 5.0).rounded() * 5) : totalRaw }
    
    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                ZStack {
                    CameraPreviewView(session: scanner.session)
                        .frame(height: 300)
                        .cornerRadius(16)
                        .clipped()
                    
                    // מסגרת סריקה חיה + קו לייזר
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.green, lineWidth: 3)
                        .frame(width: 240, height: 180)
                    
                    Rectangle()
                        .fill(Color.red.opacity(0.8))
                        .frame(width: 230, height: 2)
                        .offset(y: laserOffset)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                                laserOffset = 70
                            }
                        }
                    
                    VStack {
                        HStack {
                            Spacer()
                            Button(action: { scanner.toggleTorch() }) {
                                Image(systemName: scanner.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                    .padding(10)
                                    .background(Color.black.opacity(0.6))
                                    .foregroundColor(.yellow)
                                    .clipShape(Circle())
                            }
                        }
                        Spacer()
                    }
                    .padding()
                }
                
                // תוצאת סריקה + תיקון עדין
                HStack(spacing: 20) {
                    Button("-1") { manualAdjust -= 1 }
                        .font(.title2.bold())
                        .frame(width: 50, height: 50)
                        .background(Color.gray.opacity(0.25))
                        .cornerRadius(12)
                    
                    VStack {
                        Text("זוהו: \(totalRaw) נק׳")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Text("\(totalRounded)")
                            .font(.system(size: 44, weight: .heavy))
                            .foregroundColor(.orange)
                    }
                    
                    Button("+1") { manualAdjust += 1 }
                        .font(.title2.bold())
                        .frame(width: 50, height: 50)
                        .background(Color.gray.opacity(0.25))
                        .cornerRadius(12)
                }
                
                HStack(spacing: 12) {
                    Button(action: {
                        if totalRounded > 0 {
                            vm.addScore(team: "A", rawPoints: totalRounded, note: "(סורק)")
                            dismiss()
                        }
                    }) {
                        Text("+ \(vm.nameA) (\(totalRounded))")
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(vm.colorA)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }
                    
                    Button(action: {
                        if totalRounded > 0 {
                            vm.addScore(team: "B", rawPoints: totalRounded, note: "(סורק)")
                            dismiss()
                        }
                    }) {
                        Text("+ \(vm.nameB) (\(totalRounded))")
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(vm.colorB)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }
                }
                
                Spacer()
            }
            .padding()
            .navigationTitle(vm.tr("scanTiles"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(vm.tr("close")) { dismiss() }
            }
            .onAppear { scanner.start() }
            .onDisappear { scanner.stop() }
        }
    }
}

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var showScanner = false
    @State private var newCmdPhrase = ""
    @State private var newCmdAction = "addA"
    @State private var newCmdPoints = 10
    
    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            
            NavigationView {
                ScrollView {
                    if isLandscape {
                        // תצוגת רוחב (Landscape)
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 12) {
                                seriesHeader
                                HStack(spacing: 10) {
                                    teamCard(name: $vm.nameA, score: vm.scoreA, color: vm.colorA, teamKey: "A")
                                    teamCard(name: $vm.nameB, score: vm.scoreB, color: vm.colorB, teamKey: "B")
                                }
                            }
                            .frame(width: geo.size.width * 0.56)
                            
                            VStack(spacing: 12) {
                                voiceControlCard
                                actionButtonsRow
                                historyCard
                            }
                        }
                        .padding()
                    } else {
                        // תצוגת אורך רגילה (Portrait)
                        VStack(spacing: 14) {
                            seriesHeader
                            HStack(spacing: 12) {
                                teamCard(name: $vm.nameA, score: vm.scoreA, color: vm.colorA, teamKey: "A")
                                teamCard(name: $vm.nameB, score: vm.scoreB, color: vm.colorB, teamKey: "B")
                            }
                            voiceControlCard
                            actionButtonsRow
                            historyCard
                        }
                        .padding()
                    }
                }
                .navigationTitle(vm.tr("title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button(action: { vm.isDarkMode.toggle() }) {
                            Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                        }
                        Button(action: { showScanner = true }) {
                            Image(systemName: "camera.viewfinder")
                        }
                        Button(action: { showSettings = true }) {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
                .sheet(isPresented: $showSettings) { settingsSheet }
                .sheet(isPresented: $showScanner) { LiveScannerSheet(vm: vm) }
                .alert(vm.tr("winTitle"), isPresented: $vm.showWinAlert) {
                    Button(vm.tr("newGame")) { vm.resetCurrentGame() }
                } message: {
                    Text("\(vm.winnerName) -> \(vm.targetScore)")
                }
            }
            .navigationViewStyle(.stack)
        }
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .environment(\.layoutDirection, vm.language.layoutDirection)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }
    
    var seriesHeader: some View {
        HStack {
            Text("\(vm.tr("series")): \(vm.seriesA) - \(vm.seriesB)")
                .font(.headline)
            Spacer()
            Button(action: { vm.readCurrentScore() }) {
                Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                    .font(.caption.bold())
                    .padding(6)
                    .background(Color.blue.opacity(0.2))
                    .cornerRadius(8)
            }
            Button(vm.tr("resetSeries")) {
                vm.seriesA = 0; vm.seriesB = 0
            }
            .font(.caption)
            .padding(6)
            .background(Color.gray.opacity(0.2))
            .cornerRadius(8)
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
    }
    
    func teamCard(name: Binding<String>, score: Int, color: Color, teamKey: String) -> some View {
        let isGamePoint = (vm.targetScore - score) <= 20 && score < vm.targetScore
        return VStack(spacing: 8) {
            TextField(vm.tr("teamPlaceholder"), text: name)
                .multilineTextAlignment(.center)
                .font(.headline)
                .padding(6)
                .background(Color.gray.opacity(0.15))
                .cornerRadius(8)
            
            Text("\(score)")
                .font(.system(size: 46, weight: .heavy))
                .foregroundColor(color)
            
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach([5, 10, 15, 20, 30, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(team: teamKey, rawPoints: pts)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.gray.opacity(0.18))
                    .cornerRadius(8)
                }
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isGamePoint ? Color.yellow : color.opacity(0.6), lineWidth: isGamePoint ? 3 : 2)
        )
    }
    
    var voiceControlCard: some View {
        VStack(spacing: 8) {
            Button(action: { vm.toggleListening() }) {
                HStack {
                    Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                    Text(vm.isListening ? vm.tr("stopListen") : vm.tr("startListen"))
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(14)
                .background(vm.isListening ? Color.green : Color.blue)
                .foregroundColor(.white)
                .cornerRadius(14)
            }
            
            Text(vm.transcript.isEmpty ? vm.tr("tapMic") : vm.transcript)
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color.gray.opacity(0.15))
                .cornerRadius(10)
            
            if !vm.statusDebug.isEmpty {
                Text(vm.statusDebug)
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }
    
    var actionButtonsRow: some View {
        HStack(spacing: 10) {
            Button(action: { showScanner = true }) {
                Label(vm.tr("scanTiles"), systemImage: "camera.viewfinder")
                    .frame(maxWidth: .infinity)
                    .padding(12)
                    .background(Color.purple)
                    .foregroundColor(.white)
                    .fontWeight(.bold)
                    .cornerRadius(12)
            }
            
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
    }
    
    var historyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(vm.tr("history"))
                .font(.headline)
            ForEach(vm.history.prefix(15)) { item in
                HStack {
                    Text("\(item.teamName): +\(item.points)")
                    Spacer()
                    Text(item.note).foregroundColor(.secondary).font(.caption)
                }
                Divider()
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
    }
    
    var settingsSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("שפה / Язык / Language")) {
                    Picker("שפה", selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                
                Section(header: Text("ווליום ושמע (הקראה ומוזיקה)")) {
                    Toggle("הקראה קולית ברמקול", isOn: $vm.voiceFeedback)
                    VStack(alignment: .leading) {
                        Text("עוצמת הקראה: \(Int(vm.speechVolume * 100))%")
                        Slider(value: $vm.speechVolume, in: 0.2...1.0, step: 0.1)
                    }
                    VStack(alignment: .leading) {
                        Text("עוצמת מוזיקה במכשיר (YouTube):")
                        SystemVolumeSlider()
                            .frame(height: 30)
                    }
                    Button("🔊 בדוק רמקול עכשיו") {
                        vm.readCurrentScore()
                    }
                }
                
                Section(header: Text("עיצוב וצבעים")) {
                    Toggle("מצב כהה (רקע שחור)", isOn: $vm.isDarkMode)
                    ColorPicker("צבע \(vm.nameA)", selection: $vm.colorA)
                    ColorPicker("צבע \(vm.nameB)", selection: $vm.colorB)
                }
                
                Section(header: Text("זיהוי קולי ואוטומציות")) {
                    Toggle("דרוש מילת התעוררות", isOn: $vm.requireWakeWord)
                    if vm.requireWakeWord {
                        TextField("מילת התעוררות", text: $vm.wakeWord)
                    }
                    Stepper("יעד ניצחון: \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle("עיגול אוטומטי ל-5", isOn: $vm.roundToFive)
                    Stepper("הקראת ניקוד אוטומטית כל \(vm.autoReadInterval) סיבובים", value: $vm.autoReadInterval, in: 0...10)
                }
                
                Section(header: Text("הוספת פקודה קולית אישית")) {
                    TextField("משפט (למשל: דאבל)", text: $newCmdPhrase)
                    Picker("פעולה", selection: $newCmdAction) {
                        Text("הוסף ל\(vm.nameA)").tag("addA")
                        Text("הוסף ל\(vm.nameB)").tag("addB")
                        Text("הקרא ניקוד").tag("readScore")
                        Text("בטל מהלך").tag("undo")
                        Text("משחק חדש").tag("reset")
                    }
                    if newCmdAction == "addA" || newCmdAction == "addB" {
                        Stepper("נקודות: \(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                    }
                    Button("➕ הוסף פקודה") {
                        guard !newCmdPhrase.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        vm.customCommands.append(CustomVoiceCommand(phrase: newCmdPhrase, actionType: newCmdAction, points: newCmdPoints))
                        newCmdPhrase = ""
                    }
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text("\"\(cmd.phrase)\"")
                            Spacer()
                            Text(cmd.actionType.hasPrefix("add") ? "+\(cmd.points)" : cmd.actionType)
                                .foregroundColor(.secondary)
                        }
                    }
                    .onDelete { idx in
                        vm.customCommands.remove(atOffsets: idx)
                    }
                }
            }
            .navigationTitle(vm.tr("settings"))
            .toolbar {
                Button(vm.tr("close")) { showSettings = false }
            }
        }
        .environment(\.layoutDirection, vm.language.layoutDirection)
    }
}
