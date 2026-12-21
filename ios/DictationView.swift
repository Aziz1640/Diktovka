import SwiftUI
import UIKit

@MainActor
struct DictationView: View {
    @ObservedObject var dictation: DictationController
    @Environment(\.openURL) private var openURL

    private var recordTitle: String {
        switch dictation.phase {
        case .idle: "Gapirish"
        case .requestingPermission: "Mikrofon ruxsati"
        case .recording: "To‘xtatish"
        case .transcribing: "Matnga aylantiryapti…"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        if dictation.phase == .recording {
                            dictation.stopRecording()
                        } else {
                            dictation.requestRecording()
                        }
                    } label: {
                        Label(recordTitle, systemImage: dictation.phase == .recording ? "stop.fill" : "mic.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(dictation.phase == .recording ? .red : .accentColor)
                    .disabled(dictation.phase == .requestingPermission || dictation.phase == .transcribing)

                    if !dictation.status.isEmpty {
                        Text(dictation.status)
                            .foregroundStyle(.secondary)
                    }
                    if dictation.needsMicrophonePermission {
                        Button("Sozlamalarni ochish") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }

                if !dictation.transcript.isEmpty {
                    Section("Matn") {
                        Text(dictation.transcript)
                            .textSelection(.enabled)
                        Button("Nusxalash", systemImage: "doc.on.doc", action: dictation.copyTranscript)
                    }
                }

                Section("Sozlamalar") {
                    Picker("Nutq tili", selection: $dictation.language) {
                        ForEach(DictationLanguage.allCases, id: \.self) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    Toggle("Vergul va yakuniy nuqtani olib tashlash", isOn: $dictation.simplifyPunctuation)
                }
            }
            .navigationTitle("Diktovka")
        }
    }
}
