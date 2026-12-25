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
    var actionType: String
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
    @Published var savedTeamPresets: [String] = ["זוג א׳", "זוג ב׳", "ראשון ושלישי", "שני ורביעי"] {
        didSet { savePresets() }
    }
    @Published var scoreA: Int = 0 { didSet { saveData() } }
    @Published var scoreB: Int = 0 { didSet { saveData() } }
    @Published var seriesA: Int = 0 { didSet { saveData() } }
    @Published var seriesB: Int = 0 { didSet { saveData() } }
    @Published var history: [ScoreEntry] = [] { didSet { saveData() } }
    
    // מצב מסך מלא (התחל משחק)
    @Published var isFullScreenGame: Bool = false
    
    // הגדרות
    @Published var targetScore: Int = 180 { didSet { saveData() } }
    @Published var voiceFeedback: Bool = true { didSet { saveData() } }
    @Published var speechVolume: Float = 1.0 { didSet { saveData() } }
    @Published var duckMusicOnSpeak: Bool = true { didSet { saveData() } }
    @Published var roundToFive: Bool = true { didSet { saveData() } }
    @Published var announceEvery50: Bool = true { didSet { saveData() } }
    @Published var requireWakeWord: Bool = false { didSet { saveData() } }
    @Published var wakeWord: String = "דומינו" { didSet { saveData() } }
    @Published var isDarkMode: Bool = true { didSet { saveData() } }
    @Published var useCustomBgColor: Bool = false { didSet { saveData() } }
    @Published var customBgColor: Color = Color(red: 0.08, green: 0.12, blue: 0.22)
    @Published var colorA: Color = .blue
    @Published var colorB: Color = .green
    @Published var customCommands: [CustomVoiceCommand] = [] { didSet { saveCustomCommands() } }
    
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
            case "startGameFull": return "התחל משחק (מסך מלא)"
            case "exitFull": return "יציאה"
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
            case "choosePreset": return "בחר מהרשימה"
            case "secPresets": return "רשימת שמות קבוצות שמורה"
            case "presetPlaceholder": return "הוסף שם קבוצה/זוג..."
            case "addPresetBtn": return "➕ הוסף לרשימה"
            case "secLang": return "שפה / Язык / Language"
            case "secAudio": return "ווליום ושמע"
            case "voiceToggle": return "הקראה קולית ברמקול"
            case "duckToggle": return "הנמך מוזיקה (YouTube) בזמן הקראה"
            case "speechVol": return "עוצמת הקראה"
            case "sysVol": return "עוצמת מוזיקה במכשיר (YouTube)"
            case "testSpeaker": return "🔊 בדוק רמקול עכשיו"
            case "secColors": return "עיצוב וצבעי רקע"
            case "darkMode": return "מצב כהה (רקע שחור)"
            case "customBgToggle": return "הפעל צבע רקע מותאם אישית"
            case "pickBgColor": return "בחר צבע רקע למסך"
            case "pickColorA": return "צבע קבוצה א׳"
            case "pickColorB": return "צבע קבוצה ב׳"
            case "secRules": return "חוקי משחק ואוטומציות"
            case "announce50Toggle": return "עדכון קולי אוטומטי בכל חציית 50 נק׳"
            case "wakeToggle": return "דרוש מילת התעוררות"
            case "wakeWord": return "מילת התעוררות"
            case "targetScore": return "יעד ניצחון"
            case "round5": return "עיגול אוטומטי ל-5"
            case "secCustomCmd": return "הוספת פקודה קולית אישית"
            case "cmdPhrase": return "משפט (למשל: דאבל)"
            case "cmdAction": return "פעולה"
            case "cmdAddBtn": return "➕ הוסף פקודה"
            default: return key
            }
        case .ru:
            switch key {
            case "title": return "🎲 Домино Голос"
            case "series": return "🏆 Счёт вечера"
            case "resetSeries": return "Сброс серии"
            case "readScore": return "Счёт"
            case "startGameFull": return "Начать игру (Полный экран)"
            case "exitFull": return "Выход"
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
            case "choosePreset": return "Выбрать из списка"
            case "secPresets": return "Сохранённые названия команд"
            case "presetPlaceholder": return "Новое название команды..."
            case "addPresetBtn": return "➕ Добавить в список"
            case "secLang": return "Язык / Language / שפה"
            case "secAudio": return "Звук и громкость"
            case "voiceToggle": return "Голосовая озвучка"
            case "duckToggle": return "Приглушать музыку (YouTube) при речи"
            case "speechVol": return "Громкость речи"
            case "sysVol": return "Громкость музыки (YouTube)"
            case "testSpeaker": return "🔊 Проверить динамик"
            case "secColors": return "Дизайн и цвета фона"
            case "darkMode": return "Тёмная тема"
            case "customBgToggle": return "Свой цвет фона"
            case "pickBgColor": return "Выберите цвет фона"
            case "pickColorA": return "Цвет команды А"
            case "pickColorB": return "Цвет команды Б"
            case "secRules": return "Правила и автоматика"
            case "announce50Toggle": return "Авто-озвучка каждые 50 очков"
            case "wakeToggle": return "Слово активации"
            case "wakeWord": return "Слово активации"
            case "targetScore": return "Цель победы"
            case "round5": return "Округление до 5"
            case "secCustomCmd": return "Своя голосовая команда"
            case "cmdPhrase": return "Фраза (например: дубль)"
            case "cmdAction": return "Действие"
            case "cmdAddBtn": return "➕ Добавить команду"
            default: return key
            }
        case .en:
            switch key {
            case "title": return "🎲 Domino Voice"
            case "series": return "🏆 Evening Series"
            case "resetSeries": return "Reset Series"
            case "readScore": return "Read Score"
            case "startGameFull": return "Start Game (Full Screen)"
            case "exitFull": return "Exit"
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
            case "choosePreset": return "Choose preset"
            case "secPresets": return "Saved Team Name Presets"
            case "presetPlaceholder": return "Add team/pair name..."
            case "addPresetBtn": return "➕ Add to List"
            case "secLang": return "Language / שפה / Язык"
            case "secAudio": return "Volume & Audio"
            case "voiceToggle": return "Voice Feedback"
            case "duckToggle": return "Lower Music (YouTube) While Speaking"
            case "speechVol": return "Speech Volume"
            case "sysVol": return "Device Music Volume (YouTube)"
            case "testSpeaker": return "🔊 Test Speaker Now"
            case "secColors": return "Theme & Background Colors"
            case "darkMode": return "Dark Mode"
            case "customBgToggle": return "Use Custom Background Color"
            case "pickBgColor": return "Choose Background Color"
            case "pickColorA": return "Team A Color"
            case "pickColorB": return "Team B Color"
            case "secRules": return "Game Rules & Automation"
            case "announce50Toggle": return "Auto-announce every 50 points milestone"
            case "wakeToggle": return "Require Wake Word"
            case "wakeWord": return "Wake Word"
            case "targetScore": return "Target Score"
            case "round5": return "Auto Round to 5"
            case "secCustomCmd": return "Custom Voice Command"
            case "cmdPhrase": return "Phrase (e.g. Double)"
            case "cmdAction": return "Action"
            case "cmdAddBtn": return "➕ Add Command"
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
                let opts: AVAudioSession.CategoryOptions = duckMusicOnSpeak ? [.duckOthers] : [.mixWithOthers]
                try session.setCategory(.playback, mode: .spokenAudio, options: opts)
                try session.setActive(true)
            } else {
                let opts: AVAudioSession.CategoryOptions = duckMusicOnSpeak
                    ? [.defaultToSpeaker, .duckOthers, .allowBluetooth]
                    : [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
                try session.setCategory(.playAndRecord, mode: .default, options: opts)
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
                return
            }
        }
        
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
        let wordsA = nA.components(separatedBy: .whitespaces).filter { $0.count >= 2 && $0 != "ושלישי" && $0 != "ורביעי" }
        let wordsB = nB.components(separatedBy: .whitespaces).filter { $0.count >= 2 && $0 != "ושלישי" && $0 != "ורביעי" }
        
        let triggersA = ["זוג א", "זוג אלף", "זוג 1", "זוג אחד", "קבוצה א", "קבוצה 1", "ראשון",
                         "команда а", "команда 1", "первая", "первые",
                         "team a", "team 1", "team one", "first"]
        let triggersB = ["זוג ב", "זוג בית", "זוג 2", "זוג שתיים", "קבוצה ב", "קבוצה 2", "שני", "רביעי",
                         "команда б", "команда 2", "вторая", "вторые",
                         "team b", "team 2", "team two", "second"]
        
        if (!nA.isEmpty && text.contains(nA)) ||
           triggersA.contains(where: { text.contains($0) }) ||
           wordsA.contains(where: { text.contains($0) }) {
            team = "A"
        } else if (!nB.isEmpty && text.contains(nB)) ||
                  triggersB.contains(where: { text.contains($0) }) ||
                  wordsB.contains(where: { text.contains($0) }) {
            team = "B"
        }
        
        for rem in ["זוג 1", "קבוצה 1", "זוג 2", "קבוצה 2", "команда 1", "команда 2", "team 1", "team 2"] {
            text = text.replacingOccurrences(of: rem, with: "")
        }
        
        let numbers = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let val = numbers.filter({ $0 >= 3 && $0 <= 180 }).last {
            return (team, val)
        }
        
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
        
        let prevScore = (team == "A") ? scoreA : scoreB
        let tName = (team == "A") ? nameA : nameB
        if team == "A" { scoreA += finalPts } else { scoreB += finalPts }
        let newScore = (team == "A") ? scoreA : scoreB
        
        history.insert(ScoreEntry(teamName: tName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        if scoreA >= targetScore || scoreB >= targetScore {
            winnerName = (scoreA >= targetScore) ? nameA : nameB
            if scoreA >= targetScore { seriesA += 1 } else { seriesB += 1 }
            speakWin(winner: winnerName)
            showWinAlert = true
            return
        }
        
        let prevBracket = prevScore / 50
        let newBracket = newScore / 50
        if announceEvery50 && newBracket > prevBracket {
            let milestone = newBracket * 50
            speakMilestone50(teamName: tName, milestone: milestone)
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
    
    private func speakMilestone50(teamName: String, milestone: Int) {
        let msg: String
        switch language {
        case .he:
            msg = "עדכון! \(teamName) עברו את ה-\(milestone) נקודות. המצב כעת: \(nameA) \(scoreA), \(nameB) \(scoreB)"
        case .ru:
            msg = "Внимание! \(teamName) прошли \(milestone) очков. Счёт: \(nameA) \(scoreA), \(nameB) \(scoreB)"
        case .en:
            msg = "Milestone! \(teamName) passed \(milestone) points. Score is now \(nameA) \(scoreA), \(nameB) \(scoreB)"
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
        utterance.preUtteranceDelay = 0.15
        utterance.rate = 0.50
        utterance.volume = speechVolume
        synthesizer.speak(utterance)
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechSyntterance) {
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
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechSynthesizer) {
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
        d.set(duckMusicOnSpeak, forKey: "dv_duck")
        d.set(roundToFive, forKey: "dv_round5")
        d.set(announceEvery50, forKey: "dv_ann50")
        d.set(requireWakeWord, forKey: "dv_reqWake")
        d.set(wakeWord, forKey: "dv_wakeWord")
        d.set(isDarkMode, forKey: "dv_dark")
        d.set(useCustomBgColor, forKey: "dv_useCustomBg")
        if let encoded = try? JSONEncoder().encode(history) {
            d.set(encoded, forKey: "dv_history")
        }
    }
    
    private func savePresets() {
        UserDefaults.standard.set(savedTeamPresets, forKey: "dv_presets")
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
        if let arr = d.stringArray(forKey: "dv_presets"), !arr.isEmpty {
            savedTeamPresets = arr
        }
        scoreA = d.integer(forKey: "dv_scoreA")
        scoreB = d.integer(forKey: "dv_scoreB")
        seriesA = d.integer(forKey: "dv_seriesA")
        seriesB = d.integer(forKey: "dv_seriesB")
        if d.object(forKey: "dv_target") != nil { targetScore = d.integer(forKey: "dv_target") }
        if d.object(forKey: "dv_voice") != nil { voiceFeedback = d.bool(forKey: "dv_voice") }
        if d.object(forKey: "dv_vol") != nil { speechVolume = d.float(forKey: "dv_vol") }
        if d.object(forKey: "dv_duck") != nil { duckMusicOnSpeak = d.bool(forKey: "dv_duck") }
        if d.object(forKey: "dv_round5") != nil { roundToFive = d.bool(forKey: "dv_round5") }
        if d.object(forKey: "dv_ann50") != nil { announceEvery50 = d.bool(forKey: "dv_ann50") }
        if d.object(forKey: "dv_reqWake") != nil { requireWakeWord = d.bool(forKey: "dv_reqWake") }
        if let w = d.string(forKey: "dv_wakeWord") { wakeWord = w }
        if d.object(forKey: "dv_dark") != nil { isDarkMode = d.bool(forKey: "dv_dark") }
        if d.object(forKey: "dv_useCustomBg") != nil { useCustomBgColor = d.bool(forKey: "dv_useCustomBg") }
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

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        return MPVolumeView(frame: .zero)
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var newPresetName = ""
    @State private var newCmdPhrase = ""
    @State private var newCmdAction = "addA"
    @State private var newCmdPoints = 10
    
    let quickPointsList = [5, 10, 15, 20, 25, 30, 35, 40]
    
    var activeBackgroundColor: Color {
        if vm.useCustomBgColor {
            return vm.customBgColor
        }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    var body: some View {
        ZStack {
            activeBackgroundColor
                .ignoresSafeArea()
            
            if vm.isFullScreenGame {
                fullScreenGameView
            } else {
                mainSetupAndGameView
            }
        }
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .environment(\.layoutDirection, vm.language.layoutDirection)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .alert(vm.tr("winTitle"), isPresented: $vm.showWinAlert) {
            Button(vm.tr("newGame")) { vm.resetCurrentGame() }
        } message: {
            Text("\(vm.winnerName) -> \(vm.targetScore)")
        }
    }
    
    // --- תצוגת מסך מלא נקי עם כפתורים עליונים קטנים ---
    var fullScreenGameView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            
            VStack(spacing: 10) {
                // שורה עליונה קומפקטית עם כפתורים קטנים וטקסט קטן
                HStack(spacing: 8) {
                    Button(action: {
                        withAnimation { vm.isFullScreenGame = false }
                    }) {
                        Label(vm.tr("exitFull"), systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.gray.opacity(0.28))
                            .foregroundColor(.primary)
                            .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.toggleListening() }) {
                        Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.caption.bold())
                            .padding(7)
                            .background(vm.isListening ? Color.green : Color.gray.opacity(0.28))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                    
                    Button(action: { vm.readCurrentScore() }) {
                        Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                
                // כרטיסי קבוצות ענקיים על כל שאר המסך
                if isLandscape {
                    HStack(spacing: 16) {
                        fullScreenTeamBox(name: vm.nameA, score: vm.scoreA, color: vm.colorA, teamKey: "A")
                        fullScreenTeamBox(name: vm.nameB, score: vm.scoreB, color: vm.colorB, teamKey: "B")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                } else {
                    VStack(spacing: 16) {
                        fullScreenTeamBox(name: vm.nameA, score: vm.scoreA, color: vm.colorA, teamKey: "A")
                        fullScreenTeamBox(name: vm.nameB, score: vm.scoreB, color: vm.colorB, teamKey: "B")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
        }
    }
    
    func fullScreenTeamBox(name: String, score: Int, color: Color, teamKey: String) -> some View {
        VStack(spacing: 8) {
            Text(name)
                .font(.system(size: 32, weight: .bold))
                .foregroundColor(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            
            Spacer()
            
            Text("\(score)")
                .font(.system(size: 98, weight: .black, design: .rounded))
                .foregroundColor(color)
                .minimumScaleFactor(0.5)
            
            Spacer()
            
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(quickPointsList, id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(team: teamKey, rawPoints: pts)
                    }
                    .font(.headline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(color.opacity(0.22))
                    .foregroundColor(.primary)
                    .cornerRadius(10)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
        .cornerRadius(22)
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(color, lineWidth: 3)
        )
    }
    
    // --- תצוגה ראשית רגילה ---
    var mainSetupAndGameView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            
            NavigationView {
                ZStack {
                    activeBackgroundColor.ignoresSafeArea()
                    
                    ScrollView {
                        if isLandscape {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(spacing: 12) {
                                    startFullScreenButton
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
                            VStack(spacing: 14) {
                                startFullScreenButton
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
                }
                .navigationTitle(vm.tr("title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button(action: {
                            vm.useCustomBgColor = false
                            vm.isDarkMode.toggle()
                        }) {
                            Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                        }
                        Button(action: { showSettings = true }) {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
                .sheet(isPresented: $showSettings) { settingsSheet }
            }
            .navigationViewStyle(.stack)
        }
    }
    
    var startFullScreenButton: some View {
        Button(action: {
            withAnimation { vm.isFullScreenGame = true }
        }) {
            HStack {
                Image(systemName: "play.fill")
                Text(vm.tr("startGameFull"))
                    .font(.headline.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(LinearGradient(colors: [.green, .teal], startPoint: .leading, endPoint: .trailing))
            .foregroundColor(.white)
            .cornerRadius(14)
            .shadow(radius: 3)
        }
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
                    .background(Color.blue.opacity(0.25))
                    .cornerRadius(8)
            }
            Button(vm.tr("resetSeries")) {
                vm.seriesA = 0; vm.seriesB = 0
            }
            .font(.caption)
            .padding(6)
            .background(Color.gray.opacity(0.25))
            .cornerRadius(8)
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
        .cornerRadius(14)
    }
    
    func teamCard(name: Binding<String>, score: Int, color: Color, teamKey: String) -> some View {
        let isGamePoint = (vm.targetScore - score) <= 20 && score < vm.targetScore
        return VStack(spacing: 8) {
            // שורת שם קבוצה + כפתור בחירה מהירה מרשימת השמות השמורים
            HStack(spacing: 4) {
                TextField(vm.tr("teamPlaceholder"), text: name)
                    .multilineTextAlignment(.center)
                    .font(.headline)
                    .padding(6)
                    .background(Color.gray.opacity(0.18))
                    .cornerRadius(8)
                
                Menu {
                    ForEach(vm.savedTeamPresets, id: \.self) { preset in
                        Button(preset) {
                            name.wrappedValue = preset
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle.fill")
                        .font(.title3)
                        .foregroundColor(color)
                        .padding(4)
                }
            }
            
            Text("\(score)")
                .font(.system(size: 46, weight: .heavy))
                .foregroundColor(color)
            
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(quickPointsList, id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(team: teamKey, rawPoints: pts)
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.gray.opacity(0.2))
                    .cornerRadius(8)
                }
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isGamePoint ? Color.yellow : color.opacity(0.7), lineWidth: isGamePoint ? 3 : 2)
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
                .background(Color.gray.opacity(0.18))
                .cornerRadius(10)
            
            if !vm.statusDebug.isEmpty {
                Text(vm.statusDebug)
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
        .cornerRadius(16)
    }
    
    var actionButtonsRow: some View {
        HStack(spacing: 12) {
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
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
        .cornerRadius(14)
    }
    
    var settingsSheet: some View {
        NavigationView {
            Form {
                Section(header: Text(vm.tr("secLang"))) {
                    Picker(vm.tr("secLang"), selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                
                // ניהול רשימת שמות קבוצות קבועה לבחירה מהירה
                Section(header: Text(vm.tr("secPresets"))) {
                    HStack {
                        TextField(vm.tr("presetPlaceholder"), text: $newPresetName)
                        Button(vm.tr("addPresetBtn")) {
                            let clean = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty, !vm.savedTeamPresets.contains(clean) else { return }
                            vm.savedTeamPresets.append(clean)
                            newPresetName = ""
                        }
                        .font(.caption.bold())
                    }
                    ForEach(vm.savedTeamPresets, id: \.self) { preset in
                        Text(preset)
                    }
                    .onDelete { idx in
                        vm.savedTeamPresets.remove(atOffsets: idx)
                    }
                }
                
                Section(header: Text(vm.tr("secColors"))) {
                    Toggle(vm.tr("darkMode"), isOn: $vm.isDarkMode)
                    Toggle(vm.tr("customBgToggle"), isOn: $vm.useCustomBgColor)
                    if vm.useCustomBgColor {
                        ColorPicker(vm.tr("pickBgColor"), selection: $vm.customBgColor)
                    }
                    ColorPicker(vm.tr("pickColorA"), selection: $vm.colorA)
                    ColorPicker(vm.tr("pickColorB"), selection: $vm.colorB)
                }
                
                Section(header: Text(vm.tr("secAudio"))) {
                    Toggle(vm.tr("voiceToggle"), isOn: $vm.voiceFeedback)
                    Toggle(vm.tr("duckToggle"), isOn: $vm.duckMusicOnSpeak)
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("speechVol")): \(Int(vm.speechVolume * 100))%")
                        Slider(value: $vm.speechVolume, in: 0.2...1.0, step: 0.1)
                    }
                    VStack(alignment: .leading) {
                        Text(vm.tr("sysVol"))
                        SystemVolumeSlider()
                            .frame(height: 30)
                    }
                    Button(vm.tr("testSpeaker")) {
                        vm.readCurrentScore()
                    }
                }
                
                Section(header: Text(vm.tr("secRules"))) {
                    Toggle(vm.tr("announce50Toggle"), isOn: $vm.announceEvery50)
                    Toggle(vm.tr("wakeToggle"), isOn: $vm.requireWakeWord)
                    if vm.requireWakeWord {
                        TextField(vm.tr("wakeWord"), text: $vm.wakeWord)
                    }
                    Stepper("\(vm.tr("targetScore")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("round5"), isOn: $vm.roundToFive)
                }
                
                Section(header: Text(vm.tr("secCustomCmd"))) {
                    TextField(vm.tr("cmdPhrase"), text: $newCmdPhrase)
                    Picker(vm.tr("cmdAction"), selection: $newCmdAction) {
                        Text("+ \(vm.nameA)").tag("addA")
                        Text("+ \(vm.nameB)").tag("addB")
                        Text(vm.tr("readScore")).tag("readScore")
                        Text(vm.tr("undo")).tag("undo")
                        Text(vm.tr("newGame")).tag("reset")
                    }
                    if newCmdAction == "addA" || newCmdAction == "addB" {
                        Stepper("+\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                    }
                    Button(vm.tr("cmdAddBtn")) {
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
