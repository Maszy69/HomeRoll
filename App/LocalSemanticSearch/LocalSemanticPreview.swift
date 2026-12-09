import SwiftUI
import UIKit

@MainActor
struct LocalSemanticPreview: View {
    @Environment(AppModel.self) private var app
    @Environment(TimelineStore.self) private var timeline
    @Environment(\.scenePhase) private var phase
    @State private var modelsReady = false
    @State private var modelFiles = 0
    @State private var indexedPhotos = 0
    @State private var progress: SemanticLibrary.Progress?
    @State private var intent: Work?
    @State private var message: String?
    @State private var query = ""
    @State private var results: [Asset] = []
    @State private var searched = false
    @State private var searchRevision = 0
    @State private var systemAllowsWork = Self.canRun

    private enum Work: Hashable { case install, index, clear }
    private struct WorkKey: Hashable {
        let isActive: Bool
        let mayDownload: Bool
        let intent: Work?
    }

    private struct QueryKey: Hashable {
        let isActive: Bool
        let offline: Bool
        let text: String
        let revision: Int
        let modelsReady: Bool
    }

    private var active: Bool { phase == .active && systemAllowsWork && app.loggedIn }
    private var mayDownload: Bool { Connectivity.shared.onWiFi }
    private let library = SemanticLibrary.shared

    var body: some View {
        let work = WorkKey(isActive: active, mayDownload: mayDownload, intent: intent)
        let search = QueryKey(isActive: active, offline: Connectivity.shared.serverOffline, text: query,
                              revision: searchRevision, modelsReady: modelsReady)
        List {
            Section("Modèle MobileCLIP-S2") {
                if modelsReady {
                    Label("Modèle disponible sur cet iPhone", systemImage: "checkmark.circle")
                } else {
                    Link("Licence du modèle Apple", destination: URL(string: "https://github.com/apple-aiml-research/ml-mobileclip/blob/fe891c4419ac3576a4d99203d97b1895de7cd205/LICENSE_weights_data")!)
                    Button("Télécharger le modèle · environ 200 Mo") { intent = .install }
                        .disabled(intent != nil || !mayDownload)
                    if intent == .install { ProgressView(value: Double(modelFiles), total: 8) }
                }
            }
            Section {
                LabeledContent("Photos indexées", value: indexedPhotos.formatted())
                if let progress, progress.totalBuckets > 0 {
                    ProgressView(value: Double(progress.visitedBuckets), total: Double(progress.totalBuckets))
                    Text("\(progress.visitedBuckets) mois parcourus sur \(progress.totalBuckets)")
                        .font(.footnote).foregroundStyle(.secondary)
                    if progress.failedPreviews > 0 {
                        Text("\(progress.failedPreviews) aperçus indisponibles lors du dernier passage")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if progress.incompleteMonths > 0 {
                        Text("\(progress.incompleteMonths) mois partiels. Les entrées absentes ont été conservées.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if progress.unreadableMonths > 0 {
                        Text("\(progress.unreadableMonths) mois ignorés en raison d’une réponse Immich illisible.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if intent == .index {
                    Button("Mettre en pause") { intent = nil }
                } else {
                    Button("Actualiser l’index") { progress = nil; intent = .index }
                        .disabled(intent != nil || !modelsReady || !mayDownload)
                }
                Button("Effacer l’index local", role: .destructive) { intent = .clear }
                    .disabled(intent != nil || indexedPhotos == 0)
                if let message { Text(message).font(.footnote) }
            } header: {
                Text("Index Immich")
            } footer: {
                Text("Les résultats couvrent les photos déjà indexées. Le téléchargement et l’indexation se font en Wi‑Fi sur cet écran, tant que HomeRoll est actif.")
            }
            if modelsReady {
                Section("Recherche locale") {
                    TextField("Décrire les photos recherchées", text: $query)
                    if searched && results.isEmpty { Text("Aucun résultat dans les aperçus disponibles.") }
                    ForEach(results) { asset in
                        Button { open(asset) } label: {
                            HStack {
                                AssetThumb(id: asset.id, size: OfflineStore.shared.has(.thumbnail, asset.id) ? .thumbnail : .preview)
                                    .frame(width: 56, height: 56).clipped()
                                Text(asset.date, style: .date)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
        }
        .navigationTitle("IA locale")
        .task(id: work) {
            guard active else { return }
            await run(work)
        }
        .task(id: search) { await runSearch(search) }
        .onChange(of: phase) { _, value in
            if value != .active { Task { await library.releaseModel() } }
        }
        .onDisappear { Task { await library.releaseModel() } }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            systemAllowsWork = Self.canRun
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            systemAllowsWork = Self.canRun
        }
    }

    private func run(_ key: WorkKey) async {
        guard let source = SemanticImmichSource() else { return }
        do {
            try Task.checkCancellation()
            modelsReady = try await library.installed()
            try Task.checkCancellation()
            switch key.intent {
            case .install:
                guard key.mayDownload else { return }
                modelFiles = 0
                message = nil
                try await library.install { done, _ in
                    await MainActor.run { if !Task.isCancelled { modelFiles = done } }
                }
                try Task.checkCancellation()
                modelsReady = true
                intent = nil
            case .index:
                guard key.mayDownload && modelsReady else { return }
                message = nil
                try await library.scan(source) { update in
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        indexedPhotos = update.indexed
                        progress = update
                    }
                }
                try Task.checkCancellation()
                searchRevision += 1
                intent = nil
            case .clear:
                try await library.clear(source)
                try Task.checkCancellation()
                indexedPhotos = 0
                results = []
                progress = nil
                searchRevision += 1
                intent = nil
            case nil:
                let count = try await library.indexCount(source)
                try Task.checkCancellation()
                indexedPhotos = count
            }
        } catch {
            if !Task.isCancelled {
                message = Self.failureMessage(error, installing: key.intent == .install)
                intent = nil
            }
        }
    }

    private func runSearch(_ key: QueryKey) async {
        results = []
        searched = false
        let text = key.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.isActive, key.modelsReady, !text.isEmpty, let source = SemanticImmichSource() else { return }
        do {
            try await Task.sleep(for: .milliseconds(350))
            let found = try await library.search(text, source: source, offlineAssets: key.offline ? timeline.allLoaded : nil)
            try Task.checkCancellation()
            results = found
            searched = true
        } catch {
            if !Task.isCancelled { message = Self.failureMessage(error) }
        }
    }

    private func open(_ asset: Asset) {
        guard let source = SemanticImmichSource() else { return }
        app.showSettings = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard app.loggedIn, SemanticImmichSource()?.sessionFingerprint == source.sessionFingerprint else { return }
            let current = timeline.asset(asset.id) ?? asset
            guard !current.isHidden, !current.isLocked, current.trashedAt == nil else { return }
            app.open([current], at: 0)
        }
    }

    private static var canRun: Bool {
        let process = ProcessInfo.processInfo
        return !process.isLowPowerModeEnabled && process.thermalState != .serious && process.thermalState != .critical
    }

    private static func failureMessage(_ error: Error, installing: Bool = false) -> String {
        switch error {
        case SemanticImmichSource.SourceError.http(let stage, let status):
            "\(stage.title) impossible (HTTP \(status))."
        case SemanticImmichSource.SourceError.invalidAccount, SemanticLibrary.AccessError.unverified:
            "La session Immich n’a pas pu être vérifiée."
        case SemanticImmichSource.SourceError.invalidInventory:
            "La liste des mois envoyée par Immich est illisible."
        case SemanticIndex.StorageError.sqlite(let code):
            "L’index local est inaccessible (SQLite \(code))."
        case SemanticLibrary.AccessError.model, MobileCLIPS2.EmbeddingError.invalidOutput:
            "Core ML n’a pas pu charger ou exécuter le modèle local."
        case SemanticModels.ModelError.checksum:
            "Le fichier reçu ne correspond pas à l’empreinte du modèle Apple."
        case let connection as URLError:
            installing ? "Téléchargement du modèle interrompu (réseau \(connection.errorCode))."
                : "Connexion Immich interrompue (réseau \(connection.errorCode))."
        default:
            installing ? "Core ML n’a pas pu préparer le modèle local." : "L’indexation a été interrompue."
        }
    }
}
