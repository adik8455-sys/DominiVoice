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
    var speechLocale: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
    var isRTL: Bool { self == .he }
}

enum VoiceStylePreset: String, CaseIterable, Identifiable {
    case natural = "natural"
    case energetic = "energetic"
    case deepMale = "deepMale"
    case softFemale = "softFemale"
    case radioHost = "radioHost"
    case fastPro = "fastPro"
    case youngBright = "youngBright"
    case classicCalm = "classicCalm"

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.natural, .he): return "טבעי ומאוזן (ברירת מחדל)"
        case (.energetic, .he): return "שדרן ספורט נמרץ"
        case (.deepMale, .he): return "קול גברי עמוק ובס"
        case (.softFemale, .he): return "קול נשי רך ונעים"
        case (.radioHost, .he): return "קריין רדיו סמכותי"
        case (.fastPro, .he): return "מהיר וחד (קצב גבוה)"
        case (.youngBright, .he): return "צעיר ובהיר"
        case (.classicCalm, .he): return "רגוע ואיטי (ברור במיוחד)"

        case (.natural, .ru): return "Естественный (По умолчанию)"
        case (.energetic, .ru): return "Спортивный комментатор"
        case (.deepMale, .ru): return "Глубокий мужской голос"
        case (.softFemale, .ru): return "Мягкий женский голос"
        case (.radioHost, .ru): return "Радиоведущий"
        case (.fastPro, .ru): return "Быстрый и четкий"
        case (.youngBright, .ru): return "Молодой и звонкий"
        case (.classicCalm, .ru): return "Спокойный и медленный"

        case (.natural, .en): return "Natural Balanced (Default)"
        case (.energetic, .en): return "Energetic Sports Announcer"
        case (.deepMale, .en): return "Deep Male Bass"
        case (.softFemale, .en): return "Soft Warm Female"
        case (.radioHost, .en): return "Authoritative Radio Host"
        case (.fastPro, .en): return "Fast & Crisp"
        case (.youngBright, .en): return "Young & Bright"
        case (.classicCalm, .en): return "Calm & Slow"
        }
    }

    var pitch: Float {
        switch self {
        case .natural: return 1.0
        case .energetic: return 1.12
        case .deepMale: return 0.78
        case .softFemale: return 1.18
        case .radioHost: return 0.88
        case .fastPro: return 1.04
        case .youngBright: return 1.25
        case .classicCalm: return 0.95
        }
    }

    var rate: Float {
        switch self {
        case .natural: return 0.49
        case .energetic: return 0.54
        case .deepMale: return 0.46
        case .softFemale: return 0.48
        case .radioHost: return 0.47
        case .fastPro: return 0.57
        case .youngBright: return 0.52
        case .classicCalm: return 0.42
        }
    }
}

struct SavedSeriesRecord: Codable, Identifiable {
    var id: UUID = UUID()
    var title: String
    var dateString: String
    var playerCount: Int
    var names: [String]
    var scores: [Int]
    var seriesWins: [Int]
    var seriesTotalPoints: [Int]
    var targetScore: Int
    var starterIndex: Int
}

struct ScoreAction: Identifiable {
    let id = UUID()
    let playerIndex: Int
    let points: Int
    let prevScore: Int
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: UInt64
        switch clean.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (30, 136, 229)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

final class SpeechAndAudioManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "he-IL"))
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    @Published var isListening = false
    @Published var isSpeaking = false
    @Published var lastTranscript = ""
    @Published var availableVoices: [AVSpeechSynthesisVoice] = []

    var onVoiceCommand: ((String) -> Void)?
    var duckOthersEnabled: Bool = true

    override init() {
        super.init()
        synthesizer.delegate = self
        configurePlaybackSession(ducking: false)
        reloadVoices(for: "he")
    }

    func reloadVoices(for langPrefix: String) {
        let all = AVSpeechSynthesisVoice.speechVoices()
        let matching = all.filter { $0.language.lowercased().hasPrefix(langPrefix.lowercased()) }
        DispatchQueue.main.async {
            self.availableVoices = matching.isEmpty ? all : matching
        }
    }

    func configurePlaybackSession(ducking: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            if isListening {
                var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
                if ducking && duckOthersEnabled { opts.insert(.duckOthers) }
                try session.setCategory(.playAndRecord, mode: .measurement, options: opts)
            } else {
                var opts: AVAudioSession.CategoryOptions = [.mixWithOthers]
                if ducking && duckOthersEnabled { opts.insert(.duckOthers) }
                try session.setCategory(.playback, mode: .spokenAudio, options: opts)
            }
            try session.setActive(true)
        } catch {
            print("Audio session error: \(error)")
        }
    }

    func speak(_ text: String, lang: AppLanguage, volume: Float, voiceIdentifier: String, preset: VoiceStylePreset) {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        configurePlaybackSession(ducking: true)

        let utterance = AVSpeechUtterance(string: text)
        if !voiceIdentifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: voiceIdentifier), chosen.language.lowercased().hasPrefix(lang.rawValue.lowercased()) {
            utterance.voice = chosen
        } else if let enhanced = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.lowercased().hasPrefix(lang.rawValue.lowercased()) && ($0.quality == .enhanced || $0.quality == .premium) }) {
            utterance.voice = enhanced
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: lang.speechLocale)
        }

        utterance.volume = max(0.05, min(1.0, volume))
        utterance.pitchMultiplier = preset.pitch
        utterance.rate = preset.rate

        DispatchQueue.main.async {
            self.isSpeaking = true
        }
        synthesizer.speak(utterance)
    }

    func playVictoryFanfare() {
        let notes: [SystemSoundID] = [1025, 1026, 1027, 1025]
        for (idx, soundID) in notes.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.22) {
                AudioServicesPlaySystemSound(soundID)
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
        configurePlaybackSession(ducking: false)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
        }
        configurePlaybackSession(ducking: false)
    }

    func toggleListening(lang: AppLanguage) {
        if isListening {
            stopListening()
        } else {
            startListening(lang: lang)
        }
    }

    func startListening(lang: AppLanguage) {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            guard authStatus == .authorized else { return }
            DispatchQueue.main.async {
                self.beginAudioCapture(lang: lang)
            }
        }
    }

    private func beginAudioCapture(lang: AppLanguage) {
        stopListening()
        let activeRecognizer = SFSpeechRecognizer(locale: Locale(identifier: lang.speechLocale)) ?? recognizer
        guard let activeRecognizer = activeRecognizer, activeRecognizer.isAvailable else { return }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true

        self.audioEngine = engine
        self.recognitionRequest = request
        self.isListening = true
        configurePlaybackSession(ducking: false)

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopListening()
            return
        }

        recognitionTask = activeRecognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.lastTranscript = text
                }
                if result.isFinal && !self.isSpeaking {
                    self.onVoiceCommand?(text)
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                if self.isListening {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        if self.isListening {
                            self.beginAudioCapture(lang: lang)
                        }
                    }
                }
            }
        }
    }

    func stopListening() {
        isListening = false
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        configurePlaybackSession(ducking: false)
    }
}

struct ContentView: View {
    @StateObject private var audioManager = SpeechAndAudioManager()

    @AppStorage("appLang") private var appLangRaw: String = AppLanguage.he.rawValue
    @AppStorage("playerCount") private var playerCount: Int = 2
    @AppStorage("targetScore") private var targetScore: Int = 180
    @AppStorage("speakOnEveryAdd") private var speakOnEveryAdd: Bool = true
    @AppStorage("announceEvery50") private var announceEvery50: Bool = true
    @AppStorage("speechVolume") private var speechVolume: Double = 0.9
    @AppStorage("duckYouTubeAudio") private var duckYouTubeAudio: Bool = true
    @AppStorage("selectedVoiceId") private var selectedVoiceId: String = ""
    @AppStorage("voicePresetRaw") private var voicePresetRaw: String = VoiceStylePreset.natural.rawValue

    @AppStorage("useCustomBg") private var useCustomBg: Bool = false
    @AppStorage("customBgHex") private var customBgHex: String = "#121212"
    @AppStorage("darkMode") private var darkMode: Bool = true
    @AppStorage("useCustomCardBg") private var useCustomCardBg: Bool = false
    @AppStorage("customCardBgHex") private var customCardBgHex: String = "#1E222A"
    @AppStorage("useCustomScoreColor") private var useCustomScoreColor: Bool = false
    @AppStorage("customScoreColorHex") private var customScoreColorHex: String = "#FFD60A"

    @AppStorage("scoreFontScale") private var scoreFontScale: Double = 1.15
    @AppStorage("pointButtonScale") private var pointButtonScale: Double = 1.05
    @AppStorage("cardHeightScale") private var cardHeightScale: Double = 1.0
    @AppStorage("clockwiseTurn") private var clockwiseTurn: Bool = true
    @AppStorage("keepScreenAwake") private var keepScreenAwake: Bool = true

    @AppStorage("savedNamesData") private var savedNamesData: String = "אנחנו|הם|ניצן|דני|יוסי|אבי"
    @AppStorage("activeNamesData") private var activeNamesData: String = "אנחנו|הם|שחקן 3|שחקן 4"
    @AppStorage("activeScoresData") private var activeScoresData: String = "0|0|0|0"
    @AppStorage("seriesWinsData") private var seriesWinsData: String = "0|0|0|0"
    @AppStorage("seriesTotalsData") private var seriesTotalsData: String = "0|0|0|0"
    @AppStorage("playerColorsData") private var playerColorsData: String = "#1E88E5|#E53935|#43A047|#FB8C00"
    @AppStorage("starterIndex") private var starterIndex: Int = 0
    @AppStorage("savedSeriesJSON") private var savedSeriesJSON: String = "[]"

    @State private var names: [String] = ["אנחנו", "הם", "שחקן 3", "שחקן 4"]
    @State private var scores: [Int] = [0, 0, 0, 0]
    @State private var seriesWins: [Int] = [0, 0, 0, 0]
    @State private var seriesTotals: [Int] = [0, 0, 0, 0]
    @State private var playerHexes: [String] = ["#1E88E5", "#E53935", "#43A047", "#FB8C00"]
    @State private var savedNames: [String] = []
    @State private var savedSeriesList: [SavedSeriesRecord] = []

    @State private var history: [ScoreAction] = []
    @State private var isFullScreenGame = false
    @State private var showSettings = false
    @State private var showSeriesArchive = false
    @State private var showNewGameConfirm = false
    @State private var showResetSeriesConfirm = false
    @State private var newSavedNameInput = ""
    @State private var newSeriesTitleInput = ""
    @State private var winnerBannerText: String? = nil
    @State private var pickingNameForIndex: Int? = nil

    private var lang: AppLanguage { AppLanguage(rawValue: appLangRaw) ?? .he }
    private var voicePreset: VoiceStylePreset { VoiceStylePreset(rawValue: voicePresetRaw) ?? .natural }
    private let pointValues = [5, 10, 15, 20, 25, 30, 35, 40]

    private var screenBackgroundColor: Color {
        if useCustomBg { return Color(hex: customBgHex) }
        return darkMode ? Color(hex: "#101216") : Color(hex: "#F2F4F8")
    }

    private var primaryTextColor: Color {
        if useCustomBg { return .white }
        return darkMode ? .white : .black
    }

    var body: some View {
        ZStack {
            screenBackgroundColor.ignoresSafeArea()

            if isFullScreenGame {
                fullScreenGameView
            } else {
                mainDashboardView
            }

            if let banner = winnerBannerText {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Image(systemName: "trophy.fill").foregroundColor(.yellow)
                        Text(banner).font(.headline).foregroundColor(.white)
                    }
                    .padding()
                    .background(Color.black.opacity(0.88))
                    .cornerRadius(14)
                    .shadow(radius: 8)
                    .padding(.bottom, 30)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
        .onAppear {
            loadPersistedState()
            audioManager.duckOthersEnabled = duckYouTubeAudio
            audioManager.reloadVoices(for: lang.rawValue)
            audioManager.onVoiceCommand = { cmd in handleVoiceCommand(cmd) }
            updateIdleTimer()
        }
        .onChange(of: isFullScreenGame) { _ in updateIdleTimer() }
        .onChange(of: keepScreenAwake) { _ in updateIdleTimer() }
        .onChange(of: duckYouTubeAudio) { newVal in
            audioManager.duckOthersEnabled = newVal
        }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .sheet(isPresented: $showSeriesArchive) { seriesArchiveSheet }
        .confirmationDialog(t("בחירת שם שמור", "Выбор имени", "Choose Saved Name"), isPresented: Binding(
            get: { pickingNameForIndex != nil },
            set: { if !$0 { pickingNameForIndex = nil } }
        )) {
            if let idx = pickingNameForIndex {
                ForEach(savedNames, id: \.self) { saved in
                    Button(saved) {
                        names[idx] = saved
                        savePersistedState()
                        pickingNameForIndex = nil
                    }
                }
            }
            Button(t("ביטול", "Отмена", "Cancel"), role: .cancel) { pickingNameForIndex = nil }
        }
        .alert(t("להתחיל משחק חדש?", "Начать новую игру?", "Start New Game?"), isPresented: $showNewGameConfirm) {
            Button(t("כן, אפס ניקוד", "Да, сбросить", "Yes, Reset"), role: .destructive) { startNewGame() }
            Button(t("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        }
        .alert(t("לאפס את כל הסדרה?", "Сбросить всю серию?", "Reset Entire Series?"), isPresented: $showResetSeriesConfirm) {
            Button(t("כן, אפס סדרה", "Да, сбросить серию", "Yes, Reset Series"), role: .destructive) { resetEntireSeries() }
            Button(t("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        }
    }

    // MARK: - Main Dashboard View
    private var mainDashboardView: some View {
        VStack(spacing: 8) {
            // Top Action Bar (Fixed compact height so buttons never stretch vertically)
            HStack(spacing: 6) {
                Button(action: { isFullScreenGame = true }) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                        Text(t("התחל משחק", "Начать игру", "Start Game"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(Color.green)
                    .cornerRadius(10)
                }

                Button(action: { speakCurrentScores() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "speaker.wave.2.fill")
                        Text(t("הקרא ניקוד", "Озвучить счет", "Read Score"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(Color.blue)
                    .cornerRadius(10)
                }

                Spacer(minLength: 2)

                Button(action: { audioManager.toggleListening(lang: lang) }) {
                    Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(audioManager.isListening ? Color.red : Color.gray.opacity(0.65))
                        .cornerRadius(10)
                }

                Button(action: { showSeriesArchive = true }) {
                    Image(systemName: "folder.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.indigo)
                        .cornerRadius(10)
                }

                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.orange)
                        .cornerRadius(10)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)

            // Secondary Horizontal Scrollable Controls (Prevents clipping on narrow screens)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button(action: { advanceRoundStarter() }) {
                        Label(t("סבב חדש", "Новый раунд", "New Round"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.teal)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }

                    Button(action: {
                        clockwiseTurn.toggle()
                        let dirText = clockwiseTurn ? t("כיוון השעון", "по часовой", "clockwise") : t("נגד כיוון השעון", "против часовой", "counter-clockwise")
                        speakText(dirText)
                    }) {
                        Image(systemName: clockwiseTurn ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.caption.bold())
                            .frame(width: 32, height: 32)
                            .background(Color.teal.opacity(0.75))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }

                    Button(action: { undoLastAction() }) {
                        Label(t("בטל", "Отмена", "Undo"), systemImage: "arrow.uturn.backward")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(history.isEmpty ? Color.gray.opacity(0.4) : Color.orange.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    .disabled(history.isEmpty)

                    Button(action: { speakSeriesBalance() }) {
                        Label(t("מאזן סדרה", "Баланс серии", "Series Balance"), systemImage: "trophy.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.purple)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }

                    Button(action: { speakSeriesTotalPoints() }) {
                        Label(t("סך נקודות", "Сумма очков", "Total Points"), systemImage: "sum")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.cyan.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }

                    Button(action: { showNewGameConfirm = true }) {
                        Label(t("משחק חדש", "Новая игра", "New Game"), systemImage: "arrow.counterclockwise.circle")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.red.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .padding(.horizontal, 10)
            }

            // Player Cards Area
            ScrollView {
                let indices = orderedIndicesForTable()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(indices, id: \.self) { idx in
                        playerCardView(index: idx, isFullScreen: false, availableHeight: 320, isLandscape: false)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
    }

    // MARK: - Full Screen Game View
    private var fullScreenGameView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let topBarHeight: CGFloat = 38
            let usableHeight = max(200, geo.size.height - topBarHeight - 12)
            let rows: CGFloat = (playerCount <= 2 && isLandscape) ? 1 : 2
            let cardHeight = (usableHeight / rows) - 6

            VStack(spacing: 4) {
                // Compact Top Bar in Full Screen
                HStack(spacing: 6) {
                    Button(action: { isFullScreenGame = false }) {
                        HStack(spacing: 3) {
                            Image(systemName: "xmark.circle.fill")
                            Text(t("יציאה", "Выход", "Exit"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(Color.red.opacity(0.85))
                        .foregroundColor(.white)
                        .cornerRadius(7)
                    }

                    Button(action: { speakCurrentScores() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "speaker.wave.2.fill")
                            Text(t("הקרא ניקוד", "Озвучить", "Read Score"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(7)
                    }

                    Button(action: { advanceRoundStarter() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(t("סבב חדש", "Раунд", "New Round"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(Color.teal)
                        .foregroundColor(.white)
                        .cornerRadius(7)
                    }

                    Button(action: { undoLastAction() }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.uturn.backward")
                            Text(t("בטל", "Отмена", "Undo"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(history.isEmpty ? Color.gray.opacity(0.4) : Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(7)
                    }
                    .disabled(history.isEmpty)

                    Button(action: { showNewGameConfirm = true }) {
                        HStack(spacing: 3) {
                            Image(systemName: "plus.circle.fill")
                            Text(t("משחק חדש", "Новая", "New Game"))
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(Color.purple)
                        .foregroundColor(.white)
                        .cornerRadius(7)
                    }

                    Spacer(minLength: 2)

                    Button(action: { audioManager.toggleListening(lang: lang) }) {
                        Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.caption.bold())
                            .frame(width: 30, height: 30)
                            .background(audioManager.isListening ? Color.red : Color.gray.opacity(0.6))
                            .foregroundColor(.white)
                            .cornerRadius(7)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 2)

                // Grid of Player Cards fitting 100% of screen
                let indices = orderedIndicesForTable()
                let cols = (playerCount <= 2 && !isLandscape)
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(indices, id: \.self) { idx in
                        playerCardView(index: idx, isFullScreen: true, availableHeight: cardHeight, isLandscape: isLandscape)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }

    // MARK: - Player Card Component
    private func playerCardView(index: Int, isFullScreen: Bool, availableHeight: CGFloat, isLandscape: Bool) -> some View {
        let pColor = Color(hex: playerHexes[index])
        let cardBg = useCustomCardBg ? Color(hex: customCardBgHex) : pColor.opacity(darkMode ? 0.22 : 0.14)
        let scoreColor = useCustomScoreColor ? Color(hex: customScoreColorHex) : pColor
        let isStarter = (starterIndex == index)
        let baseScoreSize: CGFloat = isFullScreen ? (isLandscape ? 38 : 50) : 44
        let computedScoreFont = baseScoreSize * CGFloat(scoreFontScale)
        let btnHeight: CGFloat = (isFullScreen && isLandscape ? 26 : 32) * CGFloat(pointButtonScale)
        let btnFontSize: CGFloat = (isFullScreen && isLandscape ? 12 : 14) * CGFloat(pointButtonScale)

        return VStack(spacing: isFullScreen && isLandscape ? 3 : 6) {
            // Header: Starter Star + Editable Name + Saved List Picker + Series Trophy
            HStack(spacing: 4) {
                Button(action: {
                    starterIndex = index
                    savePersistedState()
                    let msg = t("המתחיל כעת הוא \(names[index])", "Начинает \(names[index])", "\(names[index]) starts first")
                    speakText(msg)
                }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundColor(isStarter ? .yellow : .gray)
                }

                if isFullScreen {
                    Text(names[index])
                        .font(.headline.bold())
                        .foregroundColor(primaryTextColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    TextField("", text: Binding(
                        get: { names[index] },
                        set: { names[index] = $0; savePersistedState() }
                    ))
                    .font(.subheadline.bold())
                    .foregroundColor(primaryTextColor)
                    .lineLimit(1)

                    Button(action: { pickingNameForIndex = index }) {
                        Image(systemName: "list.bullet.circle")
                            .font(.subheadline)
                            .foregroundColor(pColor)
                    }
                }

                Spacer(minLength: 2)

                // Series Trophy Badge (Visible in both Normal and Full Screen)
                HStack(spacing: 2) {
                    Image(systemName: "trophy.fill")
                        .font(.caption2)
                        .foregroundColor(.yellow)
                    Text("\(seriesWins[index])")
                        .font(.caption.bold())
                        .foregroundColor(primaryTextColor)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.35))
                .cornerRadius(6)
            }

            // Big Score Display
            Text("\(scores[index])")
                .font(.system(size: computedScoreFont, weight: .heavy, design: .rounded))
                .foregroundColor(scoreColor)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            // 8 Point Buttons (+5 to +40) in 2 rows of 4
            let gridCols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)
            LazyVGrid(columns: gridCols, spacing: 4) {
                ForEach(pointValues, id: \.self) { pts in
                    Button(action: { addPoints(pts, to: index) }) {
                        Text("+\(pts)")
                            .font(.system(size: btnFontSize, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: btnHeight)
                            .background(pColor)
                            .cornerRadius(7)
                    }
                }
            }
        }
        .padding(isFullScreen && isLandscape ? 6 : 8)
        .frame(maxWidth: .infinity)
        .frame(height: isFullScreen ? max(110, availableHeight * CGFloat(cardHeightScale)) : nil)
        .background(cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isStarter ? Color.yellow : pColor, lineWidth: isStarter ? 2.5 : 1.5)
        )
        .cornerRadius(12)
    }

    // MARK: - Settings Sheet
    private var settingsSheet: some View {
        NavigationView {
            Form {
                // 1. Language & Target Score
                Section(header: settingHeader(t("שפה ויעד ניצחון", "Язык и цель", "Language & Target Score"), help: t("בחר שפה ואת ניקוד היעד לניצחון במשחקון, ברירת המחדל היא 180", "Выберите язык и целевой счет победы", "Choose language and target winning score"))) {
                    Picker(t("שפת אפליקציה", "Язык", "Language"), selection: $appLangRaw) {
                        ForEach(AppLanguage.allCases) { l in
                            Text(l.displayName).tag(l.rawValue)
                        }
                    }
                    .onChange(of: appLangRaw) { _ in
                        audioManager.reloadVoices(for: lang.rawValue)
                    }

                    Stepper(value: $targetScore, in: 50...500, step: 5) {
                        HStack {
                            Text(t("ניקוד לניצחון:", "Очки для победы:", "Target Score:"))
                            Spacer()
                            Text("\(targetScore)").bold().foregroundColor(.blue)
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach([100, 150, 180, 200], id: \.self) { preset in
                            Button("\(preset)") { targetScore = preset }
                                .buttonStyle(.bordered)
                                .tint(targetScore == preset ? .blue : .gray)
                        }
                    }
                }

                // 2. Voice & Speech Customization (Many Voice Styles + System Voices)
                Section(header: settingHeader(t("קול הקראה, סגנון ושמע", "Голос и звук", "Voice & Speech"), help: t("כאן ניתן לבחור מתוך 8 סגנונות קריינות שונים, לשלוט בעוצמת ההקראה בנפרד מהטלפון ולהשמיע דוגמה", "Выберите стиль голоса и громкость озвучки", "Choose from 8 voice styles and independent speech volume"))) {
                    Toggle(t("הקרא ניקוד בכל הוספה (כולל סך הכל)", "Озвучивать каждое добавление", "Speak on every score add"), isOn: $speakOnEveryAdd)
                    Toggle(t("הכרז אוטומטית כל 50 נקודות", "Объявлять каждые 50 очков", "Announce every 50 points"), isOn: $announceEvery50)
                    Toggle(t("הנמך מוזיקה (YouTube) בזמן הקראה", "Приглушать музыку при озвучке", "Duck YouTube audio while speaking"), isOn: $duckYouTubeAudio)

                    Picker(t("סגנון קריין (8 אפשרויות)", "Стиль диктора (8 вариантов)", "Announcer Style (8 options)"), selection: $voicePresetRaw) {
                        ForEach(VoiceStylePreset.allCases) { preset in
                            Text(preset.title(lang: lang)).tag(preset.rawValue)
                        }
                    }

                    if !audioManager.availableVoices.isEmpty {
                        Picker(t("קול מערכת iOS", "Системный голос iOS", "iOS System Voice"), selection: $selectedVoiceId) {
                            Text(t("אוטומטי (הטוב ביותר)", "Автоматически", "Automatic (Best)")).tag("")
                            ForEach(audioManager.availableVoices, id: \.identifier) { v in
                                let star = (v.quality == .enhanced || v.quality == .premium) ? " ★" : ""
                                Text("\(v.name)\(star)").tag(v.identifier)
                            }
                        }
                    }

                    VStack(alignment: .leading) {
                        Text("\(t("עוצמת הקראה נפרדת:", "Громкость озвучки:", "Speech Volume:")) \(Int(speechVolume * 100))%")
                        Slider(value: $speechVolume, in: 0.1...1.0, step: 0.05)
                    }

                    Button(action: {
                        let sample = t("ניצן, פלוס 20 נקודות, סך הכל 140!", "Ницан, плюс 20 очков, всего 140!", "Nitzan, plus 20 points, total 140!")
                        speakText(sample)
                    }) {
                        Label(t("🔊 השמע דוגמת קול עכשיו", "🔊 Проверить голос", "🔊 Test Voice Sample"), systemImage: "play.circle.fill")
                            .foregroundColor(.blue)
                    }
                }

                // 3. Players Count, Drag Reordering & Turn Direction
                Section(header: settingHeader(t("משתתפים, סדר ישיבה וכיוון סבב", "Игроки и порядок хода", "Players & Turn Order"), help: t("בחר 2, 3 או 4 משתתפים, גרור את השמות לסידור סביב השולחן והפוך את כיוון הסבב", "Настройте количество и порядок игроков", "Set 2, 3, or 4 players and drag to reorder"))) {
                    Picker(t("כמות משתתפים", "Количество игроков", "Players"), selection: $playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)

                    Toggle(t("סבב עם כיוון השעון", "По часовой стрелке", "Clockwise Turn Order"), isOn: $clockwiseTurn)

                    ForEach(0..<playerCount, id: \.self) { idx in
                        HStack {
                            Image(systemName: "line.3.horizontal").foregroundColor(.gray)
                            TextField(t("שם שחקן \(idx + 1)", "Игрок \(idx + 1)", "Player \(idx + 1)"), text: Binding(
                                get: { names[idx] },
                                set: { names[idx] = $0; savePersistedState() }
                            ))
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: playerHexes[idx]) },
                                set: { playerHexes[idx] = $0.toHex(); savePersistedState() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { source, destination in
                        names.move(fromOffsets: source, toOffset: destination)
                        scores.move(fromOffsets: source, toOffset: destination)
                        seriesWins.move(fromOffsets: source, toOffset: destination)
                        seriesTotals.move(fromOffsets: source, toOffset: destination)
                        playerHexes.move(fromOffsets: source, toOffset: destination)
                        savePersistedState()
                    }
                }

                // 4. Saved Names Management (Add & Delete)
                Section(header: settingHeader(t("רשימת שמות שמורים (הוספה ומחיקה)", "Сохраненные имена", "Saved Player Names"), help: t("הוסף שמות קבועים לבחירה מהירה או מחק שמות קיימים", "Добавляйте или удаляйте имена", "Add or delete saved player names"))) {
                    HStack {
                        TextField(t("שם חדש להוספה...", "Новое имя...", "New name..."), text: $newSavedNameInput)
                        Button(t("הוסף", "Добавить", "Add")) {
                            let trimmed = newSavedNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty && !savedNames.contains(trimmed) {
                                savedNames.append(trimmed)
                                newSavedNameInput = ""
                                savePersistedState()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    ForEach(savedNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(role: .destructive) {
                                savedNames.removeAll { $0 == name }
                                savePersistedState()
                            } label: {
                                Image(systemName: "trash").foregroundColor(.red)
                            }
                        }
                    }
                    .onDelete { offsets in
                        savedNames.remove(atOffsets: offsets)
                        savePersistedState()
                    }
                }

                // 5. Sizes & Custom Colors
                Section(header: settingHeader(t("גדלים, צבעי רקע וניקוד", "Размеры и цвета", "Sizes & Colors"), help: t("הגדל או הקטן את ספרות הניקוד ואת כפתורי הפלוס, ובחר צבעים אישיים לרקע ולמשבצות", "Настройте размеры шрифта, кнопок и цвета", "Adjust score size, button size, and custom colors"))) {
                    VStack(alignment: .leading) {
                        Text("\(t("גודל ספרות ניקוד:", "Размер цифр счета:", "Score Font Size:")) \(Int(scoreFontScale * 100))%")
                        Slider(value: $scoreFontScale, in: 0.7...1.8, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        Text("\(t("גודל כפתורי ניקוד (+5 עד +40):", "Размер кнопок (+5..+40):", "Point Buttons Size:")) \(Int(pointButtonScale * 100))%")
                        Slider(value: $pointButtonScale, in: 0.8...1.6, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        Text("\(t("גובה משבצות במסך מלא:", "Высота карточек:", "Full-Screen Card Height:")) \(Int(cardHeightScale * 100))%")
                        Slider(value: $cardHeightScale, in: 0.75...1.25, step: 0.05)
                    }

                    Toggle(t("מנע כיבוי מסך אוטומטי", "Не выключать экран", "Keep Screen Awake"), isOn: $keepScreenAwake)
                    Toggle(t("מצב כהה (לילה)", "Темная тема", "Dark Mode"), isOn: $darkMode)

                    Toggle(t("צבע רקע מותאם למסך", "Свой цвет фона", "Custom Screen Background"), isOn: $useCustomBg)
                    if useCustomBg {
                        ColorPicker(t("בחר צבע רקע", "Цвет фона", "Background Color"), selection: Binding(
                            get: { Color(hex: customBgHex) },
                            set: { customBgHex = $0.toHex() }
                        ))
                    }

                    Toggle(t("צבע רקע מותאם למשבצות", "Свой цвет карточек", "Custom Card Background"), isOn: $useCustomCardBg)
                    if useCustomCardBg {
                        ColorPicker(t("בחר צבע למשבצות", "Цвет карточек", "Card Color"), selection: Binding(
                            get: { Color(hex: customCardBgHex) },
                            set: { customCardBgHex = $0.toHex() }
                        ))
                    }

                    Toggle(t("צבע מותאם לספרות הניקוד", "Свой цвет цифр счета", "Custom Score Color"), isOn: $useCustomScoreColor)
                    if useCustomScoreColor {
                        ColorPicker(t("בחר צבע לניקוד", "Цвет счета", "Score Text Color"), selection: Binding(
                            get: { Color(hex: customScoreColorHex) },
                            set: { customScoreColorHex = $0.toHex() }
                        ))
                    }
                }

                // 6. Reset Series
                Section {
                    Button(role: .destructive) {
                        showSettings = false
                        showResetSeriesConfirm = true
                    } label: {
                        Label(t("איפוס סדרה מלא (ניצחונות וסך נקודות)", "Сбросить всю серию", "Reset Entire Series"), systemImage: "trash.fill")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(t("הגדרות", "Настройки", "Settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("סיום", "Готово", "Done")) {
                        savePersistedState()
                        showSettings = false
                    }
                }
            }
        }
    }

    // MARK: - Series Archive Sheet
    private var seriesArchiveSheet: some View {
        NavigationView {
            List {
                Section(header: Text(t("שמירת הסדרה הנוכחית", "Сохранить текущую серию", "Save Current Series"))) {
                    HStack {
                        TextField(t("שם הסדרה (למשל: שישי בערב)", "Название серии", "Series title"), text: $newSeriesTitleInput)
                        Button(t("שמור סדרה", "Сохранить", "Save")) {
                            saveCurrentSeriesToArchive()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                Section(header: Text(t("סדרות שמורות (לחץ לחזרה)", "Сохраненные серии", "Saved Series"))) {
                    if savedSeriesList.isEmpty {
                        Text(t("אין עדיין סדרות שמורות", "Нет сохраненных серий", "No saved series yet"))
                            .foregroundColor(.gray)
                    } else {
                        ForEach(savedSeriesList) { rec in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(rec.title).font(.headline)
                                    Spacer()
                                    Text(rec.dateString).font(.caption).foregroundColor(.gray)
                                }
                                Text(summaryLine(for: rec))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                Button(action: {
                                    restoreSeries(rec)
                                    showSeriesArchive = false
                                }) {
                                    Label(t("חזור לסדרה זו", "Вернуться к серии", "Resume This Series"), systemImage: "arrow.uturn.left.circle.fill")
                                        .font(.subheadline.bold())
                                        .foregroundColor(.green)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { offsets in
                            savedSeriesList.remove(atOffsets: offsets)
                            persistSeriesArchive()
                        }
                    }
                }
            }
            .navigationTitle(t("סדרות שמורות", "Архив серий", "Series Archive"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("סגור", "Закрыть", "Close")) { showSeriesArchive = false }
                }
            }
        }
    }

    // MARK: - Helpers & Logic
    private func settingHeader(_ title: String, help: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: { speakText(help) }) {
                Image(systemName: "speaker.wave.2.circle.fill")
                    .font(.body)
                    .foregroundColor(.blue)
            }
        }
    }

    private func orderedIndicesForTable() -> [Int] {
        if playerCount == 2 { return [0, 1] }
        if playerCount == 3 {
            return clockwiseTurn ? [0, 1, 2] : [1, 0, 2]
        }
        // 4 players arranged around table without diagonal crossing
        return clockwiseTurn ? [0, 1, 3, 2] : [1, 0, 2, 3]
    }

    private func addPoints(_ points: Int, to idx: Int) {
        guard idx >= 0 && idx < playerCount else { return }
        let prev = scores[idx]
        let updated = prev + points
        scores[idx] = updated
        seriesTotals[idx] += points
        history.append(ScoreAction(playerIndex: idx, points: points, prevScore: prev))
        savePersistedState()

        if updated >= targetScore {
            seriesWins[idx] += 1
            savePersistedState()
            audioManager.playVictoryFanfare()
            let winMsg = t(
                "ניצחון ל\(names[idx]) עם \(updated) נקודות! מאזן הסדרה כעת: \(seriesSummaryText())",
                "Победа \(names[idx]) со счетом \(updated)! Счет серии: \(seriesSummaryText())",
                "\(names[idx]) wins with \(updated) points! Series score: \(seriesSummaryText())"
            )
            withAnimation { winnerBannerText = winMsg }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                withAnimation { winnerBannerText = nil }
            }
            speakText(winMsg)
            return
        }

        let crossed50 = (updated / 50) > (prev / 50)
        if crossed50 && announceEvery50 {
            let milestone = (updated / 50) * 50
            let msg = t(
                "\(names[idx]), פלוס \(points) נקודות, סך הכל \(updated). חציית \(milestone) נקודות! \(allScoresSummaryText())",
                "\(names[idx]), плюс \(points), всего \(updated). Пройдено \(milestone) очков! \(allScoresSummaryText())",
                "\(names[idx]), plus \(points), total \(updated). Passed \(milestone) points! \(allScoresSummaryText())"
            )
            speakText(msg)
        } else if speakOnEveryAdd {
            let msg = t(
                "\(names[idx]), פלוס \(points) נקודות, סך הכל \(updated)",
                "\(names[idx]), плюс \(points) очков, всего \(updated)",
                "\(names[idx]), plus \(points) points, total \(updated)"
            )
            speakText(msg)
        }
    }

    private func undoLastAction() {
        guard let last = history.popLast() else { return }
        scores[last.playerIndex] = last.prevScore
        seriesTotals[last.playerIndex] = max(0, seriesTotals[last.playerIndex] - last.points)
        savePersistedState()
        speakText(t("בוטל מהלך אחרון", "Последний ход отменен", "Last action undone"))
    }

    private func advanceRoundStarter() {
        let step = clockwiseTurn ? 1 : (playerCount - 1)
        starterIndex = (starterIndex + step) % playerCount
        savePersistedState()
        let msg = t(
            "סבב חדש. עכשיו התור להתחיל של \(names[starterIndex])",
            "Новый раунд. Сейчас начинает \(names[starterIndex])",
            "New round. Now it is \(names[starterIndex])'s turn to start"
        )
        speakText(msg)
    }

    private func startNewGame() {
        for i in 0..<4 { scores[i] = 0 }
        history.removeAll()
        winnerBannerText = nil
        savePersistedState()
        speakText(t("משחק חדש התחיל", "Новая игра началась", "New game started"))
    }

    private func resetEntireSeries() {
        for i in 0..<4 {
            scores[i] = 0
            seriesWins[i] = 0
            seriesTotals[i] = 0
        }
        history.removeAll()
        winnerBannerText = nil
        savePersistedState()
        speakText(t("הסדרה אופסה בהצלחה", "Серия сброшена", "Series reset"))
    }

    private func speakCurrentScores() {
        let activeScores = (0..<playerCount).map { scores[$0] }
        if Set(activeScores).count == 1 && activeScores[0] > 0 {
            let tieMsg = t(
                "תיקו! \(allScoresSummaryText())",
                "Ничья! \(allScoresSummaryText())",
                "It's a tie! \(allScoresSummaryText())"
            )
            speakText(tieMsg)
        } else {
            speakText(allScoresSummaryText())
        }
    }

    private func speakSeriesBalance() {
        speakText(t("מאזן הסדרה: \(seriesSummaryText())", "Баланс серии: \(seriesSummaryText())", "Series balance: \(seriesSummaryText())"))
    }

    private func speakSeriesTotalPoints() {
        let parts = (0..<playerCount).map { "\(names[$0]): \(seriesTotals[$0])" }
        let msg = t(
            "סך כל הנקודות בסדרה: \(parts.joined(separator: ", "))",
            "Общая сумма очков в серии: \(parts.joined(separator: ", "))",
            "Total series points: \(parts.joined(separator: ", "))"
        )
        speakText(msg)
    }

    private func allScoresSummaryText() -> String {
        (0..<playerCount).map { "\(names[$0]) \(scores[$0])" }.joined(separator: ", ")
    }

    private func seriesSummaryText() -> String {
        (0..<playerCount).map { "\(names[$0]) \(seriesWins[$0])" }.joined(separator: ", ")
    }

    private func speakText(_ text: String) {
        audioManager.speak(text, lang: lang, volume: Float(speechVolume), voiceIdentifier: selectedVoiceId, preset: voicePreset)
    }

    private func handleVoiceCommand(_ raw: String) {
        let text = raw.lowercased()
        let numbers = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        guard let pts = numbers.first(where: { pointValues.contains($0) }) else { return }

        for i in 0..<playerCount {
            if text.contains(names[i].lowercased()) {
                addPoints(pts, to: i)
                return
            }
        }
        let ordinals = [
            ["ראשון", "1", "первый", "first"],
            ["שני", "2", "второй", "second"],
            ["שלישי", "3", "третий", "third"],
            ["רביעי", "4", "четвертый", "fourth"]
        ]
        for i in 0..<playerCount {
            if ordinals[i].contains(where: { text.contains($0) }) {
                addPoints(pts, to: i)
                return
            }
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (isFullScreenGame || keepScreenAwake)
    }

    private func saveCurrentSeriesToArchive() {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM/yyyy HH:mm"
        let title = newSeriesTitleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (0..<playerCount).map { names[$0] }.joined(separator: " - ")
            : newSeriesTitleInput
        let rec = SavedSeriesRecord(
            title: title,
            dateString: formatter.string(from: Date()),
            playerCount: playerCount,
            names: names,
            scores: scores,
            seriesWins: seriesWins,
            seriesTotalPoints: seriesTotals,
            targetScore: targetScore,
            starterIndex: starterIndex
        )
        savedSeriesList.insert(rec, at: 0)
        newSeriesTitleInput = ""
        persistSeriesArchive()
        speakText(t("הסדרה נשמרה", "Серия сохранена", "Series saved"))
    }

    private func restoreSeries(_ rec: SavedSeriesRecord) {
        playerCount = rec.playerCount
        names = rec.names
        scores = rec.scores
        seriesWins = rec.seriesWins
        seriesTotals = rec.seriesTotalPoints
        targetScore = rec.targetScore
        starterIndex = rec.starterIndex
        savePersistedState()
        speakText(t("נטענה סדרה: \(rec.title)", "Загружена серия: \(rec.title)", "Loaded series: \(rec.title)"))
    }

    private func summaryLine(for rec: SavedSeriesRecord) -> String {
        (0..<rec.playerCount).map { "\(rec.names[$0]): 🏆\(rec.seriesWins[$0]) (\(rec.scores[$0]))" }.joined(separator: " | ")
    }

    private func savePersistedState() {
        savedNamesData = savedNames.joined(separator: "|")
        activeNamesData = names.joined(separator: "|")
        activeScoresData = scores.map { String($0) }.joined(separator: "|")
        seriesWinsData = seriesWins.map { String($0) }.joined(separator: "|")
        seriesTotalsData = seriesTotals.map { String($0) }.joined(separator: "|")
        playerColorsData = playerHexes.joined(separator: "|")
    }

    private func loadPersistedState() {
        savedNames = savedNamesData.split(separator: "|").map { String($0) }
        let loadedNames = activeNamesData.split(separator: "|").map { String($0) }
        if loadedNames.count >= 4 { names = Array(loadedNames.prefix(4)) }

        let loadedScores = activeScoresData.split(separator: "|").compactMap { Int($0) }
        if loadedScores.count >= 4 { scores = Array(loadedScores.prefix(4)) }

        let loadedWins = seriesWinsData.split(separator: "|").compactMap { Int($0) }
        if loadedWins.count >= 4 { seriesWins = Array(loadedWins.prefix(4)) }

        let loadedTotals = seriesTotalsData.split(separator: "|").compactMap { Int($0) }
        if loadedTotals.count >= 4 { seriesTotals = Array(loadedTotals.prefix(4)) }

        let loadedHexes = playerColorsData.split(separator: "|").map { String($0) }
        if loadedHexes.count >= 4 { playerHexes = Array(loadedHexes.prefix(4)) }

        if let data = savedSeriesJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([SavedSeriesRecord].self, from: data) {
            savedSeriesList = decoded
        }
    }

    private func persistSeriesArchive() {
        if let encoded = try? JSONEncoder().encode(savedSeriesList),
           let str = String(data: encoded, encoding: .utf8) {
            savedSeriesJSON = str
        }
    }

    private func t(_ he: String, _ ru: String, _ en: String) -> String {
        switch lang {
        case .he: return he
        case .ru: return ru
        case .en: return en
        }
    }
}
