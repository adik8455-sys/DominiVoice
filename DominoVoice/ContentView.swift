import SwiftUI
import Speech
import AVFoundation
import UIKit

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

struct PlayerItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var score: Int = 0
    var wins: Int = 0
    var seriesPoints: Int = 0
    var colorHex: String
    var cardBgHex: String
}

struct ScoreAction: Identifiable, Codable {
    var id = UUID()
    var playerIndex: Int
    var pointsAdded: Int
    var playerName: String
}

struct CustomVoiceCommand: Identifiable, Codable, Equatable {
    var id = UUID()
    var phrase: String
    var actionType: String // "addPoints", "newGame", "readScore", "nextTurn"
    var points: Int = 10
    var playerIndex: Int = 0
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (255, 0, 122, 255)
        }
        self.init(.sRGB, red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255, opacity: Double(a)/255)
    }

    func toHex() -> String {
        let uic = UIColor(self)
        guard let components = uic.cgColor.components, components.count >= 3 else { return "007AFF" }
        let r = Float(components[0])
        let g = Float(components[1])
        let b = Float(components[2])
        return String(format: "%02lX%02lX%02lX", lroundf(r * 255), lroundf(g * 255), lroundf(b * 255))
    }
}

class DominoManager: NSObject, ObservableObject {
    @Published var language: AppLanguage = .he
    @Published var playerCount: Int = 2
    @Published var targetScore: Int = 100
    @Published var players: [PlayerItem] = [
        PlayerItem(name: "זוג א", score: 0, wins: 0, seriesPoints: 0, colorHex: "007AFF", cardBgHex: "1C1C1E"),
        PlayerItem(name: "זוג ב", score: 0, wins: 0, seriesPoints: 0, colorHex: "FF3B30", cardBgHex: "1C1C1E"),
        PlayerItem(name: "שחקן 3", score: 0, wins: 0, seriesPoints: 0, colorHex: "34C759", cardBgHex: "1C1C1E"),
        PlayerItem(name: "שחקן 4", score: 0, wins: 0, seriesPoints: 0, colorHex: "FF9500", cardBgHex: "1C1C1E")
    ]
    @Published var savedNames: [String] = ["זוג א", "זוג ב", "אדי", "ניצן", "דני", "יוסי"]
    @Published var history: [ScoreAction] = []
    @Published var customCommands: [CustomVoiceCommand] = []

    // Appearance
    @Published var isDarkMode: Bool = true
    @Published var useCustomBg: Bool = false
    @Published var customBgHex: String = "0B132B"
    @Published var useCustomCardBg: Bool = false
    @Published var scoreFontScale: Double = 1.0
    @Published var scoreTextHex: String = "FFFFFF"
    @Published var useCustomScoreColor: Bool = false
    @Published var cardScale: Double = 1.0

    // Audio & Voice
    @Published var speechVolume: Float = 1.0
    @Published var speechRate: Float = 0.50
    @Published var duckMusicOnSpeech: Bool = true
    @Published var announceEvery50: Bool = true
    @Published var isListening: Bool = false
    @Published var recognizedText: String = ""
    @Published var statusMessage: String = ""

    // Turn & Game State
    @Published var currentStarterIndex: Int? = nil
    @Published var clockwiseOrder: Bool = true
    @Published var isFullScreen: Bool = false
    @Published var keepScreenAwake: Bool = true
    @Published var winnerName: String? = nil
    @Published var showWinnerBanner: Bool = false

    private let synthesizer = AVSpeechSynthesizer()
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var isSpeakingNow: Bool = false

    override init() {
        super.init()
        synthesizer.delegate = self
        loadData()
        updateIdleTimer()
    }

    func tr(_ key: String) -> String {
        let dict: [String: [AppLanguage: String]] = [
            "appTitle": [.he: "DominoVoice", .ru: "DominoVoice", .en: "DominoVoice"],
            "startGame": [.he: "התחל משחק (מסך מלא)", .ru: "Начать игру (весь экран)", .en: "Start Game (Full Screen)"],
            "exitFull": [.he: "יציאה", .ru: "Выход", .en: "Exit"],
            "readScore": [.he: "הקרא ניקוד", .ru: "Озвучить счёт", .en: "Read Score"],
            "readSeries": [.he: "מאזן סדרה", .ru: "Счёт серии", .en: "Series Balance"],
            "seriesTotal": [.he: "סך נקודות בסדרה", .ru: "Всего очков в серии", .en: "Total Series Points"],
            "newRound": [.he: "סבב חדש", .ru: "Новый раунд", .en: "New Round"],
            "newGame": [.he: "משחקון חדש", .ru: "Новая партия", .en: "New Game"],
            "undo": [.he: "בטל", .ru: "Отмена", .en: "Undo"],
            "settings": [.he: "הגדרות", .ru: "Настройки", .en: "Settings"],
            "listenOn": [.he: "האזנה קולית פעילה", .ru: "Голос включён", .en: "Voice Active"],
            "listenOff": [.he: "הפעל האזנה קולית", .ru: "Включить голос", .en: "Start Voice"],
            "playerCount": [.he: "כמות משתתפים", .ru: "Количество игроков", .en: "Player Count"],
            "targetScore": [.he: "ניקוד לניצחון", .ru: "Очков для победы", .en: "Target Score"],
            "seatingOrder": [.he: "סדר ישיבה ושרביט התחלה", .ru: "Порядок и первый ход", .en: "Seating & Starting Turn"],
            "flipDirection": [.he: "הפוך כיוון סבב", .ru: "Сменить направление", .en: "Flip Turn Direction"],
            "savedNames": [.he: "רשימת שמות שמורה", .ru: "Сохранённые имена", .en: "Saved Names"],
            "addName": [.he: "הוסף שם חדש...", .ru: "Добавить имя...", .en: "Add new name..."],
            "appearance": [.he: "עיצוב, צבעים וגודל ניקוד", .ru: "Дизайн, цвета и размер", .en: "Appearance & Score Size"],
            "scoreSize": [.he: "גודל ספרות הניקוד", .ru: "Размер цифр счёта", .en: "Score Digits Size"],
            "scoreColor": [.he: "צבע ספרות מותאם", .ru: "Цвет цифр счёта", .en: "Custom Score Color"],
            "customBg": [.he: "צבע רקע מותאם למסך", .ru: "Свой цвет фона", .en: "Custom Screen Background"],
            "customCardBg": [.he: "צבע רקע למשבצות", .ru: "Цвет фона карточек", .en: "Custom Card Background"],
            "audioSettings": [.he: "ווליום והקראה קולית", .ru: "Звук и озвучка", .en: "Audio & Speech"],
            "speechVol": [.he: "עוצמת הקראה (נפרד מטלפון)", .ru: "Громкость речи", .en: "Speech Volume"],
            "duckMusic": [.he: "הנמכת מוזיקה בזמן הקראה", .ru: "Приглушать музыку при речи", .en: "Duck Music During Speech"],
            "every50": [.he: "עדכון אוטומטי כל 50 נק׳", .ru: "Озвучка каждые 50 очков", .en: "Announce Every 50 Pts"],
            "keepAwake": [.he: "מנע כיבוי מסך אוטומטי", .ru: "Не выключать экран", .en: "Keep Screen Awake"],
            "resetSeries": [.he: "איפוס סדרה מלא", .ru: "Сбросить серию", .en: "Reset Full Series"],
            "resetConfirm": [.he: "לאפס את מאזן הניצחונות וסך הנקודות?", .ru: "Сбросить счёт серии и все очки?", .en: "Reset series wins and total points?"],
            "cancel": [.he: "ביטול", .ru: "Отмена", .en: "Cancel"],
            "confirm": [.he: "אישור", .ru: "Подтвердить", .en: "Confirm"],
            "customCmds": [.he: "פקודות קוליות אישיות", .ru: "Свои голосовые команды", .en: "Custom Voice Commands"],
            "tie": [.he: "תיקו!", .ru: "Ничья!", .en: "It's a tie!"],
            "wins": [.he: "ניצחונות", .ru: "побед", .en: "wins"],
            "points": [.he: "נקודות", .ru: "очков", .en: "points"],
            "turnNow": [.he: "עכשיו התור להתחיל של", .ru: "Сейчас первый ход у", .en: "Starting turn now belongs to"]
        ]
        return dict[key]?[language] ?? key
    }

    func updateIdleTimer() {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = self.isFullScreen || self.keepScreenAwake || self.isListening
        }
    }

    var activePlayers: [PlayerItem] {
        Array(players.prefix(playerCount))
    }

    func addPoints(to index: Int, points: Int) {
        guard index >= 0 && index < playerCount else { return }
        let oldScore = players[index].score
        let newScore = max(0, oldScore + points)
        players[index].score = newScore
        if points > 0 {
            players[index].seriesPoints += points
            history.append(ScoreAction(playerIndex: index, pointsAdded: points, playerName: players[index].name))
        }
        saveData()

        if newScore >= targetScore && oldScore < targetScore {
            players[index].wins += 1
            winnerName = players[index].name
            showWinnerBanner = true
            saveData()
            playFanfareAndAnnounceWinner(name: players[index].name, score: newScore)
            return
        }

        if announceEvery50 && points > 0 && (newScore / 50) > (oldScore / 50) {
            let milestone = (newScore / 50) * 50
            let msg: String
            switch language {
            case .he: msg = "\(players[index].name) עברו \(milestone) נקודות. \(buildScoreSentence())"
            case .ru: msg = "\(players[index].name) перешли \(milestone) очков. \(buildScoreSentence())"
            case .en: msg = "\(players[index].name) passed \(milestone) points. \(buildScoreSentence())"
            }
            speak(msg)
        } else if points > 0 {
            let msg: String
            switch language {
            case .he: msg = "נוספו \(points) ל\(players[index].name). סך הכל \(newScore)"
            case .ru: msg = "Добавлено \(points) для \(players[index].name). Всего \(newScore)"
            case .en: msg = "Added \(points) to \(players[index].name). Total \(newScore)"
            }
            speak(msg)
        }
    }

    func undoLastAction() {
        guard let last = history.popLast() else { return }
        if last.playerIndex < players.count {
            players[last.playerIndex].score = max(0, players[last.playerIndex].score - last.pointsAdded)
            players[last.playerIndex].seriesPoints = max(0, players[last.playerIndex].seriesPoints - last.pointsAdded)
            saveData()
            let msg: String
            switch language {
            case .he: msg = "בוטלו \(last.pointsAdded) נקודות מ\(last.playerName)"
            case .ru: msg = "Отменено \(last.pointsAdded) очков у \(last.playerName)"
            case .en: msg = "Undid \(last.pointsAdded) points for \(last.playerName)"
            }
            speak(msg)
        }
    }

    func startNewGame() {
        for i in 0..<players.count {
            players[i].score = 0
        }
        history.removeAll()
        currentStarterIndex = nil
        winnerName = nil
        showWinnerBanner = false
        saveData()
    }

    func resetFullSeries() {
        startNewGame()
        for i in 0..<players.count {
            players[i].wins = 0
            players[i].seriesPoints = 0
        }
        saveData()
    }

    func selectStarter(index: Int) {
        guard index >= 0 && index < playerCount else { return }
        currentStarterIndex = index
        speak("\(tr("turnNow")) \(players[index].name)")
    }

    func advanceRoundStarter() {
        guard playerCount > 0 else { return }
        let current = currentStarterIndex ?? 0
        let next: Int
        if clockwiseOrder {
            next = (current + 1) % playerCount
        } else {
            next = (current - 1 + playerCount) % playerCount
        }
        currentStarterIndex = next
        speak("\(tr("turnNow")) \(players[next].name)")
    }

    func buildScoreSentence() -> String {
        let active = activePlayers
        if playerCount == 2 && active[0].score == active[1].score {
            return "\(tr("tie")) \(active[0].score) \(tr("points"))"
        }
        return active.map { "\($0.name) \($0.score)" }.joined(separator: ", ")
    }

    func readCurrentScoreOnly() {
        speak(buildScoreSentence())
    }

    func readSeriesBalance() {
        let active = activePlayers
        if playerCount == 2 && active[0].wins == active[1].wins {
            let msg: String
            switch language {
            case .he: msg = "תיקו בסדרה, \(active[0].wins) לכל צד"
            case .ru: msg = "Ничья в серии, по \(active[0].wins)"
            case .en: msg = "Series is tied at \(active[0].wins) each"
            }
            speak(msg)
            return
        }
        let summary = active.map { "\($0.name) \($0.wins) \(tr("wins"))" }.joined(separator: ", ")
        speak(summary)
    }

    func readTotalSeriesPoints() {
        let sorted = activePlayers.sorted { $0.seriesPoints > $1.seriesPoints }
        let summary = sorted.map { "\($0.name) \($0.seriesPoints) \(tr("points"))" }.joined(separator: ", ")
        speak("\(tr("seriesTotal")): \(summary)")
    }

    func playFanfareAndAnnounceWinner(name: String, score: Int) {
        AudioServicesPlaySystemSound(1025)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let msg: String
            switch self.language {
            case .he: msg = "ניצחון! \(name) ניצחו עם \(score) נקודות!"
            case .ru: msg = "Победа! \(name) победили со счётом \(score)!"
            case .en: msg = "Victory! \(name) won with \(score) points!"
            }
            self.speak(msg)
        }
    }

    func speak(_ text: String) {
        isSpeakingNow = true
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        configureAudioSession(speaking: true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechLocale)
        utterance.volume = speechVolume
        utterance.rate = speechRate
        utterance.preUtteranceDelay = 0.1
        synthesizer.speak(utterance)
    }

    private func configureAudioSession(speaking: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckMusicOnSpeech && speaking {
                options.insert(.duckOthers)
            } else {
                options.insert(.mixWithOthers)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true)
        } catch {
            print("Audio session error: \(error)")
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
        SFSpeechRecognizer.requestAuthorization { authStatus in
            DispatchQueue.main.async {
                guard authStatus == .authorized else {
                    self.statusMessage = "No speech permission"
                    return
                }
                self.beginRecognitionSession()
            }
        }
    }

    private func beginRecognitionSession() {
        recognitionTask?.cancel()
        recognitionTask = nil
        lastProcessedText = ""

        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocale))
        configureAudioSession(speaking: false)

        audioEngine = AVAudioEngine()
        guard let audioEngine = audioEngine else { return }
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
            isListening = true
            updateIdleTimer()
        } catch {
            isListening = false
            return
        }

        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { result, error in
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    if !self.isSpeakingNow {
                        self.recognizedText = text
                        self.scheduleCommandEvaluation(text)
                    }
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                DispatchQueue.main.async {
                    if self.isListening {
                        self.restartRecognitionQuietly()
                    }
                }
            }
        }
    }

    private func restartRecognitionQuietly() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if self.isListening {
                self.beginRecognitionSession()
            }
        }
    }

    func stopListening() {
        isListening = false
        commandTimer?.invalidate()
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        updateIdleTimer()
    }

    private func scheduleCommandEvaluation(_ text: String) {
        commandTimer?.invalidate()
        commandTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { _ in
            self.processVoiceCommand(text)
        }
    }

    private func processVoiceCommand(_ raw: String) {
        let cleaned = raw.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != lastProcessedText else { return }
        lastProcessedText = cleaned
        let lower = cleaned.lowercased()

        // Custom commands check
        for cmd in customCommands {
            if !cmd.phrase.isEmpty && lower.contains(cmd.phrase.lowercased()) {
                executeCustomCommand(cmd)
                restartRecognitionQuietly()
                return
            }
        }

        if lower.contains("מה הניקוד") || lower.contains("כמה כמה") || lower.contains("תוצאה") || lower.contains("какой счёт") || lower.contains("what is the score") {
            readCurrentScoreOnly()
            restartRecognitionQuietly()
            return
        }

        if lower.contains("סבב חדש") || lower.contains("новый раунд") || lower.contains("new round") {
            advanceRoundStarter()
            restartRecognitionQuietly()
            return
        }

        // Extract number
        let digits = lower.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        var detectedPoints = digits.last ?? 0
        if detectedPoints >= 1005 && detectedPoints % 100 == 5 { detectedPoints = detectedPoints % 100 }
        if detectedPoints >= 1010 && detectedPoints % 100 == 10 { detectedPoints = detectedPoints % 100 }

        guard detectedPoints > 0 && detectedPoints <= 100 else { return }

        var matchedIndex: Int? = nil
        for i in 0..<playerCount {
            let pName = players[i].name.lowercased()
            if !pName.isEmpty && lower.contains(pName) {
                matchedIndex = i
                break
            }
        }

        if matchedIndex == nil {
            if lower.contains("א") || lower.contains("ראשון") || lower.contains("перв") || lower.contains("one") || lower.contains("first") {
                matchedIndex = 0
            } else if lower.contains("ב") || lower.contains("שני") || lower.contains("втор") || lower.contains("two") || lower.contains("second") {
                matchedIndex = 1
            } else if playerCount >= 3 && (lower.contains("ג") || lower.contains("שלישי") || lower.contains("трет") || lower.contains("three")) {
                matchedIndex = 2
            } else if playerCount >= 4 && (lower.contains("ד") || lower.contains("רביעי") || lower.contains("четв") || lower.contains("four")) {
                matchedIndex = 3
            }
        }

        if let idx = matchedIndex {
            addPoints(to: idx, points: detectedPoints)
            restartRecognitionQuietly()
        }
    }

    private func executeCustomCommand(_ cmd: CustomVoiceCommand) {
        switch cmd.actionType {
        case "addPoints": addPoints(to: cmd.playerIndex, points: cmd.points)
        case "newGame": startNewGame()
        case "readScore": readCurrentScoreOnly()
        case "nextTurn": advanceRoundStarter()
        default: break
        }
    }

    func saveData() {
        let defaults = UserDefaults.standard
        defaults.set(language.rawValue, forKey: "dv_lang")
        defaults.set(playerCount, forKey: "dv_pcount")
        defaults.set(targetScore, forKey: "dv_target")
        defaults.set(savedNames, forKey: "dv_savedNames")
        defaults.set(isDarkMode, forKey: "dv_dark")
        defaults.set(useCustomBg, forKey: "dv_useCustomBg")
        defaults.set(customBgHex, forKey: "dv_customBgHex")
        defaults.set(useCustomCardBg, forKey: "dv_useCustomCardBg")
        defaults.set(scoreFontScale, forKey: "dv_scoreFontScale")
        defaults.set(scoreTextHex, forKey: "dv_scoreTextHex")
        defaults.set(useCustomScoreColor, forKey: "dv_useCustomScoreColor")
        defaults.set(cardScale, forKey: "dv_cardScale")
        defaults.set(speechVolume, forKey: "dv_speechVol")
        defaults.set(duckMusicOnSpeech, forKey: "dv_duckMusic")
        defaults.set(announceEvery50, forKey: "dv_every50")
        defaults.set(clockwiseOrder, forKey: "dv_clockwise")
        defaults.set(keepScreenAwake, forKey: "dv_keepAwake")

        if let encodedPlayers = try? JSONEncoder().encode(players) {
            defaults.set(encodedPlayers, forKey: "dv_players")
        }
        if let encodedCmds = try? JSONEncoder().encode(customCommands) {
            defaults.set(encodedCmds, forKey: "dv_cmds")
        }
    }

    func loadData() {
        let defaults = UserDefaults.standard
        if let langRaw = defaults.string(forKey: "dv_lang"), let l = AppLanguage(rawValue: langRaw) { language = l }
        if defaults.object(forKey: "dv_pcount") != nil { playerCount = max(2, min(4, defaults.integer(forKey: "dv_pcount"))) }
        if defaults.object(forKey: "dv_target") != nil { targetScore = max(25, defaults.integer(forKey: "dv_target")) }
        if let names = defaults.stringArray(forKey: "dv_savedNames") { savedNames = names }
        if defaults.object(forKey: "dv_dark") != nil { isDarkMode = defaults.bool(forKey: "dv_dark") }
        useCustomBg = defaults.bool(forKey: "dv_useCustomBg")
        if let bg = defaults.string(forKey: "dv_customBgHex") { customBgHex = bg }
        useCustomCardBg = defaults.bool(forKey: "dv_useCustomCardBg")
        if defaults.object(forKey: "dv_scoreFontScale") != nil { scoreFontScale = defaults.double(forKey: "dv_scoreFontScale") }
        if let st = defaults.string(forKey: "dv_scoreTextHex") { scoreTextHex = st }
        useCustomScoreColor = defaults.bool(forKey: "dv_useCustomScoreColor")
        if defaults.object(forKey: "dv_cardScale") != nil { cardScale = defaults.double(forKey: "dv_cardScale") }
        if defaults.object(forKey: "dv_speechVol") != nil { speechVolume = defaults.float(forKey: "dv_speechVol") }
        if defaults.object(forKey: "dv_duckMusic") != nil { duckMusicOnSpeech = defaults.bool(forKey: "dv_duckMusic") }
        if defaults.object(forKey: "dv_every50") != nil { announceEvery50 = defaults.bool(forKey: "dv_every50") }
        if defaults.object(forKey: "dv_clockwise") != nil { clockwiseOrder = defaults.bool(forKey: "dv_clockwise") }
        if defaults.object(forKey: "dv_keepAwake") != nil { keepScreenAwake = defaults.bool(forKey: "dv_keepAwake") }

        if let pData = defaults.data(forKey: "dv_players"), let decoded = try? JSONDecoder().decode([PlayerItem].self, from: pData), decoded.count >= 4 {
            players = decoded
        }
        if let cData = defaults.data(forKey: "dv_cmds"), let decodedCmds = try? JSONDecoder().decode([CustomVoiceCommand].self, from: cData) {
            customCommands = decodedCmds
        }
    }
}

extension DominoManager: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
            self.configureAudioSession(speaking: false)
        }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeakingNow = false
            self.configureAudioSession(speaking: false)
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoManager()
    @State private var showSettings = false
    @State private var showSeriesTotalAlert = false

    var screenBackground: Color {
        if vm.useCustomBg {
            return Color(hex: vm.customBgHex)
        }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }

    var primaryText: Color {
        if vm.useCustomBg { return .white }
        return vm.isDarkMode ? .white : .black
    }

    var body: some View {
        ZStack {
            screenBackground.ignoresSafeArea()

            if vm.isFullScreen {
                FullScreenGameView(vm: vm, primaryText: primaryText)
            } else {
                MainDashboardView(
                    vm: vm,
                    primaryText: primaryText,
                    showSettings: $showSettings,
                    showSeriesTotalAlert: $showSeriesTotalAlert
                )
            }
        }
        .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
        .onAppear { vm.updateIdleTimer() }
        .onChange(of: vm.isFullScreen) { _ in vm.updateIdleTimer() }
        .sheet(isPresented: $showSettings) {
            SettingsView(vm: vm)
                .environment(\.layoutDirection, vm.language.isRTL ? .rightToLeft : .leftToRight)
        }
        .alert(vm.tr("seriesTotal"), isPresented: $showSeriesTotalAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.activePlayers.map { "\($0.name): \($0.seriesPoints)" }.joined(separator: "\n"))
        }
    }
}

struct MainDashboardView: View {
    @ObservedObject var vm: DominoManager
    let primaryText: Color
    @Binding var showSettings: Bool
    @Binding var showSeriesTotalAlert: Bool

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            VStack(spacing: 8) {
                // Top Bar
                HStack(spacing: 8) {
                    Text(vm.tr("appTitle"))
                        .font(.headline.bold())
                        .foregroundColor(primaryText)

                    Spacer()

                    Button {
                        vm.isFullScreen = true
                    } label: {
                        Label(vm.tr("startGame"), systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }

                    Button {
                        vm.isDarkMode.toggle()
                        vm.useCustomBg = false
                        vm.saveData()
                    } label: {
                        Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                            .padding(7)
                            .background(Color.gray.opacity(0.25))
                            .foregroundColor(primaryText)
                            .clipShape(Circle())
                    }

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .padding(7)
                            .background(Color.blue.opacity(0.25))
                            .foregroundColor(.blue)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)

                // Voice & Turn Control Bar
                HStack(spacing: 6) {
                    Button {
                        vm.toggleListening()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                            Text(vm.isListening ? vm.tr("listenOn") : vm.tr("listenOff"))
                                .lineLimit(1)
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(vm.isListening ? Color.red : Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }

                    Button {
                        vm.advanceRoundStarter()
                    } label: {
                        Label(vm.tr("newRound"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }

                    Button {
                        vm.clockwiseOrder.toggle()
                        vm.saveData()
                    } label: {
                        Image(systemName: vm.clockwiseOrder ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.caption.bold())
                            .padding(7)
                            .background(Color.orange.opacity(0.25))
                            .foregroundColor(.orange)
                            .cornerRadius(8)
                    }

                    Spacer()

                    Button {
                        vm.undoLastAction()
                    } label: {
                        Label(vm.tr("undo"), systemImage: "arrow.uturn.backward")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(Color.gray.opacity(0.3))
                            .foregroundColor(primaryText)
                            .cornerRadius(8)
                    }
                    .disabled(vm.history.isEmpty)
                }
                .padding(.horizontal, 12)

                if !vm.recognizedText.isEmpty {
                    Text("🎙️ \(vm.recognizedText)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                }

                // Player Cards Grid (Clockwise seating)
                PlayerBoardGrid(vm: vm, isLandscape: isLandscape, compactMode: false)
                    .padding(.horizontal, 10)

                // Bottom Action Row
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            vm.readCurrentScoreOnly()
                        } label: {
                            Label(vm.tr("readScore"), systemImage: "speaker.wave.2.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.indigo)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }

                        Button {
                            vm.readSeriesBalance()
                        } label: {
                            Label(vm.tr("readSeries"), systemImage: "trophy.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.purple)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }

                        Button {
                            vm.readTotalSeriesPoints()
                            showSeriesTotalAlert = true
                        } label: {
                            Label(vm.tr("seriesTotal"), systemImage: "sum")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.teal)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }

                        Button {
                            vm.startNewGame()
                        } label: {
                            Label(vm.tr("newGame"), systemImage: "sparkles")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.85))
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.bottom, 6)
            }
        }
    }
}

struct FullScreenGameView: View {
    @ObservedObject var vm: DominoManager
    let primaryText: Color

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            VStack(spacing: 4) {
                // Minimal Compact Top Bar
                HStack(spacing: 6) {
                    Button {
                        vm.isFullScreen = false
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "xmark.circle.fill")
                            Text(vm.tr("exitFull"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.gray.opacity(0.35))
                        .foregroundColor(primaryText)
                        .cornerRadius(6)
                    }

                    Button {
                        vm.readCurrentScoreOnly()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "speaker.wave.2.fill")
                            Text(vm.tr("readScore"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.indigo)
                        .foregroundColor(.white)
                        .cornerRadius(6)
                    }

                    Button {
                        vm.advanceRoundStarter()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(vm.tr("newRound"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(6)
                    }

                    Button {
                        vm.undoLastAction()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                            Text(vm.tr("undo"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(vm.history.isEmpty ? Color.gray.opacity(0.2) : Color.red.opacity(0.8))
                        .foregroundColor(.white)
                        .cornerRadius(6)
                    }
                    .disabled(vm.history.isEmpty)

                    Spacer()

                    Button {
                        vm.toggleListening()
                    } label: {
                        Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.caption2.bold())
                            .padding(5)
                            .background(vm.isListening ? Color.red : Color.blue.opacity(0.6))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }

                    if vm.showWinnerBanner {
                        Button {
                            vm.startNewGame()
                        } label: {
                            Text(vm.tr("newGame"))
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.green)
                                .foregroundColor(.white)
                                .cornerRadius(6)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 2)

                // Full-height auto-fitted board
                PlayerBoardGrid(vm: vm, isLandscape: isLandscape, compactMode: true)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
            }
        }
    }
}

struct PlayerBoardGrid: View {
    @ObservedObject var vm: DominoManager
    let isLandscape: Bool
    let compactMode: Bool

    var body: some View {
        // Explicit visual order so 0 -> 1 -> 2 -> 3 flows clockwise around table
        // Top row: [0, 1], Bottom row: [3, 2]
        if vm.playerCount == 2 {
            if isLandscape {
                HStack(spacing: 8) {
                    PlayerCardView(vm: vm, index: 0, isLandscape: isLandscape, compactMode: compactMode)
                    PlayerCardView(vm: vm, index: 1, isLandscape: isLandscape, compactMode: compactMode)
                }
            } else {
                VStack(spacing: 8) {
                    PlayerCardView(vm: vm, index: 0, isLandscape: isLandscape, compactMode: compactMode)
                    PlayerCardView(vm: vm, index: 1, isLandscape: isLandscape, compactMode: compactMode)
                }
            }
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    PlayerCardView(vm: vm, index: 0, isLandscape: isLandscape, compactMode: compactMode)
                    PlayerCardView(vm: vm, index: 1, isLandscape: isLandscape, compactMode: compactMode)
                }
                HStack(spacing: 6) {
                    if vm.playerCount == 4 {
                        PlayerCardView(vm: vm, index: 3, isLandscape: isLandscape, compactMode: compactMode)
                        PlayerCardView(vm: vm, index: 2, isLandscape: isLandscape, compactMode: compactMode)
                    } else {
                        PlayerCardView(vm: vm, index: 2, isLandscape: isLandscape, compactMode: compactMode)
                    }
                }
            }
        }
    }
}

struct PlayerCardView: View {
    @ObservedObject var vm: DominoManager
    let index: Int
    let isLandscape: Bool
    let compactMode: Bool

    let pointButtons = [5, 10, 15, 20, 25, 30, 35, 40]

    var body: some View {
        let player = vm.players[index]
        let accent = Color(hex: player.colorHex)
        let cardBg: Color = vm.useCustomCardBg
            ? Color(hex: player.cardBgHex)
            : (vm.isDarkMode ? Color(UIColor.secondarySystemBackground) : Color.white)
        let scoreColor: Color = vm.useCustomScoreColor ? Color(hex: vm.scoreTextHex) : accent
        let isStarter = (vm.currentStarterIndex == index)
        let baseFont: CGFloat = (vm.playerCount == 2 ? (compactMode ? 64 : 52) : (isLandscape ? 32 : 42))
        let scaledScoreFont = baseFont * CGFloat(vm.scoreFontScale) * CGFloat(vm.cardScale)

        VStack(spacing: isLandscape && vm.playerCount > 2 ? 2 : 6) {
            // Header: Name + Starter Star + Wins
            HStack(spacing: 4) {
                Button {
                    vm.selectStarter(index: index)
                } label: {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(.caption.bold())
                        .foregroundColor(isStarter ? .yellow : .gray)
                }

                Menu {
                    ForEach(vm.savedNames, id: \.self) { saved in
                        Button(saved) {
                            vm.players[index].name = saved
                            vm.saveData()
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(player.name)
                            .font((isLandscape && vm.playerCount > 2 ? Font.subheadline : Font.headline).bold())
                            .foregroundColor(accent)
                            .lineLimit(1)
                        Image(systemName: "chevron.down.circle")
                            .font(.caption2)
                            .foregroundColor(accent.opacity(0.8))
                    }
                }

                Spacer()

                Text("🏆 \(player.wins)")
                    .font(.caption.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.18))
                    .foregroundColor(accent)
                    .cornerRadius(6)
            }

            Spacer(minLength: 0)

            // Big Score Display
            Text("\(player.score)")
                .font(.system(size: scaledScoreFont, weight: .heavy, design: .rounded))
                .foregroundColor(scoreColor)
                .minimumScaleFactor(0.4)
                .lineLimit(1)

            Spacer(minLength: 0)

            // +5 to +40 Buttons (2 rows of 4)
            VStack(spacing: isLandscape && vm.playerCount > 2 ? 3 : 5) {
                HStack(spacing: 4) {
                    ForEach(pointButtons.prefix(4), id: \.self) { pts in
                        PointButton(pts: pts, accent: accent, compact: isLandscape && vm.playerCount > 2) {
                            vm.addPoints(to: index, points: pts)
                        }
                    }
                }
                HStack(spacing: 4) {
                    ForEach(pointButtons.suffix(4), id: \.self) { pts in
                        PointButton(pts: pts, accent: accent, compact: isLandscape && vm.playerCount > 2) {
                            vm.addPoints(to: index, points: pts)
                        }
                    }
                }
            }
        }
        .padding(isLandscape && vm.playerCount > 2 ? 6 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : accent, lineWidth: isStarter ? 3 : 2)
        )
        .cornerRadius(14)
    }
}

struct PointButton: View {
    let pts: Int
    let accent: Color
    let compact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("+\(pts)")
                .font((compact ? Font.caption2 : Font.caption).bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 4 : 7)
                .background(accent.opacity(0.2))
                .foregroundColor(accent)
                .cornerRadius(7)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var vm: DominoManager
    @Environment(\.dismiss) var dismiss
    @State private var newSavedName: String = ""
    @State private var showResetSeriesAlert = false

    var body: some View {
        NavigationView {
            Form {
                // Language & Player Count
                Section(header: Text(vm.tr("settings"))) {
                    Picker("Language / שפה / Язык", selection: $vm.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .onChange(of: vm.language) { _ in vm.saveData() }

                    HStack {
                        Text(vm.tr("playerCount"))
                        Spacer()
                        Picker("", selection: $vm.playerCount) {
                            Text("2").tag(2)
                            Text("3").tag(3)
                            Text("4").tag(4)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                        .onChange(of: vm.playerCount) { _ in vm.saveData() }
                    }

                    Stepper("\(vm.tr("targetScore")): \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 25)
                        .onChange(of: vm.targetScore) { _ in vm.saveData() }
                }

                // Seating Order with Drag & Drop + Starter Selection
                Section(header: HStack {
                    Text(vm.tr("seatingOrder"))
                    Spacer()
                    Button {
                        vm.speak(vm.tr("seatingOrder"))
                    } label: {
                        Image(systemName: "speaker.wave.2.circle.fill")
                            .foregroundColor(.blue)
                    }
                }) {
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        HStack {
                            Button {
                                vm.selectStarter(index: idx)
                            } label: {
                                Image(systemName: vm.currentStarterIndex == idx ? "star.fill" : "star")
                                    .foregroundColor(vm.currentStarterIndex == idx ? .yellow : .gray)
                            }
                            .buttonStyle(.plain)

                            TextField("Name", text: $vm.players[idx].name)
                                .onChange(of: vm.players[idx].name) { _ in vm.saveData() }

                            ColorPicker("", selection: Binding(
                                get: { Color(hex: vm.players[idx].colorHex) },
                                set: { vm.players[idx].colorHex = $0.toHex(); vm.saveData() }
                            ))
                            .labelsHidden()

                            if vm.useCustomCardBg {
                                ColorPicker("", selection: Binding(
                                    get: { Color(hex: vm.players[idx].cardBgHex) },
                                    set: { vm.players[idx].cardBgHex = $0.toHex(); vm.saveData() }
                                ))
                                .labelsHidden()
                            }
                        }
                    }
                    .onMove { indices, newOffset in
                        vm.players.move(fromOffsets: indices, toOffset: newOffset)
                        vm.saveData()
                    }

                    Button {
                        vm.clockwiseOrder.toggle()
                        vm.saveData()
                    } label: {
                        Label("\(vm.tr("flipDirection")) (\(vm.clockwiseOrder ? "↻" : "↺"))", systemImage: "arrow.triangle.2.circlepath")
                    }
                }

                // Saved Names with Delete
                Section(header: Text(vm.tr("savedNames"))) {
                    HStack {
                        TextField(vm.tr("addName"), text: $newSavedName)
                        Button {
                            let trimmed = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !vm.savedNames.contains(trimmed) {
                                vm.savedNames.append(trimmed)
                                newSavedName = ""
                                vm.saveData()
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundColor(.green)
                        }
                    }

                    ForEach(vm.savedNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button {
                                vm.savedNames.removeAll { $0 == name }
                                vm.saveData()
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onDelete { offsets in
                        vm.savedNames.remove(atOffsets: offsets)
                        vm.saveData()
                    }
                }

                // Appearance, Score Size & Colors
                Section(header: Text(vm.tr("appearance"))) {
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("scoreSize")): \(Int(vm.scoreFontScale * 100))%")
                        Slider(value: $vm.scoreFontScale, in: 0.7...1.8, step: 0.05)
                            .onChange(of: vm.scoreFontScale) { _ in vm.saveData() }
                    }

                    Toggle(vm.tr("scoreColor"), isOn: $vm.useCustomScoreColor)
                        .onChange(of: vm.useCustomScoreColor) { _ in vm.saveData() }

                    if vm.useCustomScoreColor {
                        ColorPicker(vm.tr("scoreColor"), selection: Binding(
                            get: { Color(hex: vm.scoreTextHex) },
                            set: { vm.scoreTextHex = $0.toHex(); vm.saveData() }
                        ))
                    }

                    Toggle(vm.tr("customCardBg"), isOn: $vm.useCustomCardBg)
                        .onChange(of: vm.useCustomCardBg) { _ in vm.saveData() }

                    Toggle(vm.tr("customBg"), isOn: $vm.useCustomBg)
                        .onChange(of: vm.useCustomBg) { _ in vm.saveData() }

                    if vm.useCustomBg {
                        ColorPicker(vm.tr("customBg"), selection: Binding(
                            get: { Color(hex: vm.customBgHex) },
                            set: { vm.customBgHex = $0.toHex(); vm.saveData() }
                        ))
                    }
                }

                // Audio & Speech
                Section(header: Text(vm.tr("audioSettings"))) {
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("speechVol")): \(Int(vm.speechVolume * 100))%")
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                            .onChange(of: vm.speechVolume) { _ in vm.saveData() }
                    }

                    Toggle(vm.tr("duckMusic"), isOn: $vm.duckMusicOnSpeech)
                        .onChange(of: vm.duckMusicOnSpeech) { _ in vm.saveData() }

                    Toggle(vm.tr("every50"), isOn: $vm.announceEvery50)
                        .onChange(of: vm.announceEvery50) { _ in vm.saveData() }

                    Toggle(vm.tr("keepAwake"), isOn: $vm.keepScreenAwake)
                        .onChange(of: vm.keepScreenAwake) { _ in
                            vm.updateIdleTimer()
                            vm.saveData()
                        }
                }

                // Series Reset
                Section {
                    Button(role: .destructive) {
                        showResetSeriesAlert = true
                    } label: {
                        Label(vm.tr("resetSeries"), systemImage: "arrow.counterclockwise.circle.fill")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(vm.tr("settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .alert(vm.tr("resetSeries"), isPresented: $showResetSeriesAlert) {
                Button(vm.tr("cancel"), role: .cancel) {}
                Button(vm.tr("confirm"), role: .destructive) {
                    vm.resetFullSeries()
                }
            } message: {
                Text(vm.tr("resetConfirm"))
            }
        }
    }
}
