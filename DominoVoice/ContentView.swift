import SwiftUI
import Speech
import AVFoundation
import Combine

// MARK: - Models
enum AppLanguage: String, CaseIterable, Identifiable {
    case he = "he-IL"
    case ru = "ru-RU"
    case en = "en-US"
    
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .he: return "עברית"
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
    var isRTL: Bool { self == .he }
}

struct PlayerItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var score: Int = 0
    var seriesWins: Int = 0
    var totalSeriesPoints: Int = 0
    var colorHex: String
    var last50Milestone: Int = 0
}

struct ScoreAction: Codable {
    var playerIndex: Int
    var delta: Int
    var previousMilestone: Int
}

struct SavedSeries: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var dateString: String
    var playerCount: Int
    var targetScore: Int
    var players: [PlayerItem]
}

// MARK: - Color Hex Helper
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 59, 130, 246)
        }
        self.init(.sRGB, red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255, opacity: Double(a)/255)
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

// MARK: - Speech & Audio Manager (YouTube Friendly + Independent Speech Volume + Fanfare)
class SpeechAudioManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, SFSpeechRecognizerDelegate {
    @Published var isListening: Bool = false
    @Published var recognizedText: String = ""
    @Published var speechVolume: Float = 1.0
    @Published var duckMusicOnSpeak: Bool = true
    
    private let synthesizer = AVSpeechSynthesizer()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var audioPlayer: AVAudioPlayer?
    private var isPausedForSpeaking: Bool = false
    private var currentLang: AppLanguage = .he
    
    var onVoiceCommand: ((String) -> Void)?
    
    override init() {
        super.init()
        synthesizer.delegate = self
        configurePlaybackSession(ducking: false)
    }
    
    func configurePlaybackSession(ducking: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            var options: AVAudioSession.CategoryOptions = [.mixWithOthers]
            if ducking && duckMusicOnSpeak {
                options.insert(.duckOthers)
            }
            try session.setCategory(.playback, mode: .spokenAudio, options: options)
            try session.setActive(true)
        } catch {
            print("AudioSession playback error: \(error)")
        }
    }
    
    func configureListenAndSpeakSession(ducking: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
            if ducking && duckMusicOnSpeak {
                options.insert(.duckOthers)
            }
            try session.setCategory(.playAndRecord, mode: .default, options: options)
            try session.setActive(true)
        } catch {
            print("AudioSession playAndRecord error: \(error)")
        }
    }
    
    func speak(_ text: String, language: AppLanguage) {
        guard !text.isEmpty else { return }
        
        if isListening {
            isPausedForSpeaking = true
            stopRecognitionEngineOnly()
        }
        
        if isListening {
            configureListenAndSpeakSession(ducking: true)
        } else {
            configurePlaybackSession(ducking: true)
        }
        
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        utterance.volume = max(0.05, min(1.0, speechVolume))
        utterance.rate = 0.50
        utterance.preUtteranceDelay = 0.12
        synthesizer.speak(utterance)
    }
    
    func playVictoryFanfare() {
        let sampleRate = 44100.0
        let notes: [(freq: Double, dur: Double)] = [
            (523.25, 0.14), // C5
            (659.25, 0.14), // E5
            (783.99, 0.14), // G5
            (1046.50, 0.42) // C6
        ]
        var samples: [Int16] = []
        for note in notes {
            let count = Int(sampleRate * note.dur)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let env = min(1.0, Double(i) / 400.0) * min(1.0, Double(count - i) / 800.0)
                let wave = sin(2.0 * .pi * note.freq * t) + 0.4 * sin(2.0 * .pi * note.freq * 2.0 * t)
                let val = Int16(max(-32767, min(32767, wave * env * 18000.0 * Double(speechVolume))))
                samples.append(val)
            }
        }
        
        let dataSize = samples.count * 2
        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        var chunkSize = UInt32(36 + dataSize).littleEndian
        wav.append(Data(bytes: &chunkSize, count: 4))
        wav.append("WAVEfmt ".data(using: .ascii)!)
        var subchunk1 = UInt32(16).littleEndian
        wav.append(Data(bytes: &subchunk1, count: 4))
        var audioFormat = UInt16(1).littleEndian
        wav.append(Data(bytes: &audioFormat, count: 2))
        var numChannels = UInt16(1).littleEndian
        wav.append(Data(bytes: &numChannels, count: 2))
        var sRate = UInt32(44100).littleEndian
        wav.append(Data(bytes: &sRate, count: 4))
        var byteRate = UInt32(44100 * 2).littleEndian
        wav.append(Data(bytes: &byteRate, count: 4))
        var blockAlign = UInt16(2).littleEndian
        wav.append(Data(bytes: &blockAlign, count: 2))
        var bitsPerSample = UInt16(16).littleEndian
        wav.append(Data(bytes: &bitsPerSample, count: 2))
        wav.append("data".data(using: .ascii)!)
        var subchunk2 = UInt32(dataSize).littleEndian
        wav.append(Data(bytes: &subchunk2, count: 4))
        samples.withUnsafeBufferPointer { ptr in
            wav.append(UnsafeBufferPointer(start: UnsafeRawPointer(ptr.baseAddress!).assumingMemoryBound(to: UInt8.self), count: dataSize))
        }
        
        configurePlaybackSession(ducking: true)
        do {
            audioPlayer = try AVAudioPlayer(data: wav)
            audioPlayer?.volume = speechVolume
            audioPlayer?.play()
        } catch {
            print("Fanfare error: \(error)")
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            if self.isListening || self.isPausedForSpeaking {
                self.configureListenAndSpeakSession(ducking: false)
                if self.isPausedForSpeaking {
                    self.isPausedForSpeaking = false
                    self.startRecognitionEngine(language: self.currentLang)
                }
            } else {
                // Release ducking immediately so YouTube returns to normal volume without stopping
                self.configurePlaybackSession(ducking: false)
            }
        }
    }
    
    func toggleListening(language: AppLanguage) {
        currentLang = language
        if isListening {
            stopListening()
        } else {
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    if status == .authorized {
                        self.isListening = true
                        self.startRecognitionEngine(language: language)
                    }
                }
            }
        }
    }
    
    func stopListening() {
        isListening = false
        isPausedForSpeaking = false
        stopRecognitionEngineOnly()
        configurePlaybackSession(ducking: false)
    }
    
    private func stopRecognitionEngineOnly() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }
    
    private func startRecognitionEngine(language: AppLanguage) {
        stopRecognitionEngineOnly()
        configureListenAndSpeakSession(ducking: false)
        
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.rawValue))
        guard let recognizer = speechRecognizer, recognizer.isAvailable else { return }
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let request = recognitionRequest else { return }
        request.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            return
        }
        
        var lastHandled = ""
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.recognizedText = text
                    if result.isFinal && text != lastHandled {
                        lastHandled = text
                        self.onVoiceCommand?(text)
                        if self.isListening && !self.isPausedForSpeaking {
                            self.startRecognitionEngine(language: language)
                        }
                    }
                }
            }
            if error != nil && self.isListening && !self.isPausedForSpeaking {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if self.isListening && !self.isPausedForSpeaking {
                        self.startRecognitionEngine(language: language)
                    }
                }
            }
        }
    }
}

// MARK: - Main ContentView
struct ContentView: View {
    @StateObject private var audioManager = SpeechAudioManager()
    
    // Persistent Settings & Series State
    @AppStorage("appLanguage") private var langRaw: String = AppLanguage.he.rawValue
    @AppStorage("playerCount") private var playerCount: Int = 2
    @AppStorage("targetScore") private var targetScore: Int = 180
    @AppStorage("announceEvery50") private var announceEvery50: Bool = true
    @AppStorage("clockwiseOrder") private var clockwiseOrder: Bool = true
    @AppStorage("keepScreenAwake") private var keepScreenAwake: Bool = true
    
    // Visual Customization
    @AppStorage("useCustomBgColor") private var useCustomBgColor: Bool = false
    @AppStorage("customBgColorHex") private var customBgColorHex: String = "#0F172A"
    @AppStorage("darkMode") private var darkMode: Bool = true
    
    @AppStorage("useCustomCardBg") private var useCustomCardBg: Bool = false
    @AppStorage("customCardBgHex") private var customCardBgHex: String = "#1E293B"
    @AppStorage("useCustomScoreColor") private var useCustomScoreColor: Bool = false
    @AppStorage("customScoreColorHex") private var customScoreColorHex: String = "#FFFFFF"
    @AppStorage("scoreFontScale") private var scoreFontScale: Double = 1.0
    @AppStorage("tileScale") private var tileScale: Double = 1.0
    
    // Saved Data JSON
    @AppStorage("activePlayersJSON") private var activePlayersJSON: String = ""
    @AppStorage("savedPresetsJSON") private var savedPresetsJSON: String = ""
    @AppStorage("savedSeriesListJSON") private var savedSeriesListJSON: String = ""
    @AppStorage("starterIndex") private var starterIndex: Int = -1
    
    // Runtime State
    @State private var players: [PlayerItem] = [
        PlayerItem(name: "זוג א׳", score: 0, seriesWins: 0, totalSeriesPoints: 0, colorHex: "#3B82F6"),
        PlayerItem(name: "זוג ב׳", score: 0, seriesWins: 0, totalSeriesPoints: 0, colorHex: "#EF4444"),
        PlayerItem(name: "שחקן 3", score: 0, seriesWins: 0, totalSeriesPoints: 0, colorHex: "#10B981"),
        PlayerItem(name: "שחקן 4", score: 0, seriesWins: 0, totalSeriesPoints: 0, colorHex: "#F59E0B")
    ]
    @State private var history: [ScoreAction] = []
    @State private var savedPresets: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אבי", "דני", "יוסי"]
    @State private var savedSeriesList: [SavedSeries] = []
    
    // Sheets & Alerts
    @State private var isFullScreen: Bool = false
    @State private var showSettings: Bool = false
    @State private var showSeriesArchive: Bool = false
    @State private var showResetSeriesAlert: Bool = false
    @State private var showSaveSeriesPrompt: Bool = false
    @State private var newSeriesName: String = ""
    @State private var newPresetInput: String = ""
    @State private var winnerBannerText: String? = nil
    
    private var lang: AppLanguage {
        AppLanguage(rawValue: langRaw) ?? .he
    }
    
    private let pointButtons = [5, 10, 15, 20, 25, 30, 35, 40]
    
    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack {
                backgroundColor.ignoresSafeArea()
                
                if isFullScreen {
                    fullScreenGameView(geo: geo, isLandscape: isLandscape)
                } else {
                    mainDashboardView(geo: geo, isLandscape: isLandscape)
                }
                
                if let banner = winnerBannerText {
                    VStack {
                        Text(banner)
                            .font(.title2.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 14)
                            .background(Color.green.opacity(0.95))
                            .cornerRadius(16)
                            .shadow(radius: 10)
                            .padding(.top, 50)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
                }
            }
        }
        .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
        .onAppear {
            loadPersistedState()
            updateIdleTimer()
            audioManager.onVoiceCommand = { cmd in
                handleVoiceCommand(cmd)
            }
        }
        .onChange(of: isFullScreen) { _ in updateIdleTimer() }
        .onChange(of: keepScreenAwake) { _ in updateIdleTimer() }
        .onChange(of: players) { _ in saveActivePlayers() }
        .sheet(isPresented: $showSettings) {
            settingsSheetView
        }
        .sheet(isPresented: $showSeriesArchive) {
            seriesArchiveSheetView
        }
        .alert(tr("איפוס סדרה", "Сброс серии", "Reset Series"), isPresented: $showResetSeriesAlert) {
            Button(tr("אפס הכל", "Сбросить всё", "Reset All"), role: .destructive) {
                resetSeriesConfirmed()
            }
            Button(tr("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("האם לאפס את מאזן הניצחונות ואת סך הנקודות המצטבר של הסדרה?", "Сбросить счёт побед и общую сумму очков серии?", "Reset series wins and cumulative series points?"))
        }
        .alert(tr("שמירת סדרה", "Сохранить серию", "Save Series"), isPresented: $showSaveSeriesPrompt) {
            TextField(tr("שם הסדרה (למשל: ערב שישי)", "Название серии", "Series Name"), text: $newSeriesName)
            Button(tr("שמור", "Сохранить", "Save")) {
                saveCurrentSeriesToArchive(title: newSeriesName)
                newSeriesName = ""
            }
            Button(tr("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        }
    }
    
    // MARK: - Colors & Helpers
    private var backgroundColor: Color {
        if useCustomBgColor {
            return Color(hex: customBgColorHex)
        }
        return darkMode ? Color(hex: "#0B0F19") : Color(hex: "#F1F5F9")
    }
    
    private var primaryTextColor: Color {
        if useCustomBgColor { return .white }
        return darkMode ? .white : .black
    }
    
    private func cardBackgroundColor(for player: PlayerItem) -> Color {
        if useCustomCardBg {
            return Color(hex: customCardBgHex)
        }
        return darkMode ? Color(hex: "#161E31") : Color.white
    }
    
    private func scoreTextColor(for player: PlayerItem) -> Color {
        if useCustomScoreColor {
            return Color(hex: customScoreColorHex)
        }
        return darkMode ? .white : Color(hex: player.colorHex)
    }
    
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (isFullScreen || keepScreenAwake)
    }
    
    private func tr(_ he: String, _ ru: String, _ en: String) -> String {
        switch lang {
        case .he: return he
        case .ru: return ru
        case .en: return en
        }
    }
    
    // MARK: - Main Dashboard View
    private func mainDashboardView(geo: GeometryProxy, isLandscape: Bool) -> some View {
        VStack(spacing: 10) {
            // Top Bar
            HStack(spacing: 8) {
                Button(action: { isFullScreen = true }) {
                    Label(tr("התחל משחק", "Начать игру", "Start Game"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                
                Button(action: { speakCurrentScoresOnly() }) {
                    Label(tr("הקרא ניקוד", "Озвучить счёт", "Read Score"), systemImage: "speaker.wave.2.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                
                Button(action: { audioManager.toggleListening(language: lang) }) {
                    Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.headline)
                        .padding(9)
                        .background(audioManager.isListening ? Color.red : Color.gray.opacity(0.3))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
                
                Spacer()
                
                Button(action: { showSeriesArchive = true }) {
                    Image(systemName: "folder.fill")
                        .font(.headline)
                        .padding(9)
                        .background(Color.purple.opacity(0.85))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
                
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                        .font(.headline)
                        .padding(9)
                        .background(Color.gray.opacity(0.35))
                        .foregroundColor(primaryTextColor)
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            
            // Secondary Action Strip (Round Turn + Series Controls + Undo)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button(action: { advanceStarterTurn() }) {
                        Label(tr("סבב חדש", "Новый раунд", "New Round"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { clockwiseOrder.toggle() }) {
                        Image(systemName: clockwiseOrder ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.caption.bold())
                            .padding(7)
                            .background(Color.orange.opacity(0.25))
                            .foregroundColor(.orange)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { undoLastScore() }) {
                        Label(tr("בטל", "Отмена", "Undo"), systemImage: "arrow.uturn.backward")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(history.isEmpty ? Color.gray.opacity(0.25) : Color.red.opacity(0.8))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    .disabled(history.isEmpty)
                    
                    Button(action: { speakSeriesStandingsOnly() }) {
                        Label(tr("מאזן סדרה", "Счёт серии", "Series Balance"), systemImage: "trophy.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.indigo)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { speakTotalSeriesPoints() }) {
                        Label(tr("סך נקודות", "Всего очков", "Total Points"), systemImage: "sum")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.teal)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { startNewRoundMatch() }) {
                        Label(tr("משחקון חדש", "Новая партия", "New Game"), systemImage: "sparkles")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.cyan.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal, 12)
            }
            
            // Players Grid
            ScrollView {
                playerTableGrid(isFullScreenMode: false, availableHeight: geo.size.height - 130, isLandscape: isLandscape)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
            }
        }
    }
    
    // MARK: - Full Screen Game View
    private func fullScreenGameView(geo: GeometryProxy, isLandscape: Bool) -> some View {
        VStack(spacing: isLandscape ? 4 : 8) {
            // Compact Top Bar in Full Screen
            HStack(spacing: 6) {
                Button(action: { isFullScreen = false }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                        Text(tr("יציאה", "Выход", "Exit"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.gray.opacity(0.35))
                    .foregroundColor(primaryTextColor)
                    .cornerRadius(7)
                }
                
                Button(action: { speakCurrentScoresOnly() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "speaker.wave.2.fill")
                        Text(tr("הקרא ניקוד", "Счёт", "Score"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(7)
                }
                
                Button(action: { undoLastScore() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.uturn.backward")
                        Text(tr("בטל", "Отмена", "Undo"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(history.isEmpty ? Color.gray.opacity(0.2) : Color.red.opacity(0.85))
                    .foregroundColor(.white)
                    .cornerRadius(7)
                }
                .disabled(history.isEmpty)
                
                Button(action: { advanceStarterTurn() }) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(tr("סבב חדש", "Раунд", "Round"))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange)
                    .foregroundColor(.white)
                    .cornerRadius(7)
                }
                
                Button(action: { clockwiseOrder.toggle() }) {
                    Image(systemName: clockwiseOrder ? "arrow.clockwise" : "arrow.counterclockwise")
                        .font(.caption.bold())
                        .padding(6)
                        .background(Color.orange.opacity(0.25))
                        .foregroundColor(.orange)
                        .cornerRadius(7)
                }
                
                Spacer()
                
                Text("\(tr("יעד", "Цель", "Goal")): \(targetScore)")
                    .font(.caption2.bold())
                    .foregroundColor(primaryTextColor.opacity(0.75))
                
                Button(action: { audioManager.toggleListening(language: lang) }) {
                    Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.caption)
                        .padding(6)
                        .background(audioManager.isListening ? Color.red : Color.gray.opacity(0.3))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, isLandscape ? 4 : 6)
            
            // Auto-fitted Players Grid
            let headerHeight: CGFloat = isLandscape ? 38 : 48
            playerTableGrid(isFullScreenMode: true, availableHeight: max(200, geo.size.height - headerHeight), isLandscape: isLandscape)
                .padding(.horizontal, 8)
                .padding(.bottom, isLandscape ? 4 : 8)
        }
    }
    
    // MARK: - Clockwise Table Layout (0: Top-Right, 1: Top-Left, 2: Bottom-Left, 3: Bottom-Right)
    @ViewBuilder
    private func playerTableGrid(isFullScreenMode: Bool, availableHeight: CGFloat, isLandscape: Bool) -> some View {
        let activeCount = min(playerCount, players.count)
        
        if activeCount == 2 {
            if isLandscape {
                HStack(spacing: 10) {
                    playerCard(index: 0, isFullScreenMode: isFullScreenMode, cardHeight: availableHeight * 0.96, isLandscape: true)
                    playerCard(index: 1, isFullScreenMode: isFullScreenMode, cardHeight: availableHeight * 0.96, isLandscape: true)
                }
            } else {
                VStack(spacing: 10) {
                    playerCard(index: 0, isFullScreenMode: isFullScreenMode, cardHeight: (availableHeight - 16) / 2, isLandscape: false)
                    playerCard(index: 1, isFullScreenMode: isFullScreenMode, cardHeight: (availableHeight - 16) / 2, isLandscape: false)
                }
            }
        } else {
            // 3 or 4 players arranged around the table so 0 -> 1 -> 2 -> 3 goes true clockwise!
            // In RTL: leading = Right, trailing = Left.
            // Row 1: index 0 (Top-Right), index 1 (Top-Left)
            // Row 2: index 3 (Bottom-Right), index 2 (Bottom-Left)
            let rowHeight = (availableHeight - (isLandscape ? 8 : 14)) / 2
            VStack(spacing: isLandscape ? 6 : 10) {
                HStack(spacing: 8) {
                    playerCard(index: 0, isFullScreenMode: isFullScreenMode, cardHeight: rowHeight, isLandscape: isLandscape)
                    playerCard(index: 1, isFullScreenMode: isFullScreenMode, cardHeight: rowHeight, isLandscape: isLandscape)
                }
                HStack(spacing: 8) {
                    if activeCount == 4 {
                        playerCard(index: 3, isFullScreenMode: isFullScreenMode, cardHeight: rowHeight, isLandscape: isLandscape)
                        playerCard(index: 2, isFullScreenMode: isFullScreenMode, cardHeight: rowHeight, isLandscape: isLandscape)
                    } else {
                        playerCard(index: 2, isFullScreenMode: isFullScreenMode, cardHeight: rowHeight, isLandscape: isLandscape)
                    }
                }
            }
        }
    }
    
    // MARK: - Single Player Card
    private func playerCard(index: Int, isFullScreenMode: Bool, cardHeight: CGFloat, isLandscape: Bool) -> some View {
        let player = players[index]
        let pColor = Color(hex: player.colorHex)
        let isStarter = (starterIndex == index)
        let compact = isFullScreenMode && (isLandscape || playerCount > 2)
        
        let baseScoreFont: CGFloat = {
            if isFullScreenMode && playerCount == 2 {
                return isLandscape ? 72 : 84
            } else if compact {
                return isLandscape ? 38 : 48
            } else {
                return 56
            }
        }()
        let computedScoreFont = baseScoreFont * CGFloat(scoreFontScale)
        
        return VStack(spacing: compact ? 3 : 6) {
            // Header: Starter Star + Name + Series Trophy Badge + Preset Picker
            HStack(spacing: 6) {
                Button(action: {
                    starterIndex = index
                    announceStarter(index: index)
                }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(compact ? .caption : .subheadline)
                        .foregroundColor(isStarter ? .yellow : .gray.opacity(0.6))
                }
                
                Text(player.name)
                    .font((compact ? Font.subheadline : Font.title3).bold())
                    .foregroundColor(primaryTextColor)
                    .lineLimit(1)
                
                // Series Trophy Counter (Visible in BOTH normal & full screen)
                HStack(spacing: 3) {
                    Image(systemName: "trophy.fill")
                        .font(.caption2)
                        .foregroundColor(.yellow)
                    Text("\(player.seriesWins)")
                        .font(.caption.bold())
                        .foregroundColor(primaryTextColor)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(pColor.opacity(0.25))
                .cornerRadius(6)
                
                Spacer()
                
                if !isFullScreenMode && !savedPresets.isEmpty {
                    Menu {
                        ForEach(savedPresets, id: \.self) { preset in
                            Button(preset) {
                                players[index].name = preset
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet.circle.fill")
                            .font(.title3)
                            .foregroundColor(pColor)
                    }
                }
            }
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.top, compact ? 4 : 8)
            
            Spacer(minLength: 0)
            
            // Score Display
            Text("\(player.score)")
                .font(.system(size: computedScoreFont, weight: .heavy, design: .rounded))
                .foregroundColor(scoreTextColor(for: player))
                .minimumScaleFactor(0.45)
                .lineLimit(1)
            
            Spacer(minLength: 0)
            
            // Point Buttons (+5 to +40 in 2 rows of 4)
            let cols = Array(repeating: GridItem(.flexible(), spacing: compact ? 4 : 6), count: 4)
            LazyVGrid(columns: cols, spacing: compact ? 4 : 6) {
                ForEach(pointButtons, id: \.self) { pts in
                    Button(action: {
                        addPoints(to: index, points: pts)
                    }) {
                        Text("+\(pts)")
                            .font(.system(size: compact ? 13 : 16, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, compact ? (isLandscape ? 4 : 7) : 10)
                            .background(pColor.opacity(0.88))
                            .foregroundColor(.white)
                            .cornerRadius(compact ? 6 : 9)
                    }
                }
            }
            .padding(.horizontal, compact ? 6 : 10)
            .padding(.bottom, compact ? 4 : 8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: isFullScreenMode ? cardHeight : max(175, 200 * CGFloat(tileScale)))
        .background(cardBackgroundColor(for: player))
        .cornerRadius(compact ? 12 : 16)
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 12 : 16)
                .stroke(isStarter ? Color.yellow : pColor, lineWidth: isStarter ? 3 : 2)
        )
    }
    
    // MARK: - Game Logic
    private func addPoints(to index: Int, points: Int) {
        guard index >= 0 && index < playerCount else { return }
        let prevMilestone = players[index].last50Milestone
        players[index].score += points
        players[index].totalSeriesPoints += points
        history.append(ScoreAction(playerIndex: index, delta: points, previousMilestone: prevMilestone))
        
        let currentScore = players[index].score
        
        // Check Win Condition
        if currentScore >= targetScore {
            handleWinOrTieCheck()
            return
        }
        
        // Check 50-point milestone
        let newMilestone = (currentScore / 50) * 50
        if announceEvery50 && newMilestone > prevMilestone && newMilestone > 0 {
            players[index].last50Milestone = newMilestone
            let msg = tr(
                "\(players[index].name) עברו \(newMilestone) נקודות. המצב כעת: \(buildScoreSummaryText())",
                "\(players[index].name) перешли \(newMilestone) очков. Текущий счёт: \(buildScoreSummaryText())",
                "\(players[index].name) passed \(newMilestone) points. Current score: \(buildScoreSummaryText())"
            )
            audioManager.speak(msg, language: lang)
        } else {
            let msg = tr(
                "\(points) ל\(players[index].name), סך הכל \(currentScore)",
                "\(points) для \(players[index].name), всего \(currentScore)",
                "\(points) for \(players[index].name), total \(currentScore)"
            )
            audioManager.speak(msg, language: lang)
        }
    }
    
    private func handleWinOrTieCheck() {
        let activePlayers = Array(players.prefix(playerCount))
        let maxScore = activePlayers.map { $0.score }.max() ?? 0
        let leaders = activePlayers.enumerated().filter { $0.element.score == maxScore }
        
        if leaders.count > 1 {
            let names = leaders.map { $0.element.name }.joined(separator: " & ")
            let tieMsg = tr(
                "תיקו על \(maxScore) נקודות בין \(names)!",
                "Ничья на \(maxScore) очках между \(names)!",
                "Tie at \(maxScore) points between \(names)!"
            )
            withAnimation { winnerBannerText = tieMsg }
            audioManager.speak(tieMsg, language: lang)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                withAnimation { winnerBannerText = nil }
            }
        } else if let winner = leaders.first {
            players[winner.offset].seriesWins += 1
            let winMsg = tr(
                "ניצחון ל\(winner.element.name) עם \(winner.element.score) נקודות!",
                "Победа \(winner.element.name) со счётом \(winner.element.score)!",
                "Victory for \(winner.element.name) with \(winner.element.score) points!"
            )
            withAnimation { winnerBannerText = winMsg }
            audioManager.playVictoryFanfare()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                audioManager.speak(winMsg, language: lang)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                withAnimation { winnerBannerText = nil }
            }
        }
    }
    
    private func undoLastScore() {
        guard let last = history.popLast() else { return }
        players[last.playerIndex].score = max(0, players[last.playerIndex].score - last.delta)
        players[last.playerIndex].totalSeriesPoints = max(0, players[last.playerIndex].totalSeriesPoints - last.delta)
        players[last.playerIndex].last50Milestone = last.previousMilestone
        let msg = tr("בוטל", "Отменено", "Undone")
        audioManager.speak(msg, language: lang)
    }
    
    private func advanceStarterTurn() {
        guard playerCount > 0 else { return }
        if starterIndex < 0 || starterIndex >= playerCount {
            starterIndex = 0
        } else if clockwiseOrder {
            starterIndex = (starterIndex + 1) % playerCount
        } else {
            starterIndex = (starterIndex - 1 + playerCount) % playerCount
        }
        announceStarter(index: starterIndex)
    }
    
    private func announceStarter(index: Int) {
        guard index >= 0 && index < playerCount else { return }
        let name = players[index].name
        let msg = tr(
            "עכשיו התור להתחיל של \(name)",
            "Сейчас очередь начинать у \(name)",
            "Now it's \(name)'s turn to start"
        )
        audioManager.speak(msg, language: lang)
    }
    
    private func startNewRoundMatch() {
        for i in 0..<players.count {
            players[i].score = 0
            players[i].last50Milestone = 0
        }
        history.removeAll()
        starterIndex = -1
        let msg = tr("משחקון חדש. סמנו מי מתחיל ראשון", "Новая партия. Выберите, кто начинает", "New game. Select who starts first")
        audioManager.speak(msg, language: lang)
    }
    
    private func resetSeriesConfirmed() {
        for i in 0..<players.count {
            players[i].score = 0
            players[i].seriesWins = 0
            players[i].totalSeriesPoints = 0
            players[i].last50Milestone = 0
        }
        history.removeAll()
        starterIndex = -1
        let msg = tr("הסדרה אופסה", "Серия сброшена", "Series reset")
        audioManager.speak(msg, language: lang)
    }
    
    private func buildScoreSummaryText() -> String {
        let active = Array(players.prefix(playerCount))
        return active.map { "\($0.name): \($0.score)" }.joined(separator: ", ")
    }
    
    private func speakCurrentScoresOnly() {
        let active = Array(players.prefix(playerCount))
        let scores = active.map { "\($0.name) \($0.score)" }.joined(separator: ", ")
        let msg = tr("הניקוד כעת: \(scores)", "Текущий счёт: \(scores)", "Current score: \(scores)")
        audioManager.speak(msg, language: lang)
    }
    
    private func speakSeriesStandingsOnly() {
        let active = Array(players.prefix(playerCount))
        let wins = active.map { "\($0.name) \($0.seriesWins)" }.joined(separator: ", ")
        let msg = tr("מאזן הסדרה: \(wins)", "Счёт в серии: \(wins)", "Series standings: \(wins)")
        audioManager.speak(msg, language: lang)
    }
    
    private func speakTotalSeriesPoints() {
        let active = Array(players.prefix(playerCount))
        let totals = active.map { "\($0.name) \($0.totalSeriesPoints)" }.joined(separator: ", ")
        let msg = tr("סך כל הנקודות בסדרה: \(totals)", "Всего очков за серию: \(totals)", "Total series points: \(totals)")
        audioManager.speak(msg, language: lang)
    }
    
    // MARK: - Voice Command Parser
    private func handleVoiceCommand(_ rawText: String) {
        let cleaned = rawText
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "ב ", with: " ")
            .lowercased()
        
        if cleaned.contains("מצב") || cleaned.contains("ניקוד") || cleaned.contains("счёт") || cleaned.contains("score") {
            speakCurrentScoresOnly()
            return
        }
        if cleaned.contains("סדרה") || cleaned.contains("серия") || cleaned.contains("series") {
            speakSeriesStandingsOnly()
            return
        }
        if cleaned.contains("סבב") || cleaned.contains("תור") || cleaned.contains("раунд") || cleaned.contains("round") {
            advanceStarterTurn()
            return
        }
        
        let numbers = cleaned.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        guard let pts = numbers.first, pts > 0 && pts <= 200 else { return }
        
        for i in 0..<playerCount {
            let pName = players[i].name.lowercased()
            if !pName.isEmpty && cleaned.contains(pName) {
                addPoints(to: i, points: pts)
                return
            }
        }
    }
    
    // MARK: - Persistence & Series Archive
    private func saveActivePlayers() {
        if let data = try? JSONEncoder().encode(players), let str = String(data: data, encoding: .utf8) {
            activePlayersJSON = str
        }
    }
    
    private func savePresets() {
        if let data = try? JSONEncoder().encode(savedPresets), let str = String(data: data, encoding: .utf8) {
            savedPresetsJSON = str
        }
    }
    
    private func saveSeriesArchiveList() {
        if let data = try? JSONEncoder().encode(savedSeriesList), let str = String(data: data, encoding: .utf8) {
            savedSeriesListJSON = str
        }
    }
    
    private func loadPersistedState() {
        if let data = activePlayersJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([PlayerItem].self, from: data), decoded.count >= 4 {
            players = decoded
        }
        if let data = savedPresetsJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            savedPresets = decoded
        }
        if let data = savedSeriesListJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([SavedSeries].self, from: data) {
            savedSeriesList = decoded
        }
    }
    
    private func saveCurrentSeriesToArchive(title: String) {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        let finalTitle = title.trimmingCharacters(in: .whitespaces).isEmpty
            ? Array(players.prefix(playerCount)).map { $0.name }.joined(separator: " vs ")
            : title
        let item = SavedSeries(
            title: finalTitle,
            dateString: df.string(from: Date()),
            playerCount: playerCount,
            targetScore: targetScore,
            players: players
        )
        savedSeriesList.insert(item, at: 0)
        saveSeriesArchiveList()
    }
    
    private func loadSeriesFromArchive(_ series: SavedSeries) {
        playerCount = series.playerCount
        targetScore = series.targetScore
        players = series.players
        history.removeAll()
        saveActivePlayers()
        showSeriesArchive = false
    }
    
    // MARK: - Settings Sheet
    private var settingsSheetView: some View {
        NavigationView {
            Form {
                // Language & Audio
                Section(header: Text(tr("שפה ושמע", "Язык и звук", "Language & Audio"))) {
                    Picker(tr("שפת אפליקציה והקראה", "Язык приложения", "App Language"), selection: $langRaw) {
                        ForEach(AppLanguage.allCases) { l in
                            Text(l.displayName).tag(l.rawValue)
                        }
                    }
                    
                    VStack(alignment: .leading) {
                        HStack {
                            Text(tr("עוצמת הקראה (נפרדת מווליום הטלפון)", "Громкость озвучки", "Speech Volume"))
                            Spacer()
                            Text("\(Int(audioManager.speechVolume * 100))%")
                            helpVoiceButton(tr("מאפשר להגביר או להנמיך את קול ההקראה מבלי לשנות את עוצמת המוזיקה במכשיר", "Позволяет менять громкость озвучки отдельно от музыки", "Adjusts speech loudness independently from device media volume"))
                        }
                        Slider(value: $audioManager.speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    
                    Toggle(isOn: $audioManager.duckMusicOnSpeak) {
                        HStack {
                            Text(tr("הנמך מוזיקה (YouTube) בזמן הקראה", "Приглушать музыку при озвучке", "Duck Music While Speaking"))
                            helpVoiceButton(tr("מנמיך קלות את המוזיקה ביוטיוב בזמן ההקראה ומחזיר מיד לעוצמה רגילה", "Слегка приглушает YouTube во время речи", "Gently lowers YouTube volume during speech and restores it right after"))
                        }
                    }
                }
                
                // Game Rules & Target Score (Supports exact 180!)
                Section(header: Text(tr("חוקי משחק וניקוד לניצחון", "Правила и цель игры", "Game Rules & Target Score"))) {
                    Picker(tr("כמות משתתפים", "Количество игроков", "Number of Players"), selection: $playerCount) {
                        Text(tr("2 (זוגות / יחידים)", "2 игрока / пары", "2 Players / Pairs")).tag(2)
                        Text(tr("3 שחקנים", "3 игрока", "3 Players")).tag(3)
                        Text(tr("4 שחקנים", "4 игрока", "4 Players")).tag(4)
                    }
                    
                    Stepper(value: $targetScore, in: 50...500, step: 5) {
                        HStack {
                            Text(tr("ניקוד לניצחון:", "Очков для победы:", "Target Score:"))
                            Text("\(targetScore)")
                                .font(.headline.bold())
                                .foregroundColor(.blue)
                        }
                    }
                    
                    // Quick Target Score Presets including 180
                    HStack(spacing: 8) {
                        Text(tr("בחירה מהירה:", "Быстрый выбор:", "Quick:")).font(.caption)
                        ForEach([100, 150, 180, 200], id: \.self) { val in
                            Button("\(val)") {
                                targetScore = val
                            }
                            .buttonStyle(.bordered)
                            .tint(targetScore == val ? .blue : .gray)
                        }
                    }
                    
                    Toggle(tr("עדכון קולי אוטומטי כל 50 נקודות", "Озвучивать каждые 50 очков", "Announce Every 50 Points"), isOn: $announceEvery50)
                    Toggle(tr("מנע כיבוי מסך אוטומטי", "Не выключать экран", "Keep Screen Awake"), isOn: $keepScreenAwake)
                }
                
                // Players Order (Drag & Drop) + Colors
                Section(header: HStack {
                    Text(tr("סדר ישיבה (גרור לשינוי) וצבעים", "Порядок игроков и цвета", "Player Order (Drag) & Colors"))
                    Spacer()
                    helpVoiceButton(tr("גרור את השחקנים בעזרת שלושת הפסים משמאל כדי לקבוע את סדר הישיבה סביב השולחן", "Перетащите игроков за три полоски для изменения порядка", "Drag players using the handles to match table seating order"))
                }) {
                    ForEach(0..<playerCount, id: \.self) { idx in
                        HStack(spacing: 8) {
                            TextField(tr("שם שחקן", "Имя", "Name"), text: $players[idx].name)
                                .textFieldStyle(.roundedBorder)
                            
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: players[idx].colorHex) },
                                set: { players[idx].colorHex = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { from, to in
                        players.move(fromOffsets: from, toOffset: to)
                    }
                    
                    Button(action: { clockwiseOrder.toggle() }) {
                        Label(
                            clockwiseOrder
                            ? tr("כיוון סבב: עם כיוון השעון (לחץ להיפוך)", "По часовой стрелке", "Direction: Clockwise (Tap to Flip)")
                            : tr("כיוון סבב: נגד כיוון השעון (לחץ להיפוך)", "Против часовой стрелки", "Direction: Counter-Clockwise (Tap to Flip)"),
                            systemImage: clockwiseOrder ? "arrow.clockwise" : "arrow.counterclockwise"
                        )
                    }
                }
                
                // Saved Participant Names (With Delete!)
                Section(header: Text(tr("רשימת שמות שמורה (הוספה ומחיקה)", "Сохранённые имена", "Saved Names (Add & Delete)"))) {
                    HStack {
                        TextField(tr("הוסף שם חדש...", "Новое имя...", "Add new name..."), text: $newPresetInput)
                        Button(tr("הוסף", "Добавить", "Add")) {
                            let trimmed = newPresetInput.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !savedPresets.contains(trimmed) {
                                savedPresets.append(trimmed)
                                savePresets()
                                newPresetInput = ""
                            }
                        }
                        .disabled(newPresetInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    
                    ForEach(savedPresets, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(role: .destructive) {
                                savedPresets.removeAll { $0 == name }
                                savePresets()
                            } label: {
                                Image(systemName: "trash.fill")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                
                // Visual Styling: Score Size, Score Color, Card Background, Screen Background
                Section(header: Text(tr("עיצוב, גודל וצבעי ניקוד ורקע", "Дизайн, размер и цвета", "Design, Score Size & Colors"))) {
                    VStack(alignment: .leading) {
                        Text("\(tr("גודל ספרות הניקוד", "Размер цифр счёта", "Score Font Size")): \(Int(scoreFontScale * 100))%")
                        Slider(value: $scoreFontScale, in: 0.7...1.8, step: 0.05)
                    }
                    
                    Toggle(tr("צבע מותאם לספרות הניקוד", "Свой цвет цифр счёта", "Custom Score Number Color"), isOn: $useCustomScoreColor)
                    if useCustomScoreColor {
                        ColorPicker(tr("בחר צבע לספרות", "Цвет цифр", "Pick Score Color"), selection: Binding(
                            get: { Color(hex: customScoreColorHex) },
                            set: { customScoreColorHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("צבע רקע מותאם למשבצות השחקנים", "Свой фон карточек игроков", "Custom Player Tile Background"), isOn: $useCustomCardBg)
                    if useCustomCardBg {
                        ColorPicker(tr("בחר צבע רקע למשבצות", "Цвет фона карточек", "Pick Tile Background Color"), selection: Binding(
                            get: { Color(hex: customCardBgHex) },
                            set: { customCardBgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("צבע רקע מותאם לכל המסך", "Свой цвет фона экрана", "Custom Screen Background"), isOn: $useCustomBgColor)
                    if useCustomBgColor {
                        ColorPicker(tr("בחר צבע רקע למסך", "Цвет фона экрана", "Pick Screen Background"), selection: Binding(
                            get: { Color(hex: customBgColorHex) },
                            set: { customBgColorHex = $0.toHex() }
                        ))
                    } else {
                        Toggle(tr("מצב לילה (רקע כהה)", "Тёмная тема", "Dark Mode"), isOn: $darkMode)
                    }
                }
                
                // Series Management
                Section(header: Text(tr("ניהול סדרה", "Управление серией", "Series Management"))) {
                    Button(action: {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showSaveSeriesPrompt = true
                        }
                    }) {
                        Label(tr("שמור סדרה נוכחית לארכיון", "Сохранить текущую серию", "Save Current Series"), systemImage: "square.and.arrow.down.fill")
                    }
                    
                    Button(role: .destructive, action: {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showResetSeriesAlert = true
                        }
                    }) {
                        Label(tr("איפוס סדרה (מאזן ונקודות)", "Сбросить серию", "Reset Series"), systemImage: "trash")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("הגדרות", "Настройки", "Settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סיום", "Готово", "Done")) {
                        saveActivePlayers()
                        showSettings = false
                    }
                }
            }
        }
    }
    
    private func helpVoiceButton(_ explanation: String) -> some View {
        Button(action: {
            audioManager.speak(explanation, language: lang)
        }) {
            Image(systemName: "speaker.wave.2.circle.fill")
                .foregroundColor(.blue)
        }
        .buttonStyle(.borderless)
    }
    
    // MARK: - Series Archive Sheet
    private var seriesArchiveSheetView: some View {
        NavigationView {
            List {
                Section {
                    Button(action: {
                        showSeriesArchive = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showSaveSeriesPrompt = true
                        }
                    }) {
                        Label(tr("שמור את הסדרה הנוכחית עכשיו", "Сохранить текущую серию", "Save Current Series Now"), systemImage: "plus.circle.fill")
                            .font(.headline)
                            .foregroundColor(.blue)
                    }
                }
                
                Section(header: Text(tr("סדרות שמורות (לחץ לחזרה לסדרה)", "Сохранённые серии", "Saved Series (Tap to Resume)"))) {
                    if savedSeriesList.isEmpty {
                        Text(tr("אין עדיין סדרות שמורות", "Нет сохранённых серий", "No saved series yet"))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(savedSeriesList) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.title)
                                        .font(.headline)
                                    Spacer()
                                    Text(item.dateString)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                let summary = item.players.prefix(item.playerCount)
                                    .map { "\($0.name): \($0.seriesWins) 🏆 (\($0.totalSeriesPoints) נק׳)" }
                                    .joined(separator: " | ")
                                Text(summary)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                
                                HStack {
                                    Button(tr("חזור לסדרה זו", "Вернуться к серии", "Resume This Series")) {
                                        loadSeriesFromArchive(item)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.green)
                                    
                                    Spacer()
                                    
                                    Button(role: .destructive) {
                                        savedSeriesList.removeAll { $0.id == item.id }
                                        saveSeriesArchiveList()
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.top, 4)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle(tr("ארכיון סדרות", "Архив серий", "Series Archive"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סגור", "Закрыть", "Close")) {
                        showSeriesArchive = false
                    }
                }
            }
        }
    }
}
