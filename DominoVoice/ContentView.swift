import SwiftUI
import Speech
import AVFoundation

struct SavedSeries: Identifiable, Codable {
    var id = UUID()
    var title: String
    var date: Date
    var playerCount: Int
    var names: [String]
    var wins: [Int]
    var totalPoints: [Int]
    var currentScores: [Int]
    var targetScore: Int
}

struct CustomVoiceCmd: Identifiable, Codable {
    var id = UUID()
    var phrase: String
    var action: String
}

enum AppLang: String, CaseIterable {
    case he, ru, en
    var title: String {
        switch self {
        case .he: return "עברית"
        case .ru: return "Русский"
        case .en: return "English"
        }
    }
    var locale: String {
        switch self {
        case .he: return "he-IL"
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
    var isRTL: Bool { self == .he }
}

final class AudioEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var lastHeard = ""
    @Published var voiceVol: Double = UserDefaults.standard.object(forKey: "dv_voiceVol") as? Double ?? 0.9
    @Published var duckMusic: Bool = UserDefaults.standard.object(forKey: "dv_duckMusic") as? Bool ?? true
    @Published var selectedVoiceId: String = UserDefaults.standard.string(forKey: "dv_voiceId") ?? ""
    @Published var availableVoices: [AVSpeechSynthesisVoice] = []
    
    private let synth = AVSpeechSynthesizer()
    private var recognizer: SFSpeechRecognizer?
    private var req: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()
    private var tonePlayer: AVAudioPlayer?
    private var wasListeningBeforeSpeak = false
    var onCommand: ((String) -> Void)?
    
    override init() {
        super.init()
        synth.delegate = self
    }
    
    func refreshVoices(lang: AppLang) {
        let prefix = String(lang.locale.prefix(2))
        let list = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }
        availableVoices = list.sorted {
            if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
            return $0.name < $1.name
        }
        if !availableVoices.contains(where: { $0.identifier == selectedVoiceId }) {
            selectedVoiceId = availableVoices.first?.identifier ?? ""
        }
    }
    
    func configureSession(recording: Bool, duck: Bool) {
        let s = AVAudioSession.sharedInstance()
        do {
            if recording {
                var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
                if duck { opts.insert(.duckOthers) }
                try s.setCategory(.playAndRecord, mode: .default, options: opts)
            } else {
                var opts: AVAudioSession.CategoryOptions = [.mixWithOthers]
                if duck { opts.insert(.duckOthers) }
                try s.setCategory(.playback, mode: .default, options: opts)
            }
            try s.setActive(true)
        } catch {}
    }
    
    func speak(_ text: String, lang: AppLang) {
        guard !text.isEmpty else { return }
        if isListening {
            wasListeningBeforeSpeak = true
            stopListening(keepFlag: true)
        }
        configureSession(recording: false, duck: duckMusic)
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        if !selectedVoiceId.isEmpty, let v = AVSpeechSynthesisVoice(identifier: selectedVoiceId) {
            u.voice = v
        } else if let best = availableVoices.first {
            u.voice = best
        } else {
            u.voice = AVSpeechSynthesisVoice(language: lang.locale)
        }
        u.volume = Float(voiceVol)
        u.rate = 0.48
        u.pitchMultiplier = 1.02
        u.preUtteranceDelay = 0.08
        synth.speak(u)
    }
    
    func playFanfare() {
        configureSession(recording: false, duck: duckMusic)
        let sr = 44100.0
        let notes: [(Double, Double)] = [(523.25, 0.14), (659.25, 0.14), (783.99, 0.14), (1046.50, 0.35)]
        var samples: [Int16] = []
        for (freq, dur) in notes {
            let count = Int(sr * dur)
            for i in 0..<count {
                let t = Double(i) / sr
                let env = min(1.0, t * 25.0) * max(0.0, 1.0 - (t / dur) * 0.4)
                let val = (sin(2 * .pi * freq * t) + 0.35 * sin(4 * .pi * freq * t)) * 0.45 * env
                samples.append(Int16(max(-32767, min(32767, val * 32767))))
            }
        }
        var data = Data()
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize
        data.append("RIFF".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        data.append("WAVEfmt ".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt32(44100).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt32(88200).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(2).littleEndian) { Data($0) })
        data.append(withUnsafeBytes(of: UInt16(16).littleEndian) { Data($0) })
        data.append("data".data(using: .ascii)!)
        data.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        samples.withUnsafeBufferPointer { ptr in data.append(Data(buffer: ptr)) }
        if let p = try? AVAudioPlayer(data: data) {
            tonePlayer = p
            p.volume = Float(voiceVol)
            p.play()
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        configureSession(recording: wasListeningBeforeSpeak, duck: false)
        if wasListeningBeforeSpeak {
            wasListeningBeforeSpeak = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.startListening(lang: AppLang(rawValue: UserDefaults.standard.string(forKey: "dv_lang") ?? "he") ?? .he)
            }
        }
    }
    
    func toggleListening(lang: AppLang) {
        if isListening {
            wasListeningBeforeSpeak = false
            stopListening(keepFlag: false)
        } else {
            SFSpeechRecognizer.requestAuthorization { status in
                guard status == .authorized else { return }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    if granted {
                        DispatchQueue.main.async { self.startListening(lang: lang) }
                    }
                }
            }
        }
    }
    
    func startListening(lang: AppLang) {
        stopListening(keepFlag: true)
        configureSession(recording: true, duck: duckMusic)
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: lang.locale))
        req = SFSpeechAudioBufferRecognitionRequest()
        guard let req = req, let recognizer = recognizer, recognizer.isAvailable else { return }
        req.shouldReportPartialResults = true
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buffer, _ in
            req.append(buffer)
        }
        engine.prepare()
        try? engine.start()
        isListening = true
        task = recognizer.recognitionTask(with: req) { [weak self] res, err in
            guard let self = self else { return }
            if let res = res {
                let txt = res.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.lastHeard = txt
                    if res.isFinal {
                        self.onCommand?(txt)
                        self.startListening(lang: lang)
                    }
                }
            } else if err != nil && self.isListening {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    if self.isListening { self.startListening(lang: lang) }
                }
            }
        }
    }
    
    func stopListening(keepFlag: Bool) {
        if !keepFlag { isListening = false }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        req?.endAudio()
        task?.cancel()
        req = nil
        task = nil
        if !keepFlag { configureSession(recording: false, duck: false) }
    }
}

struct ContentView: View {
    @StateObject private var audio = AudioEngine()
    @AppStorage("dv_lang") private var langRaw: String = "he"
    @AppStorage("dv_playerCount") private var playerCount: Int = 2
    @AppStorage("dv_targetScore") private var targetScore: Int = 180
    @AppStorage("dv_names") private var namesData: String = "זוג א|זוג ב|שחקן 3|שחקן 4"
    @AppStorage("dv_savedNames") private var savedNamesData: String = "זוג א|זוג ב|ניצן|אדי|יוסי|דני"
    @AppStorage("dv_scores") private var scoresData: String = "0|0|0|0"
    @AppStorage("dv_wins") private var winsData: String = "0|0|0|0"
    @AppStorage("dv_totals") private var totalsData: String = "0|0|0|0"
    @AppStorage("dv_starterIdx") private var starterIdx: Int = 0
    @AppStorage("dv_clockwise") private var clockwise: Bool = true
    @AppStorage("dv_announce50") private var announce50: Bool = true
    @AppStorage("dv_keepAwake") private var keepAwake: Bool = true
    @AppStorage("dv_darkBg") private var darkBg: Bool = true
    @AppStorage("dv_useCustomBg") private var useCustomBg: Bool = false
    @AppStorage("dv_bgHex") private var bgHex: String = "#111827"
    @AppStorage("dv_useCardBg") private var useCardBg: Bool = false
    @AppStorage("dv_cardBgHex") private var cardBgHex: String = "#1F2937"
    @AppStorage("dv_useScoreColor") private var useScoreColor: Bool = false
    @AppStorage("dv_scoreHex") private var scoreHex: String = "#FFFFFF"
    @AppStorage("dv_scoreScale") private var scoreScale: Double = 1.0
    @AppStorage("dv_btnScale") private var btnScale: Double = 1.0
    @AppStorage("dv_tileScale") private var tileScale: Double = 1.0
    @AppStorage("dv_pColors") private var pColorsHex: String = "#3B82F6|#EF4444|#10B981|#F59E0B"
    @AppStorage("dv_seriesArchive") private var archiveJson: String = "[]"
    @AppStorage("dv_customCmds") private var cmdsJson: String = "[]"
    
    @State private var names: [String] = ["זוג א", "זוג ב", "שחקן 3", "שחקן 4"]
    @State private var savedNames: [String] = ["זוג א", "זוג ב"]
    @State private var scores: [Int] = [0, 0, 0, 0]
    @State private var wins: [Int] = [0, 0, 0, 0]
    @State private var totals: [Int] = [0, 0, 0, 0]
    @State private var pColors: [Color] = [.blue, .red, .green, .orange]
    @State private var history: [[Int]] = []
    @State private var isFullScreen = false
    @State private var showSettings = false
    @State private var showSeriesSheet = false
    @State private var showNewGameConfirm = false
    @State private var showResetSeriesConfirm = false
    @State private var winnerBanner: String? = nil
    @State private var newSavedName = ""
    @State private var newSeriesTitle = ""
    @State private var archive: [SavedSeries] = []
    @State private var customCmds: [CustomVoiceCmd] = []
    @State private var newCmdPhrase = ""
    @State private var newCmdAction = "read_score"
    @State private var namePickerIndex: Int? = nil
    
    private var lang: AppLang { AppLang(rawValue: langRaw) ?? .he }
    private let pointButtons = [5, 10, 15, 20, 25, 30, 35, 40]
    
    private func t(_ he: String, _ ru: String, _ en: String) -> String {
        switch lang {
        case .he: return he
        case .ru: return ru
        case .en: return en
        }
    }
    
    private var bgColor: Color {
        if useCustomBg { return Color(hex: bgHex) ?? .black }
        return darkBg ? Color(red: 0.07, green: 0.08, blue: 0.11) : Color(red: 0.94, green: 0.95, blue: 0.97)
    }
    
    private var cardBgColor: Color {
        if useCardBg { return Color(hex: cardBgHex) ?? Color(white: 0.15) }
        return darkBg ? Color(red: 0.13, green: 0.15, blue: 0.20) : .white
    }
    
    private var primaryText: Color { darkBg || useCustomBg ? .white : .black }
    
    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()
            if isFullScreen {
                fullScreenView
            } else {
                mainPortraitView
            }
            if let win = winnerBanner {
                winnerOverlay(win)
            }
        }
        .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
        .onAppear {
            loadAll()
            audio.refreshVoices(lang: lang)
            audio.onCommand = { handleVoice($0) }
            updateIdleTimer()
        }
        .onChange(of: isFullScreen) { _ in updateIdleTimer() }
        .onChange(of: keepAwake) { _ in updateIdleTimer() }
        .onChange(of: langRaw) { _ in audio.refreshVoices(lang: lang) }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .sheet(isPresented: $showSeriesSheet) { seriesSheet }
        .confirmationDialog(t("לבחור שם שמור", "Выбрать имя", "Choose saved name"), isPresented: Binding(get: { namePickerIndex != nil }, set: { if !$0 { namePickerIndex = nil } })) {
            ForEach(savedNames, id: \.self) { sn in
                Button(sn) {
                    if let idx = namePickerIndex {
                        names[idx] = sn
                        saveAll()
                    }
                    namePickerIndex = nil
                }
            }
            Button(t("ביטול", "Отмена", "Cancel"), role: .cancel) { namePickerIndex = nil }
        }
        .alert(t("להתחיל משחקון חדש?", "Начать новую партию?", "Start a new game?"), isPresented: $showNewGameConfirm) {
            Button(t("משחק חדש", "Новая игра", "New Game"), role: .destructive) { resetRoundOnly() }
            Button(t("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        }
        .alert(t("לאפס את כל הסדרה?", "Сбросить всю серию?", "Reset entire series?"), isPresented: $showResetSeriesConfirm) {
            Button(t("איפוס סדרה", "Сбросить серию", "Reset Series"), role: .destructive) { resetEntireSeries() }
            Button(t("ביטול", "Отмена", "Cancel"), role: .cancel) {}
        }
    }
    
    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isFullScreen || keepAwake
    }
    
    private var mainPortraitView: some View {
        VStack(spacing: 8) {
            // Top bar - fixed height so buttons never stretch vertically
            HStack(spacing: 8) {
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 40, height: 40)
                        .background(Color.gray.opacity(0.25))
                        .foregroundColor(primaryText)
                        .clipShape(Circle())
                }
                Button { showSeriesSheet = true } label: {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 17, weight: .bold))
                        .frame(width: 40, height: 40)
                        .background(Color.purple.opacity(0.85))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
                Button { audio.toggleListening(lang: lang) } label: {
                    Image(systemName: audio.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 17, weight: .bold))
                        .frame(width: 40, height: 40)
                        .background(audio.isListening ? Color.red : Color.gray.opacity(0.3))
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
                Button { readScoresOnly() } label: {
                    Label(t("הקרא ניקוד", "Счет", "Read"), systemImage: "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 10)
                        .frame(height: 40)
                        .frame(maxWidth: .infinity)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                Button { isFullScreen = true } label: {
                    Label(t("התחל משחק", "Старт", "Start"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 10)
                        .frame(height: 40)
                        .frame(maxWidth: .infinity)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            
            // Secondary action strip - horizontal scroll so nothing gets cut off
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { nextTurn() } label: {
                        Label(t("סבב חדש", "Новый круг", "Next Turn"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(9)
                    }
                    Button {
                        clockwise.toggle()
                        saveAll()
                    } label: {
                        Image(systemName: clockwise ? "arrow.clockwise" : "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .background(Color.orange.opacity(0.25))
                            .foregroundColor(.orange)
                            .cornerRadius(9)
                    }
                    Button { undoLast() } label: {
                        Label(t("בטל", "Отмена", "Undo"), systemImage: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(history.isEmpty ? Color.gray.opacity(0.25) : Color.red.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(9)
                    }
                    .disabled(history.isEmpty)
                    
                    Button { readSeriesStandings() } label: {
                        Label(t("מאזן סדרה", "Серия", "Series"), systemImage: "trophy.fill")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.indigo)
                            .foregroundColor(.white)
                            .cornerRadius(9)
                    }
                    Button { readSeriesTotalPoints() } label: {
                        Label(t("סך נקודות", "Всего очков", "Total Pts"), systemImage: "sum")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.teal)
                            .foregroundColor(.white)
                            .cornerRadius(9)
                    }
                    Button { showNewGameConfirm = true } label: {
                        Label(t("משחק חדש", "Новая игра", "New Game"), systemImage: "plus.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(Color.gray.opacity(0.35))
                            .foregroundColor(primaryText)
                            .cornerRadius(9)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 34)
            
            if audio.isListening && !audio.lastHeard.isEmpty {
                Text("🎙️ \(audio.lastHeard)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
            }
            
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(0..<playerCount, id: \.self) { idx in
                        playerCard(idx: idx, compact: false, maxCardHeight: nil)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
    }
    
    private var fullScreenView: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let headerH: CGFloat = 34
            let availH = max(180, geo.size.height - headerH - 12)
            let rows: CGFloat = (playerCount <= 2 && isLandscape) ? 1 : 2
            let cardH = max(100, (availH - (rows - 1) * 8) / rows)
            
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button { isFullScreen = false } label: {
                        Label(t("יציאה", "Выход", "Exit"), systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(Color.gray.opacity(0.35))
                            .foregroundColor(primaryText)
                            .cornerRadius(7)
                    }
                    Button { readScoresOnly() } label: {
                        Label(t("הקרא", "Счет", "Read"), systemImage: "speaker.wave.2.fill")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(7)
                    }
                    Button { nextTurn() } label: {
                        Label(t("סבב חדש", "Круг", "Turn"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(7)
                    }
                    Button { undoLast() } label: {
                        Label(t("בטל", "Отмена", "Undo"), systemImage: "arrow.uturn.backward")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(history.isEmpty ? Color.gray.opacity(0.25) : Color.red.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(7)
                    }
                    .disabled(history.isEmpty)
                    
                    Button { showNewGameConfirm = true } label: {
                        Label(t("משחק חדש", "Новая", "New"), systemImage: "plus.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(Color.green.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(7)
                    }
                    Spacer(minLength: 0)
                    Button { audio.toggleListening(lang: lang) } label: {
                        Image(systemName: audio.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(audio.isListening ? Color.red : Color.gray.opacity(0.35))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
                
                if playerCount == 2 {
                    if isLandscape {
                        HStack(spacing: 8) {
                            playerCard(idx: 0, compact: true, maxCardHeight: cardH)
                            playerCard(idx: 1, compact: true, maxCardHeight: cardH)
                        }
                        .padding(.horizontal, 8)
                    } else {
                        VStack(spacing: 8) {
                            playerCard(idx: 0, compact: true, maxCardHeight: cardH)
                            playerCard(idx: 1, compact: true, maxCardHeight: cardH)
                        }
                        .padding(.horizontal, 8)
                    }
                } else {
                    // Seating order: Top row (0, 1), Bottom row (3, 2) so clockwise is 0 -> 1 -> 2 -> 3
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            playerCard(idx: 0, compact: true, maxCardHeight: cardH)
                            playerCard(idx: 1, compact: true, maxCardHeight: cardH)
                        }
                        HStack(spacing: 8) {
                            if playerCount == 4 {
                                playerCard(idx: 3, compact: true, maxCardHeight: cardH)
                            }
                            playerCard(idx: 2, compact: true, maxCardHeight: cardH)
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
    }
    
    private func playerCard(idx: Int, compact: Bool, maxCardHeight: CGFloat?) -> some View {
        let isStarter = (starterIdx == idx)
        let pColor = pColors[idx]
        let sColor = useScoreColor ? (Color(hex: scoreHex) ?? primaryText) : primaryText
        let baseScoreSize: CGFloat = compact ? (playerCount == 2 ? 56 : 38) : 46
        let finalScoreSize = baseScoreSize * CGFloat(scoreScale)
        let btnH: CGFloat = (compact ? (playerCount > 2 ? 25 : 32) : 34) * CGFloat(btnScale)
        let btnFont: CGFloat = (compact ? 12 : 14) * CGFloat(min(1.3, btnScale))
        
        return VStack(spacing: compact ? 3 : 6) {
            HStack(spacing: 6) {
                Button {
                    starterIdx = idx
                    saveAll()
                } label: {
                    Image(systemName: isStarter ? "star.fill" : "star")
                        .font(.system(size: compact ? 13 : 16, weight: .bold))
                        .foregroundColor(isStarter ? .yellow : .gray)
                }
                
                TextField("", text: Binding(
                    get: { names[idx] },
                    set: { names[idx] = $0; saveAll() }
                ))
                .font(.system(size: compact ? 14 : 17, weight: .bold))
                .foregroundColor(primaryText)
                .lineLimit(1)
                
                if !compact {
                    Button { namePickerIndex = idx } label: {
                        Image(systemName: "list.bullet.circle.fill")
                            .font(.system(size: 18))
                            .foregroundColor(pColor)
                    }
                }
                
                Spacer(minLength: 2)
                
                HStack(spacing: 3) {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: compact ? 11 : 13))
                        .foregroundColor(.yellow)
                    Text("\(wins[idx])")
                        .font(.system(size: compact ? 12 : 14, weight: .bold))
                        .foregroundColor(primaryText)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.25))
                .cornerRadius(6)
            }
            
            Spacer(minLength: 0)
            
            Text("\(scores[idx])")
                .font(.system(size: finalScoreSize, weight: .heavy, design: .rounded))
                .foregroundColor(sColor)
                .minimumScaleFactor(0.45)
                .lineLimit(1)
            
            Spacer(minLength: 0)
            
            VStack(spacing: compact ? 3 : 5) {
                HStack(spacing: 4) {
                    ForEach(pointButtons.prefix(4), id: \.self) { pts in
                        pointBtn(idx: idx, pts: pts, color: pColor, height: btnH, fontSize: btnFont)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(pointButtons.suffix(4), id: \.self) { pts in
                        pointBtn(idx: idx, pts: pts, color: pColor, height: btnH, fontSize: btnFont)
                    }
                }
            }
        }
        .padding(compact ? 6 : 10)
        .frame(maxWidth: .infinity)
        .frame(height: maxCardHeight != nil ? maxCardHeight! * CGFloat(tileScale) : nil)
        .background(cardBgColor)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isStarter ? Color.yellow : pColor, lineWidth: isStarter ? 3 : 2)
        )
        .cornerRadius(14)
    }
    
    private func pointBtn(idx: Int, pts: Int, color: Color, height: CGFloat, fontSize: CGFloat) -> some View {
        Button {
            addPoints(to: idx, points: pts)
        } label: {
            Text("+\(pts)")
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(color)
                .foregroundColor(.white)
                .cornerRadius(8)
        }
    }
    
    private func winnerOverlay(_ text: String) -> some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 56))
                    .foregroundColor(.yellow)
                Text(text)
                    .font(.title2.bold())
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                Button {
                    winnerBanner = nil
                    resetRoundOnly()
                } label: {
                    Text(t("משחקון חדש", "Следующая партия", "Next Game"))
                        .font(.headline)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
            }
            .padding(24)
            .background(Color(red: 0.14, green: 0.16, blue: 0.22))
            .cornerRadius(20)
            .padding(24)
        }
    }
    
    // MARK: - Game Logic
    private func addPoints(to idx: Int, points: Int) {
        guard idx >= 0 && idx < playerCount else { return }
        history.append(scores)
        let oldScore = scores[idx]
        let newScore = oldScore + points
        scores[idx] = newScore
        totals[idx] += points
        saveAll()
        
        if newScore >= targetScore {
            wins[idx] += 1
            saveAll()
            let msg = t("ניצחון ל\(names[idx]) עם \(newScore) נקודות!", "Победа \(names[idx]) со счетом \(newScore)!", "\(names[idx]) wins with \(newScore) points!")
            winnerBanner = msg
            audio.playFanfare()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                audio.speak(msg, lang: lang)
            }
            return
        }
        
        if announce50 && (newScore / 50) > (oldScore / 50) {
            let milestone = (newScore / 50) * 50
            let status = scoresSummaryText()
            let msg = t("\(names[idx]) עבר \(milestone). \(status)", "\(names[idx]) прошел \(milestone). \(status)", "\(names[idx]) passed \(milestone). \(status)")
            audio.speak(msg, lang: lang)
        }
    }
    
    private func undoLast() {
        guard let prev = history.popLast() else { return }
        for i in 0..<playerCount {
            let diff = scores[i] - prev[i]
            if diff > 0 { totals[i] = max(0, totals[i] - diff) }
        }
        scores = prev
        saveAll()
    }
    
    private func nextTurn() {
        let step = clockwise ? 1 : -1
        starterIdx = (starterIdx + step + playerCount) % playerCount
        saveAll()
        let msg = t("עכשיו התור להתחיל של \(names[starterIdx])", "Сейчас очередь начинать у \(names[starterIdx])", "Now it is \(names[starterIdx])'s turn to start")
        audio.speak(msg, lang: lang)
    }
    
    private func resetRoundOnly() {
        scores = [0, 0, 0, 0]
        history.removeAll()
        starterIdx = 0
        saveAll()
    }
    
    private func resetEntireSeries() {
        scores = [0, 0, 0, 0]
        wins = [0, 0, 0, 0]
        totals = [0, 0, 0, 0]
        history.removeAll()
        starterIdx = 0
        saveAll()
    }
    
    private func scoresSummaryText() -> String {
        if playerCount == 2 && scores[0] == scores[1] && scores[0] > 0 {
            return t("תיקו \(scores[0]) לכל אחד", "Ничья \(scores[0])", "Tie at \(scores[0])")
        }
        return (0..<playerCount).map { "\(names[$0]) \(scores[$0])" }.joined(separator: ", ")
    }
    
    private func readScoresOnly() {
        audio.speak(scoresSummaryText(), lang: lang)
    }
    
    private func readSeriesStandings() {
        let txt = (0..<playerCount).map { "\(names[$0]) \(wins[$0])" }.joined(separator: ", ")
        let prefix = t("מאזן הסדרה: ", "Счет серии: ", "Series standings: ")
        audio.speak(prefix + txt, lang: lang)
    }
    
    private func readSeriesTotalPoints() {
        let txt = (0..<playerCount).map { "\(names[$0]) \(totals[$0])" }.joined(separator: ", ")
        let prefix = t("סך נקודות בסדרה: ", "Всего очков в серии: ", "Total series points: ")
        audio.speak(prefix + txt, lang: lang)
    }
    
    private func handleVoice(_ raw: String) {
        let s = raw.lowercased()
        for cmd in customCmds where !cmd.phrase.isEmpty && s.contains(cmd.phrase.lowercased()) {
            if cmd.action == "read_score" { readScoresOnly(); return }
            if cmd.action == "next_turn" { nextTurn(); return }
            if cmd.action == "undo" { undoLast(); return }
        }
        if s.contains("מאזן") || s.contains("סדרה") || s.contains("серия") || s.contains("series") {
            readSeriesStandings(); return
        }
        if s.contains("ניקוד") || s.contains("מצב") || s.contains("счет") || s.contains("score") {
            readScoresOnly(); return
        }
        if s.contains("סבב") || s.contains("תור") || s.contains("круг") || s.contains("turn") {
            nextTurn(); return
        }
        if s.contains("בטל") || s.contains("מחק") || s.contains("отмена") || s.contains("undo") {
            undoLast(); return
        }
        let nums = s.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }.filter { $0 > 0 && $0 <= 200 }
        guard let pts = nums.first else { return }
        for i in 0..<playerCount {
            if s.contains(names[i].lowercased()) {
                addPoints(to: i, points: pts)
                return
            }
        }
        if s.contains("ראשון") || s.contains("1") || s.contains("первый") || s.contains("first") { addPoints(to: 0, points: pts) }
        else if s.contains("שני") || s.contains("2") || s.contains("второй") || s.contains("second") { addPoints(to: 1, points: pts) }
        else if playerCount >= 3 && (s.contains("שלישי") || s.contains("3")) { addPoints(to: 2, points: pts) }
        else if playerCount >= 4 && (s.contains("רביעי") || s.contains("4")) { addPoints(to: 3, points: pts) }
    }
    
    // MARK: - Persistence
    private func loadAll() {
        let n = namesData.split(separator: "|").map(String.init)
        if n.count >= 4 { names = Array(n.prefix(4)) }
        let sn = savedNamesData.split(separator: "|").map(String.init)
        if !sn.isEmpty { savedNames = sn }
        let sc = scoresData.split(separator: "|").compactMap { Int($0) }
        if sc.count >= 4 { scores = Array(sc.prefix(4)) }
        let wn = winsData.split(separator: "|").compactMap { Int($0) }
        if wn.count >= 4 { wins = Array(wn.prefix(4)) }
        let tt = totalsData.split(separator: "|").compactMap { Int($0) }
        if tt.count >= 4 { totals = Array(tt.prefix(4)) }
        let cols = pColorsHex.split(separator: "|").compactMap { Color(hex: String($0)) }
        if cols.count >= 4 { pColors = Array(cols.prefix(4)) }
        if let d = archiveJson.data(using: .utf8), let arr = try? JSONDecoder().decode([SavedSeries].self, from: d) { archive = arr }
        if let d = cmdsJson.data(using: .utf8), let arr = try? JSONDecoder().decode([CustomVoiceCmd].self, from: d) { customCmds = arr }
    }
    
    private func saveAll() {
        namesData = names.joined(separator: "|")
        savedNamesData = savedNames.joined(separator: "|")
        scoresData = scores.map(String.init).joined(separator: "|")
        winsData = wins.map(String.init).joined(separator: "|")
        totalsData = totals.map(String.init).joined(separator: "|")
        pColorsHex = pColors.map { $0.toHex() }.joined(separator: "|")
        if let d = try? JSONEncoder().encode(archive), let s = String(data: d, encoding: .utf8) { archiveJson = s }
        if let d = try? JSONEncoder().encode(customCmds), let s = String(data: d, encoding: .utf8) { cmdsJson = s }
    }
    
    // MARK: - Series Archive Sheet
    private var seriesSheet: some View {
        NavigationView {
            List {
                Section(t("שמור סדרה נוכחית", "Сохранить текущую серию", "Save Current Series")) {
                    HStack {
                        TextField(t("שם הסדרה (למשל: שישי אצל דני)", "Название серии", "Series name"), text: $newSeriesTitle)
                        Button(t("שמור", "Сохранить", "Save")) {
                            let title = newSeriesTitle.trimmingCharacters(in: .whitespaces).isEmpty
                                ? names.prefix(playerCount).joined(separator: " - ")
                                : newSeriesTitle
                            let item = SavedSeries(
                                title: title,
                                date: Date(),
                                playerCount: playerCount,
                                names: names,
                                wins: wins,
                                totalPoints: totals,
                                currentScores: scores,
                                targetScore: targetScore
                            )
                            archive.insert(item, at: 0)
                            newSeriesTitle = ""
                            saveAll()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                
                Section(t("סדרות שמורות (לחץ לחזרה לסדרה)", "Сохраненные серии", "Saved Series")) {
                    if archive.isEmpty {
                        Text(t("אין עדיין סדרות שמורות", "Нет сохраненных серий", "No saved series yet"))
                            .foregroundColor(.secondary)
                    }
                    ForEach(archive) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.title).font(.headline)
                                Spacer()
                                Text(item.date, style: .date).font(.caption).foregroundColor(.secondary)
                            }
                            Text((0..<item.playerCount).map { "\(item.names[$0]): 🏆\(item.wins[$0]) (\(item.totalPoints[$0]))" }.joined(separator: " | "))
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Button {
                                playerCount = item.playerCount
                                names = item.names
                                wins = item.wins
                                totals = item.totalPoints
                                scores = item.currentScores
                                targetScore = item.targetScore
                                history.removeAll()
                                saveAll()
                                showSeriesSheet = false
                            } label: {
                                Label(t("חזור לסדרה זו", "Вернуться к серии", "Resume Series"), systemImage: "arrow.uturn.left.circle.fill")
                                    .font(.subheadline.bold())
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { idxSet in
                        archive.remove(atOffsets: idxSet)
                        saveAll()
                    }
                }
            }
            .navigationTitle(t("סדרות שמורות", "Серии", "Series Archive"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("סגור", "Закрыть", "Done")) { showSeriesSheet = false }
                }
            }
        }
        .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
    }
    
    // MARK: - Settings Sheet
    private var settingsSheet: some View {
        NavigationView {
            Form {
                Section(t("שפה ויעד ניצחון", "Язык и цель", "Language & Target")) {
                    Picker(t("שפה", "Язык", "Language"), selection: $langRaw) {
                        ForEach(AppLang.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    
                    Stepper(value: $targetScore, in: 50...500, step: 5) {
                        Text("\(t("ניקוד לניצחון", "Очков для победы", "Target Score")): \(targetScore)")
                            .font(.headline)
                    }
                    HStack {
                        ForEach([100, 150, 180, 200], id: \.self) { preset in
                            Button("\(preset)") { targetScore = preset }
                                .buttonStyle(.bordered)
                                .tint(targetScore == preset ? .green : .gray)
                        }
                    }
                }
                
                Section(header: HStack {
                    Text(t("משתתפים וסדר ישיבה (גרור לשינוי סדר)", "Игроки и порядок", "Players & Order"))
                    Spacer()
                    helpBtn(t("בחר 2, 3 או 4 משתתפים וגרור את השורות כדי לסדר לפי מקומות הישיבה סביב השולחן", "Выберите число игроков и перетащите строки", "Select player count and drag rows to match seating order"))
                }) {
                    Picker(t("כמות משתתפים", "Количество", "Players"), selection: $playerCount) {
                        Text("2").tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    
                    ForEach(0..<playerCount, id: \.self) { idx in
                        HStack {
                            ColorPicker("", selection: Binding(
                                get: { pColors[idx] },
                                set: { pColors[idx] = $0; saveAll() }
                            ))
                            .labelsHidden()
                            TextField("", text: Binding(
                                get: { names[idx] },
                                set: { names[idx] = $0; saveAll() }
                            ))
                        }
                    }
                    .onMove { from, to in
                        var subNames = Array(names.prefix(playerCount))
                        var subWins = Array(wins.prefix(playerCount))
                        var subTotals = Array(totals.prefix(playerCount))
                        var subScores = Array(scores.prefix(playerCount))
                        var subCols = Array(pColors.prefix(playerCount))
                        subNames.move(fromOffsets: from, toOffset: to)
                        subWins.move(fromOffsets: from, toOffset: to)
                        subTotals.move(fromOffsets: from, toOffset: to)
                        subScores.move(fromOffsets: from, toOffset: to)
                        subCols.move(fromOffsets: from, toOffset: to)
                        for i in 0..<playerCount {
                            names[i] = subNames[i]
                            wins[i] = subWins[i]
                            totals[i] = subTotals[i]
                            scores[i] = subScores[i]
                            pColors[i] = subCols[i]
                        }
                        saveAll()
                    }
                    
                    Toggle(t("כיוון סבב עם השעון", "По часовой стрелке", "Clockwise Turn Order"), isOn: $clockwise)
                }
                
                Section(t("רשימת שמות שמורה (הוספה ומחיקה)", "Сохраненные имена", "Saved Names")) {
                    HStack {
                        TextField(t("הוסף שם חדש...", "Новое имя...", "Add name..."), text: $newSavedName)
                        Button(t("הוסף", "Добавить", "Add")) {
                            let clean = newSavedName.trimmingCharacters(in: .whitespaces)
                            if !clean.isEmpty && !savedNames.contains(clean) {
                                savedNames.append(clean)
                                newSavedName = ""
                                saveAll()
                            }
                        }
                    }
                    ForEach(savedNames, id: \.self) { sn in
                        HStack {
                            Text(sn)
                            Spacer()
                            Button(role: .destructive) {
                                savedNames.removeAll { $0 == sn }
                                saveAll()
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                }
                
                Section(header: HStack {
                    Text(t("שמע, קריין ו-YouTube", "Звук и голос", "Audio & Voice"))
                    Spacer()
                    helpBtn(t("בחר קול קריין טבעי מהמכשיר ושלוט בעוצמת ההקראה בנפרד מווליום המוזיקה", "Выберите голос диктора и громкость", "Select voice and speech volume"))
                }) {
                    if !audio.availableVoices.isEmpty {
                        Picker(t("קול קריין", "Голос диктора", "Voice"), selection: $audio.selectedVoiceId) {
                            ForEach(audio.availableVoices, id: \.identifier) { v in
                                Text("\(v.name) \(v.quality == .enhanced ? "★" : "")").tag(v.identifier)
                            }
                        }
                        .onChange(of: audio.selectedVoiceId) { val in
                            UserDefaults.standard.set(val, forKey: "dv_voiceId")
                        }
                    }
                    Button {
                        audio.speak(t("בדיקת קול קריין, המשחק מוכן להתחלה", "Проверка голоса, игра готова", "Voice test, game is ready"), lang: lang)
                    } label: {
                        Label(t("השמע דוגמת קול", "Тест голоса", "Test Voice"), systemImage: "play.circle.fill")
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(t("עוצמת הקראה", "Громкость речи", "Speech Volume")): \(Int(audio.voiceVol * 100))%")
                        Slider(value: $audio.voiceVol, in: 0.1...1.0)
                            .onChange(of: audio.voiceVol) { val in
                                UserDefaults.standard.set(val, forKey: "dv_voiceVol")
                            }
                    }
                    Toggle(t("הנמך מוזיקה (YouTube) בזמן הקראה", "Приглушать музыку при речи", "Duck Music While Speaking"), isOn: $audio.duckMusic)
                        .onChange(of: audio.duckMusic) { val in
                            UserDefaults.standard.set(val, forKey: "dv_duckMusic")
                        }
                    Toggle(t("הכרזה אוטומטית כל 50 נקודות", "Объявлять каждые 50 очков", "Announce Every 50 Pts"), isOn: $announce50)
                }
                
                Section(t("עיצוב, גדלים וצבעים", "Дизайн и размеры", "Design, Sizes & Colors")) {
                    Toggle(t("מצב לילה (רקע כהה)", "Темная тема", "Dark Mode"), isOn: $darkBg)
                    Toggle(t("מנע כיבוי מסך אוטומטי", "Не выключать экран", "Keep Screen Awake"), isOn: $keepAwake)
                    
                    Toggle(t("צבע רקע מותאם למסך", "Свой цвет фона", "Custom Screen Background"), isOn: $useCustomBg)
                    if useCustomBg {
                        ColorPicker(t("בחר צבע רקע", "Цвет фона", "Background Color"), selection: Binding(
                            get: { Color(hex: bgHex) ?? .black },
                            set: { bgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(t("צבע רקע למשבצות שחקנים", "Цвет карточек игроков", "Custom Tile Background"), isOn: $useCardBg)
                    if useCardBg {
                        ColorPicker(t("בחר צבע משבצת", "Цвет карточки", "Tile Color"), selection: Binding(
                            get: { Color(hex: cardBgHex) ?? .gray },
                            set: { cardBgHex = $0.toHex() }
                        ))
                    }
                    
                    Toggle(t("צבע מותאם לספרות הניקוד", "Цвет цифр счета", "Custom Score Color"), isOn: $useScoreColor)
                    if useScoreColor {
                        ColorPicker(t("בחר צבע ניקוד", "Цвет счета", "Score Color"), selection: Binding(
                            get: { Color(hex: scoreHex) ?? .white },
                            set: { scoreHex = $0.toHex() }
                        ))
                    }
                    
                    VStack(alignment: .leading) {
                        Text("\(t("גודל ספרות הניקוד", "Размер цифр счета", "Score Number Size")): \(Int(scoreScale * 100))%")
                        Slider(value: $scoreScale, in: 0.7...1.8, step: 0.05)
                    }
                    VStack(alignment: .leading) {
                        Text("\(t("גודל כפתורי ניקוד (+5 עד +40)", "Размер кнопок очков", "Point Buttons Size")): \(Int(btnScale * 100))%")
                        Slider(value: $btnScale, in: 0.8...1.6, step: 0.05)
                    }
                    VStack(alignment: .leading) {
                        Text("\(t("גובה משבצות במסך מלא", "Высота карточек", "Full Screen Tile Height")): \(Int(tileScale * 100))%")
                        Slider(value: $tileScale, in: 0.75...1.25, step: 0.05)
                    }
                }
                
                Section(t("ניהול סדרה", "Управление серией", "Series Management")) {
                    Button { readSeriesTotalPoints() } label: {
                        Label(t("הקרא סך נקודות מצטבר בסדרה", "Озвучить сумму очков серии", "Read Total Series Points"), systemImage: "sum")
                    }
                    Button(role: .destructive) {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            showResetSeriesConfirm = true
                        }
                    } label: {
                        Label(t("איפוס סדרה (ניצחונות ונקודות)", "Сбросить серию", "Reset Series"), systemImage: "trash.fill")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(t("הגדרות", "Настройки", "Settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("סיום", "Готово", "Done")) { showSettings = false }
                }
            }
        }
        .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
    }
    
    private func helpBtn(_ explanation: String) -> some View {
        Button {
            audio.speak(explanation, lang: lang)
        } label: {
            Image(systemName: "speaker.wave.2.circle.fill")
                .font(.title3)
                .foregroundColor(.blue)
        }
        .buttonStyle(.plain)
    }
}

extension Color {
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: h).scanHexInt64(&int) else { return nil }
        let r, g, b: UInt64
        if h.count == 6 {
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        } else {
            return nil
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
    
    func toHex() -> String {
        let uic = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uic.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
