import Foundation
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

// Sincronização por pasta no iCloud Drive: o usuário escolhe uma pasta
// uma vez em cada aparelho; o app grava/lê um JSON nela e mescla por
// ID + timestamp, com tombstones pras exclusões. Sem servidor e sem
// conta: os dados ficam no aparelho e no iCloud dele.
//
// O payload é o AppData inteiro: relatório (entries), revisitas e
// estudos (people — nome, tipo, endereço, telefone, anotações,
// histórico, datas de visita e coordenadas do pino), programação
// (plans), modelo semanal, preferências e tombstones.
//
// Fluidez (correção dos "engasgos"):
// - NADA de leitura/escrita/merge na thread principal: tudo roda numa
//   fila serial própria; a main só entrega um snapshot e recebe o
//   resultado mesclado.
// - Debounce de 1,5s agrupando mudanças seguidas; se um sync já está
//   rodando, o próximo fica pendente (coalescência), nunca em paralelo.
// - Só escreve o arquivo se o conteúdo realmente mudou (hash do JSON
//   canônico); sync sem mudança não gera upload nem conflito no iCloud.
// - Observa mudanças remotas com NSMetadataQuery + NSFilePresenter:
//   editou no outro aparelho, este sincroniza sozinho com o app aberto.
// - Arquivo ainda não baixado do iCloud NÃO é tratado como vazio
//   (isso sobrescreveria os dados do outro aparelho): pede o download
//   com startDownloadingUbiquitousItem e tenta de novo com backoff.
// - Erro transitório tenta de novo com backoff (5s, 15s, 30s, 60s…).
// - Antes de um merge que remove itens locais, grava backup local.

final class SyncEngine: NSObject, ObservableObject, NSFilePresenter {
    @Published var status: String = "Sincronização desligada"
    @Published var folderName: String? = nil
    @Published var isEnabled: Bool = false
    @Published var isSyncing: Bool = false

    private weak var store: Store?
    private var attached = false
    private var applyingRemote = false   // só na main thread

    // Fila serial onde TODO o trabalho de sincronização acontece.
    private let queue = DispatchQueue(label: "servicocampo.sync", qos: .utility)
    // Estado confinado à fila acima:
    private var debounceWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var inFlight = false
    private var pending = false
    private var retryAttempt = 0
    private var lastRemoteHash: String?
    private var lastMergedHash: String?
    private var lastSyncDate: Date?

    // Observação de mudanças remotas (main thread).
    private var metadataQuery: NSMetadataQuery?
    private var queryObservers: [NSObjectProtocol] = []
    private var watchingFolder: URL?
    private var watchingAccess = false

    private let bookmarkKey = "syncFolderBookmark"
    private let enabledKey = "syncEnabled"
    private let fileName = "servico-campo-sincronizacao.json"

    // NSFilePresenter: avisa quando o arquivo muda (ex.: outro aparelho).
    var presentedItemURL: URL?
    var presentedItemOperationQueue: OperationQueue { .main }

    override init() {
        super.init()
        isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        if let url = resolvedFolder() {
            folderName = url.lastPathComponent
            if isEnabled { status = "Pasta: \(url.lastPathComponent)" }
        }
    }

    func attach(store: Store) {
        self.store = store
        if !attached {
            attached = true
            store.onChange = { [weak self] in
                guard let self = self, !self.applyingRemote else { return }
                self.scheduleSync()
            }
        }
        if isEnabled {
            startWatching()
            scheduleSync(delay: 0.5)
        }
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
        queue.async { [weak self] in
            self?.lastRemoteHash = nil
            self?.lastMergedHash = nil
            self?.retryAttempt = 0
        }
        setEnabled(true)
        syncNow()
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: enabledKey)
        if on {
            startWatching()
        } else {
            stopWatching()
            queue.async { [weak self] in
                self?.debounceWork?.cancel()
                self?.retryWork?.cancel()
                self?.pending = false
            }
            status = "Sincronização desligada"
        }
    }

    func forgetFolder() {
        stopWatching()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderName = nil
        queue.async { [weak self] in
            self?.lastRemoteHash = nil
            self?.lastMergedHash = nil
        }
        setEnabled(false)
        status = "Pasta esquecida. Seus dados continuam neste aparelho."
    }

    // MARK: - Agendamento (debounce + coalescência)

    func scheduleSync(delay: TimeInterval = 1.5) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.debounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.beginSync() }
            self.debounceWork = work
            self.queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    func syncNow() {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.debounceWork?.cancel()
            self.retryWork?.cancel()
            self.beginSync()
        }
    }

    // Roda na fila de sincronização.
    private func beginSync() {
        debounceWork?.cancel()
        retryWork?.cancel()
        guard isEnabled, store != nil else { return }
        if inFlight {
            pending = true   // coalesce: roda uma vez só depois
            return
        }
        guard resolvedFolder() != nil else {
            setStatus("Escolha uma pasta no iCloud Drive pra sincronizar.")
            return
        }
        inFlight = true
        setStatus("Sincronizando…", syncing: true)
        // Snapshot dos dados na main (cópia leve, value type);
        // o trabalho pesado volta pra fila.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let store = self.store else {
                self?.queue.async { [weak self] in self?.finishSync() }
                return
            }
            let snapshot = store.data
            self.queue.async { [weak self] in
                self?.performSync(snapshot: snapshot)
            }
        }
    }

    // Roda na fila de sincronização. Nunca bloqueia a UI.
    private func performSync(snapshot: AppData) {
        guard let folder = resolvedFolder() else {
            finishSync(status: "Escolha uma pasta no iCloud Drive pra sincronizar.")
            return
        }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(fileName)

        // Arquivo ainda não materializado neste aparelho? Pede o
        // download e espera — NUNCA tratar como vazio e sobrescrever.
        if needsDownload(file: file, folder: folder) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            finishSync(retry: true,
                       status: "Aguardando o iCloud baixar a versão do outro aparelho…")
            return
        }

        var merged: AppData?
        var mergedHash: String?
        var remoteHash: String?
        var wroteFile = false
        var failure: String?
        var corrupt = false

        let coordinator = NSFileCoordinator(filePresenter: self)
        var coordError: NSError?
        coordinator.coordinate(writingItemAt: file, options: [], error: &coordError) { url in
            do {
                var remote = AppData()
                var remoteRaw: Data?
                if FileManager.default.fileExists(atPath: url.path) {
                    let raw = try Data(contentsOf: url)
                    if !raw.isEmpty {
                        remoteRaw = raw
                        remote = try JSONDecoder.iso.decode(AppData.self, from: raw)
                    }
                }
                // Sem mudança dos dois lados: não mescla nem escreve.
                if let raw = remoteRaw,
                   SyncEngine.hash(raw) == lastRemoteHash,
                   SyncEngine.hash(try SyncEngine.canonicalData(snapshot)) == lastMergedHash {
                    remoteHash = lastRemoteHash
                    mergedHash = lastMergedHash
                    return
                }
                let result = SyncEngine.merge(local: snapshot, remote: remote)
                let out = try SyncEngine.canonicalData(result)
                let outHash = SyncEngine.hash(out)
                let remoteCanonicalHash = remoteRaw == nil
                    ? nil
                    : SyncEngine.hash(try SyncEngine.canonicalData(remote))
                if outHash != remoteCanonicalHash {
                    // Antes de um merge que remove itens locais, backup.
                    if SyncEngine.removesItems(from: snapshot, to: result) {
                        SyncEngine.writeLocalBackup(snapshot)
                    }
                    try out.write(to: url, options: [.atomic])
                    wroteFile = true
                }
                merged = result
                mergedHash = outHash
                remoteHash = outHash
            } catch let error as DecodingError {
                corrupt = true
                failure = "o arquivo de sincronização está ilegível (\(error.localizedDescription))"
            } catch {
                failure = error.localizedDescription
            }
        }

        if let coordError = coordError {
            finishSync(retry: true,
                       status: "Erro de acesso à pasta: \(coordError.localizedDescription)")
            return
        }
        if let failure = failure {
            // Arquivo ilegível: não sobrescreve nada; tenta de novo
            // algumas vezes (pode ser download parcial) e depois para.
            finishSync(retry: corrupt && retryAttempt < 4,
                       status: "Não deu pra sincronizar: \(failure). Seus dados neste aparelho estão intactos.")
            return
        }

        lastRemoteHash = remoteHash
        lastMergedHash = mergedHash
        retryAttempt = 0
        lastSyncDate = Date()
        _ = wroteFile

        guard let merged = merged else {
            // Nada mudou: status honesto com o horário do último sync.
            finishSync(status: syncedStatusText())
            return
        }

        // Aplica na main. Se o usuário editou durante o sync, mescla
        // de novo com o estado atual pra não sobrescrever a edição.
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let store = self.store else {
                self?.queue.async { [weak self] in self?.finishSync() }
                return
            }
            if merged != store.data {
                let final = SyncEngine.merge(local: store.data, remote: merged)
                if final != store.data {
                    self.applyingRemote = true
                    store.data = final
                    self.applyingRemote = false
                }
                if final != merged {
                    // Edição feita durante o sync: empurra em seguida.
                    self.scheduleSync()
                }
            }
            self.queue.async { [weak self] in
                guard let self = self else { return }
                self.finishSync(status: self.syncedStatusText())
            }
        }
    }

    // Roda na fila de sincronização.
    private func finishSync(retry: Bool = false, status newStatus: String? = nil) {
        inFlight = false
        if retry {
            let delays: [TimeInterval] = [5, 15, 30, 60, 120]
            let delay = delays[min(retryAttempt, delays.count - 1)]
            retryAttempt += 1
            retryWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.beginSync() }
            retryWork = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
            if let newStatus = newStatus {
                setStatus("\(newStatus) Tentando de novo em \(Int(delay))s.")
            }
        } else if let newStatus = newStatus {
            setStatus(newStatus)
        } else {
            DispatchQueue.main.async { [weak self] in self?.isSyncing = false }
        }
        if pending {
            pending = false
            beginSync()
        }
    }

    private func setStatus(_ text: String, syncing: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            self?.status = text
            self?.isSyncing = syncing
        }
    }

    private func syncedStatusText() -> String {
        guard let last = lastSyncDate else { return "Sincronizado" }
        let seconds = Date().timeIntervalSince(last)
        if seconds < 90 { return "Sincronizado agora há pouco" }
        if seconds < 3600 {
            return "Sincronizado há \(max(1, Int(seconds / 60))) min"
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "HH:mm"
        return "Sincronizado às \(f.string(from: last))"
    }

    // O arquivo existe no iCloud mas ainda não baixou pra este aparelho?
    private func needsDownload(file: URL, folder: URL) -> Bool {
        if let values = try? file.resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
        ]), values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            return true
        }
        // Placeholder do iCloud: ".nome.json.icloud" no lugar do arquivo.
        if !FileManager.default.fileExists(atPath: file.path) {
            let placeholder = folder.appendingPathComponent(".\(fileName).icloud")
            if FileManager.default.fileExists(atPath: placeholder.path) {
                return true
            }
        }
        return false
    }

    // MARK: - Observação de mudanças remotas

    private func startWatching() {
        guard isEnabled, let folder = resolvedFolder() else { return }
        stopWatching()
        watchingFolder = folder
        watchingAccess = folder.startAccessingSecurityScopedResource()
        presentedItemURL = folder.appendingPathComponent(fileName)
        NSFileCoordinator.addFilePresenter(self)

        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K == %@",
                                      NSMetadataItemFSNameKey, fileName)
        query.operationQueue = .main
        let center = NotificationCenter.default
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering,
                     Notification.Name.NSMetadataQueryDidUpdate] {
            let observer = center.addObserver(forName: name, object: query,
                                              queue: .main) { [weak self] _ in
                // Mudou no outro aparelho: sincroniza sozinho.
                // Se foi a nossa própria escrita, o hash barra o loop.
                self?.scheduleSync(delay: 1.0)
            }
            queryObservers.append(observer)
        }
        metadataQuery = query
        query.start()
    }

    private func stopWatching() {
        metadataQuery?.stop()
        metadataQuery = nil
        for observer in queryObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        queryObservers = []
        NSFileCoordinator.removeFilePresenter(self)
        presentedItemURL = nil
        if watchingAccess, let folder = watchingFolder {
            folder.stopAccessingSecurityScopedResource()
        }
        watchingAccess = false
        watchingFolder = nil
    }

    // NSFilePresenter: o arquivo mudou no disco/iCloud.
    func presentedItemDidChange() {
        scheduleSync(delay: 1.0)
    }

    // MARK: - Merge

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

        // Revisitas e estudos: ficha completa (anotações, histórico,
        // datas, coordenadas) mesclada por ID + updatedAt.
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

    // MARK: - Utilidades

    // JSON canônico (compacto, chaves ordenadas): mesmo conteúdo gera
    // sempre os mesmos bytes — é o que permite comparar por hash e só
    // escrever quando algo realmente mudou. Menor e mais rápido que o
    // prettyPrinted usado antes.
    static func canonicalData(_ data: AppData) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(data)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func removesItems(from local: AppData, to merged: AppData) -> Bool {
        let mergedEntryIds = Set(merged.entries.map { $0.id })
        let mergedPeopleIds = Set(merged.people.map { $0.id })
        let mergedPlanIds = Set(merged.plans.map { $0.id })
        return local.entries.contains { !mergedEntryIds.contains($0.id) }
            || local.people.contains { !mergedPeopleIds.contains($0.id) }
            || local.plans.contains { !mergedPlanIds.contains($0.id) }
    }

    // Backup local (últimos 3) antes de merge que remove itens.
    static func writeLocalBackup(_ data: AppData) {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("backups-sincronizacao",
                                              isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let url = dir.appendingPathComponent("antes-da-sincronizacao-\(stamp).json")
        if let raw = try? JSONEncoder.iso.encode(data) {
            try? raw.write(to: url, options: [.atomic])
        }
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let sorted = files.sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return da > db
            }
            for old in sorted.dropFirst(3) {
                try? FileManager.default.removeItem(at: old)
            }
        }
    }

    // MARK: - Backup manual (fora da main thread)

    func prepareExport(store: Store, completion: @escaping (URL?) -> Void) {
        let snapshot = store.data
        queue.async {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("servico-campo-backup.json")
            var result: URL?
            if let raw = try? JSONEncoder.iso.encode(snapshot),
               (try? raw.write(to: url, options: [.atomic])) != nil {
                result = url
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func importBackup(from url: URL, store: Store,
                      completion: @escaping (String) -> Void) {
        let snapshot = store.data
        queue.async { [weak self] in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try Data(contentsOf: url)
                let remote = try JSONDecoder.iso.decode(AppData.self, from: raw)
                let merged = SyncEngine.merge(local: snapshot, remote: remote)
                if SyncEngine.removesItems(from: snapshot, to: merged) {
                    SyncEngine.writeLocalBackup(snapshot)
                }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    let final = SyncEngine.merge(local: store.data, remote: merged)
                    self.applyingRemote = true
                    store.data = final
                    self.applyingRemote = false
                    self.scheduleSync()
                    completion("Backup importado e mesclado, sem apagar nada.")
                }
            } catch {
                DispatchQueue.main.async {
                    completion("Esse arquivo não é um backup válido do app.")
                }
            }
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
