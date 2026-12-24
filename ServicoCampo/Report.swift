import SwiftUI

struct ReportView: View {
    @EnvironmentObject var store: Store
    @State private var month = Date()
    @State private var selectedDay: Date? = nil
    @State private var editing: ReportEntry? = nil
    @State private var showShare = false
    @State private var section = 0   // 0 = horas trabalhadas, 1 = programação

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Divisão clara: o que foi trabalhado de fato × a
                    // programação (previsão editável da semana).
                    Picker("Seção", selection: $section) {
                        Label("Horas trabalhadas",
                              systemImage: "checkmark.circle.fill").tag(0)
                        Label("Programação",
                              systemImage: "calendar.badge.clock").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if section == 0 {
                        monthHeader
                        calendarGrid
                        summaryCard
                        dayEntries
                        serviceYearCard
                    } else {
                        ScheduleView()
                    }
                }
                .padding()
            }
            .navigationTitle("Relatório")
            .toolbar {
                if section == 0 {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            var entry = ReportEntry()
                            entry.date = selectedDay ?? Date()
                            editing = entry
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .sheet(item: $editing) { entry in
                EntryEditView(entry: entry) { saved in
                    store.upsert(saved)
                    editing = nil
                } onDelete: {
                    store.deleteEntry(entry)
                    editing = nil
                }
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(text: reportText)
            }
        }
    }

    private var monthHeader: some View {
        HStack {
            Button {
                month = Calendar.current.date(byAdding: .month, value: -1, to: month) ?? month
            } label: { Image(systemName: "chevron.left") }
            Spacer()
            Text(monthFormatter.string(from: month).capitalized)
                .font(.headline)
            Spacer()
            Button {
                month = Calendar.current.date(byAdding: .month, value: 1, to: month) ?? month
            } label: { Image(systemName: "chevron.right") }
        }
    }

    private var calendarGrid: some View {
        let cal = Calendar.current
        let first = cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month
        let days = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        // Segunda = 1 ... Domingo = 7 no calendário gregoriano (domingo=1).
        let firstWeekday = cal.component(.weekday, from: first)
        let leading = (firstWeekday + 5) % 7   // espaços antes do dia 1 (semana começa segunda)
        let columns = Array(repeating: GridItem(.flexible()), count: 7)
        let weekdayNames = ["S", "T", "Q", "Q", "S", "S", "D"]

        return VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(weekdayNames.enumerated()), id: \.offset) { pair in
                    Text(pair.element)
                        .font(.footnote.bold())
                        .foregroundColor(.secondary)
                }
                ForEach(0..<leading, id: \.self) { _ in
                    Color.clear.frame(height: 44)
                }
                ForEach(1...days, id: \.self) { day in
                    let date = cal.date(byAdding: .day, value: day - 1, to: first) ?? first
                    dayCell(date: date, day: day)
                }
            }
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    Circle().fill(Color.teal).frame(width: 7, height: 7)
                    Text("trabalhado")
                }
                HStack(spacing: 4) {
                    Circle().stroke(planColor, lineWidth: 1.5)
                        .frame(width: 7, height: 7)
                    Text("programado (previsão)")
                }
                Spacer()
            }
            .font(.caption2)
            .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private func dayCell(date: Date, day: Int) -> some View {
        let minutes = store.minutes(on: date)
        let planned = store.plannedMinutes(on: date)
        let isToday = Calendar.current.isDateInToday(date)
        let isSelected = selectedDay.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        let intensity = min(1.0, Double(minutes) / 240.0)
        return Button {
            selectedDay = date
        } label: {
            VStack(spacing: 2) {
                Text(String(day))
                    .font(.subheadline.weight(isToday ? .bold : .regular))
                Text(minutes > 0 ? formatMinutes(minutes) : "·")
                    .font(.caption2)
                    .foregroundColor(minutes > 0 ? .primary : .secondary)
                // Marcadores: preenchido = trabalhado,
                // vazado (anel laranja) = programado (previsão).
                HStack(spacing: 3) {
                    if minutes > 0 {
                        Circle().fill(Color.teal)
                            .frame(width: 6, height: 6)
                    }
                    if planned > 0 {
                        Circle()
                            .stroke(planColor, lineWidth: 1.5)
                            .frame(width: 6, height: 6)
                    }
                    if minutes == 0 && planned == 0 {
                        Color.clear.frame(width: 6, height: 6)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.teal.opacity(minutes > 0 ? 0.15 + 0.45 * intensity : 0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.teal : (isToday ? Color.secondary : Color.clear),
                            lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var summaryCard: some View {
        let entries = store.entries(inMonthOf: month)
        let minutes = entries.reduce(0) { $0 + $1.minutes }
        let pubs = entries.reduce(0) { $0 + $1.publications }
        let videos = entries.reduce(0) { $0 + $1.videos }
        let revisits = entries.reduce(0) { $0 + $1.returnVisits }
        let studies = entries.reduce(0) { $0 + $1.studies }
        let activeDays = Set(entries.map { Calendar.current.startOfDay(for: $0.date) }).count

        return VStack(alignment: .leading, spacing: 10) {
            Label("Resumo do mês", systemImage: "chart.bar.fill")
                .font(.headline)
            summaryRow("Horas", formatMinutes(minutes))
            summaryRow("Publicações colocadas", "\(pubs)")
            summaryRow("Vídeos mostrados", "\(videos)")
            summaryRow("Revisitas", "\(revisits)")
            summaryRow("Estudos bíblicos", "\(studies)")
            summaryRow("Dias de serviço", "\(activeDays)")
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = reportText
                } label: {
                    Label("Copiar relatório", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    showShare = true
                } label: {
                    Label("Compartilhar", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value).bold()
        }
    }

    private var reportText: String {
        let entries = store.entries(inMonthOf: month)
        let minutes = entries.reduce(0) { $0 + $1.minutes }
        let pubs = entries.reduce(0) { $0 + $1.publications }
        let videos = entries.reduce(0) { $0 + $1.videos }
        let revisits = entries.reduce(0) { $0 + $1.returnVisits }
        let studies = entries.reduce(0) { $0 + $1.studies }
        let title = monthFormatter.string(from: month).capitalized
        return """
        Relatório de serviço — \(title)
        Horas: \(formatMinutes(minutes))
        Publicações colocadas: \(pubs)
        Vídeos mostrados: \(videos)
        Revisitas: \(revisits)
        Estudos bíblicos: \(studies)
        """
    }

    private var dayEntries: some View {
        let day = selectedDay ?? Date()
        let entries = store.entries(on: day)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(dayFormatter.string(from: day).capitalized,
                      systemImage: "calendar")
                    .font(.headline)
                Spacer()
                Button {
                    var entry = ReportEntry()
                    entry.date = day
                    editing = entry
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
            if entries.isEmpty {
                Text("Nenhum lançamento neste dia. Toque no + pra adicionar.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(entries) { entry in
                    Button {
                        editing = entry
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(formatMinutes(entry.minutes)).bold()
                                Text(entrySummary(entry))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                                if !entry.notes.isEmpty {
                                    Text(entry.notes)
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private func entrySummary(_ entry: ReportEntry) -> String {
        var parts: [String] = []
        if entry.publications > 0 { parts.append("\(entry.publications) publicações") }
        if entry.videos > 0 { parts.append("\(entry.videos) vídeos") }
        if entry.returnVisits > 0 { parts.append("\(entry.returnVisits) revisitas") }
        if entry.studies > 0 { parts.append("\(entry.studies) estudos") }
        return parts.isEmpty ? "Só tempo" : parts.joined(separator: " · ")
    }

    private var serviceYearCard: some View {
        let year = serviceYear(of: month)
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: year - 1, month: 9, day: 1)) ?? month
        let end = cal.date(from: DateComponents(year: year, month: 9, day: 1)) ?? month
        let entries = store.data.entries.filter { $0.date >= start && $0.date < end }
        let minutes = entries.reduce(0) { $0 + $1.minutes }
        let studies = entries.reduce(0) { $0 + $1.studies }
        return VStack(alignment: .leading, spacing: 8) {
            Label("Ano de serviço \(formatYear(year)) (set–ago)", systemImage: "calendar.badge.clock")
                .font(.headline)
            summaryRow("Horas no ano de serviço", formatMinutes(minutes))
            summaryRow("Estudos bíblicos", "\(studies)")
            if store.data.prefs.category == .regular {
                summaryRow("Meta do ano (pioneiro regular)", "600h")
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }
}

struct EntryEditView: View {
    @State var entry: ReportEntry
    var onSave: (ReportEntry) -> Void
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hours: Int = 0
    @State private var minutes: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Dia") {
                    DatePicker("Data", selection: $entry.date, displayedComponents: .date)
                }
                Section("Tempo de serviço") {
                    Stepper("Horas: \(hours)", value: $hours, in: 0...24)
                    Stepper("Minutos: \(minutes)", value: $minutes, in: 0...55, step: 5)
                }
                Section("Atividade") {
                    Stepper("Publicações colocadas: \(entry.publications)",
                            value: $entry.publications, in: 0...999)
                    Stepper("Vídeos mostrados: \(entry.videos)",
                            value: $entry.videos, in: 0...999)
                    Stepper("Revisitas: \(entry.returnVisits)",
                            value: $entry.returnVisits, in: 0...999)
                    Stepper("Estudos bíblicos: \(entry.studies)",
                            value: $entry.studies, in: 0...999)
                }
                Section("Anotações") {
                    TextField("Anotações do dia", text: $entry.notes, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    Button("Excluir lançamento", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Lançamento")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        entry.minutes = hours * 60 + minutes
                        onSave(entry)
                        dismiss()
                    }
                }
            }
            .onAppear {
                hours = entry.minutes / 60
                minutes = entry.minutes % 60
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
