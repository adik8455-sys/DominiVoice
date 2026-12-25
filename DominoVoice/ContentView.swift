import SwiftUI
import Speech
import AVFoundation

struct ScoreEntry: Identifiable, Codable {
    let id = UUID()
    let playerIndex: Int
    let playerName: String
    let points: Int
    let note: String
}

struct CustomVoiceCommand: Identifiable, Codable {
    let id = UUID()
    var phrase: String
    var actionType: String // "addPoints", "undo", "newGame", "readScore", "nextRound"
    var points: Int
    var targetPlayerIndex: Int
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    // 2, 3, or 4 players
    @Published var playerCount: Int = 2 {
        didSet {
            if starterIndex >= playerCount {
                starterIndex = 0
            }
        }
    }
    @Published var playerNames: [String] = ["זוג א׳", "זוג ב׳", "שחקן 3", "שחקן 4"]
    @Published var scores: [Int] = [0, 0, 0, 0]
    @Published var seriesWins: [Int] = [0, 0, 0, 0]
    @Published var seriesTotalPoints: [Int] = [0, 0, 0, 0]
    @Published var playerColors: [Color] = [.blue, .green, .orange, .purple]
    @Published var history: [ScoreEntry] = []
    
    // Saved player names list
    @Published var savedNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי"]
    @Published var newSavedNameInput: String = ""
    
    // Starter / Turn baton (5:5 starter then clockwise)
    @Published var starterIndex: Int = 0
    @Published var hasPickedFirstStarter: Bool = false
    @Published var clockwiseDirection: Bool = true
    
    // Display & Theme
    @Published var isFullScreenGame: Bool = false
    @Published var isDarkMode: Bool = true
    @Published var useCustomBgColor: Bool = false
    @Published var customBgColor: Color = Color(red: 0.1, green: 0.12, blue: 0.18)
    @Published var fullScreenCardScale: Double = 1.0
    @Published var appLanguage: String = "he" // "he", "ru", "en"
    
    // Game rules & Announcements
    @Published var targetScore: Int = 180
    @Published var roundToFive: Bool = true
    @Published var announceFiftyMilestones: Bool = true
    @Published var announcedMilestones: [Int] = [0, 0, 0, 0]
    
    // Audio & Voice
    @Published var voiceFeedback: Bool = true
    @Published var speechVolume: Float = 1.0
    @Published var duckMusicOnSpeech: Bool = true
    @Published var requireWakeWord: Bool = false
    @Published var wakeWord: String = "דומינו"
    @Published var customCommands: [CustomVoiceCommand] = []
    
    // Speech recognition state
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
    private var commandTimer: Timer?
    private var lastProcessedText: String = ""
    private var isSpeakingNow: Bool = false
    private var fanfarePlayer: AVAudioPlayer?
    
    override init() {
        super.init()
        updateRecognizerLocale()
        requestPermissions()
    }
    
    func tr(_ he: String, _ ru: String, _ en: String) -> String {
        switch appLanguage {
        case "ru": return ru
        case "en": return en
        default: return he
        }
    }
    
    func updateRecognizerLocale() {
        let localeId: String
        switch appLanguage {
        case "ru": localeId = "ru-RU"
        case "en": localeId = "en-US"
        default: localeId = "he-IL"
        }
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
        speechRecognizer?.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckMusicOnSpeech {
                opts.insert(.duckOthers)
            } else {
                opts.insert(.mixWithOthers)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: opts)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            print("AudioSession error: \(error)")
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
        guard !isSpeakingNow else { return }
        
        configureAudioSession()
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
                self.transcript = self.tr("מאזין לפקודה...", "Слушаю команду...", "Listening...")
            }
        } catch {
            transcript = tr("שגיאה במיקרופון", "Ошибка микрофона", "Mic error")
            return
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    if self.isSpeakingNow { return }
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
        transcript = tr("האזנה כבויה", "Прослушивание выключено", "Listening off")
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
        
        var text = rawText.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "׳", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Check custom commands first
        for cmd in customCommands {
            let p = cmd.phrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty && text.contains(p) {
                executeCustomCommand(cmd)
                return
            }
        }
        
        let wake = wakeWord.lowercased()
        if requireWakeWord {
            if text.contains(wake) || text.contains("דומינה") {
                isAwake = true
                text = text.replacingOccurrences(of: wake, with: "")
                    .replacingOccurrences(of: "דומינה", with: "")
                    .trimmingCharacters(in: .whitespaces)
            } else if !isAwake {
                return
            }
        }
        
        if text.isEmpty {
            speak(tr("כן?", "Да?", "Yes?"))
            return
        }
        
        // Built-in utility voice commands
        if text.contains("מה הניקוד") || text.contains("תוצאה") || text.contains("כמה כמה") || text.contains("счет") || text.contains("score") {
            readCurrentScoreOnly()
            isAwake = false
            return
        }
        
        if text.contains("מאזן") || text.contains("סדרה") || text.contains("серия") || text.contains("series") {
            readSeriesBalanceOnly()
            isAwake = false
            return
        }
        
        if text.contains("סבב חדש") || text.contains("תור הבא") || text.contains("следующий") || text.contains("next round") {
            advanceStarterBaton()
            isAwake = false
            return
        }
        
        if text.contains("בטל") || text.contains("מחק מהלך") || text.contains("отмена") || text.contains("undo") {
            undoLast()
            isAwake = false
            return
        }
        
        let (idx, pts) = extractPlayerAndPoints(from: text)
        guard pts > 0 else {
            statusDebug = tr("לא זוהה מספר", "Число не распознано", "No number detected")
            return
        }
        
        if let playerIdx = idx, playerIdx < playerCount {
            statusDebug = "\(playerNames[playerIdx]): +\(pts)"
            addScore(playerIndex: playerIdx, rawPoints: pts, note: tr("(קולי)", "(голос)", "(voice)"))
            isAwake = false
        } else {
            statusDebug = tr("זוהו \(pts) נק׳ ללא שם שחקן", "Распознано \(pts), игрок не найден", "Found \(pts) pts, no player name")
        }
    }
    
    func executeCustomCommand(_ cmd: CustomVoiceCommand) {
        switch cmd.actionType {
        case "undo":
            undoLast()
        case "newGame":
            resetCurrentGame()
        case "readScore":
            readCurrentScoreOnly()
        case "nextRound":
            advanceStarterBaton()
        default:
            let safeIdx = min(max(0, cmd.targetPlayerIndex), playerCount - 1)
            addScore(playerIndex: safeIdx, rawPoints: cmd.points, note: "(\(cmd.phrase))")
        }
    }
    
    private func extractPlayerAndPoints(from text: String) -> (Int?, Int) {
        // Combined numbers fix ("1010" -> player 0 + 10)
        if text.contains("זוג") {
            let mapCombined: [(String, Int, Int)] = [
                ("1005", 0, 5), ("1010", 0, 10), ("1015", 0, 15), ("1020", 0, 20), ("1025", 0, 25), ("1030", 0, 30), ("1035", 0, 35), ("1040", 0, 40),
                ("2005", 1, 5), ("2010", 1, 10), ("2015", 1, 15), ("2020", 1, 20), ("2025", 1, 25), ("2030", 1, 30), ("2035", 1, 35), ("2040", 1, 40)
            ]
            for item in mapCombined {
                if text.contains(item.0) {
                    return (item.1, item.2)
                }
            }
        }
        
        var detectedIdx: Int? = nil
        for i in 0..<playerCount {
            let cleanName = playerNames[i].lowercased()
                .replacingOccurrences(of: "׳", with: "")
                .replacingOccurrences(of: "'", with: "")
            let words = cleanName.components(separatedBy: .whitespaces).filter { $0.count >= 2 }
            if (!cleanName.isEmpty && text.contains(cleanName)) || words.contains(where: { text.contains($0) }) {
                detectedIdx = i
                break
            }
        }
        
        if detectedIdx == nil {
            if text.contains("זוג א") || text.contains("ראשון") || text.contains("שחקן 1") || text.contains("первый") || text.contains("first") {
                detectedIdx = 0
            } else if text.contains("זוג ב") || text.contains("שני") || text.contains("שחקן 2") || text.contains("второй") || text.contains("second") {
                detectedIdx = 1
            } else if playerCount >= 3 && (text.contains("שלישי") || text.contains("שחקן 3") || text.contains("третий") || text.contains("third")) {
                detectedIdx = 2
            } else if playerCount >= 4 && (text.contains("רביעי") || text.contains("שחקן 4") || text.contains("четвертый") || text.contains("fourth")) {
                detectedIdx = 3
            }
        }
        
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
            return (detectedIdx, valid)
        }
        
        let heWords: [(String, Int)] = [
            ("ארבעים", 40), ("שלושים וחמש", 35), ("שלושים", 30),
            ("עשרים וחמש", 25), ("עשרים", 20), ("חמש עשרה", 15),
            ("חמישה עשר", 15), ("עשר", 10), ("עשרה", 10), ("חמש", 5), ("חמישה", 5)
        ]
        for (w, v) in heWords {
            if text.contains(w) { return (detectedIdx, v) }
        }
        
        return (detectedIdx, 0)
    }
    
    // MARK: - Core Game Actions
    func addScore(playerIndex: Int, rawPoints: Int, note: String = "") {
        guard playerIndex < playerCount else { return }
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        scores[playerIndex] += finalPts
        seriesTotalPoints[playerIndex] += finalPts
        
        let name = playerNames[playerIndex]
        history.insert(ScoreEntry(playerIndex: playerIndex, playerName: name, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        
        // Check win condition
        if scores[playerIndex] >= targetScore {
            winnerName = name
            seriesWins[playerIndex] += 1
            playVictoryTrumpets()
            let winMsg = tr("ניצחון ל\(name) עם \(scores[playerIndex]) נקודות!", "Победа \(name) со счетом \(scores[playerIndex])!", "\(name) wins with \(scores[playerIndex]) points!")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                self.speak(winMsg)
            }
            showWinAlert = true
            return
        }
        
        // Check 50-point milestone
        let currentMilestone = (scores[playerIndex] / 50) * 50
        if announceFiftyMilestones && currentMilestone >= 50 && currentMilestone > announcedMilestones[playerIndex] {
            announcedMilestones[playerIndex] = currentMilestone
            let mMsg = tr("נוספו \(finalPts) ל\(name). \(name) עברו \(currentMilestone) נקודות!", "Добавлено \(finalPts) для \(name). \(name) прошли \(currentMilestone) очков!", "Added \(finalPts) to \(name). \(name) passed \(currentMilestone) points!")
            speak(mMsg)
            return
        }
        
        // Check tie
        let activeScores = Array(scores.prefix(playerCount))
        let maxVal = activeScores.max() ?? 0
        let tiedCount = activeScores.filter { $0 == maxVal && maxVal > 0 }.count
        if tiedCount >= 2 && scores[playerIndex] == maxVal {
            let tieMsg = tr("נוספו \(finalPts) ל\(name). שוויון \(maxVal) נקודות!", "Добавлено \(finalPts) для \(name). Ничья \(maxVal) очков!", "Added \(finalPts) to \(name). Tie at \(maxVal) points!")
            speak(tieMsg)
            return
        }
        
        speak(tr("נוספו \(finalPts) ל\(name)", "Добавлено \(finalPts) для \(name)", "Added \(finalPts) to \(name)"))
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        let idx = last.playerIndex
        if idx < playerCount {
            scores[idx] = max(0, scores[idx] - last.points)
            seriesTotalPoints[idx] = max(0, seriesTotalPoints[idx] - last.points)
            announcedMilestones[idx] = (scores[idx] / 50) * 50
        }
        speak(tr("בוטל מהלך אחרון", "Последний ход отменен", "Last move undone"))
    }
    
    func resetCurrentGame() {
        for i in 0..<4 {
            scores[i] = 0
            announcedMilestones[i] = 0
        }
        history.removeAll()
        hasPickedFirstStarter = false
    }
    
    func resetEntireSeries() {
        resetCurrentGame()
        for i in 0..<4 {
            seriesWins[i] = 0
            seriesTotalPoints[i] = 0
        }
        speak(tr("הסדרה אופסה", "Серия сброшена", "Series reset"))
    }
    
    // Pick initial starter (5:5)
    func setFirstStarter(index: Int) {
        guard index < playerCount else { return }
        starterIndex = index
        hasPickedFirstStarter = true
        let name = playerNames[index]
        speak(tr("\(name) מתחילים ראשונים", "\(name) начинают первыми", "\(name) start first"))
    }
    
    // Advance baton clockwise around table
    func advanceStarterBaton() {
        if !hasPickedFirstStarter {
            hasPickedFirstStarter = true
        }
        if clockwiseDirection {
            starterIndex = (starterIndex + 1) % playerCount
        } else {
            starterIndex = (starterIndex - 1 + playerCount) % playerCount
        }
        let nextName = playerNames[starterIndex]
        speak(tr("עכשיו התור להתחיל של \(nextName)", "Сейчас очередь начинать у \(nextName)", "Now it is \(nextName)'s turn to start"))
    }
    
    // Separate readout: Current game score ONLY
    func readCurrentScoreOnly() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(playerNames[i]) \(scores[i])")
        }
        let joined = parts.joined(separator: ", ")
        speak(tr("מצב הניקוד: \(joined)", "Текущий счет: \(joined)", "Current score: \(joined)"))
    }
    
    // Separate readout: Series wins balance ONLY
    func readSeriesBalanceOnly() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(playerNames[i]) \(seriesWins[i])")
        }
        let joined = parts.joined(separator: ", ")
        speak(tr("מאזן הסדרה: \(joined)", "Счет серии: \(joined)", "Series balance: \(joined)"))
    }
    
    // Read cumulative series points across all games
    func readSeriesTotalPoints() {
        var parts: [String] = []
        for i in 0..<playerCount {
            parts.append("\(playerNames[i]) \(seriesTotalPoints[i])")
        }
        let joined = parts.joined(separator: ", ")
        speak(tr("סך כל הנקודות בסדרה: \(joined)", "Всего очков за серию: \(joined)", "Total series points: \(joined)"))
    }
    
    // Saved player names management
    func addSavedName() {
        let trimmed = newSavedNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !savedNames.contains(trimmed) else { return }
        savedNames.append(trimmed)
        newSavedNameInput = ""
    }
    
    func deleteSavedName(at offsets: IndexSet) {
        savedNames.remove(atOffsets: offsets)
    }
    
    func removeSavedName(_ name: String) {
        savedNames.removeAll { $0 == name }
    }
    
    // Drag & drop reorder players
    func movePlayers(from source: IndexSet, to destination: Int) {
        playerNames.move(fromOffsets: source, toOffset: destination)
        scores.move(fromOffsets: source, toOffset: destination)
        seriesWins.move(fromOffsets: source, toOffset: destination)
        seriesTotalPoints.move(fromOffsets: source, toOffset: destination)
        playerColors.move(fromOffsets: source, toOffset: destination)
        announcedMilestones.move(fromOffsets: source, toOffset: destination)
    }
    
    // Victory trumpet fanfare synthesizer (WAV buffer in memory)
    func playVictoryTrumpets() {
        let sampleRate = 44100.0
        let notes: [(freq: Double, start: Double, dur: Double)] = [
            (523.25, 0.00, 0.14), // C5
            (659.25, 0.15, 0.14), // E5
            (783.99, 0.30, 0.14), // G5
            (1046.50, 0.46, 0.50) // C6
        ]
        let totalSamples = Int(sampleRate * 1.05)
        var pcm = [Int16](repeating: 0, count: totalSamples)
        
        for n in notes {
            let s0 = Int(n.start * sampleRate)
            let s1 = min(totalSamples, Int((n.start + n.dur) * sampleRate))
            for i in s0..<s1 {
                let t = Double(i - s0) / sampleRate
                let env = min(1.0, t * 40.0) * max(0.0, 1.0 - (t / n.dur) * 0.4)
                let wave = sin(2.0 * .pi * n.freq * t) + 0.45 * sin(4.0 * .pi * n.freq * t) + 0.2 * sin(6.0 * .pi * n.freq * t)
                let val = Int(wave * env * 12000.0)
                pcm[i] = Int16(max(-32767, min(32767, val)))
            }
        }
        
        var wavData = Data()
        let dataSize = UInt32(totalSamples * 2)
        let chunkSize = UInt32(36 + dataSize)
        wavData.append("RIFF".data(using: .ascii)!)
        wavData.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        wavData.append("WAVEfmt ".data(using: .ascii)!)
        wavData.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        wavData.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        wavData.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        wavData.append(withUnsafeBytes(of: UInt32(44100).littleEndian) { Data($0) })
        wavData.append(withUnsafeBytes(of: UInt32(88200).littleEndian) { Data($0) })
        wavData.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) })
        wavData.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) })
        wavData.append("data".data(using: .ascii)!)
        wavData.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        pcm.withUnsafeBufferPointer { ptr in
            wavData.append(Data(buffer: ptr))
        }
        
        do {
            configureAudioSession()
            fanfarePlayer = try AVAudioPlayer(data: wavData)
            fanfarePlayer?.volume = speechVolume
            fanfarePlayer?.play()
        } catch {
            AudioServicesPlaySystemSound(1025)
        }
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        
        let wasListening = isListening
        if wasListening {
            isSpeakingNow = true
            commandTimer?.invalidate()
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
            recognitionRequest?.endAudio()
            recognitionTask?.cancel()
        }
        
        configureAudioSession()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        
        let langCode: String
        switch appLanguage {
        case "ru": langCode = "ru-RU"
        case "en": langCode = "en-US"
        default: langCode = "he-IL"
        }
        
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: langCode)
        utterance.rate = 0.50
        utterance.volume = speechVolume
        utterance.preUtteranceDelay = 0.1
        synthesizer.speak(utterance)
        
        if wasListening {
            let estimatedWait = max(1.6, Double(message.count) * 0.085 + 0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + estimatedWait) {
                self.isSpeakingNow = false
                if self.isListening {
                    self.startListening()
                }
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    @State private var showResetSeriesConfirm = false
    @State private var showTotalSeriesSheet = false
    @State private var newCmdPhrase = ""
    @State private var newCmdPoints = 10
    @State private var newCmdPlayer = 0
    
    var resolvedBgColor: Color {
        if vm.useCustomBgColor {
            return vm.customBgColor
        }
        return vm.isDarkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    var resolvedTextColor: Color {
        if vm.useCustomBgColor {
            return .white
        }
        return vm.isDarkMode ? .white : .black
    }
    
    // Clockwise visual ordering around the table:
    // Top row: [0 (Top-Right in RTL), 1 (Top-Left in RTL)]
    // Bottom row: [3 (Bottom-Right in RTL), 2 (Bottom-Left in RTL)]
    // So 0 -> 1 -> 2 -> 3 moves strictly clockwise around the screen!
    var topRowIndices: [Int] {
        return [0, 1]
    }
    
    var bottomRowIndices: [Int] {
        if vm.playerCount == 3 {
            return [2]
        } else if vm.playerCount == 4 {
            return [3, 2]
        }
        return []
    }
    
    var body: some View {
        ZStack {
            resolvedBgColor.ignoresSafeArea()
            
            if vm.isFullScreenGame {
                fullScreenBoard
            } else {
                standardBoard
            }
        }
        .environment(\.layoutDirection, vm.appLanguage == "he" ? .rightToLeft : .leftToRight)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
        .sheet(isPresented: $showTotalSeriesSheet) {
            totalSeriesSheet
        }
        .alert(vm.tr("איפוס סדרה", "Сброс серии", "Reset Series"), isPresented: $showResetSeriesConfirm) {
            Button(vm.tr("אפס הכל", "Сбросить все", "Reset All"), role: .destructive) {
                vm.resetEntireSeries()
            }
            Button(vm.tr("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(vm.tr("האם לאפס את מאזן הניצחונות ואת סך הנקודות של הסדרה?", "Сбросить счет побед и общие очки серии?", "Reset series wins and total series points?"))
        }
        .alert("🏆 \(vm.tr("ניצחון!", "Победа!", "Victory!"))", isPresented: $vm.showWinAlert) {
            Button(vm.tr("משחקון חדש", "Новая игра", "New Game")) {
                vm.resetCurrentGame()
            }
        } message: {
            Text("\(vm.winnerName) \(vm.tr("הגיעו ליעד!", "достигли цели!", "reached the target!"))")
        }
    }
    
    // MARK: - Full Screen Game View
    var fullScreenBoard: some View {
        GeometryReader { geo in
            let rowCount: CGFloat = vm.playerCount > 2 ? 2.0 : 1.0
            let availableH = max(220, geo.size.height - 62)
            let cardH = (availableH / rowCount) - 8
            
            VStack(spacing: 6) {
                // Compact top bar
                HStack(spacing: 8) {
                    Button(action: { vm.isFullScreenGame = false }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                            Text(vm.tr("יציאה", "Выход", "Exit"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.85))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                    
                    Button(action: { vm.readCurrentScoreOnly() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "speaker.wave.2.fill")
                            Text(vm.tr("הקרא ניקוד", "Озвучить счет", "Read Score"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.blue.opacity(0.85))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                    
                    Button(action: { vm.advanceStarterBaton() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                            Text(vm.tr("סבב חדש", "Новый раунд", "New Round"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.orange)
                        .foregroundColor(.black)
                        .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { vm.toggleListening() }) {
                        Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.caption)
                            .padding(6)
                            .background(vm.isListening ? Color.green : Color.gray.opacity(0.5))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                
                // Clockwise table layout
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(topRowIndices, id: \.self) { idx in
                            playerCard(index: idx, compact: true, fixedHeight: cardH)
                        }
                    }
                    if !bottomRowIndices.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(bottomRowIndices, id: \.self) { idx in
                                playerCard(index: idx, compact: true, fixedHeight: cardH)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
        }
    }
    
    // MARK: - Standard View
    var standardBoard: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 12) {
                    // Top action bar: Fullscreen + Round baton + Total points
                    HStack(spacing: 8) {
                        Button(action: { vm.isFullScreenGame = true }) {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                Text(vm.tr("התחל משחק", "Начать игру", "Start Game"))
                            }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                        }
                        
                        Button(action: { vm.advanceStarterBaton() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise.circle.fill")
                                Text(vm.tr("סבב חדש", "Новый раунд", "New Round"))
                            }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(Color.orange)
                            .foregroundColor(.black)
                            .cornerRadius(10)
                        }
                        
                        Spacer()
                        
                        Button(action: { showTotalSeriesSheet = true }) {
                            HStack(spacing: 4) {
                                Image(systemName: "sum")
                                Text(vm.tr("סך נקודות", "Сумма очков", "Total Pts"))
                            }
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(Color.purple.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(10)
                        }
                    }
                    
                    // Series balance bar with dedicated readout & reset
                    VStack(spacing: 8) {
                        HStack {
                            Text("🏆 \(vm.tr("מאזן סדרה:", "Счет серии:", "Series:"))")
                                .font(.subheadline.bold())
                            ForEach(0..<vm.playerCount, id: \.self) { i in
                                Text("\(vm.playerNames[i]): \(vm.seriesWins[i])")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(vm.playerColors[i].opacity(0.25))
                                    .cornerRadius(6)
                            }
                            Spacer()
                        }
                        
                        HStack(spacing: 8) {
                            Button(action: { vm.readCurrentScoreOnly() }) {
                                Label(vm.tr("הקרא ניקוד", "Озвучить счет", "Read Score"), systemImage: "speaker.wave.2.fill")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                            
                            Button(action: { vm.readSeriesBalanceOnly() }) {
                                Label(vm.tr("הקרא מאזן סדרה", "Счет серии", "Read Series"), systemImage: "trophy.fill")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.indigo)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                            
                            Button(action: { showResetSeriesConfirm = true }) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.caption.bold())
                                    .padding(8)
                                    .background(Color.red.opacity(0.25))
                                    .foregroundColor(.red)
                                    .cornerRadius(8)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color(UIColor.secondarySystemBackground))
                    .cornerRadius(14)
                    
                    // Clockwise Table Cards
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            ForEach(topRowIndices, id: \.self) { idx in
                                playerCard(index: idx, compact: false, fixedHeight: nil)
                            }
                        }
                        if !bottomRowIndices.isEmpty {
                            HStack(spacing: 10) {
                                ForEach(bottomRowIndices, id: \.self) { idx in
                                    playerCard(index: idx, compact: false, fixedHeight: nil)
                                }
                            }
                        }
                    }
                    
                    // Voice control panel
                    VStack(spacing: 8) {
                        Button(action: { vm.toggleListening() }) {
                            HStack {
                                Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                Text(vm.isListening ? vm.tr("האזנה פעילה (לחץ להשהיה)", "Микрофон включен", "Listening Active") : vm.tr("הפעל האזנה קולית", "Включить голос", "Start Voice Control"))
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(vm.isListening ? Color.green : Color.blue)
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
                        if !vm.statusDebug.isEmpty {
                            Text(vm.statusDebug)
                                .font(.caption2)
                                .foregroundColor(.orange)
                        }
                    }
                    .padding(10)
                    .background(Color(UIColor.secondarySystemBackground))
                    .cornerRadius(14)
                    
                    // Undo & New Game
                    HStack(spacing: 10) {
                        Button(action: { vm.undoLast() }) {
                            Label(vm.tr("בטל מהלך", "Отмена", "Undo"), systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity)
                                .padding(11)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .fontWeight(.bold)
                                .cornerRadius(10)
                        }
                        
                        Button(action: { vm.resetCurrentGame() }) {
                            Label(vm.tr("משחקון חדש", "Новая игра", "New Game"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                                .padding(11)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .fontWeight(.bold)
                                .cornerRadius(10)
                        }
                    }
                    
                    // History
                    VStack(alignment: .leading, spacing: 6) {
                        Text("📜 \(vm.tr("היסטוריית ניקוד", "История очков", "Score History"))")
                            .font(.subheadline.bold())
                        ForEach(vm.history.prefix(12)) { item in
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
                    .padding(10)
                    .background(Color(UIColor.secondarySystemBackground))
                    .cornerRadius(14)
                }
                .padding(10)
            }
            .background(resolvedBgColor)
            .navigationTitle("🎲 DominoVoice")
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
        .navigationViewStyle(.stack)
    }
    
    // MARK: - Player Card
    func playerCard(index: Int, compact: Bool, fixedHeight: CGFloat?) -> some View {
        let color = vm.playerColors[index]
        let isStarter = (vm.starterIndex == index)
        let scale = compact ? vm.fullScreenCardScale : 1.0
        
        return VStack(spacing: compact ? 4 : 8) {
            // Header: Starter baton button + Name + Saved names quick menu
            HStack(spacing: 4) {
                Button(action: { vm.setFirstStarter(index: index) }) {
                    Image(systemName: isStarter ? "star.circle.fill" : "star.circle")
                        .font(.system(size: compact ? 16 : 18))
                        .foregroundColor(isStarter ? .yellow : .gray)
                }
                
                TextField(vm.tr("שם", "Имя", "Name"), text: $vm.playerNames[index])
                    .multilineTextAlignment(.center)
                    .font(.system(size: (compact ? 14 : 16) * scale, weight: .bold))
                    .padding(.vertical, 3)
                    .padding(.horizontal, 4)
                    .background(Color.black.opacity(0.18))
                    .cornerRadius(6)
                
                Menu {
                    ForEach(vm.savedNames, id: \.self) { saved in
                        Button(saved) {
                            vm.playerNames[index] = saved
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle.fill")
                        .font(.system(size: compact ? 15 : 17))
                        .foregroundColor(color)
                }
            }
            
            if isStarter {
                Text(vm.tr("🎯 מתחיל סיבוב", "🎯 Начинает раунд", "🎯 Starts Round"))
                    .font(.system(size: 10 * scale, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.yellow.opacity(0.25))
                    .foregroundColor(.yellow)
                    .cornerRadius(5)
            }
            
            Spacer(minLength: 0)
            
            // Big Score
            Text("\(vm.scores[index])")
                .font(.system(size: (compact ? 42 : 44) * scale, weight: .heavy))
                .foregroundColor(color)
                .minimumScaleFactor(0.6)
            
            Spacer(minLength: 0)
            
            // +5 to +40 buttons
            let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach([5, 10, 15, 20, 25, 30, 35, 40], id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(playerIndex: index, rawPoints: pts)
                    }
                    .font(.system(size: (compact ? 11 : 12) * scale, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, compact ? 5 : 7)
                    .background(color.opacity(0.22))
                    .foregroundColor(resolvedTextColor)
                    .cornerRadius(6)
                }
            }
        }
        .padding(compact ? 8 : 10)
        .frame(maxWidth: .infinity)
        .frame(height: fixedHeight)
        .background(Color(UIColor.secondarySystemBackground).opacity(vm.useCustomBgColor ? 0.85 : 1.0))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : color.opacity(0.6), lineWidth: isStarter ? 3 : 2)
        )
    }
    
    // MARK: - Total Series Points Sheet
    var totalSeriesSheet: some View {
        NavigationView {
            List {
                Section(header: Text(vm.tr("סך כל הנקודות שנצברו בכל המשחקים", "Всего очков за все игры серии", "Cumulative Points Across All Games"))) {
                    ForEach(0..<vm.playerCount, id: \.self) { i in
                        HStack {
                            Circle()
                                .fill(vm.playerColors[i])
                                .frame(width: 12, height: 12)
                            Text(vm.playerNames[i])
                                .font(.headline)
                            Spacer()
                            Text("\(vm.seriesTotalPoints[i])")
                                .font(.title2.bold())
                                .foregroundColor(vm.playerColors[i])
                        }
                    }
                }
                
                Section {
                    Button(action: { vm.readSeriesTotalPoints() }) {
                        Label(vm.tr("הקרא סך נקודות בקול", "Озвучить общие очки", "Read Total Points Aloud"), systemImage: "speaker.wave.2.fill")
                            .font(.headline)
                    }
                }
            }
            .navigationTitle(vm.tr("סך נקודות בסדרה", "Общие очки серии", "Series Total Points"))
            .toolbar {
                Button(vm.tr("סגור", "Закрыть", "Close")) {
                    showTotalSeriesSheet = false
                }
            }
        }
        .environment(\.layoutDirection, vm.appLanguage == "he" ? .rightToLeft : .leftToRight)
    }
    
    // MARK: - Settings Sheet
    var settingsSheet: some View {
        NavigationView {
            Form {
                // 1. Language
                Section(header: Text(vm.tr("שפה / Язык / Language", "Язык / Language", "Language"))) {
                    Picker(vm.tr("שפת האפליקציה", "Язык приложения", "App Language"), selection: $vm.appLanguage) {
                        Text("עברית").tag("he")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: vm.appLanguage) { _ in
                        vm.updateRecognizerLocale()
                    }
                }
                
                // 2. Player count & Drag-to-reorder seating
                Section(header: HStack {
                    Text(vm.tr("כמות משתתפים וסדר ישיבה (גרור לסידור)", "Игроки и порядок (перетащите)", "Players & Seating Order (Drag)"))
                    Spacer()
                    voiceHelpBtn(vm.tr("בחר 2, 3 או 4 משתתפים. גרור את השמות לפי סדר הישיבה סביב השולחן.", "Выберите 2, 3 или 4 игрока и перетащите их по порядку.", "Choose 2 to 4 players and drag names into seating order."))
                }) {
                    Picker(vm.tr("משתתפים", "Игроков", "Players"), selection: $vm.playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    
                    Toggle(vm.tr("כיוון העברת תור עם השעון", "Передача хода по часовой стрелке", "Clockwise Turn Order"), isOn: $vm.clockwiseDirection)
                    
                    ForEach(0..<vm.playerCount, id: \.self) { idx in
                        HStack {
                            Text("\(idx + 1).")
                                .foregroundColor(.secondary)
                            TextField(vm.tr("שם שחקן", "Имя игрока", "Player Name"), text: $vm.playerNames[idx])
                            ColorPicker("", selection: $vm.playerColors[idx])
                                .labelsHidden()
                        }
                    }
                    .onMove(perform: vm.movePlayers)
                }
                
                // 3. Saved player names with delete
                Section(header: HStack {
                    Text(vm.tr("שמות משתתפים שמורים (לחץ למחיקה)", "Сохраненные имена", "Saved Player Names"))
                    Spacer()
                    voiceHelpBtn(vm.tr("הוסף שמות קבועים לבחירה מהירה, או לחץ על סמל הפח כדי למחוק שם.", "Добавляйте постоянные имена или удаляйте их значком корзины.", "Add frequent names for quick pick or tap trash to delete."))
                }) {
                    HStack {
                        TextField(vm.tr("הקלד שם חדש...", "Введите новое имя...", "Enter new name..."), text: $vm.newSavedNameInput)
                        Button(action: { vm.addSavedName() }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundColor(.green)
                        }
                    }
                    
                    ForEach(vm.savedNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(action: { vm.removeSavedName(name) }) {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete(perform: vm.deleteSavedName)
                }
                
                // 4. Audio & Independent Speech Volume
                Section(header: HStack {
                    Text(vm.tr("שמע והקראה קולית", "Звук и озвучка", "Audio & Voice"))
                    Spacer()
                    voiceHelpBtn(vm.tr("שלוט בעוצמת ההקראה בנפרד מווליום המדיה בטלפון, ובחר אם להנמיך מוזיקה בזמן הקראה.", "Настройте громкость речи отдельно от громкости телефона.", "Adjust speech volume independently from phone media volume."))
                }) {
                    Toggle(vm.tr("הקראה קולית", "Голосовая озвучка", "Voice Feedback"), isOn: $vm.voiceFeedback)
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("ווליום הקראה עצמאי:", "Громкость речи:", "Speech Volume:")) \(Int(vm.speechVolume * 100))%")
                            .font(.caption)
                        Slider(value: $vm.speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    
                    Toggle(vm.tr("הנמך מוזיקה (YouTube) בזמן הקראה", "Приглушать музыку при речи", "Duck Music During Speech"), isOn: $vm.duckMusicOnSpeech)
                    
                    Button(vm.tr("🔊 בדוק עוצמת הקראה", "🔊 Проверить громкость", "🔊 Test Speech Volume")) {
                        vm.speak(vm.tr("בדיקת עוצמת הקראה עצמאית", "Проверка громкости озвучки", "Testing independent speech volume"))
                    }
                }
                
                // 5. Display, Fullscreen Scale & Background Colors
                Section(header: HStack {
                    Text(vm.tr("עיצוב, צבעי רקע ומסך מלא", "Дизайн, фон и полный экран", "Theme, Colors & Full Screen"))
                    Spacer()
                    voiceHelpBtn(vm.tr("בחר צבע רקע חופשי והתאם את גודל המשבצות במצב מסך מלא.", "Выберите любой цвет фона и размер карточек на полном экране.", "Pick any background color and adjust full screen card size."))
                }) {
                    Toggle(vm.tr("מצב לילה (רקע שחור)", "Темный фон", "Dark Mode"), isOn: $vm.isDarkMode)
                    Toggle(vm.tr("צבע רקע מותאם אישית", "Свой цвет фона", "Custom Background Color"), isOn: $vm.useCustomBgColor)
                    if vm.useCustomBgColor {
                        ColorPicker(vm.tr("בחר צבע רקע", "Выберите цвет фона", "Pick Background Color"), selection: $vm.customBgColor)
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(vm.tr("גודל משבצות במסך מלא:", "Размер карточек:", "Full Screen Card Scale:")) \(Int(vm.fullScreenCardScale * 100))%")
                            .font(.caption)
                        Slider(value: $vm.fullScreenCardScale, in: 0.75...1.35, step: 0.05)
                    }
                }
                
                // 6. Game Rules
                Section(header: HStack {
                    Text(vm.tr("חוקי משחק והתראות", "Правила игры", "Game Rules"))
                    Spacer()
                    voiceHelpBtn(vm.tr("הגדר את יעד הניצחון והתראה קולית אוטומטית כל 50 נקודות.", "Установите цель победы и уведомления каждые 50 очков.", "Set target score and automatic 50-point announcements."))
                }) {
                    Stepper("\(vm.tr("יעד ניצחון:", "Цель победы:", "Target Score:")) \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle(vm.tr("עיגול אוטומטי לכפולות 5", "Округление до 5", "Round to 5"), isOn: $vm.roundToFive)
                    Toggle(vm.tr("עדכון קולי כל 50 נקודות", "Озвучка каждые 50 очков", "Announce Every 50 Points"), isOn: $vm.announceFiftyMilestones)
                    Toggle(vm.tr("דרוש מילת התעוררות", "Слово активации", "Require Wake Word"), isOn: $vm.requireWakeWord)
                    if vm.requireWakeWord {
                        TextField(vm.tr("מילת התעוררות", "Слово активации", "Wake Word"), text: $vm.wakeWord)
                    }
                }
                
                // 7. Custom Voice Commands
                Section(header: HStack {
                    Text(vm.tr("פקודות קוליות מותאמות אישית", "Свои голосовые команды", "Custom Voice Commands"))
                    Spacer()
                    voiceHelpBtn(vm.tr("הוסף מילת קיצור שמוסיפה נקודות אוטומטית לשחקן שתבחר.", "Добавьте голосовую команду для быстрого начисления очков.", "Add a custom phrase that awards points automatically."))
                }) {
                    TextField(vm.tr("מילת פקודה (למשל: דאבל)", "Фраза (например: дубль)", "Command phrase"), text: $newCmdPhrase)
                    Stepper("\(vm.tr("נקודות:", "Очки:", "Points:")) +\(newCmdPoints)", value: $newCmdPoints, in: 5...100, step: 5)
                    Picker(vm.tr("למי להוסיף:", "Кому:", "Target:"), selection: $newCmdPlayer) {
                        ForEach(0..<vm.playerCount, id: \.self) { i in
                            Text(vm.playerNames[i]).tag(i)
                        }
                    }
                    Button(vm.tr("הוסף פקודה", "Добавить команду", "Add Command")) {
                        let clean = newCmdPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        vm.customCommands.append(CustomVoiceCommand(phrase: clean, actionType: "addPoints", points: newCmdPoints, targetPlayerIndex: newCmdPlayer))
                        newCmdPhrase = ""
                    }
                    
                    ForEach(vm.customCommands) { cmd in
                        HStack {
                            Text(""\(cmd.phrase)" -> +\(cmd.points)")
                            Spacer()
                            Button(action: {
                                vm.customCommands.removeAll { $0.id == cmd.id }
                            }) {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(vm.tr("הגדרות", "Настройки", "Settings"))
            .toolbar {
                Button(vm.tr("סגור", "Закрыть", "Close")) {
                    showSettings = false
                }
            }
        }
        .environment(\.layoutDirection, vm.appLanguage == "he" ? .rightToLeft : .leftToRight)
    }
    
    func voiceHelpBtn(_ explanation: String) -> some View {
        Button(action: { vm.speak(explanation) }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .font(.body)
                .foregroundColor(.blue)
        }
        .buttonStyle(.borderless)
    }
}
