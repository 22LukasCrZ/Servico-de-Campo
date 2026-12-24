import SwiftUI
import MapKit
import CoreLocation

// MARK: - Mapas offline (grade de snapshots do MapKit)
//
// Tiles do OpenStreetMap em massa são proibidos pela política deles
// (já retornou 403). PMTiles/MapLibre exigiria hospedar um extrato do
// estado (centenas de MB, sem host disponível) e uma dependência nova
// no build — não é confiável aqui. A solução real e permitida:
// imagens do mapa da Apple geradas com MKMapSnapshotter, costuradas
// numa grade com pan/zoom contínuos, pinos e GPS sobrepostos.
//
// - "Maranhão inteiro": o estado todo em 2 níveis (visão do estado +
//   regiões com cidades e rodovias legíveis).
// - Detalhe de ruas: por cidade/área, raio de 2/5/10/25 km, em
//   3 níveis (visão geral, bairro, ruas).
// Detalhe de rua do estado INTEIRO é inviável: seriam dezenas de
// milhares de imagens e vários GB. Isso está dito na tela também.

struct SnapshotLevel: Codable, Identifiable {
    var id = UUID()
    var label: String
    var radiusMeters: Double
    var fileName: String
    var bytes: Int = 0
    var centerLatitude: Double
    var centerLongitude: Double
    var latitudeDelta: Double
    var longitudeDelta: Double
}

// Área antiga (3 imagens ao redor de uma revisita) — mantida pra
// mapas já baixados continuarem abrindo.
struct OfflineSnapshotArea: Codable, Identifiable {
    var id = UUID()
    var personId: UUID? = nil
    var name: String
    var latitude: Double
    var longitude: Double
    var levels: [SnapshotLevel] = []
    var downloadedAt = Date()

    var bytes: Int { levels.reduce(0) { sum, level in sum + level.bytes } }
}

// Um pedaço (imagem) da grade de um pacote offline.
struct OfflineTileSpec: Codable, Identifiable {
    var id: String
    var level: Int
    var levelLabel: String
    var row: Int
    var col: Int
    var centerLatitude: Double
    var centerLongitude: Double
    var latitudeDelta: Double
    var longitudeDelta: Double
    var fileName: String
    var bytes: Int = 0
    var done: Bool = false
}

// Pacote offline: Maranhão inteiro, uma cidade ou o entorno de uma
// revisita. Guarda o plano completo (todas as imagens), então dá pra
// cancelar e retomar de onde parou.
struct OfflinePack: Codable, Identifiable {
    var id = UUID()
    var key: String
    var name: String
    var subtitle: String
    var personId: UUID? = nil
    var minLatitude: Double
    var maxLatitude: Double
    var minLongitude: Double
    var maxLongitude: Double
    var tiles: [OfflineTileSpec] = []
    var createdAt = Date()
    var updatedAt = Date()

    var bytes: Int { tiles.reduce(0) { sum, tile in sum + tile.bytes } }
    var doneCount: Int { tiles.filter { tile in tile.done }.count }
    var isComplete: Bool { !tiles.isEmpty && doneCount == tiles.count }
    var levelLabels: [String] {
        var labels: [String] = []
        for tile in tiles.sorted(by: { a, b in a.level < b.level }) {
            if !labels.contains(tile.levelLabel) {
                labels.append(tile.levelLabel)
            }
        }
        return labels
    }
}

struct MACity: Identifiable {
    var id: String { name }
    var name: String
    var latitude: Double
    var longitude: Double
}

// Principais cidades do Maranhão (busca livre cobre qualquer outra).
let maCities: [MACity] = [
    MACity(name: "São Luís", latitude: -2.53, longitude: -44.30),
    MACity(name: "Imperatriz", latitude: -5.53, longitude: -47.49),
    MACity(name: "São José de Ribamar", latitude: -2.56, longitude: -44.06),
    MACity(name: "Timon", latitude: -5.09, longitude: -42.84),
    MACity(name: "Caxias", latitude: -4.86, longitude: -43.36),
    MACity(name: "Codó", latitude: -4.45, longitude: -43.89),
    MACity(name: "Paço do Lumiar", latitude: -2.53, longitude: -44.11),
    MACity(name: "Açailândia", latitude: -4.95, longitude: -47.50),
    MACity(name: "Bacabal", latitude: -4.22, longitude: -44.79),
    MACity(name: "Balsas", latitude: -7.53, longitude: -46.04),
    MACity(name: "Santa Inês", latitude: -3.67, longitude: -45.38),
    MACity(name: "Barra do Corda", latitude: -5.51, longitude: -45.24),
    MACity(name: "Pinheiro", latitude: -2.52, longitude: -45.08),
    MACity(name: "Chapadinha", latitude: -3.74, longitude: -43.36),
    MACity(name: "Itapecuru Mirim", latitude: -3.39, longitude: -44.36),
    MACity(name: "Grajaú", latitude: -5.82, longitude: -46.15),
    MACity(name: "Coroatá", latitude: -4.13, longitude: -44.12),
    MACity(name: "Pedreiras", latitude: -4.57, longitude: -44.61),
    MACity(name: "Presidente Dutra", latitude: -5.29, longitude: -44.49),
    MACity(name: "Santa Luzia", latitude: -3.96, longitude: -45.66),
    MACity(name: "Coelho Neto", latitude: -4.25, longitude: -43.02),
    MACity(name: "Buriticupu", latitude: -4.32, longitude: -46.40),
    MACity(name: "Viana", latitude: -3.22, longitude: -45.00),
    MACity(name: "Lago da Pedra", latitude: -4.56, longitude: -45.13),
    MACity(name: "Zé Doca", latitude: -3.27, longitude: -45.65),
    MACity(name: "Bom Jesus das Selvas", latitude: -4.72, longitude: -46.75),
    MACity(name: "Itinga do Maranhão", latitude: -4.45, longitude: -47.52),
    MACity(name: "Dom Pedro", latitude: -5.03, longitude: -44.44),
    MACity(name: "Colinas", latitude: -6.03, longitude: -44.25),
    MACity(name: "Carolina", latitude: -7.33, longitude: -47.47),
    MACity(name: "Estreito", latitude: -6.56, longitude: -47.45),
    MACity(name: "Porto Franco", latitude: -6.34, longitude: -47.40),
    MACity(name: "São João dos Patos", latitude: -6.50, longitude: -43.70),
    MACity(name: "Barreirinhas", latitude: -2.75, longitude: -42.82),
    MACity(name: "Tutóia", latitude: -2.76, longitude: -42.27),
    MACity(name: "Rosário", latitude: -2.94, longitude: -44.24),
    MACity(name: "Vargem Grande", latitude: -3.54, longitude: -43.92),
    MACity(name: "Arari", latitude: -3.45, longitude: -44.78),
    MACity(name: "Pindaré-Mirim", latitude: -3.61, longitude: -45.34),
    MACity(name: "São Bento", latitude: -2.70, longitude: -44.82),
    MACity(name: "Cururupu", latitude: -1.83, longitude: -44.87),
    MACity(name: "Cândido Mendes", latitude: -1.44, longitude: -45.72),
    MACity(name: "Turiaçu", latitude: -1.66, longitude: -45.37),
    MACity(name: "Santa Helena", latitude: -2.23, longitude: -45.30),
    MACity(name: "Penalva", latitude: -3.29, longitude: -45.17),
    MACity(name: "Vitória do Mearim", latitude: -3.47, longitude: -44.87),
    MACity(name: "Miranda do Norte", latitude: -3.61, longitude: -44.58),
    MACity(name: "Timbiras", latitude: -4.25, longitude: -43.94),
    MACity(name: "São Mateus do Maranhão", latitude: -3.98, longitude: -44.47),
    MACity(name: "Lima Campos", latitude: -4.52, longitude: -44.47),
    MACity(name: "Esperantinópolis", latitude: -4.87, longitude: -44.69),
    MACity(name: "Poção de Pedras", latitude: -4.75, longitude: -44.95),
    MACity(name: "Igarapé Grande", latitude: -4.66, longitude: -44.86),
    MACity(name: "Joselândia", latitude: -4.92, longitude: -44.69),
    MACity(name: "São Domingos do Maranhão", latitude: -5.57, longitude: -44.38),
    MACity(name: "Buriti Bravo", latitude: -5.82, longitude: -43.84),
    MACity(name: "Passagem Franca", latitude: -6.19, longitude: -43.78),
    MACity(name: "Pastos Bons", latitude: -6.60, longitude: -44.07),
    MACity(name: "São Raimundo das Mangabeiras",
           latitude: -7.02, longitude: -45.48),
    MACity(name: "Loreto", latitude: -7.07, longitude: -45.14),
    MACity(name: "Mirador", latitude: -6.37, longitude: -44.37),
    MACity(name: "Paraibano", latitude: -6.44, longitude: -43.90),
    MACity(name: "Arame", latitude: -4.88, longitude: -46.01),
    MACity(name: "Alto Alegre do Pindaré", latitude: -3.66, longitude: -45.84),
    MACity(name: "Centro Novo do Maranhão", latitude: -2.13, longitude: -46.13),
    MACity(name: "Governador Nunes Freire", latitude: -2.20, longitude: -45.88),
    MACity(name: "Carutapera", latitude: -1.19, longitude: -46.02),
    MACity(name: "Santa Luzia do Paruá", latitude: -2.51, longitude: -45.78),
    MACity(name: "Maracaçumé", latitude: -2.04, longitude: -45.97),
    MACity(name: "Vitorino Freire", latitude: -4.28, longitude: -45.25),
    MACity(name: "Paulo Ramos", latitude: -4.44, longitude: -45.23),
    MACity(name: "Olho d'Água das Cunhãs", latitude: -4.13, longitude: -45.13)
]

func formatBytes(_ bytes: Int) -> String {
    if bytes < 1024 * 1024 {
        return "\(max(1, bytes / 1024)) KB"
    }
    return String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0)
}

// Estimativas mostradas ANTES de baixar (imagem ~450 KB, ~1,2 s cada,
// 3 por vez).
let estimatedTileBytes = 450_000
func estimateText(tileCount: Int) -> String {
    let size = formatBytes(tileCount * estimatedTileBytes)
    let seconds = Int((Double(tileCount) * 0.5).rounded())
    let time: String
    if seconds < 60 {
        time = "menos de 1 minuto"
    } else {
        time = "cerca de \(max(1, seconds / 60))–\(seconds / 60 + 2) minutos"
    }
    return "\(tileCount) imagens, ~\(size), \(time) no Wi-Fi"
}

func slugify(_ text: String) -> String {
    let folded = text.folding(options: .diacriticInsensitive,
                              locale: Locale(identifier: "pt_BR"))
    let allowed = folded.lowercased().map { character -> Character in
        (character.isLetter || character.isNumber) ? character : "-"
    }
    return String(allowed)
        .split(separator: "-").joined(separator: "-")
}

// Grade de imagens cobrindo uma caixa lat/lon; cada imagem cobre
// tileSpanKm x tileSpanKm no chão.
func gridTiles(key: String, level: Int, label: String,
               minLat: Double, maxLat: Double,
               minLon: Double, maxLon: Double,
               tileSpanKm: Double) -> [OfflineTileSpec] {
    let midLat = (minLat + maxLat) / 2
    let latStep = tileSpanKm / 111.32
    let lonStep = tileSpanKm
        / (111.32 * max(0.2, cos(midLat * Double.pi / 180.0)))
    let rows = max(1, Int(ceil((maxLat - minLat) / latStep)))
    let cols = max(1, Int(ceil((maxLon - minLon) / lonStep)))
    var tiles: [OfflineTileSpec] = []
    for row in 0..<rows {
        for col in 0..<cols {
            // Linha 0 = norte (topo do mapa).
            let centerLat = maxLat - latStep * (Double(row) + 0.5)
            let centerLon = minLon + lonStep * (Double(col) + 0.5)
            tiles.append(OfflineTileSpec(
                id: "\(key)-L\(level)-\(row)-\(col)",
                level: level, levelLabel: label, row: row, col: col,
                centerLatitude: centerLat, centerLongitude: centerLon,
                latitudeDelta: latStep, longitudeDelta: lonStep,
                fileName: "\(key)-L\(level)-\(row)-\(col).jpg"))
        }
    }
    return tiles
}

// Pacote do estado inteiro: 2 níveis navegáveis offline.
func maranhaoPack() -> OfflinePack {
    let minLat = -10.35, maxLat = -0.95
    let minLon = -50.55, maxLon = -41.65
    var pack = OfflinePack(
        key: "maranhao-inteiro", name: "Maranhão inteiro",
        subtitle: "Estado todo: cidades e rodovias",
        minLatitude: minLat, maxLatitude: maxLat,
        minLongitude: minLon, maxLongitude: maxLon)
    pack.tiles =
        gridTiles(key: pack.key, level: 0, label: "Estado",
                  minLat: minLat, maxLat: maxLat,
                  minLon: minLon, maxLon: maxLon, tileSpanKm: 320)
        + gridTiles(key: pack.key, level: 1, label: "Regiões",
                    minLat: minLat, maxLat: maxLat,
                    minLon: minLon, maxLon: maxLon, tileSpanKm: 130)
    return pack
}

// Pacote de detalhe ao redor de um ponto (cidade ou revisita).
func areaPack(key: String, name: String, subtitle: String,
              personId: UUID? = nil,
              latitude: Double, longitude: Double,
              radiusKm: Double) -> OfflinePack {
    let latRadius = radiusKm / 111.32
    let lonRadius = radiusKm
        / (111.32 * max(0.2, cos(latitude * Double.pi / 180.0)))
    let minLat = latitude - latRadius, maxLat = latitude + latRadius
    let minLon = longitude - lonRadius, maxLon = longitude + lonRadius
    var pack = OfflinePack(
        key: key, name: name, subtitle: subtitle, personId: personId,
        minLatitude: minLat, maxLatitude: maxLat,
        minLongitude: minLon, maxLongitude: maxLon)
    let streetSpan: Double
    switch radiusKm {
    case ...2: streetSpan = 1.5
    case ...5: streetSpan = 2.5
    case ...10: streetSpan = 4
    default: streetSpan = 5
    }
    pack.tiles =
        gridTiles(key: key, level: 0, label: "Visão geral",
                  minLat: minLat, maxLat: maxLat,
                  minLon: minLon, maxLon: maxLon,
                  tileSpanKm: radiusKm * 2)
        + gridTiles(key: key, level: 1, label: "Bairro",
                    minLat: minLat, maxLat: maxLat,
                    minLon: minLon, maxLon: maxLon,
                    tileSpanKm: max(4, radiusKm * 2 / 3))
        + gridTiles(key: key, level: 2, label: "Ruas",
                    minLat: minLat, maxLat: maxLat,
                    minLon: minLon, maxLon: maxLon,
                    tileSpanKm: streetSpan)
    return pack
}

// MARK: - Loja de pacotes/áreas offline

@MainActor
final class OfflineSnapshotStore: ObservableObject {
    @Published var areas: [OfflineSnapshotArea] = []
    @Published var packs: [OfflinePack] = []
    @Published var downloading = false
    @Published var downloadingKey: String? = nil
    @Published var progressFraction: Double = 0
    @Published var progressText = ""
    private var cancelRequested = false

    private var docs: URL {
        FileManager.default.urls(for: .documentDirectory,
                                 in: .userDomainMask)[0]
    }
    private var folder: URL {
        docs.appendingPathComponent("OfflineSnapshots", isDirectory: true)
    }
    private var packFolder: URL {
        docs.appendingPathComponent("OfflinePacks", isDirectory: true)
    }
    private var metaURL: URL { folder.appendingPathComponent("areas.json") }
    private var packsURL: URL { packFolder.appendingPathComponent("packs.json") }

    init() {
        // Migração: apaga os tiles antigos do OpenStreetMap (bloqueados).
        try? FileManager.default.removeItem(
            at: docs.appendingPathComponent("OfflineTiles", isDirectory: true))
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(
            at: packFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metaURL),
           let decoded = try? JSONDecoder().decode(
               [OfflineSnapshotArea].self, from: data) {
            areas = decoded
        }
        if let data = try? Data(contentsOf: packsURL),
           let decoded = try? JSONDecoder().decode(
               [OfflinePack].self, from: data) {
            packs = decoded
        }
    }

    var totalBytes: Int {
        areas.reduce(0) { sum, area in sum + area.bytes }
            + packs.reduce(0) { sum, pack in sum + pack.bytes }
    }
    var hasMaps: Bool { !areas.isEmpty || !packs.isEmpty }
    var maranhao: OfflinePack? {
        packs.first { pack in pack.key == "maranhao-inteiro" }
    }

    func area(forPersonId id: UUID) -> OfflineSnapshotArea? {
        areas.first { area in area.personId == id }
    }
    func pack(forPersonId id: UUID) -> OfflinePack? {
        packs.first { pack in pack.personId == id }
    }
    func hasPersonMap(_ id: UUID) -> Bool {
        area(forPersonId: id) != nil || pack(forPersonId: id) != nil
    }
    func imageURL(for level: SnapshotLevel) -> URL {
        folder.appendingPathComponent(level.fileName)
    }
    func imageURL(for tile: OfflineTileSpec) -> URL {
        packFolder.appendingPathComponent(tile.fileName)
    }

    // Baixar a área de uma revisita: agora é um pacote de detalhe com
    // raio de 5 km (bem maior que as 3 imagens de antes).
    func download(person: Person) {
        guard let lat = person.latitude, let lon = person.longitude else {
            return
        }
        let pack = areaPack(
            key: "pessoa-\(person.id.uuidString.lowercased())-5",
            name: person.name, subtitle: "Detalhe · raio de 5 km",
            personId: person.id, latitude: lat, longitude: lon,
            radiusKm: 5)
        startDownload(pack)
    }

    func startDownload(_ planned: OfflinePack) {
        guard !downloading else { return }
        var pack: OfflinePack
        if let existing = packs.first(where: { item in
            item.key == planned.key
        }) {
            // Retomar: mantém as imagens já geradas.
            pack = existing
            pack.name = planned.name
            pack.subtitle = planned.subtitle
        } else {
            pack = planned
            packs.append(pack)
        }
        savePacks()
        downloading = true
        downloadingKey = pack.key
        cancelRequested = false
        progressFraction = pack.tiles.isEmpty
            ? 0 : Double(pack.doneCount) / Double(pack.tiles.count)
        progressText = "Baixando \(pack.name): \(pack.doneCount) de \(pack.tiles.count) imagens…"
        Task {
            await runDownload(key: pack.key)
        }
    }

    func cancelDownload() {
        cancelRequested = true
        progressText = "Cancelando… o que já baixou fica guardado pra retomar."
    }

    private func runDownload(key: String) async {
        let folderURL = packFolder
        while true {
            guard let packIndex = packs.firstIndex(where: { item in
                item.key == key
            }) else { break }
            let pending = packs[packIndex].tiles.filter { tile in !tile.done }
            if pending.isEmpty || cancelRequested { break }
            let chunk = Array(pending.prefix(3))
            let results: [(String, Int)] = await withTaskGroup(
                of: (String, Int).self
            ) { group in
                for tile in chunk {
                    group.addTask {
                        let bytes = await Self.makeTile(
                            tile: tile, folder: folderURL)
                        return (tile.id, bytes)
                    }
                }
                var collected: [(String, Int)] = []
                for await result in group {
                    collected.append(result)
                }
                return collected
            }
            guard let index = packs.firstIndex(where: { item in
                item.key == key
            }) else { break }
            var failed = 0
            for (tileId, bytes) in results {
                if let tileIndex = packs[index].tiles.firstIndex(
                    where: { tile in tile.id == tileId }) {
                    if bytes > 0 {
                        packs[index].tiles[tileIndex].bytes = bytes
                        packs[index].tiles[tileIndex].done = true
                    } else {
                        failed += 1
                    }
                }
            }
            packs[index].updatedAt = Date()
            let pack = packs[index]
            progressFraction = pack.tiles.isEmpty
                ? 0 : Double(pack.doneCount) / Double(pack.tiles.count)
            progressText = "Baixando \(pack.name): \(pack.doneCount) de \(pack.tiles.count) imagens (\(formatBytes(pack.bytes)))…"
            savePacks()
            if failed == chunk.count {
                // Todas falharam (sem internet?): para e deixa retomar.
                progressText = "Não consegui gerar as imagens agora. Confira a internet e toque em Retomar — o que já baixou está guardado."
                break
            }
        }
        downloading = false
        downloadingKey = nil
        if let pack = packs.first(where: { item in item.key == key }) {
            if pack.isComplete {
                progressText = "\(pack.name) baixado (\(formatBytes(pack.bytes))). Já funciona offline."
            } else if cancelRequested {
                progressText = "Download de \(pack.name) pausado em \(pack.doneCount) de \(pack.tiles.count). Toque em Retomar quando quiser."
            }
        }
        cancelRequested = false
        savePacks()
    }

    // Gera uma imagem do mapa da Apple e salva. Retorna os bytes
    // (0 = falhou). Tenta 2 vezes.
    nonisolated static func makeTile(tile: OfflineTileSpec,
                                     folder: URL) async -> Int {
        for _ in 0..<2 {
            let region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: tile.centerLatitude,
                    longitude: tile.centerLongitude),
                span: MKCoordinateSpan(
                    latitudeDelta: tile.latitudeDelta,
                    longitudeDelta: tile.longitudeDelta))
            let options = MKMapSnapshotter.Options()
            options.region = region
            options.size = CGSize(width: 800, height: 800)
            options.scale = 2
            options.mapType = .standard
            options.showsBuildings = true
            let snapshotter = MKMapSnapshotter(options: options)
            let image: UIImage? = await withCheckedContinuation {
                continuation in
                snapshotter.start { snapshot, _ in
                    continuation.resume(returning: snapshot?.image)
                }
            }
            if let image = image,
               let data = image.jpegData(compressionQuality: 0.8) {
                let dest = folder.appendingPathComponent(tile.fileName)
                if (try? data.write(to: dest, options: .atomic)) != nil {
                    return data.count
                }
            }
        }
        return 0
    }

    func deletePack(_ pack: OfflinePack) {
        for tile in pack.tiles {
            try? FileManager.default.removeItem(at: imageURL(for: tile))
        }
        packs.removeAll { item in item.id == pack.id }
        savePacks()
    }

    func deleteArea(_ area: OfflineSnapshotArea) {
        for level in area.levels {
            try? FileManager.default.removeItem(at: imageURL(for: level))
        }
        areas.removeAll { item in item.id == area.id }
        saveMeta()
    }

    func deleteAll() {
        for pack in packs {
            for tile in pack.tiles {
                try? FileManager.default.removeItem(at: imageURL(for: tile))
            }
        }
        packs = []
        savePacks()
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        areas = []
        saveMeta()
    }

    private func saveMeta() {
        if let data = try? JSONEncoder().encode(areas) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }
    private func savePacks() {
        if let data = try? JSONEncoder().encode(packs) {
            try? data.write(to: packsURL, options: .atomic)
        }
    }
}

// Cache de imagens dos pedaços do mapa (evita reler do disco a cada
// redesenho durante o pan/zoom).
final class OfflineImageCache {
    static let shared = OfflineImageCache()
    private let cache = NSCache<NSString, UIImage>()
    func image(at url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

func mercatorY(_ latitude: Double) -> Double {
    let clamped = min(85, max(-85, latitude))
    let rad = clamped * Double.pi / 180.0
    return log(tan(Double.pi / 4 + rad / 2))
}

// MARK: - Tela do mapa offline

// Uma imagem posicionada dentro da caixa do mapa (frações 0–1).
struct CanvasTile: Identifiable {
    var id: String
    var url: URL
    var rect: CGRect
}

struct OfflineMapView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var initialPersonId: UUID? = nil
    @StateObject private var snapshots = OfflineSnapshotStore()
    @StateObject private var location = LocationManager()
    @State private var selectedPackId: UUID? = nil
    @State private var selectedAreaId: UUID? = nil
    @State private var levelIndex = 0
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var selectedPerson: Person? = nil
    @State private var showManager = false
    @State private var pendingPack: OfflinePack? = nil
    // Controle do toque no pino: pinça/arrastar sempre têm prioridade.
    @State private var dragStartedAt: Date? = nil
    @State private var lastPinchAt: Date? = nil

    private var pinned: [Person] {
        store.data.people.filter { person in
            person.latitude != nil && person.longitude != nil
        }
    }
    private var pack: OfflinePack? {
        if let id = selectedPackId,
           let found = snapshots.packs.first(where: { item in
               item.id == id
           }) {
            return found
        }
        if selectedAreaId != nil { return nil }
        if let pid = initialPersonId,
           let found = snapshots.pack(forPersonId: pid) {
            return found
        }
        return snapshots.packs.first
    }
    private var area: OfflineSnapshotArea? {
        if pack != nil { return nil }
        if let id = selectedAreaId,
           let found = snapshots.areas.first(where: { item in
               item.id == id
           }) {
            return found
        }
        if let pid = initialPersonId,
           let found = snapshots.area(forPersonId: pid) {
            return found
        }
        return snapshots.areas.first
    }
    private var levelLabels: [String] {
        if let pack = pack { return pack.levelLabels }
        if let area = area { return area.levels.map { level in level.label } }
        return []
    }
    private var bounds: (minLat: Double, maxLat: Double,
                         minLon: Double, maxLon: Double)? {
        if let pack = pack {
            return (pack.minLatitude, pack.maxLatitude,
                    pack.minLongitude, pack.maxLongitude)
        }
        if let area = area, !area.levels.isEmpty {
            let level = area.levels[min(levelIndex, area.levels.count - 1)]
            return (level.centerLatitude - level.latitudeDelta / 2,
                    level.centerLatitude + level.latitudeDelta / 2,
                    level.centerLongitude - level.longitudeDelta / 2,
                    level.centerLongitude + level.longitudeDelta / 2)
        }
        return nil
    }
    private var canvasTiles: [CanvasTile] {
        guard let bounds = bounds else { return [] }
        if let pack = pack {
            let label = pack.levelLabels.isEmpty
                ? "" : pack.levelLabels[min(levelIndex,
                                             pack.levelLabels.count - 1)]
            return pack.tiles
                .filter { tile in tile.levelLabel == label && tile.done }
                .map { tile in
                    CanvasTile(
                        id: tile.id,
                        url: snapshots.imageURL(for: tile),
                        rect: fractionRect(
                            minLat: tile.centerLatitude
                                - tile.latitudeDelta / 2,
                            maxLat: tile.centerLatitude
                                + tile.latitudeDelta / 2,
                            minLon: tile.centerLongitude
                                - tile.longitudeDelta / 2,
                            maxLon: tile.centerLongitude
                                + tile.longitudeDelta / 2,
                            bounds: bounds))
                }
        }
        if let area = area, !area.levels.isEmpty {
            let level = area.levels[min(levelIndex, area.levels.count - 1)]
            return [CanvasTile(
                id: level.id.uuidString,
                url: snapshots.imageURL(for: level),
                rect: CGRect(x: 0, y: 0, width: 1, height: 1))]
        }
        return []
    }

    private func fractionRect(minLat: Double, maxLat: Double,
                              minLon: Double, maxLon: Double,
                              bounds: (minLat: Double, maxLat: Double,
                                       minLon: Double,
                                       maxLon: Double)) -> CGRect {
        let x = (minLon - bounds.minLon) / (bounds.maxLon - bounds.minLon)
        let width = (maxLon - minLon) / (bounds.maxLon - bounds.minLon)
        let top = mercatorY(bounds.maxLat)
        let bottom = mercatorY(bounds.minLat)
        let y = (top - mercatorY(maxLat)) / (top - bottom)
        let height = (mercatorY(maxLat) - mercatorY(minLat)) / (top - bottom)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func fraction(latitude: Double,
                          longitude: Double) -> CGPoint? {
        guard let bounds = bounds else { return nil }
        let x = (longitude - bounds.minLon)
            / (bounds.maxLon - bounds.minLon)
        let top = mercatorY(bounds.maxLat)
        let bottom = mercatorY(bounds.minLat)
        let y = (top - mercatorY(latitude)) / (top - bottom)
        guard x >= -0.02, x <= 1.02, y >= -0.02, y <= 1.02 else {
            return nil
        }
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if pack != nil || area != nil {
                    levelPicker
                    mapCanvas
                    infoCard
                } else {
                    emptyState
                }
                if snapshots.downloading
                    || !snapshots.progressText.isEmpty {
                    VStack(spacing: 4) {
                        if snapshots.downloading {
                            ProgressView(value: snapshots.progressFraction)
                        }
                        HStack {
                            Text(snapshots.progressText)
                                .font(.footnote)
                            Spacer()
                            if snapshots.downloading {
                                Button("Cancelar") {
                                    snapshots.cancelDownload()
                                }
                                .font(.footnote)
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("Mapa offline")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if !snapshots.packs.isEmpty {
                            Section("Abrir mapa baixado") {
                                ForEach(snapshots.packs) { item in
                                    Button {
                                        openPack(item)
                                    } label: {
                                        Label(item.name, systemImage: "map")
                                    }
                                }
                            }
                        }
                        if !snapshots.areas.isEmpty {
                            Section("Áreas antigas") {
                                ForEach(snapshots.areas) { item in
                                    Button {
                                        selectedPackId = nil
                                        selectedAreaId = item.id
                                        levelIndex = 1
                                        resetTransform()
                                    } label: {
                                        Label(item.name, systemImage: "map")
                                    }
                                }
                            }
                        }
                        Divider()
                        Button {
                            showManager = true
                        } label: {
                            Label("Baixar / gerenciar mapas",
                                  systemImage: "arrow.down.circle")
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                }
            }
            .onAppear {
                location.startUpdating()
                if let pack = pack, pack.levelLabels.count > 2 {
                    levelIndex = pack.levelLabels.count - 1
                } else if let area = area, area.levels.count > 1 {
                    levelIndex = 1
                }
            }
            .alert(item: $pendingPack) { planned in
                Alert(
                    title: Text("Baixar \(planned.name)?"),
                    message: Text("São \(estimateText(tileCount: planned.tiles.count)). Precisa de internet agora (Wi-Fi recomendado); depois funciona offline, com pinos e sua posição do GPS. Dá pra cancelar e retomar."),
                    primaryButton: .default(Text("Baixar")) {
                        snapshots.startDownload(planned)
                    },
                    secondaryButton: .cancel(Text("Cancelar")))
            }
            .sheet(item: $selectedPerson) { person in
                NavigationStack {
                    PersonDetailView(personId: person.id)
                }
            }
            .sheet(isPresented: $showManager) {
                OfflineManagerView(
                    snapshots: snapshots,
                    onOpenPack: { item in openPack(item) })
            }
        }
    }

    private func openPack(_ item: OfflinePack) {
        selectedPackId = item.id
        selectedAreaId = nil
        levelIndex = item.levelLabels.count > 2
            ? item.levelLabels.count - 1 : 0
        resetTransform()
    }

    private func resetTransform() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }

    private var levelPicker: some View {
        Picker("Nível", selection: $levelIndex) {
            ForEach(Array(levelLabels.enumerated()), id: \.offset) { pair in
                Text(pair.element).tag(pair.offset)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.top, 8)
        .onChange(of: levelIndex) { _, _ in resetTransform() }
    }

    // Tamanho do "mundo" (caixa do mapa) encaixado na tela.
    private func worldSize(geo: CGSize) -> CGSize {
        guard let bounds = bounds else { return geo }
        let midLat = (bounds.minLat + bounds.maxLat) / 2
        let aspect = ((bounds.maxLon - bounds.minLon)
                      * cos(midLat * Double.pi / 180.0))
            / max(0.0001, bounds.maxLat - bounds.minLat)
        let width = min(geo.width, geo.height * CGFloat(aspect))
        return CGSize(width: width, height: width / CGFloat(aspect))
    }

    private func screenPoint(fraction: CGPoint, geo: CGSize,
                             world: CGSize) -> CGPoint {
        CGPoint(
            x: geo.width / 2 + (fraction.x * world.width
                                 - world.width / 2) * scale + offset.width,
            y: geo.height / 2 + (fraction.y * world.height
                                  - world.height / 2) * scale
                + offset.height)
    }

    private var mapCanvas: some View {
        GeometryReader { geo in
            let world = worldSize(geo: geo.size)
            ZStack {
                Color(.systemGray5)
                // Só as imagens escalam/arrastam. NENHUM botão aqui
                // dentro: pinos são apenas visuais, com tamanho fixo
                // na tela, e a pinça tem prioridade sobre o toque.
                ForEach(canvasTiles) { tile in
                    if let image = OfflineImageCache.shared.image(
                        at: tile.url) {
                        let tileWidth = tile.rect.width * world.width * scale
                        let tileHeight = tile.rect.height * world.height
                            * scale
                        let center = screenPoint(
                            fraction: CGPoint(x: tile.rect.midX,
                                              y: tile.rect.midY),
                            geo: geo.size, world: world)
                        if center.x > -tileWidth
                            && center.x < geo.size.width + tileWidth
                            && center.y > -tileHeight
                            && center.y < geo.size.height + tileHeight {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: tileWidth + 1,
                                       height: tileHeight + 1)
                                .position(center)
                                .allowsHitTesting(false)
                        }
                    }
                }
                ForEach(pinned) { person in
                    if let point = fraction(
                        latitude: person.latitude ?? 0,
                        longitude: person.longitude ?? 0) {
                        VStack(spacing: 1) {
                            Image(systemName: person.kind == .estudo
                                  ? "book.circle.fill"
                                  : "mappin.circle.fill")
                                .font(.system(size: 30))
                                .foregroundColor(person.kind == .estudo
                                                 ? .purple : .teal)
                                .background(Circle().fill(.white))
                            Text(person.name)
                                .font(.caption2.bold())
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(.thinMaterial)
                                .cornerRadius(4)
                        }
                        .frame(width: 90, height: 52)
                        .position(screenPoint(fraction: point,
                                              geo: geo.size, world: world))
                        .offset(y: 11)
                        .allowsHitTesting(false)
                    }
                }
                if let coord = location.location?.coordinate,
                   let point = fraction(latitude: coord.latitude,
                                        longitude: coord.longitude) {
                    Circle()
                        .fill(Color.blue)
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .frame(width: 18, height: 18)
                        .position(screenPoint(fraction: point,
                                              geo: geo.size, world: world))
                        .allowsHitTesting(false)
                }
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Label("Offline pronto",
                              systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundColor(.green)
                            .padding(6)
                            .background(.thinMaterial)
                            .cornerRadius(10)
                    }
                }
                .padding()
                .allowsHitTesting(false)
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartedAt == nil {
                            dragStartedAt = Date()
                        }
                        let limitX = world.width * max(scale - 1, 0) / 2
                            + 60
                        let limitY = world.height * max(scale - 1, 0) / 2
                            + 60
                        offset = CGSize(
                            width: min(limitX, max(-limitX,
                                lastOffset.width
                                    + value.translation.width)),
                            height: min(limitY, max(-limitY,
                                lastOffset.height
                                    + value.translation.height)))
                    }
                    .onEnded { value in
                        let moved = hypot(value.translation.width,
                                          value.translation.height)
                        let duration = dragStartedAt.map {
                            Date().timeIntervalSince($0)
                        } ?? 1
                        let pinchedRecently = lastPinchAt.map {
                            Date().timeIntervalSince($0) < 0.4
                        } ?? false
                        dragStartedAt = nil
                        if moved < 10 && duration < 0.4
                            && !pinchedRecently {
                            offset = lastOffset
                            selectPin(at: value.location, geo: geo.size,
                                      world: world)
                        } else {
                            lastOffset = offset
                        }
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        lastPinchAt = Date()
                        scale = min(10, max(1, lastScale * value))
                    }
                    .onEnded { _ in
                        lastPinchAt = Date()
                        lastScale = scale
                        lastOffset = offset
                    }
            )
        }
    }

    private func selectPin(at point: CGPoint, geo: CGSize,
                           world: CGSize) {
        var best: Person? = nil
        var bestDistance: CGFloat = 28
        for person in pinned {
            guard let fractionPoint = fraction(
                latitude: person.latitude ?? 0,
                longitude: person.longitude ?? 0) else { continue }
            let pinPoint = screenPoint(fraction: fractionPoint, geo: geo,
                                       world: world)
            let distance = hypot(point.x - pinPoint.x,
                                 point.y - pinPoint.y)
            if distance < bestDistance {
                bestDistance = distance
                best = person
            }
        }
        if let best = best {
            selectedPerson = best
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(pack?.name ?? area?.name ?? "").bold()
                Spacer()
                Text(formatBytes(pack?.bytes ?? area?.bytes ?? 0))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            if let pack = pack {
                Text(pack.subtitle)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                if !pack.isComplete {
                    Text("Baixado \(pack.doneCount) de \(pack.tiles.count) imagens — abra \"Baixar / gerenciar mapas\" pra retomar.")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            }
            Text("Imagens do mapa da Apple guardadas no aparelho, com zoom, arrastar, pinos e GPS offline. Pra rota offline, baixe também a área no app Mapas da Apple (Mapas → sua foto → Mapas off-line).")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "map")
                    .font(.largeTitle)
                    .foregroundColor(.secondary)
                Text("Nenhum mapa baixado ainda.")
                    .bold()
                Text("Baixe o Maranhão inteiro pra navegar offline pelo estado todo (cidades e rodovias), e o detalhe de ruas da sua cidade ou de uma revisita.")
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                Button {
                    pendingPack = maranhaoPack()
                } label: {
                    Label("Baixar Maranhão inteiro",
                          systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                Text(estimateText(tileCount: maranhaoPack().tiles.count))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Button {
                    showManager = true
                } label: {
                    Label("Baixar detalhe de uma cidade",
                          systemImage: "building.2")
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Tela "Mapas offline" (baixar / gerenciar)

struct OfflineManagerView: View {
    @ObservedObject var snapshots: OfflineSnapshotStore
    var onOpenPack: (OfflinePack) -> Void
    @State private var pendingPack: OfflinePack? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var radiusKm: Double = 10
    @State private var searchText = ""
    @State private var searching = false
    @State private var searchResults: [MACity] = []
    @State private var searchMessage = ""

    private var statePlan: OfflinePack { maranhaoPack() }

    var body: some View {
        NavigationStack {
            List {
                stateSection
                honestySection
                citySection
                downloadedSection
                Section {
                    Text("Dica: como complemento, baixe também a área da sua cidade no app Mapas da Apple (Mapas → sua foto → Mapas off-line → Baixar novo mapa). Assim a rota no Mapas também funciona sem internet.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Mapas offline")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
            .alert(item: $pendingPack) { planned in
                Alert(
                    title: Text("Baixar \(planned.name)?"),
                    message: Text("São \(estimateText(tileCount: planned.tiles.count)). Precisa de internet agora (Wi-Fi recomendado); depois funciona offline, com pinos e sua posição do GPS. Dá pra cancelar e retomar."),
                    primaryButton: .default(Text("Baixar")) {
                        snapshots.startDownload(planned)
                    },
                    secondaryButton: .cancel(Text("Cancelar")))
            }
        }
    }

    private var stateSection: some View {
        Section("Maranhão inteiro") {
            Text("O estado todo offline em 2 níveis: visão do estado e regiões com cidades e rodovias legíveis, com zoom, arrastar, pinos das revisitas e sua posição do GPS.")
                .font(.footnote)
                .foregroundColor(.secondary)
            if let pack = snapshots.maranhao {
                HStack {
                    VStack(alignment: .leading) {
                        Text(pack.isComplete
                             ? "Baixado · \(formatBytes(pack.bytes))"
                             : "Parcial: \(pack.doneCount) de \(pack.tiles.count) imagens · \(formatBytes(pack.bytes))")
                        Text("Atualizado em \(shortDayFormatter.string(from: pack.updatedAt))")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if snapshots.downloadingKey == pack.key {
                        Button("Cancelar", role: .destructive) {
                            snapshots.cancelDownload()
                        }
                    } else if !pack.isComplete {
                        Button("Retomar") {
                            snapshots.startDownload(pack)
                        }
                    }
                }
                if snapshots.downloadingKey == pack.key {
                    ProgressView(value: snapshots.progressFraction)
                    Text(snapshots.progressText)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Button {
                    onOpenPack(pack)
                    dismiss()
                } label: {
                    Label("Abrir mapa do Maranhão", systemImage: "map.fill")
                }
                Button("Apagar Maranhão inteiro", role: .destructive) {
                    snapshots.deletePack(pack)
                }
            } else {
                Button {
                    pendingPack = statePlan
                } label: {
                    Label("Baixar Maranhão inteiro",
                          systemImage: "arrow.down.circle.fill")
                }
                .disabled(snapshots.downloading)
                Text("Estimativa: \(estimateText(tileCount: statePlan.tiles.count)). Dá pra cancelar e retomar de onde parou.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var honestySection: some View {
        Section {
            Text("Sendo direto: detalhe de rua do estado inteiro não cabe — seriam dezenas de milhares de imagens e vários GB, e nenhum serviço gratuito permite baixar isso. O que dá (e é o que este app faz): o Maranhão inteiro navegável offline + detalhe de ruas por cidade/área, no raio que você escolher abaixo.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private var citySection: some View {
        Section("Detalhe de ruas por cidade") {
            Picker("Raio ao redor da cidade", selection: $radiusKm) {
                Text("2 km").tag(2.0)
                Text("5 km").tag(5.0)
                Text("10 km").tag(10.0)
                Text("25 km").tag(25.0)
            }
            .pickerStyle(.segmented)
            Text("Raio de \(Int(radiusKm)) km: \(estimateText(tileCount: sampleTileCount)). Níveis: visão geral, bairro e ruas.")
                .font(.footnote)
                .foregroundColor(.secondary)
            HStack {
                TextField("Buscar qualquer cidade ou lugar", text: $searchText)
                    .textInputAutocapitalization(.words)
                    .onSubmit { search() }
                Button {
                    search()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .disabled(searchText.trimmingCharacters(
                    in: .whitespaces).isEmpty || searching)
            }
            if searching {
                HStack {
                    ProgressView()
                    Text("Buscando…").font(.footnote)
                }
            }
            if !searchMessage.isEmpty {
                Text(searchMessage)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            ForEach(searchResults) { city in
                cityRow(city)
            }
            ForEach(maCities) { city in
                cityRow(city)
            }
        }
    }

    private var sampleTileCount: Int {
        areaPack(key: "amostra", name: "Amostra", subtitle: "",
                 latitude: -5, longitude: -45,
                 radiusKm: radiusKm).tiles.count
    }

    private func cityRow(_ city: MACity) -> some View {
        let key = "cidade-\(slugify(city.name))-\(Int(radiusKm))"
        let existing = snapshots.packs.first { pack in pack.key == key }
        return HStack {
            VStack(alignment: .leading) {
                Text(city.name)
                if let existing = existing {
                    Text(existing.isComplete
                         ? "Baixado · \(formatBytes(existing.bytes))"
                         : "Parcial \(existing.doneCount)/\(existing.tiles.count)")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            if let existing = existing {
                if snapshots.downloadingKey == existing.key {
                    Button("Cancelar", role: .destructive) {
                        snapshots.cancelDownload()
                    }
                    .font(.footnote)
                } else if !existing.isComplete {
                    Button("Retomar") {
                        snapshots.startDownload(existing)
                    }
                    .font(.footnote)
                }
                Button {
                    onOpenPack(existing)
                    dismiss()
                } label: {
                    Image(systemName: "map")
                }
            } else {
                Button {
                    let pack = areaPack(
                        key: key, name: city.name,
                        subtitle: "Detalhe · raio de \(Int(radiusKm)) km",
                        latitude: city.latitude,
                        longitude: city.longitude, radiusKm: radiusKm)
                    pendingPack = pack
                } label: {
                    Label("Baixar", systemImage: "arrow.down.circle")
                }
                .font(.footnote)
                .disabled(snapshots.downloading)
            }
        }
    }

    private var downloadedSection: some View {
        Section("Mapas baixados (\(formatBytes(snapshots.totalBytes)))") {
            if snapshots.packs.isEmpty && snapshots.areas.isEmpty {
                Text("Nenhum mapa baixado ainda.")
                    .foregroundColor(.secondary)
            }
            ForEach(snapshots.packs) { pack in
                HStack {
                    VStack(alignment: .leading) {
                        Text(pack.name)
                        Text("\(pack.subtitle) · \(pack.doneCount)/\(pack.tiles.count) imagens · \(formatBytes(pack.bytes))")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        onOpenPack(pack)
                        dismiss()
                    } label: {
                        Image(systemName: "map")
                    }
                    Button(role: .destructive) {
                        snapshots.deletePack(pack)
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
            ForEach(snapshots.areas) { area in
                HStack {
                    VStack(alignment: .leading) {
                        Text(area.name)
                        Text("Área antiga · \(formatBytes(area.bytes))")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        snapshots.deleteArea(area)
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
            if snapshots.hasMaps {
                Button("Apagar todos os mapas offline",
                       role: .destructive) {
                    snapshots.deleteAll()
                }
            }
        }
    }

    private func search() {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        searching = true
        searchMessage = ""
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "\(query), Maranhão, Brasil"
        request.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: -5.65,
                                           longitude: -46.1),
            span: MKCoordinateSpan(latitudeDelta: 9.4,
                                   longitudeDelta: 8.9))
        MKLocalSearch(request: request).start { response, _ in
            DispatchQueue.main.async {
                searching = false
                let items = response?.mapItems ?? []
                searchResults = items.prefix(5).map { item in
                    MACity(
                        name: item.name ?? query,
                        latitude: item.placemark.coordinate.latitude,
                        longitude: item.placemark.coordinate.longitude)
                }
                if searchResults.isEmpty {
                    searchMessage = "Não achei esse lugar. Confira o nome e a internet."
                }
            }
        }
    }
}
