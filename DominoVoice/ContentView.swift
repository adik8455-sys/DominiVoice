import SwiftUI
import Speech
import AVFoundation
import Vision
import MediaPlayer

struct ScoreEntry: Identifiable, Codable {
    let id = UUID()
    let teamName: String
    let points: Int
    let note: String
    let timestamp: Date
}

struct EveningRecord: Identifiable, Codable {
    let id = UUID()
    let date: Date
    let nameA: String
    let nameB: String
    let seriesA: Int
    let seriesB: Int
}

struct CustomVoiceCommand: Identifiable, Codable, Equatable {
    let id: UUID
    var triggerPhrase: String
    var actionType: String // "addA", "addB", "undo", "reset", "announce"
    var pointsValue: Int
    
    init(id: UUID = UUID(), triggerPhrase: String, actionType: String, pointsValue: Int = 0) {
        self.id = id
        self.triggerPhrase = triggerPhrase
        self.actionType = actionType
        self.pointsValue = pointsValue
    }
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    // שמות וניקוד
    @Published var nameA: String = UserDefaults.standard.string(forKey: "dv_nameA") ?? "זוג א׳" {
        didSet { UserDefaults.standard.set(nameA, forKey: "dv_nameA") }
    }
    @Published var nameB: String = UserDefaults.standard.string(forKey: "dv_nameB") ?? "זוג ב׳" {
        didSet { UserDefaults.standard.set(nameB, forKey: "dv_nameB") }
    }
    @Published var scoreA: Int = UserDefaults.standard.integer(forKey: "dv_scoreA") {
        didSet { UserDefaults.standard.set(scoreA, forKey: "dv_scoreA") }
    }
    @Published var scoreB: Int = UserDefaults.standard.integer(forKey: "dv_scoreB") {
        didSet { UserDefaults.standard.set(scoreB, forKey: "dv_scoreB") }
    }
    @Published var seriesA: Int = UserDefaults.standard.integer(forKey: "dv_seriesA") {
        didSet { UserDefaults.standard.set(seriesA, forKey: "dv_seriesA") }
    }
    @Published var seriesB: Int = UserDefaults.standard.integer(forKey: "dv_seriesB") {
        didSet { UserDefaults.standard.set(seriesB, forKey: "dv_seriesB") }
    }
    
    @Published var history: [ScoreEntry] = []
    @Published var eveningHistory: [EveningRecord] = []
    @Published var savedPlayers: [String] = UserDefaults.standard.stringArray(forKey: "dv_players") ?? ["זוג א׳", "זוג ב׳", "ראשון ושלישי", "שני ורביעי"] {
        didSet { UserDefaults.standard.set(savedPlayers, forKey: "dv_players") }
    }
    @Published var customCommands: [CustomVoiceCommand] = [] {
        didSet { saveCustomCommands() }
    }
    
    // הגדרות שמע וזיהוי דיבור
    @Published var voiceFeedback: Bool = UserDefaults.standard.object(forKey: "dv_voiceFeedback") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceFeedback, forKey: "dv_voiceFeedback") }
    }
    @Published var speechVolume: Float = UserDefaults.standard.object(forKey: "dv_speechVol") as? Float ?? 1.0 {
        didSet { UserDefaults.standard.set(speechVolume, forKey: "dv_speechVol") }
    }
    @Published var requireWakeWord: Bool = UserDefaults.standard.object(forKey: "dv_requireWake") as? Bool ?? false {
        didSet { UserDefaults.standard.set(requireWakeWord, forKey: "dv_requireWake") }
    }
    @Published var wakeWord: String = UserDefaults.standard.string(forKey: "dv_wakeWord") ?? "דומינו" {
        didSet { UserDefaults.standard.set(wakeWord, forKey: "dv_wakeWord") }
    }
    
    // הגדרות אוטומציה וחוקי משחק
    @Published var targetScore: Int = UserDefaults.standard.object(forKey: "dv_target") as? Int ?? 180 {
        didSet { UserDefaults.standard.set(targetScore, forKey: "dv_target") }
    }
    @Published var roundToFive: Bool = UserDefaults.standard.object(forKey: "dv_round5") as? Bool ?? true {
        didSet { UserDefaults.standard.set(roundToFive, forKey: "dv_round5") }
    }
    @Published var gamePointAlertEnabled: Bool = UserDefaults.standard.object(forKey: "dv_gpAlert") as? Bool ?? true {
        didSet { UserDefaults.standard.set(gamePointAlertEnabled, forKey: "dv_gpAlert") }
    }
    @Published var gamePointMargin: Int = UserDefaults.standard.object(forKey: "dv_gpMargin") as? Int ?? 20 {
        didSet { UserDefaults.standard.set(gamePointMargin, forKey: "dv_gpMargin") }
    }
    @Published var autoAnnounceEveryNRounds: Int = UserDefaults.standard.object(forKey: "dv_autoAnnounce") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(autoAnnounceEveryNRounds, forKey: "dv_autoAnnounce") }
    }
    @Published var batterySaverDimming: Bool = UserDefaults.standard.object(forKey: "dv_dimming") as? Bool ?? false {
        didSet { UserDefaults.standard.set(batterySaverDimming, forKey: "dv_dimming") }
    }
    
    // הגדרות צבעים וערכת נושא
    @Published var isDarkMode: Bool = UserDefaults.standard.object(forKey: "dv_darkMode") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isDarkMode, forKey: "dv_darkMode") }
    }
    @Published var colorAHex: String = UserDefaults.standard.string(forKey: "dv_colorA") ?? "#3B82F6" {
        didSet { UserDefaults.standard.set(colorAHex, forKey: "dv_colorA") }
    }
    @Published var colorBHex: String = UserDefaults.standard.string(forKey: "dv_colorB") ?? "#10B981" {
        didSet { UserDefaults.standard.set(colorBHex, forKey: "dv_colorB") }
    }
    @Published var customBgHex: String = UserDefaults.standard.string(forKey: "dv_bgHex") ?? "" {
        didSet { UserDefaults.standard.set(customBgHex, forKey: "dv_bgHex") }
    }
    
    // מצב מערכת
    @Published var isListening: Bool = false
    @Published var isAwake: Bool = false
    @Published var transcript: String = "לחץ על הפעלת מיקרופון..."
    @Published var statusDebug: String = ""
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    @Published var isDimmedNow: Bool = false
    
    private var roundsSinceLastAnnounce: Int = 0
    private var gamePointAnnouncedA: Bool = false
    private var gamePointAnnouncedB: Bool = false
    private var dimTimer: Timer?
    
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "he-IL"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    
    override init() {
        super.init()
        speechRecognizer?.delegate = self
        loadHistory()
        loadCustomCommands()
        requestPermissions()
    }
    
    func loadHistory() {
        if let data = UserDefaults.standard.data(forKey: "dv_history"),
           let decoded = try? JSONDecoder().decode([ScoreEntry].self, from: data) {
            history = decoded
        }
        if let eData = UserDefaults.standard.data(forKey: "dv_evenings"),
           let decodedE = try? JSONDecoder().decode([EveningRecord].self, from: eData) {
            eveningHistory = decodedE
        }
    }
    
    func saveHistory() {
        if let encoded = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(encoded, forKey: "dv_history")
        }
        if let encodedE = try? JSONEncoder().encode(eveningHistory) {
            UserDefaults.standard.set(encodedE, forKey: "dv_evenings")
        }
    }
    
    func loadCustomCommands() {
        if let cData = UserDefaults.standard.data(forKey: "dv_customCmds"),
           let decodedC = try? JSONDecoder().decode([CustomVoiceCommand].self, from: cData) {
            customCommands = decodedC
        } else {
            customCommands = [
                CustomVoiceCommand(triggerPhrase: "דאבל ראשון", actionType: "addA", pointsValue: 20),
                CustomVoiceCommand(triggerPhrase: "דאבל שני", actionType: "addB", pointsValue: 20),
                CustomVoiceCommand(triggerPhrase: "סגירה ראשון", actionType: "addA", pointsValue: 30),
                CustomVoiceCommand(triggerPhrase: "סגירה שני", actionType: "addB", pointsValue: 30)
            ]
        }
    }
    
    func saveCustomCommands() {
        if let encoded = try? JSONEncoder().encode(customCommands) {
            UserDefaults.standard.set(encoded, forKey: "dv_customCmds")
        }
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    // מצב voiceChat משפר קליטת מיקרופון ממרחק (AGC) ומנמיך מוזיקה ברקע תוך שמירה על עוצמת רמקול גבוהה
    private func configureAudioSessionForListening() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.defaultToSpeaker, .duckOthers, .allowBluetooth]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            print("AudioSession error: \(error)")
        }
    }
    
    private func releaseAudioSessionToMusic() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            print("Release audio error: \(error)")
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
            stopListening()
        }
        
        configureAudioSessionForListening()
        lastProcessedText = ""
        scheduleDimmingIfEnabled()
        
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
                self.transcript = self.requireWakeWord ? "מאזין... אמור '\(self.wakeWord)'" : "מאזין... דבר חופשי (למשל: ראשון 15 / מה הניקוד)"
            }
        } catch {
            transcript = "שגיאה בהפעלת מיקרופון"
            return
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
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
                        self.commandTimer = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: false) { _ in
                            DispatchQueue.main.async {
                                if self.isListening && !text.isEmpty && text != self.lastProcessedText {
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
        dimTimer?.invalidate()
        isDimmedNow = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
        isAwake = false
        transcript = "האזנה כבויה (YouTube חוזר לנגן)"
        releaseAudioSessionToMusic()
    }
    
    private func restartLoopIfNeeded() {
        guard isListening else { return }
        commandTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if self.isListening {
                self.startListening()
            }
        }
    }
    
    func scheduleDimmingIfEnabled() {
        dimTimer?.invalidate()
        isDimmedNow = false
        guard batterySaverDimming && isListening else { return }
        dimTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: false) { _ in
            DispatchQueue.main.async {
                if self.isListening && self.batterySaverDimming {
                    self.isDimmedNow = true
                }
            }
        }
    }
    
    func wakeScreenTemporarily() {
        isDimmedNow = false
        scheduleDimmingIfEnabled()
    }
    
    func handleSpeech(_ rawText: String) {
        guard rawText != lastProcessedText else { return }
        lastProcessedText = rawText
        wakeScreenTemporarily()
        
        var text = rawText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let wake = wakeWord.lowercased()
        
        if requireWakeWord {
            if text.contains(wake) || text.contains("דומינה") {
                isAwake = true
                text = text.replacingOccurrences(of: wake, with: "")
                           .replacingOccurrences(of: "דומינה", with: "")
                           .trimmingCharacters(in: .whitespaces)
            } else if !isAwake {
                statusDebug = "ממתין למילת התעוררות: \(wakeWord)"
                return
            }
        }
        
        if text.isEmpty {
            speak("כן?")
            return
        }
        
        // 1. בדיקת פקודות מותאמות אישית שהמשתמש הגדיר
        for cmd in customCommands {
            let phrase = cmd.triggerPhrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !phrase.isEmpty && text.contains(phrase) {
                executeCustomCommand(cmd)
                isAwake = false
                return
            }
        }
        
        // 2. פקודת הקראת ניקוד נוכחי
        if (text.contains("ניקוד") && (text.contains("מה") || text.contains("תגיד") || text.contains("הקרא") || text.contains("מצב"))) ||
           text.contains("כמה כמה") || text.contains("תוצאה") {
            announceCurrentScore()
            isAwake = false
            return
        }
        
        // 3. פקודת ביטול מהלך
        if text.contains("בטל") || text.contains("מחק מהלך") {
            undoLast()
            isAwake = false
            return
        }
        
        // 4. זיהוי ניקוד וקבוצה
        let (smartTeam, smartPoints) = extractTeamAndPoints(from: text)
        
        guard smartPoints > 0 else {
            statusDebug = "לא זוהה מספר בפקודה"
            return
        }
        
        if let team = smartTeam {
            statusDebug = "זוהה: \(team == "A" ? nameA : nameB) +\(smartPoints)"
            addScore(team: team, rawPoints: smartPoints, note: "(קולי)")
            isAwake = false
        } else {
            statusDebug = "זוהו \(smartPoints) נק׳, אך לא זוהה שם קבוצה"
        }
    }
    
    func executeCustomCommand(_ cmd: CustomVoiceCommand) {
        statusDebug = "פקודה מותאמת: \(cmd.triggerPhrase)"
        switch cmd.actionType {
        case "addA":
            addScore(team: "A", rawPoints: cmd.pointsValue, note: "(\(cmd.triggerPhrase))")
        case "addB":
            addScore(team: "B", rawPoints: cmd.pointsValue, note: "(\(cmd.triggerPhrase))")
        case "undo":
            undoLast()
        case "reset":
            resetCurrentGame()
            speak("התחלנו משחק חדש")
        case "announce":
            announceCurrentScore()
        default:
            break
        }
    }
    
    private func extractTeamAndPoints(from rawText: String) -> (String?, Int) {
        var text = rawText.replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        
        let combinedPatterns: [(pattern: String, team: String, pts: Int)] = [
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
        
        if text.contains("זוג") {
            for item in combinedPatterns {
                if text.contains(item.pattern) {
                    return (item.team, item.pts)
                }
            }
        }
        
        var detectedTeam: String? = nil
        let nA = nameA.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        let nB = nameB.lowercased().replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        
        let wordsA = nA.components(separatedBy: CharacterSet.whitespacesAndNewlines).filter { $0.count >= 2 && $0 != "זוג" }
        let wordsB = nB.components(separatedBy: CharacterSet.whitespacesAndNewlines).filter { $0.count >= 2 && $0 != "זוג" }
        
        if text.contains("זוג א") || text.contains("זוג אלף") || text.contains("זוג 1") || text.contains("זוג אחד") || text.contains("ראשון") ||
            (!nA.isEmpty && text.contains(nA)) || wordsA.contains(where: { text.contains($0) }) {
            detectedTeam = "A"
        } else if text.contains("זוג ב") || text.contains("זוג בית") || text.contains("זוג 2") || text.contains("זוג שתיים") || text.contains("שני") || text.contains("שלישי") ||
            (!nB.isEmpty && text.contains(nB)) || wordsB.contains(where: { text.contains($0) }) {
            detectedTeam = "B"
        }
        
        text = text.replacingOccurrences(of: "זוג 1", with: "")
                   .replacingOccurrences(of: "זוג 2", with: "")
        
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
            return (detectedTeam, valid)
        }
        
        let map: [(String, Int)] = [
            ("חמש עשרה", 15), ("חמישה עשר", 15),
            ("עשרים וחמש", 25), ("עשרים וחמישה", 25),
            ("שלושים וחמש", 35), ("שלושים וחמישה", 35),
            ("ארבעים וחמש", 45), ("ארבעים וחמישה", 45),
            ("חמישים וחמש", 55),
            ("שישים וחמש", 65),
            ("חמש", 5), ("חמישה", 5),
            ("עשר", 10), ("עשרה", 10),
            ("עשרים", 20),
            ("שלושים", 30),
            ("ארבעים", 40),
            ("חמישים", 50),
            ("שישים", 60),
            ("שבעים", 70),
            ("שמונים", 80),
            ("תשעים", 90),
            ("מאה", 100)
        ]
        for (word, val) in map {
            if text.contains(word) {
                return (detectedTeam, val)
            }
        }
        
        return (detectedTeam, 0)
    }
    
    func addScore(team: String, rawPoints: Int, note: String = "") {
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        wakeScreenTemporarily()
        let tName = (team == "A") ? nameA : nameB
        if team == "A" { scoreA += finalPts } else { scoreB += finalPts }
        
        history.insert(ScoreEntry(teamName: tName, points: finalPts, note: note, timestamp: Date()), at: 0)
        saveHistory()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        roundsSinceLastAnnounce += 1
        
        if scoreA >= targetScore || scoreB >= targetScore {
            winnerName = (scoreA >= targetScore) ? nameA : nameB
            if scoreA >= targetScore { seriesA += 1 } else { seriesB += 1 }
            speak("נוספו \(finalPts) נקודות ל\(tName). ניצחון ל\(winnerName)!")
            showWinAlert = true
            return
        }
        
        var speechMessage = "נוספו \(finalPts) נקודות ל\(tName)."
        
        if gamePointAlertEnabled {
            if team == "A" && (targetScore - scoreA) <= gamePointMargin && !gamePointAnnouncedA {
                gamePointAnnouncedA = true
                speechMessage += " שימו לב, \(nameA) בנקודת ניצחון עם \(scoreA) נקודות!"
            } else if team == "B" && (targetScore - scoreB) <= gamePointMargin && !gamePointAnnouncedB {
                gamePointAnnouncedB = true
                speechMessage += " שימו לב, \(nameB) בנקודת ניצחון עם \(scoreB) נקודות!"
            }
        }
        
        if autoAnnounceEveryNRounds > 0 && roundsSinceLastAnnounce >= autoAnnounceEveryNRounds {
            roundsSinceLastAnnounce = 0
            speechMessage += " מצב הניקוד: ל\(nameA) \(scoreA), ול\(nameB) \(scoreB)."
        }
        
        speak(speechMessage)
    }
    
    func announceCurrentScore() {
        wakeScreenTemporarily()
        let leaderText: String
        if scoreA > scoreB {
            leaderText = "\(nameA) מובילים ב-\(scoreA - scoreB) נקודות."
        } else if scoreB > scoreA {
            leaderText = "\(nameB) מובילים ב-\(scoreB - scoreA) נקודות."
        } else {
            leaderText = "התוצאה כרגע בשוויון."
        }
        speak("מצב הניקוד הנוכחי: ל\(nameA) יש \(scoreA) נקודות, ול\(nameB) יש \(scoreB) נקודות. \(leaderText)")
    }
    
    func isTeamInGamePoint(_ team: String) -> Bool {
        guard gamePointAlertEnabled else { return false }
        if team == "A" {
            return scoreA < targetScore && (targetScore - scoreA) <= gamePointMargin
        } else {
            return scoreB < targetScore && (targetScore - scoreB) <= gamePointMargin
        }
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        saveHistory()
        if last.teamName == nameA { scoreA = max(0, scoreA - last.points) }
        else { scoreB = max(0, scoreB - last.points) }
        speak("בוטל מהלך אחרון של \(last.points) נקודות")
    }
    
    func resetCurrentGame() {
        scoreA = 0
        scoreB = 0
        roundsSinceLastAnnounce = 0
        gamePointAnnouncedA = false
        gamePointAnnouncedB = false
        history.removeAll()
        saveHistory()
    }
    
    func archiveAndResetEvening() {
        if seriesA > 0 || seriesB > 0 {
            eveningHistory.insert(EveningRecord(date: Date(), nameA: nameA, nameB: nameB, seriesA: seriesA, seriesB: seriesB), at: 0)
            saveHistory()
        }
        seriesA = 0
        seriesB = 0
        resetCurrentGame()
    }
    
    func generateWhatsAppSummary() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM/yyyy"
        let dateStr = formatter.string(from: Date())
        var msg = "🎲 *סיכום ערב דומינו (\(dateStr))* 🎲\n"
        msg += "🏆 *מאזן ניצחונות:* \(nameA) \(seriesA) - \(seriesB) \(nameB)\n"
        msg += "📊 *משחק נוכחי:* \(nameA) (\(scoreA)) מול \(nameB) (\(scoreB))\n"
        if !history.isEmpty {
            msg += "\n📜 *מהלכים אחרונים:*\n"
            for item in history.prefix(6) {
                msg += "• \(item.teamName): +\(item.points) נק׳\n"
            }
        }
        return msg
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        } catch {}
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: "he-IL")
        utterance.rate = 0.50
        utterance.volume = speechVolume
        synthesizer.speak(utterance)
    }
}

// רכיב שליטה מובנה בווליום המוזיקה של המערכת (YouTube)
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView(frame: .zero)
        volumeView.showsRouteButton = false
        return volumeView
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 59, 130, 246)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
    
    func toHex() -> String {
        let uic = UIColor(self)
        guard let components = uic.cgColor.components, components.count >= 3 else { return "#3B82F6" }
        let r = Float(components[0])
        let g = Float(components[1])
        let b = Float(components[2])
        return String(format: "#%02lX%02lX%02lX", lroundf(r * 255), lroundf(g * 255), lroundf(b * 255))
    }
}

struct DominoCameraScannerView: View {
    @ObservedObject var vm: DominoViewModel
    @Environment(\.presentationMode) var presentationMode
    
    @State private var capturedImage: UIImage?
    @State private var detectedPipsCount: Int = 0
    @State private var isAnalyzing: Bool = false
    @State private var showImagePicker: Bool = true
    @State private var statusMessage: String = "צלם את האבנים שנשארו ביד על משטח אחיד"
    
    var roundedScore: Int {
        vm.roundToFive ? Int((Double(detectedPipsCount) / 5.0).rounded() * 5) : detectedPipsCount
    }
    
    var body: some View {
        NavigationView {
            VStack(spacing: 16) {
                if let img = capturedImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 280)
                        .cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.blue, lineWidth: 2))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.secondary.opacity(0.15))
                            .frame(height: 220)
                        VStack(spacing: 8) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 50))
                                .foregroundColor(.blue)
                            Text("לחץ למטה לפתיחת המצלמה")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                
                Text(statusMessage)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                
                VStack(spacing: 10) {
                    HStack(spacing: 20) {
                        Button(action: { if detectedPipsCount > 0 { detectedPipsCount -= 1 } }) {
                            Image(systemName: "minus.circle.fill")
                                .font(.title)
                                .foregroundColor(.red)
                        }
                        
                        VStack {
                            Text("נקודות שזוהו: \(detectedPipsCount)")
                                .font(.headline)
                            Text("ניקוד סופי (מעוגל): \(roundedScore)")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundColor(.orange)
                        }
                        
                        Button(action: { detectedPipsCount += 1 }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title)
                                .foregroundColor(.green)
                        }
                    }
                    
                    Button(action: { showImagePicker = true }) {
                        Label("📷 צלם שוב", systemImage: "camera.fill")
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(Color.blue.opacity(0.2))
                            .foregroundColor(.blue)
                            .fontWeight(.bold)
                            .cornerRadius(10)
                    }
                }
                .padding()
                .background(Color(UIColor.secondarySystemBackground))
                .cornerRadius(14)
                
                if roundedScore > 0 {
                    HStack(spacing: 12) {
                        Button(action: {
                            vm.addScore(team: "A", rawPoints: roundedScore, note: "(סורק מצלמה: \(detectedPipsCount))")
                            presentationMode.wrappedValue.dismiss()
                        }) {
                            Text("הוסף ל\(vm.nameA)")
                                .fontWeight(.bold)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color(hex: vm.colorAHex))
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                        
                        Button(action: {
                            vm.addScore(team: "B", rawPoints: roundedScore, note: "(סורק מצלמה: \(detectedPipsCount))")
                            presentationMode.wrappedValue.dismiss()
                        }) {
                            Text("הוסף ל\(vm.nameB)")
                                .fontWeight(.bold)
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color(hex: vm.colorBHex))
                                .foregroundColor(.white)
                                .cornerRadius(12)
                        }
                    }
                }
                
                Spacer()
            }
            .padding()
            .navigationTitle("📷 סורק אבנים חכם")
            .toolbar {
                Button("סגור") { presentationMode.wrappedValue.dismiss() }
            }
            .sheet(isPresented: $showImagePicker) {
                CameraCaptureView(image: $capturedImage, onImageCaptured: { img in
                    analyzeDominoPips(in: img)
                })
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
    
    func analyzeDominoPips(in image: UIImage) {
        guard let cgImage = image.cgImage else { return }
        isAnalyzing = true
        statusMessage = "מנתח אבנים וסופר נקודות..."
        
        let request = VNDetectContoursRequest { request, error in
            DispatchQueue.main.async {
                self.isAnalyzing = false
                guard let observations = request.results as? [VNContoursObservation],
                      let firstObs = observations.first else {
                    self.statusMessage = "לא זוהו נקודות, ניתן להזין ידנית עם + / -"
                    return
                }
                
                var pipCount = 0
                for i in 0..<firstObs.contourCount {
                    if let contour = try? firstObs.contour(at: i) {
                        let box = contour.normalizedPath.boundingBox
                        let area = box.width * box.height
                        let aspect = box.width / max(box.height, 0.0001)
                        if area > 0.00015 && area < 0.006 && aspect > 0.65 && aspect < 1.45 {
                            pipCount += 1
                        }
                    }
                }
                
                self.detectedPipsCount = pipCount
                self.statusMessage = pipCount > 0 ? "זוהו \(pipCount) נקודות! ניתן לדייק עם + / - לפני הוספה" : "לא זוהו נקודות ברורות, השתמש בכפתורי + / - או צלם מקרוב יותר"
            }
        }
        request.contrastAdjustment = 2.0
        request.detectsDarkOnLight = true
        
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
            try? handler.perform([request])
        }
    }
}

struct CameraCaptureView: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    var onImageCaptured: (UIImage) -> Void
    @Environment(\.presentationMode) var presentationMode
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            picker.sourceType = .camera
        } else {
            picker.sourceType = .photoLibrary
        }
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraCaptureView
        init(_ parent: CameraCaptureView) { self.parent = parent }
        
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            if let uiImage = info[.originalImage] as? UIImage {
                parent.image = uiImage
                parent.onImageCaptured(uiImage)
            }
            parent.presentationMode.wrappedValue.dismiss()
        }
        
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.presentationMode.wrappedValue.dismiss()
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var showScanner = false
    @State private var showEveningHistory = false
    @State private var newPlayerName = ""
    
    // הוספת פקודה מותאמת אישית
    @State private var newCmdPhrase = ""
    @State private var newCmdAction = "addA"
    @State private var newCmdPoints = 20
    
    var colorA: Color { Color(hex: vm.colorAHex) }
    var colorB: Color { Color(hex: vm.colorBHex) }
    
    var backgroundColor: Color {
        if !vm.customBgHex.isEmpty {
            return Color(hex: vm.customBgHex)
        }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    var body: some View {
        ZStack {
            NavigationView {
                ZStack {
                    backgroundColor.ignoresSafeArea()
                    
                    ScrollView {
                        VStack(spacing: 14) {
                            // מאזן סדרה + כפתור שיתוף
                            HStack {
                                Text("🏆 מאזן הערב: \(vm.seriesA) - \(vm.seriesB)")
                                    .font(.headline)
                                Spacer()
                                
                                ShareLink(item: vm.generateWhatsAppSummary()) {
                                    Image(systemName: "square.and.arrow.up")
                                        .padding(6)
                                        .background(Color.blue.opacity(0.2))
                                        .cornerRadius(8)
                                }
                                
                                Button("סיים ערב") {
                                    vm.archiveAndResetEvening()
                                }
                                .font(.caption)
                                .padding(6)
                                .background(Color.secondary.opacity(0.2))
                                .cornerRadius(8)
                            }
                            .padding()
                            .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                            .cornerRadius(14)
                            
                            // לוח ניקוד
                            HStack(spacing: 12) {
                                teamCard(name: $vm.nameA, score: vm.scoreA, color: colorA, teamKey: "A")
                                teamCard(name: $vm.nameB, score: vm.scoreB, color: colorB, teamKey: "B")
                            }
                            
                            // כפתור הקראת ניקוד נוכחי + סורק מצלמה
                            HStack(spacing: 10) {
                                Button(action: { vm.announceCurrentScore() }) {
                                    Label("🔊 הקרא ניקוד", systemImage: "speaker.wave.3.fill")
                                        .fontWeight(.bold)
                                        .frame(maxWidth: .infinity)
                                        .padding(12)
                                        .background(Color.purple)
                                        .foregroundColor(.white)
                                        .cornerRadius(12)
                                }
                                
                                Button(action: { showScanner = true }) {
                                    Label("📷 סרוק אבנים", systemImage: "camera.fill")
                                        .fontWeight(.bold)
                                        .frame(maxWidth: .infinity)
                                        .padding(12)
                                        .background(Color.indigo)
                                        .foregroundColor(.white)
                                        .cornerRadius(12)
                                }
                            }
                            
                            // שליטה קולית
                            VStack(spacing: 10) {
                                Button(action: { vm.toggleListening() }) {
                                    HStack {
                                        Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                        Text(vm.isListening ? "האזנה פעילה (לחץ להשהיה)" : "הפעל האזנה קולית")
                                            .fontWeight(.bold)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding()
                                    .background(vm.isListening ? Color.green : Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(14)
                                }
                                
                                Text(vm.transcript)
                                    .font(.subheadline)
                                    .foregroundColor(.primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(10)
                                    .background(Color.secondary.opacity(0.15))
                                    .cornerRadius(10)
                                
                                if !vm.statusDebug.isEmpty {
                                    Text(vm.statusDebug)
                                        .font(.caption)
                                        .foregroundColor(.orange)
                                }
                            }
                            .padding()
                            .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
                            .cornerRadius(16)
                            
                            // כפתורי פעולה
                            HStack(spacing: 12) {
                                Button(action: { vm.undoLast() }) {
                                    Label("בטל מהלך", systemImage: "arrow.uturn.backward")
                                        .frame(maxWidth: .infinity)
                                        .padding()
                                        .background(Color.orange)
                                        .foregroundColor(.black)
                                        .fontWeight(.bold)
                                        .cornerRadius(12)
                                }
                                
                                Button(action: { vm.resetCurrentGame() }) {
                                    Label("משחק חדש", systemImage: "arrow.clockwise")
                                        .frame(maxWidth: .infinity)
                                        .padding()
                                        .background(Color.red)
                                        .foregroundColor(.white)
                                        .fontWeight(.bold)
                                        .cornerRadius(12)
                                }
                            }
                            
                            // היסטוריה
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("📜 היסטוריית ניקוד")
                                        .font(.headline)
                                    Spacer()
                                    Button("יומן ערבים קודמים") {
                                        showEveningHistory = true
                                    }
                                    .font(.caption)
                                    .foregroundColor(.blue)
                                }
                                ForEach(vm.history) { item in
                                    HStack {
                                        Text("\(item.teamName): +\(item.points) נק׳")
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
                }
                .navigationTitle("🎲 דומינו קולי")
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button(action: {
                            vm.isDarkMode.toggle()
                            vm.customBgHex = ""
                        }) {
                            Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                        }
                        Button(action: { showSettings = true }) {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
                .sheet(isPresented: $showSettings) {
                    settingsSheet
                }
                .sheet(isPresented: $showScanner) {
                    DominoCameraScannerView(vm: vm)
                }
                .sheet(isPresented: $showEveningHistory) {
                    eveningHistorySheet
                }
                .alert("🏆 ניצחון!", isPresented: $vm.showWinAlert) {
                    Button("משחק חדש") { vm.resetCurrentGame() }
                } message: {
                    Text("\(vm.winnerName) הגיעו ל-\(vm.targetScore) נקודות!")
                }
            }
            
            // שכבת חיסכון בסוללה (מצב כיס)
            if vm.isDimmedNow {
                Color.black.opacity(0.88)
                    .ignoresSafeArea()
                    .overlay(
                        VStack(spacing: 12) {
                            Image(systemName: "mic.fill")
                                .font(.largeTitle)
                                .foregroundColor(.green)
                            Text("מצב חיסכון בסוללה פעיל • המיקרופון מאזין")
                                .foregroundColor(.white)
                                .font(.headline)
                            Text("גע במסך להארה")
                                .foregroundColor(.gray)
                                .font(.caption)
                        }
                    )
                    .onTapGesture {
                        vm.wakeScreenTemporarily()
                    }
            }
        }
        .preferredColorScheme(vm.isDarkMode ? .dark : .light)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }
    
    func teamCard(name: Binding<String>, score: Int, color: Color, teamKey: String) -> some View {
        let isGamePoint = vm.isTeamInGamePoint(teamKey)
        return VStack(spacing: 8) {
            HStack(spacing: 4) {
                TextField("שם קבוצה", text: name)
                    .multilineTextAlignment(.center)
                    .font(.headline)
                    .padding(6)
                    .background(Color.secondary.opacity(0.15))
                    .cornerRadius(8)
                
                Menu {
                    ForEach(vm.savedPlayers, id: \.self) { player in
                        Button(player) {
                            name.wrappedValue = player
                        }
                    }
                } label: {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .foregroundColor(color)
                }
            }
            
            if isGamePoint {
                Text("🔥 נקודת ניצחון!")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.yellow)
                    .foregroundColor(.black)
                    .cornerRadius(6)
            }
            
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
                    .background(Color.secondary.opacity(0.15))
                    .cornerRadius(8)
                }
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground).opacity(0.95))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isGamePoint ? Color.yellow : color.opacity(0.6), lineWidth: isGamePoint ? 3 : 2)
        )
    }
    
    func actionLabel(for cmd: CustomVoiceCommand) -> String {
        switch cmd.actionType {
        case "addA": return "+\(cmd.pointsValue) ל\(vm.nameA)"
        case "addB": return "+\(cmd.pointsValue) ל\(vm.nameB)"
        case "undo": return "בטל מהלך אחרון"
        case "reset": return "משחק חדש"
        case "announce": return "הקרא ניקוד"
        default: return ""
        }
    }
    
    var settingsSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("שליטה בווליום (הקראה ומוזיקה)")) {
                    Toggle("הקראה קולית ברמקול", isOn: $vm.voiceFeedback)
                    
                    VStack(alignment: .leading) {
                        Text("עוצמת קול ההקראה: \(Int(vm.speechVolume * 100))%")
                            .font(.subheadline)
                        Slider(value: $vm.speechVolume, in: 0.2...1.0, step: 0.1)
                    }
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ווליום מוזיקה במכשיר (YouTube):")
                            .font(.subheadline)
                        SystemVolumeSlider()
                            .frame(height: 30)
                    }
                    
                    Button("🔊 בדוק רמקול עכשיו") {
                        vm.speak("בדיקת רמקול ראשי בעוצמה שנבחרה, שלושים נקודות ל\(vm.nameA)")
                    }
                    Button("📢 הקרא מצב ניקוד נוכחי") {
                        vm.announceCurrentScore()
                    }
                }
                
                Section(header: Text("פקודות קוליות מותאמות אישית")) {
                    VStack(spacing: 8) {
                        TextField("מילת פקודה (למשל: דאבל / סגירה)", text: $newCmdPhrase)
                            .textFieldStyle(.roundedBorder)
                        
                        Picker("פעולה לביצוע", selection: $newCmdAction) {
                            Text("הוסף נקודות ל\(vm.nameA)").tag("addA")
                            Text("הוסף נקודות ל\(vm.nameB)").tag("addB")
                            Text("הקרא ניקוד נוכחי").tag("announce")
                            Text("בטל מהלך אחרון").tag("undo")
                            Text("משחק חדש").tag("reset")
                        }
                        
                        if newCmdAction == "addA" || newCmdAction == "addB" {
                            Stepper("כמות נקודות: \(newCmdPoints)", value: $newCmdPoints, in: 5...180, step: 5)
                        }
                        
                        Button("➕ הוסף פקודה קולית") {
                            let clean = newCmdPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !clean.isEmpty {
                                vm.customCommands.append(CustomVoiceCommand(triggerPhrase: clean, actionType: newCmdAction, pointsValue: newCmdPoints))
                                newCmdPhrase = ""
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(Color.blue.opacity(0.15))
                        .cornerRadius(8)
                    }
                    
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text("🗣️ "\(cmd.triggerPhrase)"")
                                .fontWeight(.semibold)
                            Spacer()
                            Text(actionLabel(for: cmd))
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                    }
                    .onDelete { idx in
                        vm.customCommands.remove(atOffsets: idx)
                    }
                }
                
                Section(header: Text("עיצוב וצבעים")) {
                    Toggle("מצב כהה (רקע שחור / לבן)", isOn: $vm.isDarkMode)
                    
                    ColorPicker("צבע קבוצה ראשונה (\(vm.nameA))", selection: Binding(
                        get: { Color(hex: vm.colorAHex) },
                        set: { vm.colorAHex = $0.toHex() }
                    ))
                    
                    ColorPicker("צבע קבוצה שנייה (\(vm.nameB))", selection: Binding(
                        get: { Color(hex: vm.colorBHex) },
                        set: { vm.colorBHex = $0.toHex() }
                    ))
                    
                    ColorPicker("צבע רקע מותאם אישית", selection: Binding(
                        get: { vm.customBgHex.isEmpty ? (vm.isDarkMode ? .black : .white) : Color(hex: vm.customBgHex) },
                        set: { vm.customBgHex = $0.toHex() }
                    ))
                    
                    if !vm.customBgHex.isEmpty {
                        Button("אפס צבע רקע לברירת מחדל") {
                            vm.customBgHex = ""
                        }
                        .foregroundColor(.red)
                    }
                }
                
                Section(header: Text("אוטומציה חכמה למשחק")) {
                    Toggle("התראת 'נקודת ניצחון' (Game Point)", isOn: $vm.gamePointAlertEnabled)
                    if vm.gamePointAlertEnabled {
                        Stepper("התראה במרחק: \(vm.gamePointMargin) נק׳", value: $vm.gamePointMargin, in: 5...50, step: 5)
                    }
                    
                    Stepper("הקראת תוצאה כל: \(vm.autoAnnounceEveryNRounds == 0 ? "כבוי" : "\(vm.autoAnnounceEveryNRounds) סיבובים")", value: $vm.autoAnnounceEveryNRounds, in: 0...10, step: 1)
                    
                    Toggle("מצב חיסכון בסוללה (עמעום בהאזנה)", isOn: $vm.batterySaverDimming)
                }
                
                Section(header: Text("זיהוי דיבור")) {
                    Toggle("דרוש מילת התעוררות", isOn: $vm.requireWakeWord)
                    TextField("מילת התעוררות", text: $vm.wakeWord)
                }
                
                Section(header: Text("חוקי משחק")) {
                    Stepper("יעד ניצחון: \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle("עיגול אוטומטי ל-5", isOn: $vm.roundToFive)
                }
                
                Section(header: Text("רשימת שמות שחקנים קבועים")) {
                    HStack {
                        TextField("הוסף שם שחקן/זוג...", text: $newPlayerName)
                        Button("הוסף") {
                            let clean = newPlayerName.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty && !vm.savedPlayers.contains(clean) {
                                vm.savedPlayers.append(clean)
                                newPlayerName = ""
                            }
                        }
                    }
                    ForEach(vm.savedPlayers, id: \.self) { player in
                        Text(player)
                    }
                    .onDelete { idx in
                        vm.savedPlayers.remove(atOffsets: idx)
                    }
                }
            }
            .navigationTitle("הגדרות")
            .toolbar {
                Button("סגור") { showSettings = false }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
    
    var eveningHistorySheet: some View {
        NavigationView {
            List {
                if vm.eveningHistory.isEmpty {
                    Text("עדיין לא נשמרו ערבים קודמים. לחץ על 'סיים ערב' במסך הראשי כדי לשמור.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(vm.eveningHistory) { rec in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rec.date, style: .date)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("🏆 \(rec.nameA) \(rec.seriesA) - \(rec.seriesB) \(rec.nameB)")
                                .font(.headline)
                        }
                    }
                }
            }
            .navigationTitle("יומן ערבים קודמים")
            .toolbar {
                Button("סגור") { showEveningHistory = false }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
