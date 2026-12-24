import SwiftUI
import MapKit
import CoreLocation

// MARK: - Mapa offline (tiles OpenStreetMap)
//
// O MapKit não permite baixar mapas pra uso offline dentro de apps de
// terceiros. Alternativa: baixar uma área pequena de tiles do
// OpenStreetMap ao redor de cada revisita/estudo (zooms 14–17, poucos
// quilômetros), guardar no aparelho e desenhar esses tiles com os
// pinos. Downloads são pequenos, um de cada vez, com User-Agent
// identificado e atribuição "© OpenStreetMap" visível no mapa.

struct OfflineArea: Codable, Identifiable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var tileKeys: [String] = []   // "z/x/y"
    var bytes: Int = 0
    var downloadedAt = Date()
}

enum TileMath {
    static func tileX(longitude: Double, zoom: Int) -> Int {
        let n = pow(2.0, Double(zoom))
        return Int(floor((longitude + 180.0) / 360.0 * n))
    }
    static func tileY(latitude: Double, zoom: Int) -> Int {
        let n = pow(2.0, Double(zoom))
        let latRad = latitude * Double.pi / 180.0
        return Int(floor((1.0 - log(tan(latRad) + 1.0 / cos(latRad))
                          / Double.pi) / 2.0 * n))
    }
    // Posição em "pixels do mundo" (tile = 256px) num zoom.
    static func worldPoint(latitude: Double, longitude: Double,
                           zoom: Int) -> CGPoint {
        let n = pow(2.0, Double(zoom)) * 256.0
        let x = (longitude + 180.0) / 360.0 * n
        let latRad = latitude * Double.pi / 180.0
        let y = (1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / Double.pi)
            / 2.0 * n
        return CGPoint(x: x, y: y)
    }
    static func coordinate(worldPoint point: CGPoint, zoom: Int)
        -> CLLocationCoordinate2D {
        let n = pow(2.0, Double(zoom)) * 256.0
        let lon = point.x / n * 360.0 - 180.0
        let latRad = atan(sinh(Double.pi * (1.0 - 2.0 * point.y / n)))
        return CLLocationCoordinate2D(latitude: latRad * 180.0 / Double.pi,
                                      longitude: lon)
    }

    // Tiles ao redor de um centro, raio em metros, zooms 14–17.
    static func tilesAround(latitude: Double, longitude: Double,
                            radiusMeters: Double = 1800) -> [String] {
        var keys: [String] = []
        let latDelta = radiusMeters / 111_320.0
        let lonDelta = radiusMeters
            / (111_320.0 * max(0.2, cos(latitude * Double.pi / 180.0)))
        for zoom in 14...17 {
            let x1 = tileX(longitude: longitude - lonDelta, zoom: zoom)
            let x2 = tileX(longitude: longitude + lonDelta, zoom: zoom)
            let y1 = tileY(latitude: latitude + latDelta, zoom: zoom)
            let y2 = tileY(latitude: latitude - latDelta, zoom: zoom)
            for x in x1...x2 {
                for y in y1...y2 {
                    keys.append("\(zoom)/\(x)/\(y)")
                }
            }
        }
        return keys
    }
}

final class OfflineTileStore: ObservableObject {
    @Published var areas: [OfflineArea] = []
    @Published var downloading = false
    @Published var progressText = ""

    private var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
        return docs.appendingPathComponent("OfflineTiles", isDirectory: true)
    }
    private var metaURL: URL { folder.appendingPathComponent("areas.json") }

    init() {
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metaURL),
           let decoded = try? JSONDecoder().decode([OfflineArea].self,
                                                   from: data) {
            areas = decoded
        }
    }

    var totalBytes: Int { areas.reduce(0) { sum, area in sum + area.bytes } }
    var hasTiles: Bool { !areas.isEmpty }

    func tileURL(key: String) -> URL {
        folder.appendingPathComponent(key + ".png")
    }
    func hasTile(key: String) -> Bool {
        FileManager.default.fileExists(atPath: tileURL(key: key).path)
    }
    func area(forPersonName name: String) -> OfflineArea? {
        areas.first { area in area.name == name }
    }

    // Estimativa antes de baixar (~18 KB por tile em média).
    func estimate(latitude: Double, longitude: Double)
        -> (tiles: Int, megabytes: Double) {
        let keys = TileMath.tilesAround(latitude: latitude,
                                        longitude: longitude)
        let missing = keys.filter { key in !hasTile(key: key) }
        return (missing.count, Double(missing.count) * 18.0 / 1024.0)
    }

    func download(name: String, latitude: Double, longitude: Double) {
        guard !downloading else { return }
        let keys = TileMath.tilesAround(latitude: latitude,
                                        longitude: longitude)
        let missing = Array(keys.filter { key in !hasTile(key: key) }
            .prefix(600))
        downloading = true
        progressText = "Baixando mapa de \(name)… 0/\(missing.count)"

        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = [
            "User-Agent": "ServicoCampo-iOS/1.0 (uso pessoal, mapa offline de revisitas)"
        ]
        config.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: config)

        Task {
            var done = 0
            var bytes = 0
            for key in missing {
                let parts = key.split(separator: "/")
                if parts.count == 3,
                   let url = URL(string:
                    "https://tile.openstreetmap.org/\(parts[0])/\(parts[1])/\(parts[2]).png"),
                   let (data, response) = try? await session.data(from: url),
                   (response as? HTTPURLResponse)?.statusCode == 200,
                   UIImage(data: data) != nil {
                    let dest = tileURL(key: key)
                    try? FileManager.default.createDirectory(
                        at: dest.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try? data.write(to: dest, options: .atomic)
                    bytes += data.count
                }
                done += 1
                let current = done
                await MainActor.run {
                    self.progressText =
                        "Baixando mapa de \(name)… \(current)/\(missing.count)"
                }
            }
            await MainActor.run {
                var area = OfflineArea(name: name, latitude: latitude,
                                       longitude: longitude)
                area.tileKeys = keys
                area.bytes = bytes
                self.areas.removeAll { existing in existing.name == name }
                self.areas.append(area)
                self.saveMeta()
                self.downloading = false
                self.progressText = "Mapa de \(name) baixado. Já dá pra usar offline."
            }
        }
    }

    func deleteArea(_ area: OfflineArea) {
        let otherKeys = Set(areas.filter { other in other.id != area.id }
            .flatMap { other in other.tileKeys })
        for key in area.tileKeys where !otherKeys.contains(key) {
            try? FileManager.default.removeItem(at: tileURL(key: key))
        }
        areas.removeAll { existing in existing.id == area.id }
        saveMeta()
    }

    func deleteAll() {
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
}

func formatBytes(_ bytes: Int) -> String {
    if bytes < 1024 * 1024 {
        return "\(max(1, bytes / 1024)) KB"
    }
    return String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0)
}

// MARK: - Tela do mapa offline

struct OfflineMapView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var tiles = OfflineTileStore()
    @StateObject private var location = LocationManager()
    @State private var center: CLLocationCoordinate2D? = nil
    @State private var zoom: Double = 16
    @State private var dragOffset: CGSize = .zero
    @State private var selected: Person? = nil
    @State private var confirmDownload: Person? = nil
    @State private var showManage = false

    private var pinned: [Person] {
        store.data.people.filter { person in
            person.latitude != nil && person.longitude != nil
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                mapCanvas
                VStack(spacing: 8) {
                    if tiles.downloading || !tiles.progressText.isEmpty {
                        Text(tiles.progressText)
                            .font(.footnote)
                            .padding(8)
                            .background(.thinMaterial)
                            .cornerRadius(10)
                    }
                    HStack {
                        Text("© OpenStreetMap")
                            .font(.caption2)
                            .padding(4)
                            .background(.thinMaterial)
                            .cornerRadius(6)
                        Spacer()
                        if tiles.hasTiles {
                            Label("Offline pronto", systemImage: "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundColor(.green)
                                .padding(6)
                                .background(.thinMaterial)
                                .cornerRadius(10)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Mapa offline")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(pinned) { person in
                            Button {
                                confirmDownload = person
                            } label: {
                                Label("Baixar área de \(person.name)",
                                      systemImage: "arrow.down.circle")
                            }
                        }
                        Divider()
                        Button {
                            showManage = true
                        } label: {
                            Label("Gerenciar mapas baixados",
                                  systemImage: "folder")
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                }
            }
            .onAppear {
                location.startUpdating()
                if center == nil {
                    if let first = pinned.first,
                       let lat = first.latitude, let lon = first.longitude {
                        center = CLLocationCoordinate2D(latitude: lat,
                                                        longitude: lon)
                    } else if let coord = location.location?.coordinate {
                        center = coord
                    }
                }
            }
            .alert(item: $confirmDownload) { person in
                let est = tiles.estimate(latitude: person.latitude ?? 0,
                                         longitude: person.longitude ?? 0)
                return Alert(
                    title: Text("Baixar mapa offline"),
                    message: Text("Área ao redor de \(person.name): cerca de \(est.tiles) pedaços de mapa, uns \(String(format: "%.1f", est.megabytes)) MB. Depois funciona sem internet, com os pinos e sua posição do GPS."),
                    primaryButton: .default(Text("Baixar")) {
                        tiles.download(name: person.name,
                                       latitude: person.latitude ?? 0,
                                       longitude: person.longitude ?? 0)
                    },
                    secondaryButton: .cancel(Text("Cancelar")))
            }
            .sheet(item: $selected) { person in
                NavigationStack {
                    PersonDetailView(personId: person.id)
                }
            }
            .sheet(isPresented: $showManage) {
                manageSheet
            }
        }
    }

    private var mapCanvas: some View {
        GeometryReader { geo in
            let size = geo.size
            let z = Int(zoom.rounded())
            let scale = pow(2.0, zoom - Double(z))
            ZStack {
                Color(.systemGray5)
                if let center = center {
                    let centerPoint = TileMath.worldPoint(
                        latitude: center.latitude,
                        longitude: center.longitude, zoom: z)
                    let originX = centerPoint.x - Double(size.width) / 2 / scale
                        - Double(dragOffset.width) / scale
                    let originY = centerPoint.y - Double(size.height) / 2 / scale
                        - Double(dragOffset.height) / scale
                    let tileMinX = Int(floor(originX / 256))
                    let tileMaxX = Int(floor((originX
                        + Double(size.width) / scale) / 256))
                    let tileMinY = Int(floor(originY / 256))
                    let tileMaxY = Int(floor((originY
                        + Double(size.height) / scale) / 256))
                    ForEach(tileMinX...tileMaxX, id: \.self) { tx in
                        ForEach(tileMinY...tileMaxY, id: \.self) { ty in
                            tileImage(zoom: z, x: tx, y: ty)
                                .frame(width: 256 * scale, height: 256 * scale)
                                .position(
                                    x: (Double(tx) * 256 - originX) * scale
                                        + 128 * scale,
                                    y: (Double(ty) * 256 - originY) * scale
                                        + 128 * scale)
                        }
                    }
                    // Pinos
                    ForEach(pinned) { person in
                        let p = TileMath.worldPoint(
                            latitude: person.latitude ?? 0,
                            longitude: person.longitude ?? 0, zoom: z)
                        let sx = (p.x - originX) * scale
                        let sy = (p.y - originY) * scale
                        if sx > -40, sx < size.width + 40,
                           sy > -40, sy < size.height + 40 {
                            Button {
                                selected = person
                            } label: {
                                VStack(spacing: 0) {
                                    Image(systemName: person.kind == .estudo
                                          ? "book.circle.fill"
                                          : "mappin.circle.fill")
                                        .font(.title)
                                        .foregroundColor(person.kind == .estudo
                                                         ? .purple : .teal)
                                        .background(Circle().fill(.white))
                                    Text(person.name)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 4)
                                        .background(.thinMaterial)
                                        .cornerRadius(4)
                                }
                            }
                            .position(x: sx, y: sy)
                        }
                    }
                    // Sua posição (GPS funciona offline)
                    if let coord = location.location?.coordinate {
                        let p = TileMath.worldPoint(latitude: coord.latitude,
                                                    longitude: coord.longitude,
                                                    zoom: z)
                        Circle()
                            .fill(Color.blue)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                            .frame(width: 18, height: 18)
                            .position(x: (p.x - originX) * scale,
                                      y: (p.y - originY) * scale)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "map")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("Cadastre uma revisita com pino no mapa e baixe a área dela no botão de download, pra usar sem internet.")
                            .multilineTextAlignment(.center)
                            .foregroundColor(.secondary)
                            .padding(.horizontal)
                    }
                }
            }
            .clipped()
            .gesture(
                DragGesture()
                    .onChanged { value in dragOffset = value.translation }
                    .onEnded { value in
                        if let center = center {
                            let z = Int(zoom.rounded())
                            let scale = pow(2.0, zoom - Double(z))
                            var p = TileMath.worldPoint(
                                latitude: center.latitude,
                                longitude: center.longitude, zoom: z)
                            p.x -= Double(value.translation.width) / scale
                            p.y -= Double(value.translation.height) / scale
                            self.center = TileMath.coordinate(
                                worldPoint: p, zoom: z)
                        }
                        dragOffset = .zero
                    }
            )
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        zoom = min(17.4, max(13.6, 16 + log2(Double(value))))
                    }
            )
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 8) {
                    Button {
                        zoom = min(17.4, zoom + 0.5)
                    } label: {
                        Image(systemName: "plus")
                            .padding(10)
                            .background(.thinMaterial)
                            .cornerRadius(10)
                    }
                    Button {
                        zoom = max(13.6, zoom - 0.5)
                    } label: {
                        Image(systemName: "minus")
                            .padding(10)
                            .background(.thinMaterial)
                            .cornerRadius(10)
                    }
                    Button {
                        location.startUpdating()
                        if let coord = location.location?.coordinate {
                            center = coord
                        }
                    } label: {
                        Image(systemName: "location.fill")
                            .padding(10)
                            .background(.thinMaterial)
                            .cornerRadius(10)
                    }
                }
                .padding()
            }
        }
    }

    private func tileImage(zoom: Int, x: Int, y: Int) -> some View {
        let key = "\(zoom)/\(x)/\(y)"
        return Group {
            if let image = UIImage(contentsOfFile: tiles.tileURL(key: key).path) {
                Image(uiImage: image)
                    .resizable()
            } else {
                Color(.systemGray4)
                    .overlay(
                        Image(systemName: "wifi.slash")
                            .foregroundColor(.secondary))
            }
        }
    }

    private var manageSheet: some View {
        NavigationStack {
            List {
                Section("Mapas baixados (\(formatBytes(tiles.totalBytes)))") {
                    if tiles.areas.isEmpty {
                        Text("Nenhuma área baixada ainda.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(tiles.areas) { area in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(area.name)
                                Text("\(area.tileKeys.count) pedaços · \(formatBytes(area.bytes)) · \(shortDayFormatter.string(from: area.downloadedAt))")
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                tiles.deleteArea(area)
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }
                if !tiles.areas.isEmpty {
                    Section {
                        Button("Apagar todos os mapas offline",
                               role: .destructive) {
                            tiles.deleteAll()
                        }
                    }
                }
                Section {
                    Text("Dica: como complemento, baixe também a área da sua cidade no app Mapas da Apple (Mapas → sua foto → Mapas off-line → Baixar novo mapa). Assim a rota no Mapas também funciona sem internet.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Mapas offline")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { showManage = false }
                }
            }
        }
    }
}
