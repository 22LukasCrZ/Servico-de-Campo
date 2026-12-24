import Foundation
import SwiftUI
import UniformTypeIdentifiers

// Sincronização por pasta no iCloud Drive (mesmo padrão do app de treino):
// o usuário escolhe uma pasta uma vez em cada aparelho; o app grava/lê um
// JSON nela e mescla por ID + timestamp, com tombstones pras exclusões.
// Sem servidor e sem conta: os dados ficam no aparelho e no iCloud dele.

final class SyncEngine: ObservableObject {
    @Published var status: String = "Sincronização desligada"
    @Published var folderName: String? = nil
    @Published var isEnabled: Bool = false

    private weak var store: Store?
    private var debounce: DispatchWorkItem?
    private var applyingRemote = false

    private let bookmarkKey = "syncFolderBookmark"
    private let enabledKey = "syncEnabled"
    private let fileName = "servico-campo-sincronizacao.json"

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        if let url = resolvedFolder() {
            folderName = url.lastPathComponent
            if isEnabled { status = "Pasta: \(url.lastPathComponent)" }
        }
    }

    func attach(store: Store) {
        self.store = store
        store.onChange = { [weak self] in
            guard let self = self, !self.applyingRemote else { return }
            self.scheduleSync()
        }
        if isEnabled { syncNow() }
    }

    private func resolvedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data,
                        options: [],
                        relativeTo: nil,
                        bookmarkDataIsStale: &stale)
    }

    func chooseFolder(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let bookmark = try? url.bookmarkData(options: [],
                                                 includingResourceValuesForKeys: nil,
                                                 relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        }
        folderName = url.lastPathComponent
        setEnabled(true)
        syncNow()
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: enabledKey)
        if !on { status = "Sincronização desligada" }
    }

    func forgetFolder() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderName = nil
        setEnabled(false)
        status = "Pasta esquecida. Seus dados continuam neste aparelho."
    }

    func scheduleSync() {
        guard isEnabled else { return }
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.syncNow() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func syncNow() {
        guard isEnabled, let store = store else { return }
        guard let folder = resolvedFolder() else {
            status = "Escolha uma pasta no iCloud Drive pra sincronizar."
            return
        }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(fileName)
        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var resultMessage = ""
        coordinator.coordinate(writingItemAt: file, options: [], error: &coordError) { url in
            do {
                var remote = AppData()
                if FileManager.default.fileExists(atPath: url.path) {
                    let raw = try Data(contentsOf: url)
                    if !raw.isEmpty {
                        remote = try JSONDecoder.iso.decode(AppData.self, from: raw)
                    }
                }
                let merged = SyncEngine.merge(local: store.data, remote: remote)
                applyingRemote = true
                if merged != store.data { store.data = merged }
                applyingRemote = false
                let out = try JSONEncoder.iso.encode(merged)
                try out.write(to: url, options: [.atomic])
                let f = DateFormatter()
                f.locale = Locale(identifier: "pt_BR")
                f.dateFormat = "HH:mm"
                resultMessage = "Sincronizado às \(f.string(from: Date()))"
            } catch {
                resultMessage = "Não deu pra sincronizar agora. Confira o iCloud Drive e tente de novo."
            }
        }
        if let coordError = coordError {
            status = "Erro de acesso à pasta: \(coordError.localizedDescription)"
        } else {
            status = resultMessage
        }
    }

    static func merge(local: AppData, remote: AppData) -> AppData {
        var result = AppData()
        // Tombstones: fica o mais recente de cada id; limpa os com +180 dias.
        var tombs = local.tombstones
        for (id, date) in remote.tombstones {
            if let existing = tombs[id] {
                tombs[id] = max(existing, date)
            } else {
                tombs[id] = date
            }
        }
        let cutoff = Date().addingTimeInterval(-180 * 24 * 3600)
        result.tombstones = tombs.filter { pair in pair.value > cutoff }

        func alive(_ id: UUID, updatedAt: Date) -> Bool {
            guard let deleted = result.tombstones[id.uuidString] else { return true }
            return updatedAt > deleted
        }

        var entriesById: [UUID: ReportEntry] = [:]
        for entry in local.entries + remote.entries {
            if let existing = entriesById[entry.id] {
                if entry.updatedAt > existing.updatedAt { entriesById[entry.id] = entry }
            } else {
                entriesById[entry.id] = entry
            }
        }
        result.entries = entriesById.values
            .filter { entry in alive(entry.id, updatedAt: entry.updatedAt) }
            .sorted { $0.date < $1.date }

        var peopleById: [UUID: Person] = [:]
        for person in local.people + remote.people {
            if let existing = peopleById[person.id] {
                if person.updatedAt > existing.updatedAt { peopleById[person.id] = person }
            } else {
                peopleById[person.id] = person
            }
        }
        result.people = peopleById.values
            .filter { person in alive(person.id, updatedAt: person.updatedAt) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        var plansById: [UUID: PlanEntry] = [:]
        for plan in local.plans + remote.plans {
            if let existing = plansById[plan.id] {
                if plan.updatedAt > existing.updatedAt { plansById[plan.id] = plan }
            } else {
                plansById[plan.id] = plan
            }
        }
        result.plans = plansById.values
            .filter { plan in alive(plan.id, updatedAt: plan.updatedAt) }
            .sorted { $0.date < $1.date }

        switch (local.template, remote.template) {
        case let (l?, r?):
            result.template = l.updatedAt >= r.updatedAt ? l : r
        case let (l?, nil):
            result.template = l
        case let (nil, r?):
            result.template = r
        case (nil, nil):
            result.template = nil
        }

        result.prefs = local.prefs.updatedAt >= remote.prefs.updatedAt
            ? local.prefs : remote.prefs
        return result
    }

    // Backup manual
    func exportURL(store: Store) -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("servico-campo-backup.json")
        guard let raw = try? JSONEncoder.iso.encode(store.data) else { return nil }
        try? raw.write(to: url, options: [.atomic])
        return url
    }

    func importBackup(from url: URL, store: Store) -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let raw = try Data(contentsOf: url)
            let remote = try JSONDecoder.iso.decode(AppData.self, from: raw)
            applyingRemote = true
            store.data = SyncEngine.merge(local: store.data, remote: remote)
            applyingRemote = false
            scheduleSync()
            return "Backup importado e mesclado, sem apagar nada."
        } catch {
            return "Esse arquivo não é um backup válido do app."
        }
    }
}

extension AppData: Equatable {
    static func == (lhs: AppData, rhs: AppData) -> Bool {
        lhs.entries == rhs.entries && lhs.people == rhs.people
            && lhs.plans == rhs.plans && lhs.template == rhs.template
            && lhs.prefs == rhs.prefs && lhs.tombstones == rhs.tombstones
    }
}
