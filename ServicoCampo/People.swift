import SwiftUI
import MapKit
import CoreLocation

struct PeopleView: View {
    @EnvironmentObject var store: Store
    @State private var search = ""
    @State private var editing: Person? = nil
    @State private var showMap = false
    @State private var pendingDelete: Person? = nil

    private var filtered: [Person] {
        let people = store.data.people.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if search.isEmpty { return people }
        return people.filter {
            $0.name.localizedCaseInsensitiveContains(search)
                || $0.address.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text("Nenhuma revisita ou estudo cadastrado ainda. Toque no + pra adicionar a primeira pessoa.")
                        .foregroundColor(.secondary)
                }
                ForEach(filtered) { person in
                    NavigationLink {
                        PersonDetailView(personId: person.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: person.kind == .estudo
                                  ? "book.fill" : "arrow.uturn.backward.circle.fill")
                                .foregroundColor(person.kind == .estudo ? .purple : .teal)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name).bold()
                                Text(person.kind.rawValue
                                     + (person.address.isEmpty ? "" : " · \(person.address)"))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                                if let next = person.nextVisit {
                                    Text("Próxima visita: \(shortDayFormatter.string(from: next))")
                                        .font(.footnote)
                                        .foregroundColor(next < Calendar.current.startOfDay(for: Date())
                                                         ? .orange : .secondary)
                                }
                            }
                        }
                    }
                    // Arrastar pro lado (estilo WhatsApp): apagar e
                    // transformar revisita em estudo (ou o contrário).
                    // allowsFullSwipe desligado pra não apagar sem querer.
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDelete = person
                        } label: {
                            Label("Apagar", systemImage: "trash.fill")
                        }
                        Button {
                            convert(person)
                        } label: {
                            Label(person.kind == .estudo
                                  ? "Virar revisita" : "Virar estudo",
                                  systemImage: person.kind == .estudo
                                  ? "arrow.uturn.backward.circle.fill"
                                  : "book.fill")
                        }
                        .tint(person.kind == .estudo ? .teal : .purple)
                    }
                }
            }
            .confirmationDialog(
                pendingDelete.map { "Apagar \($0.name)?" } ?? "Apagar?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Apagar", role: .destructive) {
                    if let person = pendingDelete {
                        withAnimation { store.deletePerson(person) }
                    }
                    pendingDelete = nil
                }
                Button("Cancelar", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("A ficha, as anotações e o pino no mapa serão apagados dos dois aparelhos na sincronização.")
            }
            .navigationTitle("Revisitas e estudos")
            .searchable(text: $search, prompt: "Buscar nome ou endereço")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showMap = true
                    } label: {
                        Label("Mapa", systemImage: "map.fill")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editing = Person()
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(item: $editing) { person in
                PersonEditView(person: person) { saved in
                    store.upsert(saved)
                    editing = nil
                }
            }
            .sheet(isPresented: $showMap) {
                PeopleMapView()
            }
        }
    }

    // Transformar revisita em estudo (ou o contrário) preservando a
    // ficha inteira: anotações, histórico, endereço, datas e pino.
    // A cor do pino e o lembrete acompanham o novo tipo, e a mudança
    // sincroniza como qualquer edição (updatedAt novo no upsert).
    private func convert(_ person: Person) {
        var updated = person
        updated.kind = person.kind == .estudo ? .revisita : .estudo
        withAnimation { store.upsert(updated) }
    }
}

struct PersonDetailView: View {
    @EnvironmentObject var store: Store
    let personId: UUID
    @State private var editing = false
    @State private var newNote = ""
    @State private var markingDone = false
    @State private var showOfflineMap = false
    @StateObject private var offlineSnapshots = OfflineSnapshotStore()
    @State private var confirmOfflineDownload = false
    @State private var nextInDays = 7
    @State private var addToReport = true

    private var person: Person? {
        store.data.people.first { $0.id == personId }
    }

    var body: some View {
        Group {
            if let person = person {
                List {
                    Section {
                        LabeledContent("Tipo", value: person.kind.rawValue)
                        if !person.address.isEmpty {
                            LabeledContent("Endereço", value: person.address)
                        }
                        if !person.phone.isEmpty {
                            LabeledContent("Telefone", value: person.phone)
                        }
                        if !person.studyTopic.isEmpty {
                            LabeledContent("Em estudo", value: person.studyTopic)
                        }
                        if let last = person.lastVisit {
                            LabeledContent("Última visita",
                                           value: shortDayFormatter.string(from: last))
                        }
                        if let next = person.nextVisit {
                            LabeledContent("Próxima visita",
                                           value: shortDayFormatter.string(from: next))
                        }
                    }
                    if !person.notes.isEmpty {
                        Section("Anotações") {
                            Text(person.notes)
                        }
                    }
                    Section {
                        Button {
                            markingDone = true
                        } label: {
                            Label("Marcar visita feita hoje", systemImage: "checkmark.circle.fill")
                        }
                        if let lat = person.latitude, let lon = person.longitude {
                            Button {
                                openRoute(lat: lat, lon: lon, name: person.name)
                            } label: {
                                Label("Traçar rota no Mapas", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            }
                            Button {
                                confirmOfflineDownload = true
                            } label: {
                                Label(!offlineSnapshots.hasPersonMap(person.id)
                                      ? "Baixar mapa offline deste endereço"
                                      : "Mapa offline baixado (baixar de novo)",
                                      systemImage: "arrow.down.circle.fill")
                            }
                            Button {
                                showOfflineMap = true
                            } label: {
                                Label("Abrir mapa offline", systemImage: "map.fill")
                            }
                            if offlineSnapshots.downloading {
                                ProgressView(
                                    value: offlineSnapshots.progressFraction)
                                HStack {
                                    Text(offlineSnapshots.progressText)
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("Cancelar") {
                                        offlineSnapshots.cancelDownload()
                                    }
                                    .font(.footnote)
                                }
                            }
                        }
                        if !person.phone.isEmpty {
                            Button {
                                let digits = person.phone.filter { $0.isNumber || $0 == "+" }
                                if let url = URL(string: "tel://\(digits)") {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Label("Ligar", systemImage: "phone.fill")
                            }
                        }
                    }
                    Section("Histórico de anotações") {
                        HStack {
                            TextField("Nova anotação de hoje", text: $newNote, axis: .vertical)
                            Button("Adicionar") {
                                var updated = person
                                updated.history.insert(
                                    PersonNote(date: Date(), text: newNote), at: 0)
                                store.upsert(updated)
                                newNote = ""
                            }
                            .disabled(newNote.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        ForEach(person.history.sorted { $0.date > $1.date }) { note in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shortDayFormatter.string(from: note.date))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                                Text(note.text)
                            }
                        }
                    }
                }
                .navigationTitle(person.name)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Editar") { editing = true }
                    }
                }
                .sheet(isPresented: $editing) {
                    PersonEditView(person: person) { saved in
                        store.upsert(saved)
                        editing = false
                    }
                }
                .sheet(isPresented: $markingDone) {
                    markDoneSheet(person: person)
                }
                .sheet(isPresented: $showOfflineMap) {
                    OfflineMapView(initialPersonId: person.id)
                }
                .alert("Baixar mapa offline",
                       isPresented: $confirmOfflineDownload) {
                    Button("Baixar") {
                        offlineSnapshots.download(person: person)
                    }
                    Button("Cancelar", role: .cancel) {}
                } message: {
                    Text("Baixa o detalhe de ruas num raio de 5 km ao redor de \(person.name) (visão geral, bairro e ruas). Depois funciona sem internet, com pinos e sua posição do GPS. Precisa de internet agora; dá pra cancelar e retomar. Pra baixar o Maranhão inteiro ou outra cidade, abra o mapa offline e toque no botão de download.")
                }
            } else {
                Text("Pessoa não encontrada.")
                    .foregroundColor(.secondary)
            }
        }
    }

    private func markDoneSheet(person: Person) -> some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("Próxima visita em \(nextInDays) dias",
                            value: $nextInDays, in: 1...90)
                    Toggle("Somar ao relatório de hoje", isOn: $addToReport)
                    Text(person.kind == .estudo
                         ? "Soma 1 estudo bíblico no relatório de hoje."
                         : "Soma 1 revisita no relatório de hoje.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Visita feita")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { markingDone = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirmar") {
                        var updated = person
                        updated.lastVisit = Date()
                        updated.nextVisit = Calendar.current.date(
                            byAdding: .day, value: nextInDays, to: Date())
                        store.upsert(updated)
                        if addToReport {
                            var entry = ReportEntry()
                            entry.date = Date()
                            if person.kind == .estudo {
                                entry.studies = 1
                            } else {
                                entry.returnVisits = 1
                            }
                            entry.notes = person.name
                            store.upsert(entry)
                        }
                        markingDone = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

func openRoute(lat: Double, lon: Double, name: String) {
    let item = MKMapItem(placemark: MKPlacemark(
        coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon)))
    item.name = name
    item.openInMaps(launchOptions: [
        MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
    ])
}

struct PersonEditView: View {
    @State var person: Person
    var onSave: (Person) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hasNextVisit = false
    @State private var nextVisit = Date()
    @State private var geocoding = false
    @State private var geocodeMessage = ""
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        NavigationStack {
            Form {
                Section("Pessoa") {
                    TextField("Nome", text: $person.name)
                    Picker("Tipo", selection: $person.kind) {
                        ForEach(PersonKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    TextField("Telefone (opcional)", text: $person.phone)
                        .keyboardType(.phonePad)
                }
                Section("Endereço e mapa") {
                    TextField("Endereço", text: $person.address, axis: .vertical)
                    Button {
                        geocode()
                    } label: {
                        Label(geocoding ? "Buscando…" : "Buscar endereço no mapa",
                              systemImage: "magnifyingglass")
                    }
                    .disabled(person.address.isEmpty || geocoding)
                    if !geocodeMessage.isEmpty {
                        Text(geocodeMessage)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    miniMap
                    Text("Toque no mapa pra colocar ou mover o pino.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Section("Estudo e anotações") {
                    TextField("Publicação/tema em estudo", text: $person.studyTopic)
                    TextField("Anotações livres", text: $person.notes, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section("Visitas") {
                    Toggle("Agendar próxima visita", isOn: $hasNextVisit)
                    if hasNextVisit {
                        DatePicker("Próxima visita", selection: $nextVisit,
                                   displayedComponents: .date)
                        Text("Você recebe um lembrete às 9h do dia da visita.")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle(person.name.isEmpty ? "Nova pessoa" : "Editar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        person.nextVisit = hasNextVisit ? nextVisit : nil
                        Notifications.requestPermission()
                        onSave(person)
                        dismiss()
                    }
                    .disabled(person.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                hasNextVisit = person.nextVisit != nil
                nextVisit = person.nextVisit ?? Date()
                if let lat = person.latitude, let lon = person.longitude {
                    camera = .region(MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
                }
            }
        }
    }

    private var miniMap: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let lat = person.latitude, let lon = person.longitude {
                    Marker(person.name.isEmpty ? "Pino" : person.name,
                           coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
                        .tint(person.kind == .estudo ? .purple : .teal)
                }
                UserAnnotation()
            }
            .frame(height: 220)
            .cornerRadius(12)
            .onTapGesture { point in
                if let coordinate = proxy.convert(point, from: .local) {
                    person.latitude = coordinate.latitude
                    person.longitude = coordinate.longitude
                }
            }
        }
    }

    private func geocode() {
        geocoding = true
        geocodeMessage = ""
        CLGeocoder().geocodeAddressString(person.address) { placemarks, _ in
            DispatchQueue.main.async {
                geocoding = false
                if let coordinate = placemarks?.first?.location?.coordinate {
                    person.latitude = coordinate.latitude
                    person.longitude = coordinate.longitude
                    camera = .region(MKCoordinateRegion(
                        center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
                    geocodeMessage = "Pino colocado no endereço encontrado. Confira no mapa."
                } else {
                    geocodeMessage = "Não achei esse endereço. Toque no mapa pra colocar o pino manualmente."
                }
            }
        }
    }
}

// MARK: - Mapa geral

final class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var location: CLLocation? = nil

    override init() {
        super.init()
        manager.delegate = self
    }

    func request() {
        manager.requestWhenInUseAuthorization()
        manager.requestLocation()
    }

    func startUpdating() {
        manager.requestWhenInUseAuthorization()
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {
        location = locations.last
    }

    func locationManager(_ manager: CLLocationManager,
                         didFailWithError error: Error) {}
}

struct PeopleMapView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var location = LocationManager()
    @State private var camera: MapCameraPosition = .automatic
    @State private var selected: Person? = nil
    @State private var showOffline = false

    private var pinned: [Person] {
        store.data.people.filter { $0.latitude != nil && $0.longitude != nil }
    }

    var body: some View {
        NavigationStack {
            Map(position: $camera) {
                ForEach(pinned) { person in
                    Annotation(person.name,
                               coordinate: CLLocationCoordinate2D(
                                   latitude: person.latitude ?? 0,
                                   longitude: person.longitude ?? 0)) {
                        Button {
                            selected = person
                        } label: {
                            Image(systemName: person.kind == .estudo
                                  ? "book.circle.fill" : "mappin.circle.fill")
                                .font(.system(size: 26))
                                .foregroundColor(person.kind == .estudo ? .purple : .teal)
                                .background(Circle().fill(.white))
                        }
                    }
                }
                UserAnnotation()
            }
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            .navigationTitle("Mapa das visitas")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showOffline = true
                    } label: {
                        Label("Offline", systemImage: "arrow.down.circle.fill")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        location.request()
                        if let coord = location.location?.coordinate {
                            camera = .region(MKCoordinateRegion(
                                center: coord,
                                span: MKCoordinateSpan(latitudeDelta: 0.02,
                                                       longitudeDelta: 0.02)))
                        }
                    } label: {
                        Image(systemName: "location.fill")
                    }
                }
            }
            .sheet(item: $selected) { person in
                NavigationStack {
                    PersonDetailView(personId: person.id)
                }
            }
            .sheet(isPresented: $showOffline) {
                OfflineMapView()
            }
            .onAppear { location.request() }
        }
    }
}
