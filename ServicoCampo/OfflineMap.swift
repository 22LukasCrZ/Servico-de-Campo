import SwiftUI
import MapKit
import CoreLocation

// MARK: - Mapa offline (snapshots do MapKit)
//
// A versão anterior baixava tiles do OpenStreetMap em massa, o que a
// política de uso deles proíbe (retornou 403 "Access blocked").
// Agora: ao "baixar mapa offline" de uma revisita/estudo, o app gera
// imagens do mapa da Apple com MKMapSnapshotter em 3 níveis (perto,
// bairro, região) e guarda no aparelho. Offline, mostra a imagem com
// zoom/arrastar, pinos tocáveis e a posição do GPS sobreposta.
// É imagem fixa por nível — não é um mapa navegável infinito.

struct SnapshotLevel: Codable, Identifiable {
    var id = UUID()
    var label: String            // "Perto", "Bairro", "Região"
    var radiusMeters: Double
    var fileName: String
    var bytes: Int = 0
    var centerLatitude: Double
    var centerLongitude: Double
    var latitudeDelta: Double
    var longitudeDelta: Double
}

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

final class OfflineSnapshotStore: ObservableObject {
    @Published var areas: [OfflineSnapshotArea] = []
    @Published var downloading = false
    @Published var progressText = ""

    private var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
        return docs.appendingPathComponent("OfflineSnapshots",
                                           isDirectory: true)
    }
    private var metaURL: URL { folder.appendingPathComponent("areas.json") }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
        // Migração: apaga os tiles antigos do OpenStreetMap (bloqueados).
        try? FileManager.default.removeItem(
            at: docs.appendingPathComponent("OfflineTiles", isDirectory: true))
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metaURL),
           let decoded = try? JSONDecoder().decode(
               [OfflineSnapshotArea].self, from: data) {
            areas = decoded
        }
    }

    var totalBytes: Int { areas.reduce(0) { sum, area in sum + area.bytes } }
    var hasAreas: Bool { !areas.isEmpty }

    func area(forPersonId id: UUID) -> OfflineSnapshotArea? {
        areas.first { area in area.personId == id }
    }
    func imageURL(for level: SnapshotLevel) -> URL {
        folder.appendingPathComponent(level.fileName)
    }

    func download(person: Person) {
        guard !downloading,
              let lat = person.latitude, let lon = person.longitude else {
            return
        }
        downloading = true
        progressText = "Gerando mapa offline de \(person.name)…"
        let specs: [(label: String, radius: Double)] = [
            ("Perto", 500), ("Bairro", 1500), ("Região", 4000)
        ]
        Task {
            var levels: [SnapshotLevel] = []
            for spec in specs {
                await MainActor.run {
                    self.progressText =
                        "Gerando mapa de \(person.name): nível \(spec.label)…"
                }
                if let level = await makeSnapshot(
                    person: person, latitude: lat, longitude: lon,
                    label: spec.label, radius: spec.radius) {
                    levels.append(level)
                }
            }
            await MainActor.run {
                self.downloading = false
                if levels.isEmpty {
                    self.progressText =
                        "Não consegui gerar o mapa agora. Confira a internet e tente de novo."
                    return
                }
                var area = OfflineSnapshotArea(
                    personId: person.id, name: person.name,
                    latitude: lat, longitude: lon)
                area.levels = levels
                self.deleteFiles(of: self.area(forPersonId: person.id))
                self.areas.removeAll { existing in
                    existing.personId == person.id
                }
                self.areas.append(area)
                self.saveMeta()
                self.progressText =
                    "Mapa de \(person.name) baixado. Já dá pra usar offline."
            }
        }
    }

    private func makeSnapshot(person: Person, latitude: Double,
                              longitude: Double, label: String,
                              radius: Double) async -> SnapshotLevel? {
        let diameter = radius * 2
        let latDelta = diameter / 111_320.0
        let lonDelta = diameter
            / (111_320.0 * max(0.2, cos(latitude * Double.pi / 180.0)))
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude,
                                           longitude: longitude),
            span: MKCoordinateSpan(latitudeDelta: latDelta,
                                   longitudeDelta: lonDelta))
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = CGSize(width: 1000, height: 1000)
        options.scale = 2
        options.mapType = .standard
        options.showsBuildings = true
        let snapshotter = MKMapSnapshotter(options: options)
        let image: UIImage? = await withCheckedContinuation { continuation in
            snapshotter.start { snapshot, _ in
                continuation.resume(returning: snapshot?.image)
            }
        }
        guard let image = image,
              let data = image.jpegData(compressionQuality: 0.85) else {
            return nil
        }
        let fileName = "\(person.id.uuidString)-\(label).jpg"
        let dest = folder.appendingPathComponent(fileName)
        do {
            try data.write(to: dest, options: .atomic)
        } catch {
            return nil
        }
        return SnapshotLevel(label: label, radiusMeters: radius,
                             fileName: fileName, bytes: data.count,
                             centerLatitude: latitude,
                             centerLongitude: longitude,
                             latitudeDelta: latDelta,
                             longitudeDelta: lonDelta)
    }

    private func deleteFiles(of area: OfflineSnapshotArea?) {
        guard let area = area else { return }
        for level in area.levels {
            try? FileManager.default.removeItem(at: imageURL(for: level))
        }
    }

    func deleteArea(_ area: OfflineSnapshotArea) {
        deleteFiles(of: area)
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

// Posição de uma coordenada dentro da imagem do snapshot (fração 0–1).
// Longitude é linear na região; latitude usa a projeção de Mercator,
// igual à do mapa.
func snapshotFraction(latitude: Double, longitude: Double,
                      level: SnapshotLevel) -> CGPoint? {
    let left = level.centerLongitude - level.longitudeDelta / 2
    let x = (longitude - left) / level.longitudeDelta
    func mercY(_ lat: Double) -> Double {
        let rad = lat * Double.pi / 180.0
        return log(tan(Double.pi / 4 + rad / 2))
    }
    let top = mercY(level.centerLatitude + level.latitudeDelta / 2)
    let bottom = mercY(level.centerLatitude - level.latitudeDelta / 2)
    let y = (top - mercY(latitude)) / (top - bottom)
    guard x >= -0.05, x <= 1.05, y >= -0.05, y <= 1.05 else { return nil }
    return CGPoint(x: x, y: y)
}

// MARK: - Tela do mapa offline

struct OfflineMapView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var initialPersonId: UUID? = nil
    @StateObject private var snapshots = OfflineSnapshotStore()
    @StateObject private var location = LocationManager()
    @State private var selectedAreaId: UUID? = nil
    @State private var levelIndex = 1
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var selectedPerson: Person? = nil
    @State private var confirmDownload: Person? = nil
    @State private var showManage = false
    // Controle do toque no pino: pinça/arrastar sempre têm prioridade.
    @State private var dragStartedAt: Date? = nil
    @State private var lastPinchAt: Date? = nil

    private var pinned: [Person] {
        store.data.people.filter { person in
            person.latitude != nil && person.longitude != nil
        }
    }
    private var area: OfflineSnapshotArea? {
        if let id = selectedAreaId,
           let found = snapshots.areas.first(where: { a in a.id == id }) {
            return found
        }
        if let pid = initialPersonId,
           let found = snapshots.area(forPersonId: pid) {
            return found
        }
        return snapshots.areas.first
    }
    private var level: SnapshotLevel? {
        guard let area = area, !area.levels.isEmpty else { return nil }
        return area.levels[min(levelIndex, area.levels.count - 1)]
    }
    private var areaPerson: Person? {
        guard let pid = area?.personId else { return nil }
        return store.data.people.first { person in person.id == pid }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let area = area, let level = level {
                    levelPicker(area: area)
                    mapImage(level: level)
                    infoCard(area: area)
                } else {
                    emptyState
                }
                if snapshots.downloading || !snapshots.progressText.isEmpty {
                    Text(snapshots.progressText)
                        .font(.footnote)
                        .padding(8)
                }
            }
            .navigationTitle("Mapa offline")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if snapshots.areas.count > 1 {
                            Section("Área baixada") {
                                ForEach(snapshots.areas) { item in
                                    Button {
                                        selectedAreaId = item.id
                                        resetTransform()
                                    } label: {
                                        Label(item.name, systemImage: "map")
                                    }
                                }
                            }
                        }
                        Section("Baixar mapa offline") {
                            ForEach(pinned) { person in
                                Button {
                                    confirmDownload = person
                                } label: {
                                    Label("Área de \(person.name)",
                                          systemImage: "arrow.down.circle")
                                }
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
            .onAppear { location.startUpdating() }
            .alert(item: $confirmDownload) { person in
                Alert(
                    title: Text("Baixar mapa offline"),
                    message: Text("Gera 3 imagens do mapa da Apple ao redor de \(person.name) (perto, bairro e região), poucos MB no total. Depois funciona sem internet, com pinos e sua posição do GPS. Precisa de internet agora pra gerar."),
                    primaryButton: .default(Text("Baixar")) {
                        snapshots.download(person: person)
                    },
                    secondaryButton: .cancel(Text("Cancelar")))
            }
            .sheet(item: $selectedPerson) { person in
                NavigationStack {
                    PersonDetailView(personId: person.id)
                }
            }
            .sheet(isPresented: $showManage) {
                manageSheet
            }
        }
    }

    private func resetTransform() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }

    private func levelPicker(area: OfflineSnapshotArea) -> some View {
        Picker("Nível", selection: $levelIndex) {
            ForEach(Array(area.levels.enumerated()), id: \.offset) { pair in
                Text(pair.element.label).tag(pair.offset)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.top, 8)
        .onChange(of: levelIndex) { _, _ in resetTransform() }
    }

    // Posição na TELA de um ponto da imagem (fração 0-1), levando em
    // conta o zoom e o arrastar atuais. Os pinos são desenhados fora
    // do contêiner escalado, então têm tamanho fixo de verdade.
    private func screenPoint(fraction: CGPoint, geo: CGSize,
                             side: CGFloat) -> CGPoint {
        CGPoint(
            x: geo.width / 2 + (fraction.x * side - side / 2) * scale
                + offset.width,
            y: geo.height / 2 + (fraction.y * side - side / 2) * scale
                + offset.height)
    }

    private func mapImage(level: SnapshotLevel) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Color(.systemGray5)
                if let image = UIImage(
                    contentsOfFile: snapshots.imageURL(for: level).path) {
                    // Só a imagem escala/arrasta. NENHUM botão aqui dentro:
                    // antes o botão do pino usava .position, que estica a
                    // view pra área inteira do mapa — qualquer toque, até
                    // a pinça pra aproximar, caía no pino e selecionava
                    // sem o Lucas querer.
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: side, height: side)
                        .scaleEffect(scale)
                        .offset(offset)
                    // Pinos apenas VISUAIS (sem área de toque), tamanho
                    // fixo na tela, rótulo incluído.
                    ForEach(pinned) { person in
                        if let fraction = snapshotFraction(
                            latitude: person.latitude ?? 0,
                            longitude: person.longitude ?? 0,
                            level: level) {
                            VStack(spacing: 1) {
                                Image(systemName: person.kind == .estudo
                                      ? "book.circle.fill"
                                      : "mappin.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundColor(
                                        person.kind == .estudo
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
                            .position(screenPoint(fraction: fraction,
                                                  geo: geo.size,
                                                  side: side))
                            // Ícone centrado no ponto exato; o nome
                            // fica logo abaixo dele.
                            .offset(y: 11)
                            .allowsHitTesting(false)
                        }
                    }
                    // Sua posição (GPS funciona offline), também só visual.
                    if let coord = location.location?.coordinate,
                       let fraction = snapshotFraction(
                           latitude: coord.latitude,
                           longitude: coord.longitude, level: level) {
                        Circle()
                            .fill(Color.blue)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                            .frame(width: 18, height: 18)
                            .position(screenPoint(fraction: fraction,
                                                  geo: geo.size,
                                                  side: side))
                            .allowsHitTesting(false)
                    }
                } else {
                    Text("Imagem do mapa não encontrada. Baixe de novo pelo botão de download.")
                        .multilineTextAlignment(.center)
                        .foregroundColor(.secondary)
                        .padding()
                }
                if snapshots.hasAreas {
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
            }
            .clipped()
            .contentShape(Rectangle())
            // Pinça e arrastar têm PRIORIDADE: o pino só é selecionado
            // num toque curto e parado (sem movimento, sem zoom),
            // detectado manualmente no fim do gesto. Pinça começando
            // em cima do pino dá zoom, não seleciona.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartedAt == nil {
                            dragStartedAt = Date()
                        }
                        let limit = side * max(scale - 1, 0) / 2 + 60
                        offset = CGSize(
                            width: min(limit, max(-limit,
                                lastOffset.width
                                    + value.translation.width)),
                            height: min(limit, max(-limit,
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
                            // Toque curto parado: desfaz o micro-arrasto
                            // e seleciona o pino mais próximo, se houver
                            // um a até ~28pt do toque (área pequena).
                            offset = lastOffset
                            selectPin(at: value.location, geo: geo.size,
                                      side: side, level: level)
                        } else {
                            lastOffset = offset
                        }
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        lastPinchAt = Date()
                        scale = min(4, max(1, lastScale * value))
                    }
                    .onEnded { _ in
                        lastPinchAt = Date()
                        lastScale = scale
                        // Reancora o arrastar no ponto atual pra imagem
                        // não pular depois da pinça.
                        lastOffset = offset
                    }
            )
        }
    }

    private func selectPin(at point: CGPoint, geo: CGSize,
                           side: CGFloat, level: SnapshotLevel) {
        var best: Person? = nil
        var bestDistance: CGFloat = 28
        for person in pinned {
            guard let fraction = snapshotFraction(
                latitude: person.latitude ?? 0,
                longitude: person.longitude ?? 0,
                level: level) else { continue }
            let pinPoint = screenPoint(fraction: fraction, geo: geo,
                                       side: side)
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

    private func infoCard(area: OfflineSnapshotArea) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(area.name).bold()
                Spacer()
                Text(formatBytes(area.bytes))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            if let person = areaPerson {
                if !person.address.isEmpty {
                    Text(person.address)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                if !person.notes.isEmpty {
                    Text(person.notes)
                        .font(.footnote)
                        .lineLimit(3)
                }
                if let next = person.nextVisit {
                    Text("Próxima visita: \(shortDayFormatter.string(from: next))")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Button {
                    selectedPerson = person
                } label: {
                    Label("Abrir ficha completa", systemImage: "person.crop.circle")
                }
                .font(.footnote)
            }
            Text("Imagem fixa do mapa da Apple por nível (perto/bairro/região), com zoom e arrastar. Pra rota offline, baixe também a área no app Mapas da Apple (Mapas → sua foto → Mapas off-line).")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "map")
                .font(.largeTitle)
                .foregroundColor(.secondary)
            Text("Nenhum mapa baixado ainda. Baixe a área de uma revisita ou estudo pra encontrar o endereço mesmo sem internet.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            ForEach(pinned) { person in
                Button {
                    confirmDownload = person
                } label: {
                    Label("Baixar área de \(person.name)",
                          systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.bordered)
            }
            if pinned.isEmpty {
                Text("Primeiro cadastre uma revisita com pino no mapa.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .frame(maxHeight: .infinity)
    }

    private var manageSheet: some View {
        NavigationStack {
            List {
                Section("Mapas baixados (\(formatBytes(snapshots.totalBytes)))") {
                    if snapshots.areas.isEmpty {
                        Text("Nenhuma área baixada ainda.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(snapshots.areas) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text("\(item.levels.count) níveis · \(formatBytes(item.bytes)) · \(shortDayFormatter.string(from: item.downloadedAt))")
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                snapshots.deleteArea(item)
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }
                if !snapshots.areas.isEmpty {
                    Section {
                        Button("Apagar todos os mapas offline",
                               role: .destructive) {
                            snapshots.deleteAll()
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
