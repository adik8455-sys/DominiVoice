import SwiftUI
import Speech
import AVFoundation
import AudioToolbox

enum AppLanguage: String, CaseIterable, Identifiable {
    case he = "he", ru = "ru", en = "en"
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

struct SavedSeries: Identifiable, Codable {
    var id = UUID()
    var title: String
    var dateString: String
    var playerCount: Int
    var names: [String]
    var wins: [Int]
    var totalPoints: [Int]
    var currentScores: [Int]
}

struct UndoAction {
    let playerIndex: Int
    let delta: Int
}

class VoiceManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var recognizedText = ""
    @Published var statusMessage = ""
    
    private let synthesizer = AVSpeechSynthesizer()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var lastProcessedText = ""
    private var isSpeakingNow = false
    
    var onCommandRecognized: ((String) -> Void)?
    
    override init() {
        super.init()
        synthesizer.delegate = self
        configureAudioSession(forListening: false)
    }
    
    func configureAudioSession(forListening: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            if forListening {
                try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .duckOthers, .defaultToSpeaker, .allowBluetooth])
            } else {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
            }
            try session.setActive(true)
        } catch {
            print("AudioSession error: \(error)")
        }
    }
    
    func speak(_ text: String, language: AppLanguage, volume: Float) {
        guard !text.isEmpty else { return }
        isSpeakingNow = true
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        configureAudioSession(forListening: isListening)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language.speechLocale)
        utterance.volume = max(0.05, min(1.0, volume))
        utterance.rate = 0.50
        utterance.preUtteranceDelay = 0.12
        synthesizer.speak(utterance)
    }
    
    func playVictoryFanfare() {
        AudioServicesPlaySystemSound(1025)
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        isSpeakingNow = false
        lastProcessedText = ""
        let session = AVAudioSession.sharedInstance()
        if !isListening {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        } else {
            configureAudioSession(forListening: true)
        }
    }
    
    func toggleListening(language: AppLanguage) {
        if isListening {
            stopListening()
        } else {
            startListening(language: language)
        }
    }
    
    func startListening(language: AppLanguage) {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            DispatchQueue.main.async {
                guard authStatus == .authorized else {
                    self.statusMessage = "אין הרשאת זיהוי קולי"
                    return
                }
                self.beginRecording(language: language)
            }
        }
    }
    
    private func beginRecording(language: AppLanguage) {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionTask?.cancel()
        recognitionTask = nil
        
        configureAudioSession(forListening: true)
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocale))
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else { return }
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            self.recognitionRequest?.append(buffer)
        }
        
        audioEngine.prepare()
        do {
            try audioEngine.start()
            isListening = true
            lastProcessedText = ""
        } catch {
            isListening = false
        }
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { result, error in
            if let result = result, !self.isSpeakingNow {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.recognizedText = text
                    if text != self.lastProcessedText {
                        self.lastProcessedText = text
                        self.onCommandRecognized?(text)
                    }
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                if self.isListening {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        if self.isListening { self.beginRecording(language: language) }
                    }
                }
            }
        }
    }
    
    func stopListening() {
        isListening = false
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct ContentView: View {
    @StateObject private var voice = VoiceManager()
    
    @AppStorage("langCode") private var langCode: String = "he"
    @AppStorage("playerCount") private var playerCount: Int = 2
    @AppStorage("targetScore") private var targetScore: Int = 150
    @AppStorage("speechVolume") private var speechVolume: Double = 0.9
    @AppStorage("announceEvery50") private var announceEvery50: Bool = true
    @AppStorage("clockwiseTurn") private var clockwiseTurn: Bool = true
    @AppStorage("preventSleep") private var preventSleep: Bool = true
    @AppStorage("scoreFontScale") private var scoreFontScale: Double = 1.0
    @AppStorage("cardScale") private var cardScale: Double = 1.0
    @AppStorage("useCustomBg") private var useCustomBg: Bool = false
    @AppStorage("bgColorHex") private var bgColorHex: String = "#000000"
    @AppStorage("useCustomCardBg") private var useCustomCardBg: Bool = false
    @AppStorage("cardBgColorHex") private var cardBgColorHex: String = "#1C1C1E"
    @AppStorage("scoreTextColorHex") private var scoreTextColorHex: String = "#FFFFFF"
    
    @AppStorage("namesData") private var namesData: String = "זוג א|זוג ב|שחקן 3|שחקן 4"
    @AppStorage("winsData") private var winsData: String = "0,0,0,0"
    @AppStorage("totalsData") private var totalsData: String = "0,0,0,0"
    @AppStorage("scoresData") private var scoresData: String = "0,0,0,0"
    @AppStorage("savedNamesData") private var savedNamesData: String = "זוג א|זוג ב|אדי|ניצן"
    @AppStorage("savedSeriesJSON") private var savedSeriesJSON: String = "[]"
    
    @State private var names: [String] = ["זוג א", "זוג ב", "שחקן 3", "שחקן 4"]
    @State private var wins: [Int] = [0, 0, 0, 0]
    @State private var totalPoints: [Int] = [0, 0, 0, 0]
    @State private var scores: [Int] = [0, 0, 0, 0]
    @State private var savedNames: [String] = ["זוג א", "זוג ב", "אדי", "ניצן"]
    @State private var savedSeriesList: [SavedSeries] = []
    
    @State private var starterIndex: Int? = nil
    @State private var undoStack: [UndoAction] = []
    @State private var isFullScreenGame = false
    @State private var showSettings = false
    @State private var showSeriesSheet = false
    @State private var showResetSeriesAlert = false
    @State private var newSavedName = ""
    @State private var newSeriesTitle = ""
    @State private var winnerBanner: String? = nil
    @State private var playerColors: [Color] = [.blue, .orange, .green, .purple]
    
    var lang: AppLanguage { AppLanguage(rawValue: langCode) ?? .he }
    
    func tr(_ he: String, _ ru: String, _ en: String) -> String {
        switch lang {
        case .he: return he
        case .ru: return ru
        case .en: return en
        }
    }
    
    var activeIndices: [Int] {
        Array(0..<min(max(playerCount, 2), 4))
    }
    
    var screenBgColor: Color {
        useCustomBg ? Color(hex: bgColorHex) : .black
    }
    
    var body: some View {
        ZStack {
            screenBgColor.ignoresSafeArea()
            
            if isFullScreenGame {
                fullScreenGameView
            } else {
                standardMainView
            }
            
            if let winner = winnerBanner {
                VStack(spacing: 16) {
                    Text("🏆")
                        .font(.system(size: 60))
                    Text(winner)
                        .font(.title.bold())
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                    Button(tr("משחקון חדש", "Новая игра", "New Game")) {
                        startNewGameRound()
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Color.green)
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
                .padding(30)
                .background(Color.black.opacity(0.92))
                .cornerRadius(20)
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.yellow, lineWidth: 2))
                .padding()
            }
        }
        .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
        .onAppear {
            loadAllState()
            updateIdleTimer()
            voice.onCommandRecognized = { text in
                handleVoiceCommand(text)
            }
        }
        .onChange(of: isFullScreenGame) { _ in updateIdleTimer() }
        .onChange(of: preventSleep) { _ in updateIdleTimer() }
        .sheet(isPresented: $showSettings) { settingsView }
        .sheet(isPresented: $showSeriesSheet) { seriesArchiveView }
        .alert(tr("איפוס סדרה", "Сброс серии", "Reset Series"), isPresented: $showResetSeriesAlert) {
            Button(tr("אפס הכל", "Сбросить всё", "Reset All"), role: .destructive) {
                wins = [0, 0, 0, 0]
                totalPoints = [0, 0, 0, 0]
                scores = [0, 0, 0, 0]
                starterIndex = nil
                undoStack.removeAll()
                saveAllState()
            }
            Button(tr("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("האם לאפס את מאזן הניצחונות ואת סך כל הנקודות של הסדרה?", "Сбросить счёт побед и общие очки серии?", "Reset series wins and total points?"))
        }
    }
    
    var standardMainView: some View {
        VStack(spacing: 10) {
            // Top bar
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
                
                Button(action: { undoLast() }) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.title2)
                        .foregroundColor(undoStack.isEmpty ? .gray : .orange)
                }
                .disabled(undoStack.isEmpty)
                
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                        .font(.title2)
                        .foregroundColor(.white)
                        .padding(6)
                        .background(Color.gray.opacity(0.3))
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal)
            .padding(.top, 4)
            
            // Series summary bar
            HStack {
                Text(tr("מאזן סדרה:", "Счёт серии:", "Series:") + " " + activeIndices.map { "\(names[$0]): \(wins[$0])" }.joined(separator: " | "))
                    .font(.caption.bold())
                    .foregroundColor(.yellow)
                Spacer()
                Button(action: { announceSeriesTotalPoints() }) {
                    Text(tr("סך נקודות", "Всего очков", "Total Pts"))
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.cyan.opacity(0.25))
                        .foregroundColor(.cyan)
                        .cornerRadius(6)
                }
            }
            .padding(.horizontal)
            
            // Players grid
            GeometryReader { geo in
                let isLandscape = geo.size.width > geo.size.height
                playersGridView(isLandscape: isLandscape, availableHeight: geo.size.height, compact: false)
            }
            
            // Bottom action bar
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Button(action: { announceCurrentScores() }) {
                        Label(tr("הקרא ניקוד", "Озвучить счёт", "Read Score"), systemImage: "speaker.wave.2.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    
                    Button(action: { announceSeriesWins() }) {
                        Label(tr("מאזן סדרה", "Счёт серии", "Series Score"), systemImage: "trophy.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.purple)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                }
                
                HStack(spacing: 8) {
                    Button(action: { advanceStarterTurn() }) {
                        Label(tr("סבב חדש", "Новый раунд", "New Round"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.teal)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    
                    Button(action: { clockwiseTurn.toggle() }) {
                        Image(systemName: clockwiseTurn ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.headline)
                            .padding(10)
                            .background(Color.gray.opacity(0.3))
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    
                    Button(action: { voice.toggleListening(language: lang) }) {
                        Label(voice.isListening ? tr("מאזין...", "Слушаю...", "Listening...") : tr("קול", "Голос", "Voice"),
                              systemImage: voice.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(voice.isListening ? Color.red : Color.gray.opacity(0.4))
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 6)
        }
    }
    
    var fullScreenGameView: some View {
        VStack(spacing: 4) {
            // Compact top controls
            HStack(spacing: 8) {
                Button(action: { isFullScreenGame = false }) {
                    Label(tr("יציאה", "Выход", "Exit"), systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.gray.opacity(0.35))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                
                Button(action: { undoLast() }) {
                    Label(tr("בטל", "Отмена", "Undo"), systemImage: "arrow.uturn.backward")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(undoStack.isEmpty ? Color.gray.opacity(0.2) : Color.orange.opacity(0.8))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                .disabled(undoStack.isEmpty)
                
                Spacer()
                
                Button(action: { advanceStarterTurn() }) {
                    Label(tr("סבב חדש", "Раунд", "Round"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.teal)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                
                Button(action: { announceCurrentScores() }) {
                    Label(tr("הקרא ניקוד", "Счёт", "Read"), systemImage: "speaker.wave.2.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
            
            GeometryReader { geo in
                let isLandscape = geo.size.width > geo.size.height
                playersGridView(isLandscape: isLandscape, availableHeight: geo.size.height, compact: true)
            }
        }
    }
    
    @ViewBuilder
    func playersGridView(isLandscape: Bool, availableHeight: CGFloat, compact: Bool) -> some View {
        let count = activeIndices.count
        if count == 2 {
            if isLandscape {
                HStack(spacing: 8) {
                    playerCard(index: 0, height: availableHeight - 8, compact: compact, isLandscape: true)
                    playerCard(index: 1, height: availableHeight - 8, compact: compact, isLandscape: true)
                }
                .padding(.horizontal, 8)
            } else {
                VStack(spacing: 8) {
                    playerCard(index: 0, height: (availableHeight - 16) / 2, compact: compact, isLandscape: false)
                    playerCard(index: 1, height: (availableHeight - 16) / 2, compact: compact, isLandscape: false)
                }
                .padding(.horizontal, 8)
            }
        } else {
            // Clockwise visual order around table: top-right (0), top-left (1), bottom-left (2), bottom-right (3)
            let rowHeight = max(110, (availableHeight - 14) / 2)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    playerCard(index: 0, height: rowHeight, compact: compact, isLandscape: isLandscape)
                    playerCard(index: 1, height: rowHeight, compact: compact, isLandscape: isLandscape)
                }
                HStack(spacing: 6) {
                    if count >= 4 {
                        playerCard(index: 3, height: rowHeight, compact: compact, isLandscape: isLandscape)
                        playerCard(index: 2, height: rowHeight, compact: compact, isLandscape: isLandscape)
                    } else {
                        playerCard(index: 2, height: rowHeight, compact: compact, isLandscape: isLandscape)
                    }
                }
            }
            .padding(.horizontal, 6)
        }
    }
    
    func playerCard(index: Int, height: CGFloat, compact: Bool, isLandscape: Bool) -> some View {
        let cardBg = useCustomCardBg ? Color(hex: cardBgColorHex) : playerColors[index % playerColors.count].opacity(0.22)
        let borderColor = playerColors[index % playerColors.count]
        let isStarter = (starterIndex == index)
        let baseFont: CGFloat = (activeIndices.count == 2 ? (compact ? 68 : 54) : (isLandscape ? 34 : 44))
        let computedScoreSize = baseFont * CGFloat(scoreFontScale) * CGFloat(cardScale)
        
        return VStack(spacing: isLandscape && activeIndices.count > 2 ? 2 : 6) {
            // Header with Name, Quick Select, and Starter Star
            HStack(spacing: 4) {
                Button(action: {
                    starterIndex = index
                    let msg = tr("עכשיו התור להתחיל של \(names[index])", "Сейчас ходит первым \(names[index])", "Now \(names[index]) starts")
                    voice.speak(msg, language: lang, volume: Float(speechVolume))
                }) {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundColor(isStarter ? .yellow : .gray)
                }
                
                TextField(tr("שם", "Имя", "Name"), text: Binding(
                    get: { names[index] },
                    set: { names[index] = $0; saveAllState() }
                ))
                .font((isLandscape && activeIndices.count > 2 ? Font.subheadline : Font.headline).bold())
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                
                if !savedNames.isEmpty && !compact {
                    Menu {
                        ForEach(savedNames, id: \.self) { item in
                            Button(item) {
                                names[index] = item
                                saveAllState()
                            }
                        }
                    } label: {
                        Image(systemName: "list.bullet.circle")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            
            Spacer(minLength: 0)
            
            // Score display
            Text("\(scores[index])")
                .font(.system(size: computedScoreSize, weight: .heavy, design: .rounded))
                .foregroundColor(Color(hex: scoreTextColorHex))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            
            Spacer(minLength: 0)
            
            // Buttons +5 to +40 in 2 rows of 4
            let stepValues = [[5, 10, 15, 20], [25, 30, 35, 40]]
            VStack(spacing: isLandscape && activeIndices.count > 2 ? 3 : 5) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(stepValues[row], id: \.self) { pts in
                            Button(action: { addPoints(to: index, points: pts) }) {
                                Text("+\(pts)")
                                    .font(.system(size: isLandscape && activeIndices.count > 2 ? 12 : 14, weight: .bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, isLandscape && activeIndices.count > 2 ? 4 : 7)
                                    .background(borderColor.opacity(0.85))
                                    .foregroundColor(.white)
                                    .cornerRadius(6)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(100, height * CGFloat(cardScale)))
        .background(cardBg)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : borderColor, lineWidth: isStarter ? 3 : 1.5)
        )
    }
    
    // MARK: - Settings View
    var settingsView: some View {
        NavigationView {
            Form {
                Section(header: settingHeader(tr("שפה ומצב משחק", "Язык и режим", "Language & Mode"),
                                              help: tr("כאן בוחרים שפה וכמות משתתפים במשחק", "Выберите язык и количество игроков", "Choose language and player count"))) {
                    Picker(tr("שפה", "Язык", "Language"), selection: $langCode) {
                        ForEach(AppLanguage.allCases) { l in
                            Text(l.displayName).tag(l.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    
                    Picker(tr("משתתפים", "Игроки", "Players"), selection: $playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: playerCount) { _ in saveAllState() }
                    
                    Stepper(tr("ניקוד לניצחון: \(targetScore)", "Очки победы: \(targetScore)", "Target Score: \(targetScore)"),
                            value: $targetScore, in: 50...500, step: 25)
                }
                
                Section(header: settingHeader(tr("סדר ישיבה וגרירה", "Порядок игроков", "Player Order"),
                                              help: tr("גרור את השחקנים כדי לסדר את מקומות הישיבה סביב השולחן", "Перетащите игроков для порядка за столом", "Drag players to arrange seating order"))) {
                    ForEach(activeIndices, id: \.self) { idx in
                        HStack {
                            Image(systemName: "line.3.horizontal")
                                .foregroundColor(.gray)
                            TextField(tr("שם שחקן", "Имя игрока", "Player Name"), text: Binding(
                                get: { names[idx] },
                                set: { names[idx] = $0; saveAllState() }
                            ))
                        }
                    }
                    .onMove { source, destination in
                        var activeSlice = Array(names.prefix(playerCount))
                        activeSlice.move(fromOffsets: source, toOffset: destination)
                        for i in 0..<playerCount { names[i] = activeSlice[i] }
                        saveAllState()
                    }
                    
                    Toggle(tr("כיוון סבב עם השעון", "По часовой стрелке", "Clockwise Turn"), isOn: $clockwiseTurn)
                }
                
                Section(header: settingHeader(tr("שמות שמורים לבחירה מהירה", "Сохранённые имена", "Saved Names"),
                                              help: tr("הוסף או מחק שמות קבועים לבחירה מהירה", "Добавляйте или удаляйте имена", "Add or delete saved player names"))) {
                    HStack {
                        TextField(tr("הוסף שם חדש...", "Новое имя...", "Add new name..."), text: $newSavedName)
                        Button(tr("הוסף", "Добавить", "Add")) {
                            let trimmed = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty && !savedNames.contains(trimmed) {
                                savedNames.append(trimmed)
                                newSavedName = ""
                                saveAllState()
                            }
                        }
                    }
                    ForEach(savedNames, id: \.self) { item in
                        HStack {
                            Text(item)
                            Spacer()
                            Button(action: {
                                savedNames.removeAll { $0 == item }
                                saveAllState()
                            }) {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                }
                
                Section(header: settingHeader(tr("שמע והקראה", "Звук и озвучка", "Audio & Speech"),
                                              help: tr("שלוט בעוצמת ההקראה בנפרד מווליום המוזיקה בטלפון", "Громкость речи отдельно от музыки", "Control speech volume independently"))) {
                    VStack(alignment: .leading) {
                        Text(tr("עוצמת הקראה: \(Int(speechVolume * 100))%", "Громкость речи: \(Int(speechVolume * 100))%", "Speech Volume: \(Int(speechVolume * 100))%"))
                        Slider(value: $speechVolume, in: 0.1...1.0, step: 0.05)
                    }
                    Toggle(tr("הכרזה אוטומטית כל 50 נקודות", "Озвучивать каждые 50 очков", "Announce every 50 points"), isOn: $announceEvery50)
                    Toggle(tr("השאר מסך דולק קבוע", "Не выключать экран", "Keep screen awake"), isOn: $preventSleep)
                }
                
                Section(header: settingHeader(tr("עיצוב, גודל ניקוד וצבעים", "Дизайн и цвета", "Appearance & Colors"),
                                              help: tr("שנה את גודל הספרות, צבע הניקוד וצבעי הרקע", "Размер цифр и цвета фона", "Customize score size and colors"))) {
                    VStack(alignment: .leading) {
                        Text(tr("גודל ספרות ניקוד: \(Int(scoreFontScale * 100))%", "Размер цифр: \(Int(scoreFontScale * 100))%", "Score Size: \(Int(scoreFontScale * 100))%"))
                        Slider(value: $scoreFontScale, in: 0.7...1.8, step: 0.05)
                    }
                    
                    VStack(alignment: .leading) {
                        Text(tr("גודל משבצות: \(Int(cardScale * 100))%", "Размер карточек: \(Int(cardScale * 100))%", "Card Scale: \(Int(cardScale * 100))%"))
                        Slider(value: $cardScale, in: 0.75...1.25, step: 0.05)
                    }
                    
                    ColorPicker(tr("צבע ספרות ניקוד", "Цвет цифр счёта", "Score Text Color"), selection: Binding(
                        get: { Color(hex: scoreTextColorHex) },
                        set: { scoreTextColorHex = $0.toHex() }
                    ))
                    
                    Toggle(tr("רקע מותאם למשבצות שחקנים", "Свой фон карточек", "Custom Card Background"), isOn: $useCustomCardBg)
                    if useCustomCardBg {
                        ColorPicker(tr("צבע רקע משבצות", "Цвет фона карточек", "Card Background Color"), selection: Binding(
                            get: { Color(hex: cardBgColorHex) },
                            set: { cardBgColorHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(tr("צבע רקע מותאם למסך", "Свой фон экрана", "Custom Screen Background"), isOn: $useCustomBg)
                    if useCustomBg {
                        ColorPicker(tr("בחר צבע רקע", "Выберите цвет фона", "Pick Background Color"), selection: Binding(
                            get: { Color(hex: bgColorHex) },
                            set: { bgColorHex = $0.toHex() }
                        ))
                    }
                }
                
                Section {
                    Button(role: .destructive, action: { showResetSeriesAlert = true }) {
                        Label(tr("איפוס סדרה מלא", "Сбросить всю серию", "Reset Entire Series"), systemImage: "arrow.counterclockwise.circle.fill")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("הגדרות", "Настройки", "Settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סגור", "Закрыть", "Done")) { showSettings = false }
                }
            }
        }
    }
    
    func settingHeader(_ title: String, help: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(action: {
                voice.speak(help, language: lang, volume: Float(speechVolume))
            }) {
                Image(systemName: "speaker.wave.2.circle.fill")
                    .foregroundColor(.blue)
            }
        }
    }
    
    // MARK: - Series Archive View
    var seriesArchiveView: some View {
        NavigationView {
            List {
                Section(header: Text(tr("שמור סדרה נוכחית", "Сохранить текущую серию", "Save Current Series"))) {
                    HStack {
                        TextField(tr("שם הסדרה (למשל: ערב שישי)", "Название серии", "Series title"), text: $newSeriesTitle)
                        Button(tr("שמור", "Сохранить", "Save")) {
                            saveCurrentSeriesToArchive()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                
                Section(header: Text(tr("סדרות שמורות (לחץ לחזרה לסדרה)", "Сохранённые серии", "Saved Series"))) {
                    if savedSeriesList.isEmpty {
                        Text(tr("אין סדרות שמורות עדיין", "Нет сохранённых серий", "No saved series yet"))
                            .foregroundColor(.gray)
                    } else {
                        ForEach(savedSeriesList) { series in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(series.title).font(.headline)
                                    Spacer()
                                    Text(series.dateString).font(.caption).foregroundColor(.gray)
                                }
                                Text(Array(0..<series.playerCount).map { "\(series.names[$0]): \(series.wins[$0]) (\(series.totalPoints[$0]) נק׳)" }.joined(separator: " | "))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                HStack {
                                    Button(tr("חזור לסדרה זו", "Вернуться к серии", "Resume Series")) {
                                        loadSeriesFromArchive(series)
                                        showSeriesSheet = false
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.green)
                                    
                                    Spacer()
                                    
                                    Button(role: .destructive, action: {
                                        savedSeriesList.removeAll { $0.id == series.id }
                                        persistSeriesArchive()
                                    }) {
                                        Image(systemName: "trash")
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle(tr("ניהול סדרות", "Управление сериями", "Series Manager"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סגור", "Закрыть", "Done")) { showSeriesSheet = false }
                }
            }
        }
    }
    
    // MARK: - Game Logic
    func addPoints(to index: Int, points: Int) {
        let oldScore = scores[index]
        let newScore = oldScore + points
        scores[index] = newScore
        totalPoints[index] += points
        undoStack.append(UndoAction(playerIndex: index, delta: points))
        saveAllState()
        
        if newScore >= targetScore {
            wins[index] += 1
            saveAllState()
            voice.playVictoryFanfare()
            let winMsg = tr("ניצחון ל\(names[index]) עם \(newScore) נקודות!", "Победа \(names[index]) со счётом \(newScore)!", "\(names[index]) wins with \(newScore) points!")
            winnerBanner = winMsg
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                voice.speak(winMsg, language: lang, volume: Float(speechVolume))
            }
            return
        }
        
        if announceEvery50 && (newScore / 50 > oldScore / 50) {
            let milestone = (newScore / 50) * 50
            let msg = tr("\(names[index]) עברו את \(milestone). ", "\(names[index]) прошли \(milestone). ", "\(names[index]) passed \(milestone). ") + buildScoresSpeech()
            voice.speak(msg, language: lang, volume: Float(speechVolume))
        }
    }
    
    func undoLast() {
        guard let last = undoStack.popLast() else { return }
        scores[last.playerIndex] = max(0, scores[last.playerIndex] - last.delta)
        totalPoints[last.playerIndex] = max(0, totalPoints[last.playerIndex] - last.delta)
        winnerBanner = nil
        saveAllState()
    }
    
    func startNewGameRound() {
        scores = [0, 0, 0, 0]
        starterIndex = nil
        undoStack.removeAll()
        winnerBanner = nil
        saveAllState()
    }
    
    func advanceStarterTurn() {
        let count = activeIndices.count
        if let current = starterIndex {
            let step = clockwiseTurn ? 1 : (count - 1)
            starterIndex = (current + step) % count
        } else {
            starterIndex = 0
        }
        if let nextIdx = starterIndex {
            let msg = tr("עכשיו התור להתחיל של \(names[nextIdx])", "Сейчас ходит первым \(names[nextIdx])", "Now \(names[nextIdx]) starts")
            voice.speak(msg, language: lang, volume: Float(speechVolume))
        }
    }
    
    func buildScoresSpeech() -> String {
        let activeScores = activeIndices.map { scores[$0] }
        if Set(activeScores).count == 1 && activeScores[0] > 0 {
            return tr("תיקו \(activeScores[0]) נקודות לכל משתתף", "Ничья \(activeScores[0]) очков", "Tie at \(activeScores[0]) points")
        }
        return activeIndices.map { "\(names[$0]) \(scores[$0])" }.joined(separator: ", ")
    }
    
    func announceCurrentScores() {
        voice.speak(buildScoresSpeech(), language: lang, volume: Float(speechVolume))
    }
    
    func announceSeriesWins() {
        let msg = tr("מאזן הסדרה: ", "Счёт серии: ", "Series score: ") + activeIndices.map { "\(names[$0]) \(wins[$0])" }.joined(separator: ", ")
        voice.speak(msg, language: lang, volume: Float(speechVolume))
    }
    
    func announceSeriesTotalPoints() {
        let msg = tr("סך כל הנקודות בסדרה: ", "Всего очков в серии: ", "Total series points: ") + activeIndices.map { "\(names[$0]) \(totalPoints[$0])" }.joined(separator: ", ")
        voice.speak(msg, language: lang, volume: Float(speechVolume))
    }
    
    func handleVoiceCommand(_ rawText: String) {
        let cleaned = rawText.replacingOccurrences(of: "-", with: " ").lowercased()
        if cleaned.contains("ניקוד") || cleaned.contains("תוצאה") || cleaned.contains("score") || cleaned.contains("счёт") {
            announceCurrentScores()
            return
        }
        if cleaned.contains("סבב") || cleaned.contains("תור") || cleaned.contains("round") || cleaned.contains("раунд") {
            advanceStarterTurn()
            return
        }
        let numbers = cleaned.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        guard let pts = numbers.last, pts > 0, pts <= 200 else { return }
        
        for i in activeIndices {
            if cleaned.contains(names[i].lowercased()) {
                addPoints(to: i, points: pts)
                return
            }
        }
    }
    
    func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = (isFullScreenGame || preventSleep)
    }
    
    // MARK: - Persistence
    func saveAllState() {
        namesData = names.joined(separator: "|")
        winsData = wins.map { String($0) }.joined(separator: ",")
        totalsData = totalPoints.map { String($0) }.joined(separator: ",")
        scoresData = scores.map { String($0) }.joined(separator: ",")
        savedNamesData = savedNames.joined(separator: "|")
    }
    
    func loadAllState() {
        let loadedNames = namesData.components(separatedBy: "|")
        if loadedNames.count >= 4 { names = loadedNames }
        let loadedWins = winsData.components(separatedBy: ",").compactMap { Int($0) }
        if loadedWins.count >= 4 { wins = loadedWins }
        let loadedTotals = totalsData.components(separatedBy: ",").compactMap { Int($0) }
        if loadedTotals.count >= 4 { totalPoints = loadedTotals }
        let loadedScores = scoresData.components(separatedBy: ",").compactMap { Int($0) }
        if loadedScores.count >= 4 { scores = loadedScores }
        let loadedSaved = savedNamesData.components(separatedBy: "|").filter { !$0.isEmpty }
        if !loadedSaved.isEmpty { savedNames = loadedSaved }
        
        if let data = savedSeriesJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([SavedSeries].self, from: data) {
            savedSeriesList = decoded
        }
    }
    
    func saveCurrentSeriesToArchive() {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM/yyyy HH:mm"
        let title = newSeriesTitle.trimmingCharacters(in: .whitespaces).isEmpty
            ? activeIndices.map { names[$0] }.joined(separator: " vs ")
            : newSeriesTitle
        let entry = SavedSeries(
            title: title,
            dateString: formatter.string(from: Date()),
            playerCount: playerCount,
            names: names,
            wins: wins,
            totalPoints: totalPoints,
            currentScores: scores
        )
        savedSeriesList.insert(entry, at: 0)
        newSeriesTitle = ""
        persistSeriesArchive()
    }
    
    func loadSeriesFromArchive(_ series: SavedSeries) {
        playerCount = series.playerCount
        names = series.names
        wins = series.wins
        totalPoints = series.totalPoints
        scores = series.currentScores
        undoStack.removeAll()
        winnerBanner = nil
        saveAllState()
    }
    
    func persistSeriesArchive() {
        if let encoded = try? JSONEncoder().encode(savedSeriesList),
           let str = String(data: encoded, encoding: .utf8) {
            savedSeriesJSON = str
        }
    }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
    
    func toHex() -> String {
        let uiColor = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
