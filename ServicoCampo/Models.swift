import Foundation
import SwiftUI
import UserNotifications

// MARK: - Dados

struct ReportEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()          // dia do lançamento
    var minutes: Int = 0
    var publications: Int = 0
    var videos: Int = 0
    var returnVisits: Int = 0
    var studies: Int = 0
    var notes: String = ""
    var updatedAt: Date = Date()
}

struct PersonNote: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var date: Date = Date()
    var text: String = ""
}

enum PersonKind: String, Codable, CaseIterable {
    case revisita = "Revisita"
    case estudo = "Estudo bíblico"
}

struct Person: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = ""
    var kind: PersonKind = .revisita
    var address: String = ""
    var phone: String = ""
    var notes: String = ""
    var studyTopic: String = ""      // publicação/tema em estudo
    var lastVisit: Date? = nil
    var nextVisit: Date? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
    var history: [PersonNote] = []
    var updatedAt: Date = Date()
}

enum Category: String, Codable, CaseIterable {
    case publicador = "Publicador"
    case auxiliar = "Pioneiro auxiliar"
    case regular = "Pioneiro regular"
    case especial = "Pioneiro especial"
    case missionario = "Missionário"
    case superintendente = "Superintendente viajante"
    case personalizada = "Meta personalizada"

    // Requisitos atuais (desde mar/2023): auxiliar 30h, regular 50h/mês
    // (600h/ano de serviço), tempo integral especial 100h/mês.
    // Publicador não tem requisito de horas desde nov/2023.
    var monthlyGoalHours: Double {
        switch self {
        case .publicador: return 0
        case .auxiliar: return 30
        case .regular: return 50
        case .especial, .missionario, .superintendente: return 100
        case .personalizada: return 0
        }
    }
    var goalNote: String {
        switch self {
        case .publicador:
            return "Sem requisito de horas: desde novembro de 2023 o publicador relata a participação no ministério e os estudos bíblicos. Defina uma meta pessoal se quiser."
        case .auxiliar:
            return "Requisito de 30 horas no mês (15 horas em meses especiais, como o da Celebração e o da visita do superintendente, quando anunciado)."
        case .regular:
            return "Requisito de 50 horas por mês, totalizando 600 horas no ano de serviço (setembro a agosto)."
        case .especial, .missionario, .superintendente:
            return "Serviço de tempo integral especial: requisito de 100 horas por mês."
        case .personalizada:
            return "Meta definida por você."
        }
    }
}

struct Prefs: Codable, Equatable {
    var category: Category = .publicador
    var customGoalHours: Double = 20
    var theme: String = "automatico"     // claro / escuro / automatico
    var fontName: String = "SF"
    var fontScale: Double = 1.0
    var updatedAt: Date = Date()

    var goalHours: Double {
        if category == .personalizada || category == .publicador {
            return customGoalHours
        }
        return category.monthlyGoalHours
    }
}

struct AppData: Codable {
    var entries: [ReportEntry] = []
    var people: [Person] = []
    var prefs: Prefs = Prefs()
    var tombstones: [String: Date] = [:]   // id -> quando foi excluído
}

// MARK: - Store

final class Store: ObservableObject {
    @Published var data = AppData() { didSet { scheduleSave() } }
    private var saveWork: DispatchWorkItem?
    var onChange: (() -> Void)?

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("servico-campo.json")
    }

    init() {
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder.iso.decode(AppData.self, from: raw) {
            data = decoded
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = data
        let url = fileURL
        let work = DispatchWorkItem {
            if let raw = try? JSONEncoder.iso.encode(snapshot) {
                try? raw.write(to: url, options: [.atomic])
            }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: work)
        onChange?()
    }

    // Entradas
    func upsert(_ entry: ReportEntry) {
        var e = entry
        e.updatedAt = Date()
        if let i = data.entries.firstIndex(where: { $0.id == e.id }) {
            data.entries[i] = e
        } else {
            data.entries.append(e)
        }
        data.tombstones.removeValue(forKey: e.id.uuidString)
    }

    func deleteEntry(_ entry: ReportEntry) {
        data.entries.removeAll { $0.id == entry.id }
        data.tombstones[entry.id.uuidString] = Date()
    }

    // Pessoas
    func upsert(_ person: Person) {
        var p = person
        p.updatedAt = Date()
        if let i = data.people.firstIndex(where: { $0.id == p.id }) {
            data.people[i] = p
        } else {
            data.people.append(p)
        }
        data.tombstones.removeValue(forKey: p.id.uuidString)
        Notifications.schedule(for: p)
    }

    func deletePerson(_ person: Person) {
        data.people.removeAll { $0.id == person.id }
        data.tombstones[person.id.uuidString] = Date()
        Notifications.cancel(for: person)
    }

    func setPrefs(_ prefs: Prefs) {
        var p = prefs
        p.updatedAt = Date()
        data.prefs = p
    }

    // Consultas
    func entries(on day: Date) -> [ReportEntry] {
        data.entries.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date < $1.date }
    }

    func entries(inMonthOf date: Date) -> [ReportEntry] {
        let cal = Calendar.current
        return data.entries.filter {
            cal.isDate($0.date, equalTo: date, toGranularity: .month)
        }
    }

    func minutes(on day: Date) -> Int {
        entries(on: day).reduce(0) { $0 + $1.minutes }
    }

    func minutes(inMonthOf date: Date) -> Int {
        entries(inMonthOf: date).reduce(0) { $0 + $1.minutes }
    }
}

extension JSONEncoder {
    static var iso: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - Formatação

func formatMinutes(_ minutes: Int) -> String {
    let h = minutes / 60
    let m = minutes % 60
    if h == 0 { return "\(m)min" }
    if m == 0 { return "\(h)h" }
    return "\(h)h\(String(format: "%02d", m))"
}

func formatHours(_ hours: Double) -> String {
    if hours == hours.rounded() { return "\(Int(hours))h" }
    return String(format: "%.1fh", hours).replacingOccurrences(of: ".", with: ",")
}

let monthFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "pt_BR")
    f.dateFormat = "MMMM 'de' yyyy"
    return f
}()

let dayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "pt_BR")
    f.dateFormat = "EEEE, d 'de' MMMM"
    return f
}()

let shortDayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "pt_BR")
    f.dateFormat = "d MMM yyyy"
    return f
}()

// Ano de serviço: 1º de setembro a 31 de agosto.
func serviceYear(of date: Date) -> Int {
    let cal = Calendar.current
    let year = cal.component(.year, from: date)
    let month = cal.component(.month, from: date)
    return month >= 9 ? year + 1 : year
}

// MARK: - Notificações de revisita

enum Notifications {
    static func requestPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func schedule(for person: Person) {
        cancel(for: person)
        guard let next = person.nextVisit, next > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = person.kind == .estudo ? "Estudo bíblico" : "Revisita"
        content.body = "Hoje é dia de visitar \(person.name)."
            + (person.address.isEmpty ? "" : " \(person.address)")
        content.sound = .default
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: next)
        comps.hour = 9
        comps.minute = 0
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: "visita-\(person.id.uuidString)",
                                            content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    static func cancel(for person: Person) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["visita-\(person.id.uuidString)"])
    }
}
