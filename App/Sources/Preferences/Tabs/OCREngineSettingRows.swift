import OCRKit
import SharedKit
import SwiftUI

/// The engine option and the PaddleOCR-VL model section of the text recognition settings.
struct OCREngineSettingRows: View {
    @Binding var engine: OCREngine
    let library: OllamaModelLibrary

    var body: some View {
        SettingRow(
            label: "Recognition Engine",
            sublabel: "Visual OCR, translation, annotation and auto-redact always use Vision"
        ) {
            Picker("", selection: $engine) {
                Text(verbatim: OllamaOCR.displayName).tag(OCREngine.paddleOCRVL)
                Text(verbatim: "Vision").tag(OCREngine.vision)
            }
            .frame(width: 160)
        }
        SettingRow(
            label: "Model",
            sublabel: "\(OllamaOCR.displayName) in Ollama",
            showDivider: true
        ) {
            HStack(spacing: 8) { status }
        }
        .task { await library.refresh() }
        details
    }

    @ViewBuilder private var status: some View {
        switch library.status {
        case nil:
            ProgressView().controlSize(.small)
        case .installed:
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .missing:
            Text("Not Installed").foregroundStyle(.secondary)
            Button("Download") { library.download() }
                .controlSize(.small)
                .disabled(library.isOffline)
        case .unknown:
            Text("Can't Check").foregroundStyle(.secondary)
        case .downloading(let fraction):
            Text("Downloading \(Int(fraction * 100))%").monospacedDigit().foregroundStyle(.secondary)
            Button("Cancel") { library.cancelDownload() }
                .controlSize(.small)
        }
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .downloading(let fraction) = library.status {
                ProgressView(value: fraction)
            }
            if let failure = library.downloadFailure {
                Text("Download failed: \(failure)").foregroundStyle(.red)
            }
            if library.isOffline, library.status == .missing {
                Text("Model downloads are unavailable in Offline Mode").foregroundStyle(.secondary)
            }
            if library.status == .unknown {
                Text("Couldn't check the model. Ollama may not be running.").foregroundStyle(.secondary)
                if let failure = library.startFailure {
                    Text(verbatim: failure).foregroundStyle(.red)
                }
                HStack(spacing: 8) {
                    Button("Start Ollama") { Task { await library.startOllama() } }
                        .controlSize(.small)
                        .disabled(library.isStartingOllama)
                    if library.isStartingOllama { ProgressView().controlSize(.small) }
                    Spacer()
                    Link("Download Ollama", destination: URL(string: "https://ollama.com/download")!)
                }
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }
}
