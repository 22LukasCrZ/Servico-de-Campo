import SwiftUI

// MARK: - Temporizador (sobrevive a fechar o app)

final class ServiceTimer: ObservableObject {
    @Published var running = false
    @Published var accumulated: TimeInterval = 0   // segundos já contados (pausado)
    private var startedAt: Date? = nil

    private let defaults = UserDefaults.standard

    init() {
        accumulated = defaults.double(forKey: "timerAccumulated")
        if let start = defaults.object(forKey: "timerStartedAt") as? Date {
            startedAt = start
            running = true
        }
    }

    var elapsed: TimeInterval {
        if running, let start = startedAt {
            return accumulated + Date().timeIntervalSince(start)
        }
        return accumulated
    }

    var isActive: Bool { running || accumulated > 0 }

    func start() {
        startedAt = Date()
        running = true
        persist()
    }

    func pause() {
        accumulated = elapsed
        startedAt = nil
        running = false
        persist()
    }

    func reset() {
        accumulated = 0
        startedAt = nil
        running = false
        persist()
    }

    private func persist() {
        defaults.set(accumulated, forKey: "timerAccumulated")
        if let start = startedAt {
            defaults.set(start, forKey: "timerStartedAt")
        } else {
            defaults.removeObject(forKey: "timerStartedAt")
        }
    }
}

func formatElapsed(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    return String(format: "%d:%02d:%02d", h, m, s)
}

// MARK: - Início

struct HomeView: View {
    @EnvironmentObject var store: Store
    @StateObject private var timer = ServiceTimer()
    @State private var webSheet: WebSheet? = nil
    @State private var finishing = false
    @State private var finishMinutes = 0
    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    dailyTextCard
                    timerCard
                    goalCard
                    todayCard
                    upcomingCard
                }
                .padding()
            }
            .navigationTitle("Serviço de Campo")
            .sheet(item: $webSheet) { sheet in
                NavigationStack {
                    SafariView(url: sheet.url)
                        .navigationTitle(sheet.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .sheet(isPresented: $finishing) { finishSheet }
            .onReceive(ticker) { date in now = date }
        }
    }

    private var dailyTextCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Texto diário", systemImage: "sun.max.fill")
                .font(.headline)
            Text(dayFormatter.string(from: Date()).capitalized)
                .foregroundColor(.secondary)
            HStack(spacing: 12) {
                Button {
                    webSheet = WebSheet(url: JWLinks.dailyTextWeb(), title: "Texto diário")
                } label: {
                    Label("Ler agora", systemImage: "book.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    JWLinks.openJWLibraryDailyText()
                } label: {
                    Label("JW Library", systemImage: "arrow.up.forward.app.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Text("O texto abre na fonte oficial (wol.jw.org) ou no app JW Library.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private var timerCard: some View {
        VStack(spacing: 12) {
            Label("Temporizador de serviço", systemImage: "timer")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(formatElapsed(timer.elapsed))
                .font(.system(size: 54, weight: .bold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 12) {
                if !timer.running {
                    Button {
                        timer.start()
                    } label: {
                        Label(timer.accumulated > 0 ? "Continuar" : "Iniciar",
                              systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        timer.pause()
                    } label: {
                        Label("Pausar", systemImage: "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                Button {
                    finishMinutes = max(1, Int((timer.elapsed / 60).rounded()))
                    finishing = true
                } label: {
                    Label("Encerrar", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!timer.isActive)
            }
            if timer.isActive {
                Button("Descartar tempo", role: .destructive) { timer.reset() }
                    .font(.footnote)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private var finishSheet: some View {
        NavigationStack {
            Form {
                Section("Lançar no relatório de hoje") {
                    Stepper("Tempo: \(formatMinutes(finishMinutes))",
                            value: $finishMinutes, in: 1...1440, step: 5)
                    Text("Ajuste se precisar. O lançamento entra no dia de hoje; depois dá pra editar no Relatório e somar publicações, revisitas e estudos.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Encerrar serviço")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { finishing = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lançar") {
                        var entry = ReportEntry()
                        entry.date = Date()
                        entry.minutes = finishMinutes
                        entry.notes = "Temporizador"
                        store.upsert(entry)
                        timer.reset()
                        finishing = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var goalCard: some View {
        let prefs = store.data.prefs
        let goal = prefs.goalHours
        let doneMinutes = store.minutes(inMonthOf: Date())
        let doneHours = Double(doneMinutes) / 60
        let remaining = max(0, goal - doneHours)
        let cal = Calendar.current
        let daysInMonth = cal.range(of: .day, in: .month, for: Date())?.count ?? 30
        let today = cal.component(.day, from: Date())
        let daysLeft = max(1, daysInMonth - today + 1)
        let perDay = remaining / Double(daysLeft)
        let expectedByNow = goal * Double(today) / Double(daysInMonth)
        let behind = goal > 0 && doneHours < expectedByNow - 0.01 && remaining > 0

        return VStack(alignment: .leading, spacing: 10) {
            Label("Meta do mês — \(prefs.category.rawValue)", systemImage: "target")
                .font(.headline)
            if goal > 0 {
                ProgressView(value: min(1, doneHours / goal))
                    .tint(behind ? .orange : .green)
                Text("\(formatMinutes(doneMinutes)) de \(formatHours(goal)) · faltam \(formatHours(remaining))")
                if remaining > 0 {
                    Text("Média necessária: \(formatMinutes(Int((perDay * 60).rounded()))) por dia nos \(daysLeft) dias restantes.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } else {
                    Text("Meta alcançada. Parabéns! 🎉")
                        .font(.footnote)
                        .foregroundColor(.green)
                }
                if behind {
                    Label("Você está um pouco atrás do ritmo pra meta. Bora recuperar!",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            } else {
                Text("\(formatMinutes(doneMinutes)) neste mês. Defina sua categoria ou uma meta pessoal em Aparência.")
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private var todayCard: some View {
        let today = store.minutes(on: Date())
        let month = store.minutes(inMonthOf: Date())
        return HStack(spacing: 16) {
            VStack(alignment: .leading) {
                Text("Hoje").font(.footnote).foregroundColor(.secondary)
                Text(formatMinutes(today)).font(.title2.bold())
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text("Neste mês").font(.footnote).foregroundColor(.secondary)
                Text(formatMinutes(month)).font(.title2.bold())
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private var upcomingCard: some View {
        let upcoming = store.data.people
            .filter { person in
                guard let next = person.nextVisit else { return false }
                return next >= Calendar.current.startOfDay(for: Date())
            }
            .sorted { a, b in (a.nextVisit ?? Date()) < (b.nextVisit ?? Date()) }
            .prefix(5)
        return Group {
            if !upcoming.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Próximas visitas", systemImage: "calendar.badge.clock")
                        .font(.headline)
                    ForEach(Array(upcoming)) { person in
                        HStack {
                            Image(systemName: person.kind == .estudo
                                  ? "book.fill" : "arrow.uturn.backward.circle.fill")
                                .foregroundColor(person.kind == .estudo ? .purple : .teal)
                            VStack(alignment: .leading) {
                                Text(person.name)
                                if let next = person.nextVisit {
                                    Text(shortDayFormatter.string(from: next))
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                        }
                    }
                }
                .padding()
                .background(Color(.secondarySystemBackground))
                .cornerRadius(16)
            }
        }
    }
}
