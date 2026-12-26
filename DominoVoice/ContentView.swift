import SwiftUI
import AVFoundation
import Speech

// MARK: - Models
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
    
    var localeIdentifier: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
}

struct Player: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var score: Int = 0
    var seriesWins: Int = 0
    var totalSeriesPoints: Int = 0
    var colorHex: String = "#007AFF"
}

struct VoiceCommandItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var phrase: String
    var points: Int
}

// MARK: - Color Helper
extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleaned.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 122, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
    
    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        let rgb: Int = (Int)(r * 255) << 16 | (Int)(g * 255) << 8 | (Int)(b * 255) << 0
        return String(format: "#%06x", rgb)
    }
}

// MARK: - Speech & Audio Manager
class SpeechManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var lastRecognizedText = ""
    @Published var isSpeaking = false
    
    private let synthesizer = AVSpeechSynthesizer()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    
    var onCommandRecognized: ((String) -> Void)?
    var speechVolume: Float = 1.0
    var duckMusic: Bool = true
    var language: AppLanguage = .he
    
    private var pauseTimer: Timer?
    private var lastHandledTranscript = ""
    
    override init() {
        super.init()
        synthesizer.delegate = self
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    func configureAudioSession(forRecording: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            if duckMusic {
                options.insert(.duckOthers)
            } else {
                options.insert(.mixWithOthers)
            }
            if forRecording {
                try session.setCategory(.playAndRecord, mode: .default, options: options)
            } else {
                try session.setCategory(.playback, mode: .spokenAudio, options: options)
            }
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("AudioSession error: \(error)")
        }
    }
    
    func speak(_ text: String, playFanfare: Bool = false) {
        let wasListening = isListening
        if wasListening {
            stopListeningInternal()
        }
        
        configureAudioSession(forRecording: false)
        isSpeaking = true
        
        if playFanfare {
            AudioServicesPlaySystemSound(1025)
        }
        
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.localeIdentifier)
        utterance.volume = max(0.05, min(1.0, speechVolume))
        utterance.rate = 0.50
        utterance.preUtteranceDelay = 0.15
        
        synthesizer.speak(utterance)
        
        if wasListening {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(max(1.8, Double(text.count) * 0.08))) { [weak self] in
                guard let self = self else { return }
                if !self.synthesizer.isSpeaking {
                    self.isSpeaking = false
                    self.startListening()
                }
            }
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
            if self.isListening {
                self.startListening()
            } else {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }
    
    func toggleListening() {
        if isListening {
            isListening = false
            stopListeningInternal()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } else {
            isListening = true
            startListening()
        }
    }
    
    private func stopListeningInternal() {
        pauseTimer?.invalidate()
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }
    
    func startListening() {
        stopListeningInternal()
        guard isListening else { return }
        
        configureAudioSession(forRecording: true)
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeIdentifier))
        
        guard let recognizer = speechRecognizer, recognizer.isAvailable else { return }
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            recognitionRequest.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            return
        }
        
        lastHandledTranscript = ""
        
        recognitionTask = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.lastRecognizedText = text
                    self.pauseTimer?.invalidate()
                    self.pauseTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { _ in
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty && trimmed != self.lastHandledTranscript {
                            self.lastHandledTranscript = trimmed
                            self.onCommandRecognized?(trimmed)
                            if self.isListening && !self.isSpeaking {
                                self.startListening()
                            }
                        }
                    }
                }
            }
            if error != nil && self.isListening && !self.isSpeaking {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.startListening()
                }
            }
        }
    }
}

// MARK: - Main ContentView
struct ContentView: View {
    @StateObject private var speechManager = SpeechManager()
    
    // Game State
    @State private var players: [Player] = [
        Player(name: "זוג א׳", colorHex: "#007AFF"),
        Player(name: "זוג ב׳", colorHex: "#FF3B30")
    ]
    @AppStorage("playerCount") private var playerCount: Int = 2
    @AppStorage("targetScore") private var targetScore: Int = 180
    @AppStorage("starterIndex") private var starterIndex: Int = 0
    @AppStorage("clockwiseOrder") private var clockwiseOrder: Bool = true
    
    // Appearance & Sizing
    @AppStorage("languageCode") private var languageCode: String = "he"
    @AppStorage("darkMode") private var darkMode: Bool = true
    @AppStorage("useCustomBgColor") private var useCustomBgColor: Bool = false
    @AppStorage("customBgHex") private var customBgHex: String = "#101820"
    
    @AppStorage("useCustomCardBg") private var useCustomCardBg: Bool = false
    @AppStorage("customCardBgHex") private var customCardBgHex: String = "#1C1C1E"
    
    @AppStorage("useCustomScoreColor") private var useCustomScoreColor: Bool = false
    @AppStorage("customScoreHex") private var customScoreHex: String = "#FFD60A"
    @AppStorage("scoreFontScale") private var scoreFontScale: Double = 1.0
    @AppStorage("cardScale") private var cardScale: Double = 1.0
    
    // Audio & Automation
    @AppStorage("speechVolume") private var speechVolume: Double = 1.0
    @AppStorage("duckMusic") private var duckMusic: Bool = true
    @AppStorage("announceEvery50") private var announceEvery50: Bool = true
    
    // Saved Rosters & Custom Commands
    @State private var savedNames: [String] = ["זוג א׳", "זוג ב׳", "ניצן", "אדי", "דני", "יוסי"]
    @State private var newSavedName: String = ""
    @State private var customCommands: [VoiceCommandItem] = [
        VoiceCommandItem(phrase: "דאבל", points: 20),
        VoiceCommandItem(phrase: "סגירה", points: 30)
    ]
    @State private var newCommandPhrase: String = ""
    @State private var newCommandPoints: Int = 10
    
    // UI Navigation & Alerts
    @State private var showSettings = false
    @State private var isFullScreen = false
    @State private var showResetSeriesAlert = false
    @State private var showTotalSeriesSheet = false
    @State private var winnerAlertText: String? = nil
    @State private var historyStack: [[Player]] = []
    
    private var lang: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .he
    }
    
    private var appBackgroundColor: Color {
        if useCustomBgColor {
            return Color(hex: customBgHex)
        }
        return darkMode ? Color.black : Color(UIColor.systemGroupedBackground)
    }
    
    private var primaryTextColor: Color {
        if useCustomBgColor {
            return .white
        }
        return darkMode ? .white : .black
    }
    
    // MARK: - Localization Helper
    func tr(_ key: String) -> String {
        switch lang {
        case .he:
            switch key {
            case "app_title": return "DominoVoice"
            case "start_game": return "התחל משחק"
            case "exit_full": return "יציאה"
            case "read_score": return "הקרא ניקוד"
            case "read_series": return "מאזן סדרה"
            case "total_series": return "סך נקודות סדרה"
            case "new_round": return "סבב חדש"
            case "flip_dir": return "הפוך כיוון"
            case "new_game": return "משחק חדש"
            case "undo": return "בטל מהלך"
            case "listen_on": return "מאזין לקול..."
            case "listen_off": return "הפעל מיקרופון"
            case "settings": return "הגדרות"
            case "done": return "סיום"
            case "starter_badge": return "מתחיל (5:5)"
            case "series_wins": return "ניצחונות"
            case "language": return "שפה / Language"
            case "game_mode": return "מצב משחק וכמות משתתפים"
            case "target_score": return "יעד ניצחון"
            case "player_order": return "סדר ישיבה וגרירת שחקנים"
            case "saved_names": return "רשימת שמות שמורה"
            case "add_name": return "הוסף שם חדש"
            case "appearance": return "עיצוב, צבעים וגודל ניקוד"
            case "dark_mode": return "מצב לילה (רקע שחור)"
            case "custom_bg": return "צבע רקע מותאם למסך"
            case "bg_color": return "בחר צבע רקע"
            case "custom_card_bg": return "צבע רקע מותאם למשבצות"
            case "card_bg_color": return "בחר צבע משבצת"
            case "custom_score_color": return "צבע מותאם לספרות הניקוד"
            case "score_color": return "בחר צבע ספרות"
            case "score_size": return "גודל ספרות הניקוד"
            case "card_size": return "גודל משבצות במסך מלא"
            case "audio_settings": return "שמע והקראה קולית"
            case "speech_vol": return "עוצמת הקראה (נפרד מהטלפון)"
            case "duck_music": return "הנמכת מוזיקה בזמן הקראה"
            case "auto_50": return "עדכון קולי כל 50 נקודות"
            case "custom_commands": return "פקודות קוליות אישיות"
            case "reset_series": return "איפוס סדרה מלא"
            case "reset_confirm_title": return "איפוס סדרה"
            case "reset_confirm_msg": return "לאפס את מאזן הניצחונות ואת סך הנקודות המצטבר של כל השחקנים?"
            case "cancel": return "ביטול"
            case "confirm": return "אפס הכל"
            default: return key
            }
        case .ru:
            switch key {
            case "app_title": return "DominoVoice"
            case "start_game": return "Начать игру"
            case "exit_full": return "Выход"
            case "read_score": return "Озвучить счёт"
            case "read_series": return "Счёт серии"
            case "total_series": return "Всего очков серии"
            case "new_round": return "Новый круг"
            case "flip_dir": return "Сменить круг"
            case "new_game": return "Новая игра"
            case "undo": return "Отмена"
            case "listen_on": return "Слушаю..."
            case "listen_off": return "Микрофон"
            case "settings": return "Настройки"
            case "done": return "Готово"
            case "starter_badge": return "Ходит (5:5)"
            case "series_wins": return "Победы"
            case "language": return "Язык / Language"
            case "game_mode": return "Количество игроков"
            case "target_score": return "Цель игры"
            case "player_order": return "Порядок игроков (перетащите)"
            case "saved_names": return "Сохранённые имена"
            case "add_name": return "Добавить имя"
            case "appearance": return "Цвета и размер счёта"
            case "dark_mode": return "Тёмная тема"
            case "custom_bg": return "Свой цвет фона"
            case "bg_color": return "Цвет фона"
            case "custom_card_bg": return "Свой цвет карточек"
            case "card_bg_color": return "Цвет карточек"
            case "custom_score_color": return "Свой цвет цифр счёта"
            case "score_color": return "Цвет цифр"
            case "score_size": return "Размер цифр счёта"
            case "card_size": return "Размер карточек"
            case "audio_settings": return "Звук и озвучка"
            case "speech_vol": return "Громкость речи"
            case "duck_music": return "Приглушать музыку при речи"
            case "auto_50": return "Озвучивать каждые 50 очков"
            case "custom_commands": return "Свои голосовые команды"
            case "reset_series": return "Сбросить серию"
            case "reset_confirm_title": return "Сброс серии"
            case "reset_confirm_msg": return "Сбросить победы и общие очки серии?"
            case "cancel": return "Отмена"
            case "confirm": return "Сбросить"
            default: return key
            }
        case .en:
            switch key {
            case "app_title": return "DominoVoice"
            case "start_game": return "Start Game"
            case "exit_full": return "Exit"
            case "read_score": return "Read Score"
            case "read_series": return "Series Score"
            case "total_series": return "Total Series Pts"
            case "new_round": return "New Round"
            case "flip_dir": return "Reverse Order"
            case "new_game": return "New Game"
            case "undo": return "Undo"
            case "listen_on": return "Listening..."
            case "listen_off": return "Mic Off"
            case "settings": return "Settings"
            case "done": return "Done"
            case "starter_badge": return "Starts (5:5)"
            case "series_wins": return "Wins"
            case "language": return "Language"
            case "game_mode": return "Player Count"
            case "target_score": return "Target Score"
            case "player_order": return "Seating Order (Drag to Reorder)"
            case "saved_names": return "Saved Player Names"
            case "add_name": return "Add New Name"
            case "appearance": return "Colors & Score Size"
            case "dark_mode": return "Dark Mode"
            case "custom_bg": return "Custom Screen Background"
            case "bg_color": return "Background Color"
            case "custom_card_bg": return "Custom Card Background"
            case "card_bg_color": return "Card Color"
            case "custom_score_color": return "Custom Score Text Color"
            case "score_color": return "Score Text Color"
            case "score_size": return "Score Font Size"
            case "card_size": return "Full-Screen Card Scale"
            case "audio_settings": return "Audio & Voice"
            case "speech_vol": return "Speech Volume"
            case "duck_music": return "Duck Music While Speaking"
            case "auto_50": return "Announce Every 50 Pts"
            case "custom_commands": return "Custom Voice Commands"
            case "reset_series": return "Reset Series"
            case "reset_confirm_title": return "Reset Series"
            case "reset_confirm_msg": return "Reset all series wins and cumulative points?"
            case "cancel": return "Cancel"
            case "confirm": return "Reset"
            default: return key
            }
        }
    }
    
    var body: some View {
        ZStack {
            appBackgroundColor.ignoresSafeArea()
            
            if isFullScreen {
                fullScreenBoardView
            } else {
                standardBoardView
            }
        }
        .environment(\.layoutDirection, lang == .he ? .rightToLeft : .leftToRight)
        .onAppear {
            syncPlayerCount()
            syncSpeechSettings()
            speechManager.requestPermissions()
            speechManager.onCommandRecognized = { text in
                handleVoiceCommand(text)
            }
        }
        .onChange(of: playerCount) { _ in syncPlayerCount() }
        .onChange(of: speechVolume) { _ in syncSpeechSettings() }
        .onChange(of: duckMusic) { _ in syncSpeechSettings() }
        .onChange(of: languageCode) { _ in syncSpeechSettings() }
        .sheet(isPresented: $showSettings) {
            settingsView
        }
        .sheet(isPresented: $showTotalSeriesSheet) {
            totalSeriesPointsSheet
        }
        .alert(tr("reset_confirm_title"), isPresented: $showResetSeriesAlert) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("confirm"), role: .destructive) {
                resetSeries()
            }
        } message: {
            Text(tr("reset_confirm_msg"))
        }
        .alert(winnerAlertText ?? "", isPresented: Binding(
            get: { winnerAlertText != nil },
            set: { if !$0 { winnerAlertText = nil } }
        )) {
            Button(tr("new_game")) {
                startNewGame()
            }
            Button("OK", role: .cancel) {}
        }
    }
    
    // MARK: - Standard Main Screen
    private var standardBoardView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            VStack(spacing: 10) {
                // Top Bar
                HStack(spacing: 8) {
                    Text(tr("app_title"))
                        .font(.headline.bold())
                        .foregroundColor(primaryTextColor)
                    
                    Spacer()
                    
                    Button(action: { isFullScreen = true }) {
                        Label(tr("start_game"), systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    
                    Button(action: { darkMode.toggle(); useCustomBgColor = false }) {
                        Image(systemName: darkMode ? "sun.max.fill" : "moon.fill")
                            .font(.title3)
                            .foregroundColor(.yellow)
                            .padding(6)
                    }
                    
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape.fill")
                            .font(.title3)
                            .foregroundColor(primaryTextColor)
                            .padding(6)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 4)
                
                // Players Grid
                ScrollView {
                    playersGridLayout(totalHeight: geo.size.height - 155, isLandscape: isLandscape, compactMode: false)
                        .padding(.horizontal, 10)
                }
                
                // Action Controls Bar
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button(action: { advanceStarter() }) {
                            Label(tr("new_round"), systemImage: "arrow.clockwise.circle.fill")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Color.orange)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                        
                        Button(action: { clockwiseOrder.toggle() }) {
                            Image(systemName: clockwiseOrder ? "arrow.clockwise" : "arrow.counterclockwise")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(Color.orange.opacity(0.25))
                                .foregroundColor(.orange)
                                .cornerRadius(10)
                        }
                        
                        Button(action: { speakCurrentScores() }) {
                            Label(tr("read_score"), systemImage: "speaker.wave.2.fill")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Color.blue)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                        
                        Button(action: { speakSeriesStandings() }) {
                            Label(tr("read_series"), systemImage: "trophy.fill")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Color.purple)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                    }
                    
                    HStack(spacing: 8) {
                        Button(action: { speechManager.toggleListening() }) {
                            Label(speechManager.isListening ? tr("listen_on") : tr("listen_off"),
                                  systemImage: speechManager.isListening ? "mic.fill" : "mic.slash.fill")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(speechManager.isListening ? Color.red : Color.teal)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                        
                        Button(action: { undoLastMove() }) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.gray.opacity(0.3))
                                .foregroundColor(primaryTextColor)
                                .cornerRadius(10)
                        }
                        .disabled(historyStack.isEmpty)
                        
                        Button(action: { startNewGame() }) {
                            Text(tr("new_game"))
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.gray.opacity(0.3))
                                .foregroundColor(primaryTextColor)
                                .cornerRadius(10)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
        }
    }
    
    // MARK: - Full-Screen Board View
    private var fullScreenBoardView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let headerHeight: CGFloat = 38
            let availableHeight = max(200, geo.size.height - headerHeight - 8)
            
            VStack(spacing: 4) {
                // Compact Top Bar
                HStack(spacing: 8) {
                    Button(action: { isFullScreen = false }) {
                        Label(tr("exit_full"), systemImage: "xmark.circle.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.gray.opacity(0.35))
                            .foregroundColor(primaryTextColor)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { advanceStarter() }) {
                        Label(tr("new_round"), systemImage: "arrow.clockwise.circle.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { clockwiseOrder.toggle() }) {
                        Image(systemName: clockwiseOrder ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.caption.bold())
                            .padding(6)
                            .background(Color.orange.opacity(0.25))
                            .foregroundColor(.orange)
                            .cornerRadius(8)
                    }
                    
                    Spacer()
                    
                    Button(action: { speakCurrentScores() }) {
                        Label(tr("read_score"), systemImage: "speaker.wave.2.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                    
                    Button(action: { speechManager.toggleListening() }) {
                        Image(systemName: speechManager.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.caption.bold())
                            .padding(6)
                            .background(speechManager.isListening ? Color.red : Color.teal)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .frame(height: headerHeight)
                .padding(.horizontal, 8)
                
                // Auto-Fitted Players Grid
                playersGridLayout(totalHeight: availableHeight, isLandscape: isLandscape, compactMode: true)
                    .padding(.horizontal, 6)
            }
        }
    }
    
    // MARK: - Players Seating Grid (Clockwise without diagonal crossing)
    @ViewBuilder
    private func playersGridLayout(totalHeight: CGFloat, isLandscape: Bool, compactMode: Bool) -> some View {
        let activeCount = min(players.count, playerCount)
        
        if activeCount == 2 {
            if isLandscape {
                HStack(spacing: 8) {
                    playerCardView(index: 0, cardHeight: compactMode ? totalHeight : nil, compact: compactMode, isLandscape: isLandscape)
                    playerCardView(index: 1, cardHeight: compactMode ? totalHeight : nil, compact: compactMode, isLandscape: isLandscape)
                }
            } else {
                let singleHeight = compactMode ? (totalHeight - 8) / 2 : nil
                VStack(spacing: 8) {
                    playerCardView(index: 0, cardHeight: singleHeight, compact: compactMode, isLandscape: isLandscape)
                    playerCardView(index: 1, cardHeight: singleHeight, compact: compactMode, isLandscape: isLandscape)
                }
            }
        } else {
            // 3 or 4 players arranged around the table in true clockwise order:
            // Top Row: Index 0 (Top-Right in RTL) -> Index 1 (Top-Left in RTL)
            // Bottom Row: Index 3 (Bottom-Right in RTL) <- Index 2 (Bottom-Left in RTL)
            let rowHeight = compactMode ? max(110, (totalHeight - 8) / 2) : nil
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    if activeCount > 0 {
                        playerCardView(index: 0, cardHeight: rowHeight, compact: compactMode, isLandscape: isLandscape)
                    }
                    if activeCount > 1 {
                        playerCardView(index: 1, cardHeight: rowHeight, compact: compactMode, isLandscape: isLandscape)
                    }
                }
                HStack(spacing: 6) {
                    if activeCount > 3 {
                        playerCardView(index: 3, cardHeight: rowHeight, compact: compactMode, isLandscape: isLandscape)
                    }
                    if activeCount > 2 {
                        playerCardView(index: 2, cardHeight: rowHeight, compact: compactMode, isLandscape: isLandscape)
                    }
                }
            }
        }
    }
    
    // MARK: - Individual Player Card
    private func playerCardView(index: Int, cardHeight: CGFloat?, compact: Bool, isLandscape: Bool) -> some View {
        let player = players[index]
        let pColor = Color(hex: player.colorHex)
        let isStarter = (starterIndex == index)
        let cardBg: Color = useCustomCardBg ? Color(hex: customCardBgHex) : (darkMode ? Color(UIColor.secondarySystemBackground) : Color.white)
        let scoreColor: Color = useCustomScoreColor ? Color(hex: customScoreHex) : pColor
        
        let baseScoreSize: CGFloat = compact ? (isLandscape && playerCount > 2 ? 32 : 46) : 44
        let computedScoreSize = max(24, min(95, baseScoreSize * CGFloat(scoreFontScale) * CGFloat(cardScale)))
        
        return VStack(spacing: compact && isLandscape && playerCount > 2 ? 2 : 5) {
            // Header Row: Starter Star + Name + Quick Roster Picker + Wins
            HStack(spacing: 4) {
                Button(action: {
                    starterIndex = index
                    let msg = lang == .he ? "מתחיל ראשון: \(player.name)" : (lang == .ru ? "Первым ходит: \(player.name)" : "First to start: \(player.name)")
                    speechManager.speak(msg)
                }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundColor(isStarter ? .yellow : .gray)
                }
                
                TextField("Name", text: Binding(
                    get: { players.indices.contains(index) ? players[index].name : "" },
                    set: { if players.indices.contains(index) { players[index].name = $0 } }
                ))
                .font(compact ? .subheadline.bold() : .headline.bold())
                .foregroundColor(useCustomCardBg ? .white : primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                
                Menu {
                    ForEach(savedNames, id: \.self) { name in
                        Button(name) {
                            if players.indices.contains(index) {
                                players[index].name = name
                            }
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet.circle.fill")
                        .font(.subheadline)
                        .foregroundColor(pColor)
                }
                
                Spacer(minLength: 2)
                
                Text("\(tr("series_wins")): \(player.seriesWins)")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(pColor.opacity(0.2))
                    .foregroundColor(pColor)
                    .cornerRadius(6)
            }
            
            // Score Display
            Text("\(player.score)")
                .font(.system(size: computedScoreSize, weight: .heavy, design: .rounded))
                .foregroundColor(scoreColor)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            
            // Point Buttons (+5 to +40 in 2 rows of 4)
            let row1 = [5, 10, 15, 20]
            let row2 = [25, 30, 35, 40]
            
            VStack(spacing: compact && isLandscape ? 3 : 5) {
                HStack(spacing: 4) {
                    ForEach(row1, id: \.self) { pts in
                        pointButton(playerIndex: index, points: pts, color: pColor, compact: compact && isLandscape)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(row2, id: \.self) { pts in
                        pointButton(playerIndex: index, points: pts, color: pColor, compact: compact && isLandscape)
                    }
                }
            }
        }
        .padding(compact && isLandscape && playerCount > 2 ? 6 : 10)
        .frame(maxWidth: .infinity)
        .frame(height: cardHeight)
        .background(cardBg)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : pColor, lineWidth: isStarter ? 3 : 1.5)
        )
    }
    
    private func pointButton(playerIndex: Int, points: Int, color: Color, compact: Bool) -> some View {
        Button(action: { addPoints(to: playerIndex, points: points) }) {
            Text("+\(points)")
                .font(compact ? .caption2.bold() : .caption.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 4 : 7)
                .background(color.opacity(0.18))
                .foregroundColor(color)
                .cornerRadius(7)
        }
    }
    
    // MARK: - Game Logic
    private func syncPlayerCount() {
        let defaultColors = ["#007AFF", "#FF3B30", "#34C759", "#FF9500"]
        while players.count < playerCount {
            let idx = players.count
            let defaultName = lang == .he ? "שחקן \(idx + 1)" : (lang == .ru ? "Игрок \(idx + 1)" : "Player \(idx + 1)")
            players.append(Player(name: defaultName, colorHex: defaultColors[idx % defaultColors.count]))
        }
        if starterIndex >= playerCount {
            starterIndex = 0
        }
    }
    
    private func syncSpeechSettings() {
        speechManager.speechVolume = Float(speechVolume)
        speechManager.duckMusic = duckMusic
        speechManager.language = lang
    }
    
    private func addPoints(to index: Int, points: Int) {
        guard players.indices.contains(index) else { return }
        historyStack.append(players)
        
        let oldScore = players[index].score
        let newScore = max(0, oldScore + points)
        players[index].score = newScore
        players[index].totalSeriesPoints += points
        
        let pName = players[index].name
        
        // Check Victory
        if newScore >= targetScore {
            players[index].seriesWins += 1
            let winMsg: String
            switch lang {
            case .he: winMsg = "ניצחון ל\(pName) עם \(newScore) נקודות!"
            case .ru: winMsg = "Победа! \(pName) набрал \(newScore) очков!"
            case .en: winMsg = "Victory for \(pName) with \(newScore) points!"
            }
            winnerAlertText = winMsg
            speechManager.speak(winMsg, playFanfare: true)
            return
        }
        
        // Check Tie
        let activePlayers = Array(players.prefix(playerCount))
        let allEqual = activePlayers.allSatisfy { $0.score == newScore } && newScore > 0
        if allEqual {
            let tieMsg: String
            switch lang {
            case .he: tieMsg = "תיקו! לכל המשתתפים יש \(newScore) נקודות"
            case .ru: tieMsg = "Ничья! У всех по \(newScore) очков"
            case .en: tieMsg = "Tie game! Everyone has \(newScore) points"
            }
            speechManager.speak(tieMsg)
            return
        }
        
        // Check Crossing 50-Point Milestone
        if announceEvery50 && (newScore / 50) > (oldScore / 50) {
            let milestone = (newScore / 50) * 50
            let summary = activePlayers.map { "\($0.name) \($0.score)" }.joined(separator: ", ")
            let msg: String
            switch lang {
            case .he: msg = "\(pName) חצה \(milestone). המצב כעת: \(summary)"
            case .ru: msg = "\(pName) перешёл \(milestone). Счёт: \(summary)"
            case .en: msg = "\(pName) passed \(milestone). Current score: \(summary)"
            }
            speechManager.speak(msg)
        } else {
            let msg: String
            switch lang {
            case .he: msg = "\(points) ל\(pName), סך הכל \(newScore)"
            case .ru: msg = "\(points) очков для \(pName), всего \(newScore)"
            case .en: msg = "\(points) for \(pName), total \(newScore)"
            }
            speechManager.speak(msg)
        }
    }
    
    private func advanceStarter() {
        let count = max(1, playerCount)
        if clockwiseOrder {
            starterIndex = (starterIndex + 1) % count
        } else {
            starterIndex = (starterIndex - 1 + count) % count
        }
        let starterName = players[starterIndex].name
        let msg: String
        switch lang {
        case .he: msg = "עכשיו התור להתחיל של \(starterName)"
        case .ru: msg = "Сейчас очередь ходить у игрока \(starterName)"
        case .en: msg = "Now it is \(starterName)'s turn to start"
        }
        speechManager.speak(msg)
    }
    
    private func speakCurrentScores() {
        let activePlayers = Array(players.prefix(playerCount))
        let summary = activePlayers.map { "\($0.name): \($0.score)" }.joined(separator: ". ")
        let msg: String
        switch lang {
        case .he: msg = "הניקוד הנוכחי הוא: \(summary)"
        case .ru: msg = "Текущий счёт: \(summary)"
        case .en: msg = "Current score is: \(summary)"
        }
        speechManager.speak(msg)
    }
    
    private func speakSeriesStandings() {
        let activePlayers = Array(players.prefix(playerCount))
        let summary = activePlayers.map { "\($0.name): \($0.seriesWins)" }.joined(separator: ". ")
        let msg: String
        switch lang {
        case .he: msg = "מאזן הסדרה הוא: \(summary)"
        case .ru: msg = "Счёт в серии: \(summary)"
        case .en: msg = "Series standings: \(summary)"
        }
        speechManager.speak(msg)
    }
    
    private func undoLastMove() {
        if let prev = historyStack.popLast() {
            players = prev
            let msg = lang == .he ? "המהלך האחרון בוטל" : (lang == .ru ? "Последний ход отменён" : "Last move undone")
            speechManager.speak(msg)
        }
    }
    
    private func startNewGame() {
        historyStack.removeAll()
        for i in players.indices {
            players[i].score = 0
        }
        starterIndex = 0
        let msg = lang == .he ? "משחק חדש התחיל, בחרו מי פותח" : (lang == .ru ? "Новая игра началась" : "New game started")
        speechManager.speak(msg)
    }
    
    private func resetSeries() {
        historyStack.removeAll()
        for i in players.indices {
            players[i].score = 0
            players[i].seriesWins = 0
            players[i].totalSeriesPoints = 0
        }
        starterIndex = 0
        let msg = lang == .he ? "הסדרה אופסה לחלוטין" : (lang == .ru ? "Серия полностью сброшена" : "Series has been reset")
        speechManager.speak(msg)
    }
    
    private func handleVoiceCommand(_ rawText: String) {
        let cleaned = rawText
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "לזוג", with: "זוג")
            .replacingOccurrences(of: "מזוג", with: "זוג")
            .lowercased()
        
        if cleaned.contains("מה הניקוד") || cleaned.contains("כמה כמה") || cleaned.contains("תוצאה") || cleaned.contains("счёт") || cleaned.contains("score") {
            speakCurrentScores()
            return
        }
        
        if cleaned.contains("מאזן") || cleaned.contains("סדרה") || cleaned.contains("серия") || cleaned.contains("series") {
            speakSeriesStandings()
            return
        }
        
        if cleaned.contains("סבב חדש") || cleaned.contains("תור הבא") || cleaned.contains("следующий") || cleaned.contains("next round") {
            advanceStarter()
            return
        }
        
        // Check Custom Voice Commands
        for cmd in customCommands {
            if !cmd.phrase.isEmpty && cleaned.contains(cmd.phrase.lowercased()) {
                for i in 0..<playerCount {
                    if cleaned.contains(players[i].name.lowercased()) {
                        addPoints(to: i, points: cmd.points)
                        return
                    }
                }
            }
        }
        
        // Extract Number
        let numbers = cleaned.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        guard let detectedPoints = numbers.first, detectedPoints > 0 else { return }
        
        // Match Player by Name or Position
        for i in 0..<playerCount {
            if cleaned.contains(players[i].name.lowercased()) {
                addPoints(to: i, points: detectedPoints)
                return
            }
        }
        
        if cleaned.contains("ראשון") || cleaned.contains("א") || cleaned.contains("первый") || cleaned.contains("one") {
            addPoints(to: 0, points: detectedPoints)
        } else if (cleaned.contains("שני") || cleaned.contains("ב") || cleaned.contains("второй") || cleaned.contains("two")) && playerCount > 1 {
            addPoints(to: 1, points: detectedPoints)
        } else if (cleaned.contains("שלישי") || cleaned.contains("ג") || cleaned.contains("третий") || cleaned.contains("three")) && playerCount > 2 {
            addPoints(to: 2, points: detectedPoints)
        } else if (cleaned.contains("רביעי") || cleaned.contains("ד") || cleaned.contains("четвёртый") || cleaned.contains("four")) && playerCount > 3 {
            addPoints(to: 3, points: detectedPoints)
        }
    }
    
    // MARK: - Settings Sheet
    private var settingsView: some View {
        NavigationView {
            Form {
                // Language
                Section(header: voiceHeader(tr("language"), help: "בחירת שפת הממשק, הזיהוי הקולי וההקראה ברמקול")) {
                    Picker(tr("language"), selection: $languageCode) {
                        ForEach(AppLanguage.allCases) { item in
                            Text(item.displayName).tag(item.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                
                // Game Mode & Target
                Section(header: voiceHeader(tr("game_mode"), help: "בחירת מספר המשתתפים במשחק ויעד הנקודות לניצחון")) {
                    Picker(tr("game_mode"), selection: $playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    
                    Stepper("\(tr("target_score")): \(targetScore)", value: $targetScore, in: 50...500, step: 10)
                    
                    Toggle(isOn: $clockwiseOrder) {
                        Text(clockwiseOrder ? "כיוון סבב: עם כיוון השעון" : "כיוון סבב: נגד כיוון השעון")
                    }
                }
                
                // Drag & Reorder Players
                Section(header: voiceHeader(tr("player_order"), help: "גרור את השחקנים למעלה או למטה כדי לסדר את סדר הישיבה סביב השולחן")) {
                    ForEach(0..<playerCount, id: \.self) { idx in
                        HStack {
                            Text("\(idx + 1).")
                                .foregroundColor(.secondary)
                            TextField("Name", text: $players[idx].name)
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: players[idx].colorHex) },
                                set: { players[idx].colorHex = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onMove { source, destination in
                        players.move(fromOffsets: source, toOffset: destination)
                    }
                }
                
                // Saved Roster with Delete
                Section(header: voiceHeader(tr("saved_names"), help: "הוספה או מחיקה של שמות שחקנים קבועים לבחירה מהירה")) {
                    HStack {
                        TextField(tr("add_name"), text: $newSavedName)
                        Button(action: {
                            let trimmed = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !savedNames.contains(trimmed) {
                                savedNames.append(trimmed)
                                newSavedName = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundColor(.green)
                        }
                    }
                    
                    ForEach(savedNames, id: \.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button(action: {
                                savedNames.removeAll { $0 == name }
                            }) {
                                Image(systemName: "trash.fill")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                }
                
                // Appearance, Colors & Sizes
                Section(header: voiceHeader(tr("appearance"), help: "התאמת צבעי הרקע, צבעי המשבצות, וגודל ספרות הניקוד")) {
                    Toggle(tr("dark_mode"), isOn: $darkMode)
                    
                    Toggle(tr("custom_bg"), isOn: $useCustomBgColor)
                    if useCustomBgColor {
                        ColorPicker(tr("bg_color"), selection: Binding(
                            get: { Color(hex: customBgHex) },
                            set: { customBgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("custom_card_bg"), isOn: $useCustomCardBg)
                    if useCustomCardBg {
                        ColorPicker(tr("card_bg_color"), selection: Binding(
                            get: { Color(hex: customCardBgHex) },
                            set: { customCardBgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("custom_score_color"), isOn: $useCustomScoreColor)
                    if useCustomScoreColor {
                        ColorPicker(tr("score_color"), selection: Binding(
                            get: { Color(hex: customScoreHex) },
                            set: { customScoreHex = $0.toHex() }
                        ))
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(tr("score_size")): \(Int(scoreFontScale * 100))%")
                        Slider(value: $scoreFontScale, in: 0.7...1.8, step: 0.1)
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(tr("card_size")): \(Int(cardScale * 100))%")
                        Slider(value: $cardScale, in: 0.75...1.35, step: 0.05)
                    }
                }
                
                // Audio & Volume
                Section(header: voiceHeader(tr("audio_settings"), help: "שליטה בעוצמת ההקראה בנפרד מווליום הטלפון והתראות אוטומטיות")) {
                    VStack(alignment: .leading) {
                        Text("\(tr("speech_vol")): \(Int(speechVolume * 100))%")
                        Slider(value: $speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    Toggle(tr("duck_music"), isOn: $duckMusic)
                    Toggle(tr("auto_50"), isOn: $announceEvery50)
                }
                
                // Custom Voice Commands
                Section(header: voiceHeader(tr("custom_commands"), help: "הוספת מילות קוד אישיות שיוסיפו נקודות אוטומטית")) {
                    HStack {
                        TextField("מילה (למשל: דאבל)", text: $newCommandPhrase)
                        Stepper("+\(newCommandPoints)", value: $newCommandPoints, in: 5...100, step: 5)
                        Button(action: {
                            let trimmed = newCommandPhrase.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty {
                                customCommands.append(VoiceCommandItem(phrase: trimmed, points: newCommandPoints))
                                newCommandPhrase = ""
                            }
                        }) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundColor(.green)
                        }
                    }
                    
                    ForEach(customCommands) { cmd in
                        HStack {
                            Text(cmd.phrase)
                            Spacer()
                            Text("+\(cmd.points)")
                                .foregroundColor(.blue)
                            Button(action: {
                                customCommands.removeAll { $0.id == cmd.id }
                            }) {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                }
                
                // Series Totals & Reset
                Section {
                    Button(action: {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showTotalSeriesSheet = true
                        }
                    }) {
                        Label(tr("total_series"), systemImage: "sum")
                            .foregroundColor(.blue)
                    }
                    
                    Button(role: .destructive, action: {
                        showResetSeriesAlert = true
                    }) {
                        Label(tr("reset_series"), systemImage: "trash.circle.fill")
                            .foregroundColor(.red)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("done")) {
                        showSettings = false
                    }
                }
            }
        }
        .environment(\.layoutDirection, lang == .he ? .rightToLeft : .leftToRight)
    }
    
    private func voiceHeader(_ title: String, help: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: { speechManager.speak(help) }) {
                Image(systemName: "speaker.wave.2.circle.fill")
                    .font(.body)
                    .foregroundColor(.blue)
            }
        }
    }
    
    // MARK: - Total Series Points Sheet
    private var totalSeriesPointsSheet: some View {
        NavigationView {
            List {
                ForEach(0..<playerCount, id: \.self) { idx in
                    HStack {
                        Circle()
                            .fill(Color(hex: players[idx].colorHex))
                            .frame(width: 12, height: 12)
                        Text(players[idx].name)
                            .font(.headline)
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("\(players[idx].totalSeriesPoints) נק׳")
                                .font(.title3.bold())
                            Text("\(tr("series_wins")): \(players[idx].seriesWins)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(tr("total_series"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: {
                        let active = Array(players.prefix(playerCount))
                        let text = active.map { "\($0.name): \($0.totalSeriesPoints)" }.joined(separator: ". ")
                        speechManager.speak("סך הנקודות המצטבר בסדרה: \(text)")
                    }) {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("done")) {
                        showTotalSeriesSheet = false
                    }
                }
            }
        }
        .environment(\.layoutDirection, lang == .he ? .rightToLeft : .leftToRight)
    }
}
