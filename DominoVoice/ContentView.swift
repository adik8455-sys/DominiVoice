import SwiftUI
import AVFoundation
import Speech

// MARK: - Models
struct SavedSeries: Identifiable, Codable {
    var id = UUID()
    var title: String
    var date: Date
    var playerCount: Int
    var names: [String]
    var seriesWins: [Int]
    var seriesTotalPoints: [Int]
    var currentScores: [Int]
}

struct ScoreAction: Identifiable {
    let id = UUID()
    let playerIndex: Int
    let pointsAdded: Int
    let previousScore: Int
    let previousStarter: Int
}

struct CustomVoiceCommand: Identifiable, Codable {
    var id = UUID()
    var phrase: String
    var actionType: String // "add5", "add10", "add15", "add20", "readScore", "newRound"
    var targetPlayerIndex: Int
}

// MARK: - Audio & Speech Manager
class DominoAudioManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, SFSpeechRecognizerDelegate {
    @Published var isListening = false
    @Published var recognizedText = ""
    @Published var lastError = ""
    
    private let synthesizer = AVSpeechSynthesizer()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var commandTimer: Timer?
    private var lastProcessedText = ""
    private var resumeListeningAfterSpeech = false
    
    var onVoiceCommand: ((String) -> Void)?
    
    // Settings bound via callbacks/properties
    var speechVolume: Float = 1.0
    var duckBackgroundAudio: Bool = true
    var appLanguage: String = "he"
    
    override init() {
        super.init()
        synthesizer.delegate = self
        configureAudioSessionForPlayback()
    }
    
    func updateLanguage(_ lang: String) {
        self.appLanguage = lang
        let localeId: String
        switch lang {
        case "ru": localeId = "ru-RU"
        case "en": localeId = "en-US"
        default: localeId = "he-IL"
        }
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
        speechRecognizer?.delegate = self
    }
    
    func configureAudioSessionForPlayback() {
        let session = AVAudioSession.sharedInstance()
        do {
            var options: AVAudioSession.CategoryOptions = [.mixWithOthers]
            if duckBackgroundAudio {
                options.insert(.duckOthers)
            }
            try session.setCategory(.playback, mode: .default, options: options)
            try session.setActive(true)
        } catch {
            print("Audio session playback error: \(error)")
        }
    }
    
    func configureAudioSessionForListening() {
        let session = AVAudioSession.sharedInstance()
        do {
            var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .mixWithOthers, .allowBluetooth]
            if duckBackgroundAudio {
                options.insert(.duckOthers)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true)
        } catch {
            print("Audio session record error: \(error)")
        }
    }
    
    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        if isListening {
            resumeListeningAfterSpeech = true
            stopListeningInternal()
        }
        
        configureAudioSessionForPlayback()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        
        let utterance = AVSpeechUtterance(string: text)
        switch appLanguage {
        case "ru": utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        case "en": utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        default: utterance.voice = AVSpeechSynthesisVoice(language: "he-IL")
        }
        utterance.volume = max(0.05, min(1.0, speechVolume))
        utterance.rate = 0.50
        utterance.preUtteranceDelay = 0.15
        synthesizer.speak(utterance)
    }
    
    func playVictoryFanfare() {
        AudioServicesPlaySystemSound(1025)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            AudioServicesPlaySystemSound(1026)
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Release ducking immediately so YouTube returns to normal volume without stopping
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        
        if resumeListeningAfterSpeech {
            resumeListeningAfterSpeech = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.startListening()
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try? session.setActive(true)
            }
        }
    }
    
    func toggleListening() {
        if isListening {
            resumeListeningAfterSpeech = false
            stopListeningInternal()
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        } else {
            requestPermissionsAndStart()
        }
    }
    
    private func requestPermissionsAndStart() {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            DispatchQueue.main.async {
                if authStatus == .authorized {
                    AVAudioSession.sharedInstance().requestRecordPermission { granted in
                        DispatchQueue.main.async {
                            if granted {
                                self.startListening()
                            } else {
                                self.lastError = "Mic permission denied"
                            }
                        }
                    }
                } else {
                    self.lastError = "Speech permission denied"
                }
            }
        }
    }
    
    func startListening() {
        stopListeningInternal()
        updateLanguage(appLanguage)
        configureAudioSessionForListening()
        
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            lastError = "Speech recognizer unavailable"
            return
        }
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        lastProcessedText = ""
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            self.recognitionRequest?.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            isListening = true
        } catch {
            lastError = error.localizedDescription
            return
        }
        
        recognitionTask = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.recognizedText = text
                    self.scheduleCommandEvaluation(text)
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                DispatchQueue.main.async {
                    if self.isListening {
                        self.startListening()
                    }
                }
            }
        }
    }
    
    private func scheduleCommandEvaluation(_ text: String) {
        commandTimer?.invalidate()
        commandTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && cleaned != self.lastProcessedText {
                self.lastProcessedText = cleaned
                self.onVoiceCommand?(cleaned)
                if self.isListening {
                    self.startListening()
                }
            }
        }
    }
    
    func stopListeningInternal() {
        commandTimer?.invalidate()
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
    }
}

// MARK: - Color Hex Helper
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 6: (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (255, 30, 30, 35)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
    
    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

// MARK: - Main ContentView
struct ContentView: View {
    @StateObject private var audioManager = DominoAudioManager()
    
    // Persistent Settings & Series State
    @AppStorage("appLanguage") private var appLanguage: String = "he"
    @AppStorage("playerCount") private var playerCount: Int = 2
    @AppStorage("targetScore") private var targetScore: Int = 100
    @AppStorage("speechVolume") private var speechVolume: Double = 1.0
    @AppStorage("duckBackgroundAudio") private var duckBackgroundAudio: Bool = true
    @AppStorage("announceEvery50") private var announceEvery50: Bool = true
    @AppStorage("keepScreenAwake") private var keepScreenAwake: Bool = true
    @AppStorage("clockwiseTurn") private var clockwiseTurn: Bool = true
    
    // Styling & Sizing
    @AppStorage("darkMode") private var darkMode: Bool = true
    @AppStorage("useCustomBgColor") private var useCustomBgColor: Bool = false
    @AppStorage("customBgHex") private var customBgHex: String = "121826"
    @AppStorage("useCustomCardBg") private var useCustomCardBg: Bool = false
    @AppStorage("customCardBgHex") private var customCardBgHex: String = "1E293B"
    @AppStorage("useCustomScoreColor") private var useCustomScoreColor: Bool = false
    @AppStorage("scoreTextHex") private var scoreTextHex: String = "FFFFFF"
    @AppStorage("scoreFontScale") private var scoreFontScale: Double = 1.0
    @AppStorage("fullScreenCardScale") private var fullScreenCardScale: Double = 1.0
    
    // Persisted Active Series Data
    @AppStorage("savedPlayerNamesData") private var savedPlayerNamesData: Data = Data()
    @AppStorage("savedPresetNamesData") private var savedPresetNamesData: Data = Data()
    @AppStorage("savedSeriesWinsData") private var savedSeriesWinsData: Data = Data()
    @AppStorage("savedSeriesTotalData") private var savedSeriesTotalData: Data = Data()
    @AppStorage("savedCurrentScoresData") private var savedCurrentScoresData: Data = Data()
    @AppStorage("savedPlayerColorsData") private var savedPlayerColorsData: Data = Data()
    @AppStorage("archivedSeriesData") private var archivedSeriesData: Data = Data()
    @AppStorage("customCommandsData") private var customCommandsData: Data = Data()
    
    // Live Game State
    @State private var playerNames: [String] = ["זוג א", "זוג ב", "שחקן ג", "שחקן ד"]
    @State private var presetNames: [String] = ["זוג א", "זוג ב", "ניצן", "עדי", "דני", "יוסי"]
    @State private var seriesWins: [Int] = [0, 0, 0, 0]
    @State private var seriesTotalPoints: [Int] = [0, 0, 0, 0]
    @State private var scores: [Int] = [0, 0, 0, 0]
    @State private var playerColorHexes: [String] = ["3B82F6", "EF4444", "10B981", "F59E0B"]
    @State private var starterIndex: Int = 0
    @State private var history: [ScoreAction] = []
    
    // UI Sheets & Alerts
    @State private var isFullScreenGame: Bool = false
    @State private var showSettings: Bool = false
    @State private var showSeriesSheet: Bool = false
    @State private var showResetSeriesAlert: Bool = false
    @State private var showNewGameAlert: Bool = false
    @State private var winnerAnnouncement: String? = nil
    @State private var newPresetName: String = ""
    @State private var newSeriesTitle: String = ""
    @State private var archivedSeries: [SavedSeries] = []
    @State private var customCommands: [CustomVoiceCommand] = []
    @State private var newCmdPhrase: String = ""
    @State private var newCmdAction: String = "add10"
    @State private var newCmdPlayer: Int = 0
    
    private let pointButtons = [5, 10, 15, 20, 25, 30, 35, 40]
    
    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack {
                backgroundColor.ignoresSafeArea()
                
                if isFullScreenGame {
                    fullScreenGameView(geo: geo, isLandscape: isLandscape)
                } else {
                    standardGameView(geo: geo, isLandscape: isLandscape)
                }
            }
            .environment(\.layoutDirection, appLanguage == "he" ? .rightToLeft : .leftToRight)
        }
        .onAppear {
            loadPersistedState()
            syncAudioSettings()
            updateIdleTimer()
            audioManager.onVoiceCommand = { text in
                handleVoiceCommand(text)
            }
        }
        .onChange(of: isFullScreenGame) { _ in updateIdleTimer() }
        .onChange(of: keepScreenAwake) { _ in updateIdleTimer() }
        .onChange(of: speechVolume) { _ in syncAudioSettings() }
        .onChange(of: duckBackgroundAudio) { _ in syncAudioSettings() }
        .onChange(of: appLanguage) { _ in syncAudioSettings() }
        .sheet(isPresented: $showSettings) {
            settingsSheetView
        }
        .sheet(isPresented: $showSeriesSheet) {
            seriesArchiveSheetView
        }
        .alert(tr("איפוס סדרה", "Сброс серии", "Reset Series"), isPresented: $showResetSeriesAlert) {
            Button(tr("אפס הכל", "Сбросить всё", "Reset All"), role: .destructive) {
                resetSeriesCompletely()
            }
            Button(tr("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("האם לאפס את מאזן הניצחונות, סך הנקודות המצטבר והמשחק הנוכחי?",
                    "Сбросить счёт побед, общие очки серии и текущую игру?",
                    "Reset series wins, total series points, and current game?"))
        }
        .alert(tr("משחקון חדש", "Новая игра", "New Game"), isPresented: $showNewGameAlert) {
            Button(tr("התחל משחקון חדש", "Начать новую игру", "Start New Game"), role: .destructive) {
                startNewGameRound()
            }
            Button(tr("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("הניקוד הנוכחי יתאפס ל-0 ותוכל לבחור מחדש מי פותח (5:5).",
                    "Текущий счёт обнулится, и вы сможете выбрать начинающего (5:5).",
                    "Current scores will reset to 0 so you can pick the 5:5 starter."))
        }
        .alert(winnerAnnouncement ?? "", isPresented: Binding(
            get: { winnerAnnouncement != nil },
            set: { if !$0 { winnerAnnouncement = nil } }
        )) {
            Button(tr("משחקון חדש", "Новая игра", "New Game")) {
                winnerAnnouncement = nil
                startNewGameRound()
            }
            Button(tr("המשך", "Продолжить", "Continue"), role: .cancel) {
                winnerAnnouncement = nil
            }
        }
    }
    
    // MARK: - Computed Colors & Helpers
    private var backgroundColor: Color {
        if useCustomBgColor {
            return Color(hex: customBgHex)
        }
        return darkMode ? Color(hex: "0F172A") : Color(hex: "F1F5F9")
    }
    
    private var primaryTextColor: Color {
        if useCustomBgColor {
            return .white
        }
        return darkMode ? .white : Color(hex: "0F172A")
    }
    
    private func cardBackgroundColor(for index: Int) -> Color {
        if useCustomCardBg {
            return Color(hex: customCardBgHex)
        }
        return darkMode ? Color(hex: "1E293B") : .white
    }
    
    private func scoreColor(for index: Int) -> Color {
        if useCustomScoreColor {
            return Color(hex: scoreTextHex)
        }
        return Color(hex: playerColorHexes[index])
    }
    
    private func tr(_ he: String, _ ru: String, _ en: String) -> String {
        switch appLanguage {
        case "ru": return ru
        case "en": return en
        default: return he
        }
    }
    
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isFullScreenGame || keepScreenAwake || audioManager.isListening
    }
    
    private func syncAudioSettings() {
        audioManager.speechVolume = Float(speechVolume)
        audioManager.duckBackgroundAudio = duckBackgroundAudio
        audioManager.updateLanguage(appLanguage)
    }
    
    // MARK: - Clockwise Seat Order Helper
    // Visual order around table (RTL: Top-Right=0, Top-Left=1, Bottom-Left=2, Bottom-Right=3)
    private func visualGridIndices() -> [Int] {
        if playerCount == 2 {
            return [0, 1]
        } else if playerCount == 3 {
            return [0, 1, 2]
        } else {
            // Top row: [0, 1], Bottom row: [3, 2] so clockwise 0 -> 1 -> 2 -> 3 goes around the table!
            return [0, 1, 3, 2]
        }
    }
    
    private func advanceStarterTurn(announce: Bool = true) {
        if clockwiseTurn {
            starterIndex = (starterIndex + 1) % playerCount
        } else {
            starterIndex = (starterIndex - 1 + playerCount) % playerCount
        }
        let starterName = playerNames[starterIndex]
        if announce {
            let msg: String
            switch appLanguage {
            case "ru": msg = "Сейчас очередь начинать у \(starterName)"
            case "en": msg = "Now it is \(starterName)'s turn to start"
            default: msg = "עכשיו התור להתחיל של \(starterName)"
            }
            audioManager.speak(msg)
        }
    }
    
    // MARK: - Standard Game View
    private func standardGameView(geo: GeometryProxy, isLandscape: Bool) -> some View {
        VStack(spacing: 10) {
            // Top Header Bar
            HStack(spacing: 8) {
                Button(action: { isFullScreenGame = true }) {
                    Label(tr("התחל משחק", "Начать игру", "Start Game"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                
                Button(action: { showSeriesSheet = true }) {
                    Label(tr("סדרות", "Серии", "Series"), systemImage: "folder.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.indigo)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                
                Spacer()
                
                Button(action: { showNewGameAlert = true }) {
                    Image(systemName: "arrow.counterclockwise.circle.fill")
                        .font(.title2)
                        .foregroundColor(.orange)
                }
                
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                        .font(.title2)
                        .foregroundColor(primaryTextColor)
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
            
            // Series Balance & Starter Banner
            VStack(spacing: 6) {
                HStack {
                    Text(tr("מאזן סדרה:", "Счёт серии:", "Series:"))
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    
                    ForEach(0..<playerCount, id: \.self) { idx in
                        Text("\(playerNames[idx]): \(seriesWins[idx])")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(hex: playerColorHexes[idx]).opacity(0.22))
                            .foregroundColor(primaryTextColor)
                            .cornerRadius(6)
                    }
                    
                    Spacer()
                    
                    Button(action: readSeriesBalance) {
                        Image(systemName: "trophy.fill")
                            .foregroundColor(.yellow)
                            .padding(6)
                            .background(Color.yellow.opacity(0.2))
                            .clipShape(Circle())
                    }
                    
                    Button(action: readTotalSeriesPoints) {
                        Image(systemName: "sum")
                            .font(.caption.bold())
                            .foregroundColor(.cyan)
                            .padding(6)
                            .background(Color.cyan.opacity(0.2))
                            .clipShape(Circle())
                    }
                }
                
                // Turn / New Round Bar
                HStack(spacing: 8) {
                    Image(systemName: "star.fill")
                        .foregroundColor(.yellow)
                    Text("\(tr("פותח:", "Начинает:", "Starter:")) \(playerNames[starterIndex])")
                        .font(.subheadline.bold())
                        .foregroundColor(primaryTextColor)
                    
                    Spacer()
                    
                    Button(action: { clockwiseTurn.toggle() }) {
                        Image(systemName: clockwiseTurn ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.caption.bold())
                            .padding(6)
                            .background(Color.gray.opacity(0.25))
                            .foregroundColor(primaryTextColor)
                            .clipShape(Circle())
                    }
                    
                    Button(action: { advanceStarterTurn(announce: true) }) {
                        Label(tr("סבב חדש", "Новый раунд", "New Round"), systemImage: "forward.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
            }
            .padding(.horizontal)
            
            // Player Cards Grid
            ScrollView {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: isLandscape && playerCount > 2 ? 2 : (playerCount == 2 && isLandscape ? 2 : (playerCount > 2 ? 2 : 1)))
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(visualGridIndices(), id: \.self) { idx in
                        playerCardView(index: idx, compact: false)
                    }
                }
                .padding(.horizontal)
            }
            
            // Bottom Action Bar (Voice, Read Score, Undo)
            HStack(spacing: 10) {
                Button(action: { audioManager.toggleListening() }) {
                    HStack {
                        Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                        Text(audioManager.isListening ? tr("מאזין...", "Слушаю...", "Listening...") : tr("פקודה קולית", "Голос", "Voice"))
                            .font(.subheadline.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(audioManager.isListening ? Color.red : Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
                
                Button(action: readCurrentScoresOnly) {
                    HStack {
                        Image(systemName: "speaker.wave.2.fill")
                        Text(tr("הקרא ניקוד", "Озвучить счёт", "Read Score"))
                            .font(.subheadline.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.teal)
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
                
                Button(action: undoLastAction) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(history.isEmpty ? Color.gray.opacity(0.3) : Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                .disabled(history.isEmpty)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }
    
    // MARK: - Full Screen Game View (Keeps Screen Awake + Undo + Compact Controls + Auto Landscape Fit)
    private func fullScreenGameView(geo: GeometryProxy, isLandscape: Bool) -> some View {
        let topBarHeight: CGFloat = 44
        let availableHeight = max(200, geo.size.height - topBarHeight - 16)
        let rowsCount: CGFloat = (playerCount <= 2 && isLandscape) ? 1 : 2
        let computedCardHeight = (availableHeight / rowsCount) - 8
        
        return VStack(spacing: 6) {
            // Compact Top Control Strip
            HStack(spacing: 8) {
                Button(action: { isFullScreenGame = false }) {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark.circle.fill")
                        Text(tr("יציאה", "Выход", "Exit"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.85))
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                
                Button(action: readCurrentScoresOnly) {
                    HStack(spacing: 4) {
                        Image(systemName: "speaker.wave.2.fill")
                        Text(tr("הקרא ניקוד", "Счёт", "Read Score"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.teal)
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                
                Button(action: undoLastAction) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                        Text(tr("בטל", "Отмена", "Undo"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(history.isEmpty ? Color.gray.opacity(0.35) : Color.orange)
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                .disabled(history.isEmpty)
                
                Spacer()
                
                Button(action: { advanceStarterTurn(announce: true) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "forward.fill")
                        Text("\(tr("סבב חדש", "Раунд", "Next")) (\(playerNames[starterIndex]))")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                
                Button(action: { audioManager.toggleListening() }) {
                    Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.caption.bold())
                        .padding(7)
                        .background(audioManager.isListening ? Color.red : Color.blue.opacity(0.8))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
            }
            .frame(height: topBarHeight)
            .padding(.horizontal, 10)
            
            // Auto-Fitted Grid of Player Cards
            let cols = (playerCount <= 2 && !isLandscape) ? 1 : 2
            let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: cols)
            
            LazyVGrid(columns: gridColumns, spacing: 8) {
                ForEach(visualGridIndices(), id: \.self) { idx in
                    playerCardView(index: idx, compact: true, maxCardHeight: computedCardHeight, isLandscape: isLandscape)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }
    
    // MARK: - Player Card Component
    private func playerCardView(index: Int, compact: Bool, maxCardHeight: CGFloat? = nil, isLandscape: Bool = false) -> some View {
        let pColor = Color(hex: playerColorHexes[index])
        let isStarter = (starterIndex == index)
        let baseFontSize: CGFloat = compact ? (playerCount == 2 ? 64 : (isLandscape ? 38 : 48)) : 52
        let finalScoreSize = baseFontSize * CGFloat(scoreFontScale) * (compact ? CGFloat(fullScreenCardScale) : 1.0)
        
        return VStack(spacing: compact ? (isLandscape ? 4 : 6) : 10) {
            // Card Header: Name + Preset Picker + Starter Star
            HStack(spacing: 6) {
                Button(action: {
                    starterIndex = index
                }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .foregroundColor(isStarter ? .yellow : .gray)
                        .font(compact ? .subheadline : .headline)
                }
                
                TextField(tr("שם", "Имя", "Name"), text: Binding(
                    get: { playerNames[index] },
                    set: {
                        playerNames[index] = $0
                        savePersistedState()
                    }
                ))
                .font(compact ? .headline.bold() : .title3.bold())
                .foregroundColor(primaryTextColor)
                .lineLimit(1)
                
                // Quick Preset Name Menu
                if !presetNames.isEmpty {
                    Menu {
                        ForEach(presetNames, id: \.self) { name in
                            Button(name) {
                                playerNames[index] = name
                                savePersistedState()
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(pColor)
                    }
                }
                
                Spacer()
                
                Text("\(tr("סדרה:", "Серия:", "W:")) \(seriesWins[index])")
                    .font(.caption.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(pColor.opacity(0.2))
                    .foregroundColor(primaryTextColor)
                    .cornerRadius(6)
            }
            
            Spacer(minLength: 0)
            
            // Big Score Display
            Text("\(scores[index])")
                .font(.system(size: finalScoreSize, weight: .black, design: .rounded))
                .foregroundColor(scoreColor(for: index))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            
            Spacer(minLength: 0)
            
            // 8 Point Buttons (+5 to +40 in 2 rows of 4)
            let btnCols = Array(repeating: GridItem(.flexible(), spacing: 5), count: 4)
            LazyVGrid(columns: btnCols, spacing: 5) {
                ForEach(pointButtons, id: \.self) { pts in
                    Button(action: {
                        addPoints(pts, to: index)
                    }) {
                        Text("+\(pts)")
                            .font(.system(size: compact ? (isLandscape ? 12 : 14) : 15, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, compact ? (isLandscape ? 4 : 6) : 8)
                            .background(pColor.opacity(0.88))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
            }
        }
        .padding(compact ? (isLandscape ? 8 : 10) : 14)
        .frame(height: maxCardHeight)
        .background(cardBackgroundColor(for: index))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isStarter ? Color.yellow : pColor, lineWidth: isStarter ? 3 : 2)
        )
    }
    
    // MARK: - Core Game Logic
    private func addPoints(_ points: Int, to index: Int) {
        guard index >= 0 && index < playerCount else { return }
        let oldScore = scores[index]
        let newScore = oldScore + points
        
        history.append(ScoreAction(playerIndex: index, pointsAdded: points, previousScore: oldScore, previousStarter: starterIndex))
        scores[index] = newScore
        seriesTotalPoints[index] += points
        savePersistedState()
        
        let pName = playerNames[index]
        
        // Check for Tie announcement in 2-player/team mode
        if playerCount == 2 && scores[0] == scores[1] && scores[0] > 0 {
            let tieMsg: String
            switch appLanguage {
            case "ru": tieMsg = "Ничья! По \(newScore) очков"
            case "en": tieMsg = "It's a tie at \(newScore) points!"
            default: tieMsg = "תיקו! \(newScore) נקודות לכל צד"
            }
            audioManager.speak(tieMsg)
            return
        }
        
        // Check for Victory
        if newScore >= targetScore {
            seriesWins[index] += 1
            savePersistedState()
            audioManager.playVictoryFanfare()
            
            let winMsg: String
            switch appLanguage {
            case "ru": winMsg = "Победа! \(pName) выиграли со счётом \(newScore)"
            case "en": winMsg = "Victory! \(pName) wins with \(newScore) points"
            default: winMsg = "ניצחון! \(pName) ניצחו עם \(newScore) נקודות"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                audioManager.speak(winMsg)
            }
            winnerAnnouncement = winMsg
            return
        }
        
        // Check every 50 points milestone
        if announceEvery50 && (newScore / 50) > (oldScore / 50) {
            let milestone = (newScore / 50) * 50
            let scoreSummary = (0..<playerCount).map { "\(playerNames[$0]) \(scores[$0])" }.joined(separator: ", ")
            let msg: String
            switch appLanguage {
            case "ru": msg = "\(pName) перешли рубеж \(milestone). Счёт: \(scoreSummary)"
            case "en": msg = "\(pName) passed \(milestone) points. Score: \(scoreSummary)"
            default: msg = "\(pName) עברו את \(milestone) הנקודות. מצב הניקוד: \(scoreSummary)"
            }
            audioManager.speak(msg)
            return
        }
        
        // Standard point confirmation
        let addMsg: String
        switch appLanguage {
        case "ru": addMsg = "\(pName) плюс \(points), всего \(newScore)"
        case "en": addMsg = "\(pName) plus \(points), total \(newScore)"
        default: addMsg = "נוספו \(points) נקודות ל\(pName), סך הכל \(newScore)"
        }
        audioManager.speak(addMsg)
    }
    
    private func undoLastAction() {
        guard let last = history.popLast() else { return }
        scores[last.playerIndex] = last.previousScore
        seriesTotalPoints[last.playerIndex] = max(0, seriesTotalPoints[last.playerIndex] - last.pointsAdded)
        starterIndex = last.previousStarter
        savePersistedState()
        audioManager.speak(tr("הפעולה האחרונה בוטלה", "Последнее действие отменено", "Last action undone"))
    }
    
    private func readCurrentScoresOnly() {
        let summary = (0..<playerCount).map { "\(playerNames[$0]): \(scores[$0])" }.joined(separator: ". ")
        let prefix = tr("מצב הניקוד: ", "Текущий счёт: ", "Current score: ")
        audioManager.speak(prefix + summary)
    }
    
    private func readSeriesBalance() {
        let summary = (0..<playerCount).map { "\(playerNames[$0]): \(seriesWins[$0])" }.joined(separator: ". ")
        let prefix = tr("מאזן הסדרה: ", "Счёт серии: ", "Series balance: ")
        audioManager.speak(prefix + summary)
    }
    
    private func readTotalSeriesPoints() {
        let summary = (0..<playerCount).map { "\(playerNames[$0]): \(seriesTotalPoints[$0])" }.joined(separator: ". ")
        let prefix = tr("סך כל הנקודות בסדרה: ", "Всего очков в серии: ", "Total points in series: ")
        audioManager.speak(prefix + summary)
    }
    
    private func startNewGameRound() {
        scores = [0, 0, 0, 0]
        history.removeAll()
        starterIndex = 0
        savePersistedState()
        audioManager.speak(tr("משחקון חדש התחיל, בחרו מי פותח", "Новая игра началась, выберите начинающего", "New game started, select who opens"))
    }
    
    private func resetSeriesCompletely() {
        scores = [0, 0, 0, 0]
        seriesWins = [0, 0, 0, 0]
        seriesTotalPoints = [0, 0, 0, 0]
        history.removeAll()
        starterIndex = 0
        savePersistedState()
        audioManager.speak(tr("הסדרה אופסה לחלוטין", "Серия полностью сброшена", "Series completely reset"))
    }
    
    // MARK: - Voice Command Parser
    private func handleVoiceCommand(_ rawText: String) {
        let cleaned = rawText
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "נקודות", with: "")
            .replacingOccurrences(of: "очков", with: "")
            .replacingOccurrences(of: "points", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Check custom user commands first
        for cmd in customCommands {
            if !cmd.phrase.isEmpty && cleaned.contains(cmd.phrase) {
                executeCustomCommand(cmd)
                return
            }
        }
        
        // Check Read Score
        if cleaned.contains("מצב") || cleaned.contains("ניקוד") || cleaned.contains("סך הכל") || cleaned.contains("счёт") || cleaned.contains("score") {
            readCurrentScoresOnly()
            return
        }
        
        // Check New Round / Next Turn
        if cleaned.contains("סבב") || cleaned.contains("תור") || cleaned.contains("раунд") || cleaned.contains("round") {
            advanceStarterTurn(announce: true)
            return
        }
        
        // Extract points number
        let points = extractPoints(from: cleaned)
        guard points > 0 else { return }
        
        // Match target player by custom name or position keyword
        var targetIdx: Int? = nil
        for i in 0..<playerCount {
            let name = playerNames[i].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty && cleaned.contains(name) {
                targetIdx = i
                break
            }
        }
        
        if targetIdx == nil {
            if cleaned.contains("ראשון") || cleaned.contains("א") || cleaned.contains("перв") || cleaned.contains("first") || cleaned.contains("one") {
                targetIdx = 0
            } else if cleaned.contains("שני") || cleaned.contains("ב") || cleaned.contains("втор") || cleaned.contains("second") || cleaned.contains("two") {
                targetIdx = 1
            } else if playerCount >= 3 && (cleaned.contains("שלישי") || cleaned.contains("ג") || cleaned.contains("трет") || cleaned.contains("third")) {
                targetIdx = 2
            } else if playerCount >= 4 && (cleaned.contains("רביעי") || cleaned.contains("ד") || cleaned.contains("четверт") || cleaned.contains("fourth")) {
                targetIdx = 3
            }
        }
        
        if let idx = targetIdx {
            addPoints(points, to: idx)
        }
    }
    
    private func extractPoints(from text: String) -> Int {
        let numbers = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let firstNum = numbers.first, firstNum > 0 {
            return firstNum
        }
        if text.contains("חמש") || text.contains("пять") || text.contains("five") { return 5 }
        if text.contains("עשרים") || text.contains("двадцать") || text.contains("twenty") { return 20 }
        if text.contains("עשר") || text.contains("десять") || text.contains("ten") { return 10 }
        if text.contains("שלושים") || text.contains("тридцать") || text.contains("thirty") { return 30 }
        if text.contains("ארבעים") || text.contains("сорок") || text.contains("forty") { return 40 }
        return 0
    }
    
    private func executeCustomCommand(_ cmd: CustomVoiceCommand) {
        switch cmd.actionType {
        case "add5": addPoints(5, to: cmd.targetPlayerIndex)
        case "add10": addPoints(10, to: cmd.targetPlayerIndex)
        case "add15": addPoints(15, to: cmd.targetPlayerIndex)
        case "add20": addPoints(20, to: cmd.targetPlayerIndex)
        case "readScore": readCurrentScoresOnly()
        case "newRound": advanceStarterTurn(announce: true)
        default: break
        }
    }
    
    // MARK: - Settings Sheet (With Drag-to-Reorder Players, Delete Presets, Colors, Voice Help)
    private var settingsSheetView: some View {
        NavigationView {
            Form {
                // 1. Language & Game Mode
                Section(header: settingHeader(tr("שפה ומצב משחק", "Язык и режим игры", "Language & Game Mode"),
                                              help: tr("בחרו את שפת הממשק וההקראה, ואת מספר המשתתפים משתיים עד ארבע",
                                                       "Выберите язык интерфейса и озвучки, а также количество игроков от двух до четырёх",
                                                       "Select app and voice language, and player count from 2 to 4"))) {
                    Picker(tr("שפת אפליקציה", "Язык", "Language"), selection: $appLanguage) {
                        Text("עברית").tag("he")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }
                    .pickerStyle(.segmented)
                    
                    Picker(tr("כמות משתתפים", "Количество игроков", "Players"), selection: $playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    
                    Stepper("\(tr("נקודת ניצחון:", "Очки для победы:", "Winning Score:")) \(targetScore)", value: $targetScore, in: 50...500, step: 50)
                }
                
                // 2. Drag to Reorder Seats & Turn Direction
                Section(header: settingHeader(tr("סדר ישיבה וכיוון סבב (גרור לסידור)", "Порядок игроков (перетащите)", "Seat Order & Direction (Drag)"),
                                              help: tr("גררו את שמות השחקנים לפי סדר הישיבה סביב השולחן, ובחרו אם הסבב עובר עם כיוון השעון או נגדו",
                                                       "Перетащите имена игроков по порядку рассадки за столом и выберите направление хода",
                                                       "Drag player names to match seating order around the table and choose turn direction"))) {
                    ForEach(0..<playerCount, id: \.self) { idx in
                        HStack {
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: playerColorHexes[idx]) },
                                set: {
                                    playerColorHexes[idx] = $0.toHex()
                                    savePersistedState()
                                }
                            ))
                            .labelsHidden()
                            
                            TextField(tr("שם שחקן", "Имя игрока", "Player Name"), text: Binding(
                                get: { playerNames[idx] },
                                set: {
                                    playerNames[idx] = $0
                                    savePersistedState()
                                }
                            ))
                        }
                    }
                    .onMove { indices, newOffset in
                        playerNames.move(fromOffsets: indices, toOffset: newOffset)
                        playerColorHexes.move(fromOffsets: indices, toOffset: newOffset)
                        seriesWins.move(fromOffsets: indices, toOffset: newOffset)
                        seriesTotalPoints.move(fromOffsets: indices, toOffset: newOffset)
                        scores.move(fromOffsets: indices, toOffset: newOffset)
                        savePersistedState()
                    }
                    
                    Toggle(tr("כיוון סבב עם השעון", "По часовой стрелке", "Clockwise Turn Order"), isOn: $clockwiseTurn)
                }
                
                // 3. Saved Preset Player Names (Add & Delete)
                Section(header: settingHeader(tr("רשימת שמות שמורה לבחירה מהירה", "Сохранённые имена игроков", "Saved Player Names"),
                                              help: tr("הוסיפו או מחקו שמות שחקנים קבועים כדי לבחור אותם בלחיצה מהמסך הראשי",
                                                       "Добавляйте или удаляйте постоянные имена игроков для быстрого выбора",
                                                       "Add or delete frequent player names for quick selection"))) {
                    HStack {
                        TextField(tr("שם חדש לרשימה...", "Новое имя...", "New name..."), text: $newPresetName)
                        Button(tr("הוסף", "Добавить", "Add")) {
                            let trimmed = newPresetName.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !presetNames.contains(trimmed) {
                                presetNames.append(trimmed)
                                newPresetName = ""
                                savePersistedState()
                            }
                        }
                        .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    
                    ForEach(presetNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(role: .destructive) {
                                presetNames.removeAll { $0 == name }
                                savePersistedState()
                            } label: {
                                Image(systemName: "trash.fill")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                    .onDelete { offsets in
                        presetNames.remove(atOffsets: offsets)
                        savePersistedState()
                    }
                }
                
                // 4. Colors, Score Font Size & Card Sizing
                Section(header: settingHeader(tr("עיצוב, צבעים וגודל ניקוד", "Дизайн, цвета и размер счёта", "Design, Colors & Score Size"),
                                              help: tr("כאן ניתן להגדיל את ספרות הניקוד, לבחור צבע לספרות, צבע לרקע המשבצות וצבע לרקע המסך",
                                                       "Здесь можно изменить размер цифр счёта, цвет цифр, цвет карточек и фон экрана",
                                                       "Adjust score digit size, digit color, card background color, and screen background"))) {
                    Toggle(tr("מצב לילה (רקע כהה)", "Тёмная тема", "Dark Mode"), isOn: $darkMode)
                    
                    Toggle(tr("צבע רקע מסך מותאם אישית", "Свой цвет фона экрана", "Custom Screen Background"), isOn: $useCustomBgColor)
                    if useCustomBgColor {
                        ColorPicker(tr("בחר צבע רקע למסך", "Цвет фона экрана", "Pick Screen Background"), selection: Binding(
                            get: { Color(hex: customBgHex) },
                            set: { customBgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("צבע רקע מותאם למשבצות שחקנים", "Свой цвет карточек игроков", "Custom Player Card Background"), isOn: $useCustomCardBg)
                    if useCustomCardBg {
                        ColorPicker(tr("בחר צבע רקע למשבצות", "Цвет карточек", "Pick Card Background"), selection: Binding(
                            get: { Color(hex: customCardBgHex) },
                            set: { customCardBgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("צבע מותאם לספרות הניקוד", "Свой цвет цифр счёта", "Custom Score Digit Color"), isOn: $useCustomScoreColor)
                    if useCustomScoreColor {
                        ColorPicker(tr("בחר צבע לספרות הניקוד", "Цвет цифр", "Pick Score Color"), selection: Binding(
                            get: { Color(hex: scoreTextHex) },
                            set: { scoreTextHex = $0.toHex() }
                        ))
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(tr("גודל ספרות הניקוד:", "Размер цифр счёта:", "Score Digit Size:")) \(Int(scoreFontScale * 100))%")
                        Slider(value: $scoreFontScale, in: 0.7...1.8, step: 0.05)
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(tr("קנה מידה במסך מלא:", "Масштаб в полноэкранном режиме:", "Full Screen Scale:")) \(Int(fullScreenCardScale * 100))%")
                        Slider(value: $fullScreenCardScale, in: 0.75...1.35, step: 0.05)
                    }
                }
                
                // 5. Audio, YouTube Ducking & Alerts
                Section(header: settingHeader(tr("שמע, YouTube והתראות", "Звук, YouTube и уведомления", "Audio, YouTube & Alerts"),
                                              help: tr("שליטה נפרדת בעוצמת ההקראה, הנמכת מוזיקה בזמן הקראה והכרזה כל חמישים נקודות",
                                                       "Отдельная громкость озвучки, приглушение музыки во время речи и объявление каждые 50 очков",
                                                       "Independent speech volume, music ducking during speech, and 50-point milestone alerts"))) {
                    VStack(alignment: .leading) {
                        Text("\(tr("עוצמת הקראה קולית:", "Громкость озвучки:", "Speech Volume:")) \(Int(speechVolume * 100))%")
                        Slider(value: $speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    
                    Toggle(tr("הנמך מוזיקה (YouTube) בזמן הקראה", "Приглушать YouTube при озвучке", "Duck YouTube Audio During Speech"), isOn: $duckBackgroundAudio)
                    Toggle(tr("הכרז אוטומטית כל 50 נקודות", "Объявлять каждые 50 очков", "Announce Every 50 Points"), isOn: $announceEvery50)
                    Toggle(tr("מנע כיבוי מסך אוטומטי", "Не выключать экран", "Keep Screen Awake"), isOn: $keepScreenAwake)
                }
                
                // 6. Custom Voice Commands
                Section(header: settingHeader(tr("פקודות קוליות אישיות", "Личные голосовые команды", "Custom Voice Commands"),
                                              help: tr("הגדירו מילת קיצור שתפעיל הוספת נקודות, הקראת ניקוד או סבב חדש",
                                                       "Создайте фразу для добавления очков, озвучки счёта или нового раунда",
                                                       "Create a custom phrase to add points, read score, or advance round"))) {
                    TextField(tr("מילת פקודה (לדוגמה: בונוס)", "Фраза команды...", "Command phrase..."), text: $newCmdPhrase)
                    Picker(tr("פעולה", "Действие", "Action"), selection: $newCmdAction) {
                        Text("+5").tag("add5")
                        Text("+10").tag("add10")
                        Text("+15").tag("add15")
                        Text("+20").tag("add20")
                        Text(tr("הקרא ניקוד", "Озвучить счёт", "Read Score")).tag("readScore")
                        Text(tr("סבב חדש", "Новый раунд", "New Round")).tag("newRound")
                    }
                    Picker(tr("עבור שחקן", "Для игрока", "For Player"), selection: $newCmdPlayer) {
                        ForEach(0..<playerCount, id: \.self) { idx in
                            Text(playerNames[idx]).tag(idx)
                        }
                    }
                    Button(tr("שמור פקודה", "Сохранить команду", "Save Command")) {
                        let phrase = newCmdPhrase.trimmingCharacters(in: .whitespaces)
                        if !phrase.isEmpty {
                            customCommands.append(CustomVoiceCommand(phrase: phrase, actionType: newCmdAction, targetPlayerIndex: newCmdPlayer))
                            newCmdPhrase = ""
                            savePersistedState()
                        }
                    }
                    
                    ForEach(customCommands) { cmd in
                        HStack {
                            Text("\(cmd.phrase) -> \(cmd.actionType)")
                            Spacer()
                            Button(role: .destructive) {
                                customCommands.removeAll { $0.id == cmd.id }
                                savePersistedState()
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }
                
                // 7. Reset Series Button
                Section {
                    Button(role: .destructive) {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showResetSeriesAlert = true
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Label(tr("איפוס סדרה מלא", "Полный сброс серии", "Reset Entire Series"), systemImage: "trash.circle.fill")
                                .font(.headline)
                            Spacer()
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("הגדרות", "Настройки", "Settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סיום", "Готово", "Done")) {
                        savePersistedState()
                        showSettings = false
                    }
                }
            }
        }
    }
    
    private func settingHeader(_ title: String, help: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: { audioManager.speak(help) }) {
                Image(systemName: "speaker.wave.2.circle.fill")
                    .font(.body)
                    .foregroundColor(.blue)
            }
        }
    }
    
    // MARK: - Saved Series Archive Sheet
    private var seriesArchiveSheetView: some View {
        NavigationView {
            List {
                Section(header: Text(tr("שמור את הסדרה הנוכחית", "Сохранить текущую серию", "Save Current Series"))) {
                    TextField(tr("שם לסדרה (לדוגמה: ערב שישי)", "Название серии...", "Series title..."), text: $newSeriesTitle)
                    Button(action: saveCurrentSeriesToArchive) {
                        Label(tr("שמור סדרה בארכיון", "Сохранить в архив", "Save Series to Archive"), systemImage: "square.and.arrow.down.fill")
                            .font(.headline)
                    }
                }
                
                Section(header: Text(tr("סדרות שמורות (לחץ לחזרה מהירה)", "Сохранённые серии", "Saved Series (Tap to Resume)"))) {
                    if archivedSeries.isEmpty {
                        Text(tr("אין עדיין סדרות שמורות", "Нет сохранённых серий", "No saved series yet"))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(archivedSeries) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .font(.headline)
                                    Spacer()
                                    Text(item.date, style: .date)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                let scoreLine = (0..<item.playerCount).map { idx in
                                    "\(item.names[idx]): \(item.seriesWins[idx]) (\(item.seriesTotalPoints[idx]) נק')"
                                }.joined(separator: " | ")
                                Text(scoreLine)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                
                                HStack {
                                    Button(action: {
                                        restoreSeriesFromArchive(item)
                                        showSeriesSheet = false
                                    }) {
                                        Label(tr("חזור לסדרה זו", "Вернуться к этой серии", "Resume This Series"), systemImage: "arrow.uturn.right.circle.fill")
                                            .font(.subheadline.bold())
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Color.green)
                                            .foregroundColor(.white)
                                            .cornerRadius(8)
                                    }
                                    
                                    Spacer()
                                    
                                    Button(role: .destructive) {
                                        archivedSeries.removeAll { $0.id == item.id }
                                        persistArchivedSeries()
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundColor(.red)
                                    }
                                }
                                .padding(.top, 4)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle(tr("ניהול סדרות", "Управление сериями", "Series Manager"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סגור", "Закрыть", "Close")) {
                        showSeriesSheet = false
                    }
                }
            }
        }
    }
    
    // MARK: - Persistence Functions
    private func savePersistedState() {
        let encoder = JSONEncoder()
        if let d = try? encoder.encode(playerNames) { savedPlayerNamesData = d }
        if let d = try? encoder.encode(presetNames) { savedPresetNamesData = d }
        if let d = try? encoder.encode(seriesWins) { savedSeriesWinsData = d }
        if let d = try? encoder.encode(seriesTotalPoints) { savedSeriesTotalData = d }
        if let d = try? encoder.encode(scores) { savedCurrentScoresData = d }
        if let d = try? encoder.encode(playerColorHexes) { savedPlayerColorsData = d }
        if let d = try? encoder.encode(customCommands) { customCommandsData = d }
    }
    
    private func loadPersistedState() {
        let decoder = JSONDecoder()
        if let arr = try? decoder.decode([String].self, from: savedPlayerNamesData), arr.count == 4 { playerNames = arr }
        if let arr = try? decoder.decode([String].self, from: savedPresetNamesData), !arr.isEmpty { presetNames = arr }
        if let arr = try? decoder.decode([Int].self, from: savedSeriesWinsData), arr.count == 4 { seriesWins = arr }
        if let arr = try? decoder.decode([Int].self, from: savedSeriesTotalData), arr.count == 4 { seriesTotalPoints = arr }
        if let arr = try? decoder.decode([Int].self, from: savedCurrentScoresData), arr.count == 4 { scores = arr }
        if let arr = try? decoder.decode([String].self, from: savedPlayerColorsData), arr.count == 4 { playerColorHexes = arr }
        if let arr = try? decoder.decode([SavedSeries].self, from: archivedSeriesData) { archivedSeries = arr }
        if let arr = try? decoder.decode([CustomVoiceCommand].self, from: customCommandsData) { customCommands = arr }
    }
    
    private func saveCurrentSeriesToArchive() {
        let title = newSeriesTitle.trimmingCharacters(in: .whitespaces).isEmpty
            ? playerNames.prefix(playerCount).joined(separator: " vs ")
            : newSeriesTitle.trimmingCharacters(in: .whitespaces)
        
        let item = SavedSeries(
            title: title,
            date: Date(),
            playerCount: playerCount,
            names: playerNames,
            seriesWins: seriesWins,
            seriesTotalPoints: seriesTotalPoints,
            currentScores: scores
        )
        archivedSeries.insert(item, at: 0)
        newSeriesTitle = ""
        persistArchivedSeries()
        audioManager.speak(tr("הסדרה נשמרה בהצלחה", "Серия сохранена", "Series saved"))
    }
    
    private func restoreSeriesFromArchive(_ item: SavedSeries) {
        playerCount = item.playerCount
        playerNames = item.names
        seriesWins = item.seriesWins
        seriesTotalPoints = item.seriesTotalPoints
        scores = item.currentScores
        history.removeAll()
        savePersistedState()
        audioManager.speak(tr("הסדרה נטענה בהצלחה", "Серия загружена", "Series loaded"))
    }
    
    private func persistArchivedSeries() {
        if let d = try? JSONEncoder().encode(archivedSeries) {
            archivedSeriesData = d
        }
    }
}
