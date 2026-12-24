import SwiftUI
import Speech
import AVFoundation

struct ScoreEntry: Identifiable, Codable {
    var id = UUID()
    let teamName: String
    let points: Int
    let note: String
}

class DominoViewModel: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    @Published var nameA: String = "זוג א׳"
    @Published var nameB: String = "זוג ב׳"
    @Published var scoreA: Int = 0
    @Published var scoreB: Int = 0
    @Published var seriesA: Int = 0
    @Published var seriesB: Int = 0
    @Published var history: [ScoreEntry] = []
    
    @Published var targetScore: Int = 180
    @Published var voiceFeedback: Bool = true
    @Published var roundToFive: Bool = true
    @Published var requireWakeWord: Bool = true
    @Published var wakeWord: String = "דומינו"
    
    @Published var isListening: Bool = false
    @Published var isAwake: Bool = false
    @Published var transcript: String = "לחץ על הפעלת מיקרופון..."
    @Published var showWinAlert: Bool = false
    @Published var winnerName: String = ""
    
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "he-IL"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var awakeTimer: Timer?
    private var lastProcessedText: String = ""
    
    override init() {
        super.init()
        speechRecognizer?.delegate = self
        requestPermissions()
    }
    
    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
    }
    
    private func configureAudioSessionForListening() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .duckOthers, .allowBluetooth]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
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
                self.transcript = self.requireWakeWord ? "מאזין... אמור '\(self.wakeWord)'" : "מאזין... דבר עכשיו"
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
                        self.handleSpeech(text)
                        self.restartLoopIfNeeded()
                    } else {
                        self.checkRealTimeCommand(text)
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
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if self.isListening {
                self.startListening()
            }
        }
    }
    
    private func checkRealTimeCommand(_ fullText: String) {
        let lower = fullText.lowercased()
        let wake = wakeWord.lowercased()
        
        if requireWakeWord && lower.contains(wake) && !isAwake {
            isAwake = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            awakeTimer?.invalidate()
            awakeTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: false) { _ in
                DispatchQueue.main.async { self.isAwake = false }
            }
        }
        
        if (!requireWakeWord || isAwake) && (lower.hasSuffix("נקודות") || lower.hasSuffix("נקודה")) {
            if fullText != lastProcessedText {
                lastProcessedText = fullText
                handleSpeech(fullText)
                restartLoopIfNeeded()
            }
        }
    }
    
    func handleSpeech(_ rawText: String) {
        var text = rawText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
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
            speak("כן?")
            return
        }
        
        if text.contains("בטל") || text.contains("מחק מהלך") {
            undoLast()
            isAwake = false
            return
        }
        
        var forcedTeam: String? = nil
        if text.contains("1005") || text.contains("105") {
            forcedTeam = "A"
            text = text.replacingOccurrences(of: "1005", with: "5").replacingOccurrences(of: "105", with: "5")
        }
        
        let points = extractPoints(from: text)
        guard points > 0 else { return }
        
        let team = forcedTeam ?? detectTeam(from: text)
        if let team = team {
            addScore(team: team, rawPoints: points, note: "(קולי)")
            isAwake = false
        }
    }
    
    private func detectTeam(from text: String) -> String? {
        let clean = text.replacingOccurrences(of: "׳", with: "").replacingOccurrences(of: "'", with: "")
        let nA = nameA.lowercased().replacingOccurrences(of: "׳", with: "")
        let nB = nameB.lowercased().replacingOccurrences(of: "׳", with: "")
        
        if clean.contains("זוג א") || clean.contains("זוג אלף") || clean.contains("זוג 1") || clean.contains("ראשון") || clean.contains(nA) {
            return "A"
        }
        if clean.contains("זוג ב") || clean.contains("זוג בית") || clean.contains("זוג 2") || clean.contains("שני") || clean.contains(nB) {
            return "B"
        }
        return nil
    }
    
    private func extractPoints(from text: String) -> Int {
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        if let valid = digits.filter({ $0 >= 3 && $0 <= 180 }).last {
            return valid
        }
        
        let map: [String: Int] = [
            "חמש": 5, "חמישה": 5, "עשר": 10, "עשרה": 10,
            "חמש עשרה": 15, "עשרים": 20, "עשרים וחמש": 25,
            "שלושים": 30, "שלושים וחמש": 35, "ארבעים": 40,
            "ארבעים וחמש": 45, "חמישים": 50, "שישים": 60,
            "שבעים": 70, "שמונים": 80, "תשעים": 90, "מאה": 100
        ]
        for (word, val) in map {
            if text.contains(word) { return val }
        }
        return 0
    }
    
    func addScore(team: String, rawPoints: Int, note: String = "") {
        let finalPts = roundToFive ? Int((Double(rawPoints) / 5.0).rounded() * 5) : rawPoints
        guard finalPts > 0 else { return }
        
        let tName = (team == "A") ? nameA : nameB
        if team == "A" { scoreA += finalPts } else { scoreB += finalPts }
        
        history.insert(ScoreEntry(teamName: tName, points: finalPts, note: note), at: 0)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        speak("נוספו \(finalPts) נקודות ל\(tName)")
        
        if scoreA >= targetScore || scoreB >= targetScore {
            winnerName = (scoreA >= targetScore) ? nameA : nameB
            if scoreA >= targetScore { seriesA += 1 } else { seriesB += 1 }
            speak("ניצחון ל\(winnerName)!")
            showWinAlert = true
        }
    }
    
    func undoLast() {
        guard let last = history.first else { return }
        history.removeFirst()
        if last.teamName == nameA { scoreA = max(0, scoreA - last.points) }
        else { scoreB = max(0, scoreB - last.points) }
        speak("בוטל מהלך אחרון")
    }
    
    func resetCurrentGame() {
        scoreA = 0
        scoreB = 0
        history.removeAll()
    }
    
    func speak(_ message: String) {
        guard voiceFeedback else { return }
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
        } catch {}
        
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: "he-IL")
        utterance.rate = 0.52
        utterance.volume = 1.0
        synthesizer.speak(utterance)
    }
}

struct ContentView: View {
    @StateObject private var vm = DominoViewModel()
    @State private var showSettings = false
    let quickPoints = [5, 10, 15, 20, 30, 40]
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Text("🏆 מאזן הערב: \(vm.seriesA) - \(vm.seriesB)")
                            .font(.headline)
                        Spacer()
                        Button("אפס סדרה") {
                            vm.seriesA = 0; vm.seriesB = 0
                        }
                        .font(.caption)
                        .padding(6)
                        .background(Color.white.opacity(0.15))
                        .cornerRadius(8)
                    }
                    .padding()
                    .background(Color(UIColor.secondarySystemBackground))
                    .cornerRadius(14)
                    
                    HStack(spacing: 12) {
                        teamCard(name: $vm.nameA, score: vm.scoreA, color: .blue, teamKey: "A")
                        teamCard(name: $vm.nameB, score: vm.scoreB, color: .green, teamKey: "B")
                    }
                    
                    VStack(spacing: 10) {
                        Button(action: { vm.toggleListening() }) {
                            HStack {
                                Image(systemName: vm.isListening ? "mic.fill" : "mic.slash.fill")
                                Text(vm.isListening ? "האזנה פעילה (לחץ להשהיה)" : "הפעל האזנה קולית")
                                    .fontWeight(.bold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(vm.isAwake ? Color.red : (vm.isListening ? Color.green : Color.blue))
                            .foregroundColor(.white)
                            .cornerRadius(14)
                        }
                        
                        Text(vm.transcript)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(10)
                            .background(Color.black.opacity(0.25))
                            .cornerRadius(10)
                    }
                    .padding()
                    .background(Color(UIColor.secondarySystemBackground))
                    .cornerRadius(16)
                    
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
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("📜 היסטוריית ניקוד")
                            .font(.headline)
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
                    .background(Color(UIColor.secondarySystemBackground))
                    .cornerRadius(14)
                }
                .padding()
            }
            .navigationTitle("🎲 דומינו קולי")
            .toolbar {
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill")
                }
            }
            .sheet(isPresented: $showSettings) {
                settingsSheet
            }
            .alert("🏆 ניצחון!", isPresented: $vm.showWinAlert) {
                Button("משחק חדש") { vm.resetCurrentGame() }
            } message: {
                Text("\(vm.winnerName) הגיעו ל-\(vm.targetScore) נקודות!")
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }
    
    func teamCard(name: Binding<String>, score: Int, color: Color, teamKey: String) -> some View {
        VStack(spacing: 10) {
            TextField("שם קבוצה", text: name)
                .multilineTextAlignment(.center)
                .font(.headline)
                .padding(6)
                .background(Color.black.opacity(0.2))
                .cornerRadius(8)
            
            Text("\(score)")
                .font(.system(size: 48, weight: .heavy))
                .foregroundColor(color)
            
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(quickPoints, id: \.self) { pts in
                    Button("+\(pts)") {
                        vm.addScore(team: teamKey, rawPoints: pts)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(8)
                }
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(color.opacity(0.5), lineWidth: 2))
    }
    
    var settingsSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("שמע והקראה")) {
                    Toggle("הקראה קולית ברמקול", isOn: $vm.voiceFeedback)
                    Button("🔊 בדוק רמקול עכשיו") {
                        vm.speak("בדיקת רמקול ראשי, שלושים נקודות לזוג א׳")
                    }
                }
                Section(header: Text("זיהוי דיבור")) {
                    Toggle("דרוש מילת התעוררות", isOn: $vm.requireWakeWord)
                    TextField("מילת התעוררות", text: $vm.wakeWord)
                }
                Section(header: Text("חוקי משחק")) {
                    Stepper("יעד ניצחון: \(vm.targetScore)", value: $vm.targetScore, in: 50...500, step: 10)
                    Toggle("עיגול אוטומטי ל-5", isOn: $vm.roundToFive)
                }
            }
            .navigationTitle("הגדרות")
            .toolbar {
                Button("סגור") { showSettings = false }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
