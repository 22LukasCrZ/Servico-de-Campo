import SwiftUI

// MARK: - Programação da semana (previsão)
//
// Divisão pedida pelo Lucas: HORAS TRABALHADAS são o relatório de
// verdade; a PROGRAMAÇÃO é uma previsão editável da semana, que ele
// muda conforme a semana dele. Programação NÃO entra no relatório
// oficial nem nas horas trabalhadas — serve pra comparar o planejado
// com o realizado e projetar o mês em relação à meta.

let planColor = Color.orange

func startOfWeekMonday(_ date: Date) -> Date {
    let cal = Calendar.current
    let day = cal.startOfDay(for: date)
    let weekday = cal.component(.weekday, from: day)   // 1=dom … 7=sáb
    let offset = (weekday + 5) % 7                     // segunda = 0
    return cal.date(byAdding: .day, value: -offset, to: day) ?? day
}

struct ScheduleView: View {
    @EnvironmentObject var store: Store
    @State private var weekStart = startOfWeekMonday(Date())
    @State private var editing: PlanEntry? = nil
    @State private var confirmReplace: ReplaceAction? = nil
    @State private var message = ""

    private enum ReplaceAction: Identifiable {
        case copyPreviousWeek
        case applyTemplate
        var id: String {
            switch self {
            case .copyPreviousWeek: return "copy"
            case .applyTemplate: return "template"
            }
        }
        var title: String {
            switch self {
            case .copyPreviousWeek: return "Copiar a semana anterior?"
            case .applyTemplate: return "Aplicar o modelo semanal?"
            }
        }
    }

    private var days: [Date] {
        (0..<7).compactMap {
            Calendar.current.date(byAdding: .day, value: $0, to: weekStart)
        }
    }
    private var weekPlans: [PlanEntry] {
        days.flatMap { store.plans(on: $0) }
    }
    private var plannedWeek: Int {
        weekPlans.reduce(0) { $0 + $1.plannedMinutes }
    }
    private var doneWeek: Int {
        days.reduce(0) { $0 + store.minutes(on: $1) }
    }

    var body: some View {
        VStack(spacing: 16) {
            headerCard
            weekNav
            ForEach(days, id: \.self) { day in
                dayCard(day)
            }
            comparisonCard
            templateCard
            if !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        // "+" no topo, igual ao das Horas trabalhadas: adiciona uma
        // programação nova (o formulário deixa escolher o dia; padrão
        // é hoje, ou a segunda da semana exibida se ela não é a atual).
        // Os "+" de cada dia continuam valendo também.
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    var plan = PlanEntry()
                    plan.date = days.contains(where: {
                        Calendar.current.isDateInToday($0)
                    }) ? Date() : weekStart
                    editing = plan
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Adicionar programação")
            }
        }
        .sheet(item: $editing) { plan in
            PlanEditView(plan: plan) { saved in
                store.upsertPlan(saved)
                editing = nil
            } onDelete: {
                store.deletePlan(plan)
                editing = nil
            }
        }
        .alert(item: $confirmReplace) { action in
            Alert(
                title: Text(action.title),
                message: Text("Esta semana já tem programação. Substituir pela nova? As horas trabalhadas não são afetadas."),
                primaryButton: .destructive(Text("Substituir")) {
                    perform(action)
                },
                secondaryButton: .cancel(Text("Cancelar")))
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Programação", systemImage: "calendar.badge.clock")
                    .font(.headline)
                Spacer()
                Text("PREVISÃO")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(planColor.opacity(0.2))
                    .foregroundColor(planColor)
                    .cornerRadius(8)
            }
            Text("Aqui você planeja a semana: quanto pretende fazer em cada dia. É só uma previsão — não entra no relatório nem nas horas trabalhadas. Edite livremente conforme a sua semana.")
                .font(.footnote)
                .foregroundColor(.secondary)
            HStack(spacing: 16) {
                VStack(alignment: .leading) {
                    Text("Programado").font(.caption).foregroundColor(.secondary)
                    Text(formatMinutes(plannedWeek)).bold()
                        .foregroundColor(planColor)
                }
                VStack(alignment: .leading) {
                    Text("Realizado").font(.caption).foregroundColor(.secondary)
                    Text(formatMinutes(doneWeek)).bold().foregroundColor(.teal)
                }
                VStack(alignment: .leading) {
                    Text("Diferença").font(.caption).foregroundColor(.secondary)
                    Text(diffLabel(doneWeek - plannedWeek)).bold()
                }
                Spacer()
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(planColor.opacity(0.5), lineWidth: 1)
        )
    }

    private func diffLabel(_ diff: Int) -> String {
        if diff == 0 { return "0min" }
        return (diff > 0 ? "+" : "−") + formatMinutes(abs(diff))
    }

    private var weekNav: some View {
        HStack {
            Button {
                weekStart = Calendar.current.date(
                    byAdding: .day, value: -7, to: weekStart) ?? weekStart
            } label: { Image(systemName: "chevron.left") }
            Spacer()
            VStack(spacing: 2) {
                Text(weekTitle).font(.headline)
                if Calendar.current.isDate(weekStart,
                                           inSameDayAs: startOfWeekMonday(Date())) {
                    Text("esta semana").font(.caption).foregroundColor(planColor)
                }
            }
            Spacer()
            Button {
                weekStart = Calendar.current.date(
                    byAdding: .day, value: 7, to: weekStart) ?? weekStart
            } label: { Image(systemName: "chevron.right") }
        }
    }

    private var weekTitle: String {
        let end = days.last ?? weekStart
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "d MMM"
        let cal = Calendar.current
        let startYear = cal.component(.year, from: weekStart)
        let endYear = cal.component(.year, from: end)
        // Ano sempre sem ponto: 2026/2027, nunca 2.026/2.027.
        if startYear != endYear {
            return "\(f.string(from: weekStart)) de \(formatYear(startYear)) – \(f.string(from: end)) de \(formatYear(endYear))"
        }
        if startYear != cal.component(.year, from: Date()) {
            return "\(f.string(from: weekStart)) – \(f.string(from: end)) de \(formatYear(startYear))"
        }
        return "\(f.string(from: weekStart)) – \(f.string(from: end))"
    }

    private func dayCard(_ day: Date) -> some View {
        let plans = store.plans(on: day)
        let planned = plans.reduce(0) { $0 + $1.plannedMinutes }
        let done = store.minutes(on: day)
        let isToday = Calendar.current.isDateInToday(day)
        let name = dayFormatter.string(from: day).capitalized
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name)
                    .font(.subheadline.weight(isToday ? .bold : .regular))
                if isToday {
                    Text("hoje").font(.caption.bold()).foregroundColor(planColor)
                }
                Spacer()
                Button {
                    var plan = PlanEntry()
                    plan.date = day
                    editing = plan
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .foregroundColor(planColor)
                }
            }
            if plans.isEmpty {
                Text("Nada programado.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else {
                ForEach(plans) { plan in
                    Button {
                        editing = plan
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: plan.activity.icon)
                                .foregroundColor(planColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(plan.activity.rawValue).bold()
                                Text(planSubtitle(plan))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(formatMinutes(plan.plannedMinutes))
                                .bold()
                                .foregroundColor(planColor)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            HStack(spacing: 12) {
                Label("Programado \(formatMinutes(planned))",
                      systemImage: "calendar.badge.clock")
                    .foregroundColor(planColor)
                Label("Feito \(formatMinutes(done))",
                      systemImage: "checkmark.circle.fill")
                    .foregroundColor(.teal)
                if planned > 0 || done > 0 {
                    Text(diffLabel(done - planned)).bold()
                }
                Spacer()
            }
            .font(.footnote)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isToday ? planColor : Color.clear, lineWidth: 1.5)
        )
    }

    private func planSubtitle(_ plan: PlanEntry) -> String {
        var parts: [String] = []
        if let time = plan.timeLabel { parts.append(time) }
        if !plan.notes.isEmpty { parts.append(plan.notes) }
        return parts.isEmpty ? "previsão" : parts.joined(separator: " · ")
    }

    // Programado × realizado no mês + projeção vs meta da categoria.
    private var comparisonCard: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let month = Date()
        let plannedMonth = store.plannedMinutes(inMonthOf: month)
        let doneMonth = store.minutes(inMonthOf: month)
        // Projeção: realizado até ontem + programado de hoje em diante
        // (dentro do mês), sem contar duas vezes o dia de hoje.
        let doneBeforeToday = store.data.entries
            .filter {
                cal.isDate($0.date, equalTo: month, toGranularity: .month)
                    && cal.startOfDay(for: $0.date) < today
            }
            .reduce(0) { $0 + $1.minutes }
        let plannedRest = store.data.plans
            .filter {
                cal.isDate($0.date, equalTo: month, toGranularity: .month)
                    && cal.startOfDay(for: $0.date) >= today
            }
            .reduce(0) { $0 + $1.plannedMinutes }
        let projection = doneBeforeToday + plannedRest
        let goalMinutes = Int(store.data.prefs.goalHours * 60)

        return VStack(alignment: .leading, spacing: 10) {
            Label("Mês: programado × realizado",
                  systemImage: "chart.bar.xaxis")
                .font(.headline)
            row("Programado no mês", formatMinutes(plannedMonth), planColor)
            row("Realizado até agora", formatMinutes(doneMonth), .teal)
            row("Diferença", diffLabel(doneMonth - plannedMonth), .primary)
            Divider()
            row("Projeção se cumprir o resto da programação",
                formatMinutes(projection), .primary)
            if goalMinutes > 0 {
                row("Meta do mês (\(store.data.prefs.category.rawValue))",
                    formatMinutes(goalMinutes), .primary)
                if projection >= goalMinutes {
                    Label("Nesse ritmo você bate a meta. 🎉",
                          systemImage: "target")
                        .font(.footnote)
                        .foregroundColor(.green)
                } else {
                    Label("Faltariam \(formatMinutes(goalMinutes - projection)) pra meta — ajuste a programação dos próximos dias.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private func row(_ label: String, _ value: String,
                     _ color: Color) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            Text(value).bold().foregroundColor(color)
        }
        .font(.subheadline)
    }

    private var templateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Atalhos da programação", systemImage: "wand.and.stars")
                .font(.headline)
            Button {
                request(.copyPreviousWeek)
            } label: {
                Label("Copiar a programação da semana anterior",
                      systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            HStack(spacing: 12) {
                Button {
                    saveAsTemplate()
                } label: {
                    Label("Salvar esta semana como modelo",
                          systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    request(.applyTemplate)
                } label: {
                    Label("Aplicar modelo nesta semana",
                          systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(store.data.template == nil)
            }
            if let template = store.data.template {
                let total = template.days.reduce(0) { $0 + $1.plannedMinutes }
                Text("Modelo salvo: \(template.days.count) item(ns), \(formatMinutes(total)) por semana.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else {
                Text("Monte uma semana típica e salve como modelo pra reaplicar nas próximas semanas.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
    }

    private func request(_ action: ReplaceAction) {
        if weekPlans.isEmpty {
            perform(action)
        } else {
            confirmReplace = action
        }
    }

    private func perform(_ action: ReplaceAction) {
        switch action {
        case .copyPreviousWeek:
            copyPreviousWeek()
        case .applyTemplate:
            applyTemplate()
        }
    }

    private func replaceWeek(with newPlans: [PlanEntry], doneMessage: String) {
        for old in weekPlans {
            store.deletePlan(old)
        }
        for plan in newPlans {
            store.upsertPlan(plan)
        }
        message = doneMessage
    }

    private func copyPreviousWeek() {
        let cal = Calendar.current
        guard let prevStart = cal.date(byAdding: .day, value: -7,
                                       to: weekStart) else { return }
        let prevDays = (0..<7).compactMap {
            cal.date(byAdding: .day, value: $0, to: prevStart)
        }
        var copies: [PlanEntry] = []
        for (index, prevDay) in prevDays.enumerated() {
            for plan in store.plans(on: prevDay) {
                var copy = plan
                copy.id = UUID()
                copy.date = days[index]
                copies.append(copy)
            }
        }
        if copies.isEmpty {
            message = "A semana anterior não tem programação pra copiar."
            return
        }
        replaceWeek(with: copies,
                    doneMessage: "Programação da semana anterior copiada. Edite à vontade.")
    }

    private func saveAsTemplate() {
        var templateDays: [TemplateDay] = []
        for (index, day) in days.enumerated() {
            for plan in store.plans(on: day) {
                templateDays.append(TemplateDay(
                    weekdayIndex: index,
                    startMinutes: plan.startMinutes,
                    endMinutes: plan.endMinutes,
                    plannedMinutes: plan.plannedMinutes,
                    activity: plan.activity,
                    notes: plan.notes))
            }
        }
        if templateDays.isEmpty {
            message = "Esta semana está vazia — programe algo antes de salvar o modelo."
            return
        }
        store.setTemplate(WeeklyTemplate(days: templateDays))
        message = "Modelo semanal salvo. Aplique em qualquer semana pelo botão acima."
    }

    private func applyTemplate() {
        guard let template = store.data.template else { return }
        var newPlans: [PlanEntry] = []
        for item in template.days where item.weekdayIndex >= 0
            && item.weekdayIndex < days.count {
            var plan = PlanEntry()
            plan.date = days[item.weekdayIndex]
            plan.startMinutes = item.startMinutes
            plan.endMinutes = item.endMinutes
            plan.plannedMinutes = item.plannedMinutes
            plan.activity = item.activity
            plan.notes = item.notes
            newPlans.append(plan)
        }
        replaceWeek(with: newPlans,
                    doneMessage: "Modelo aplicado nesta semana. Edite à vontade.")
    }
}

// MARK: - Editor de um item da programação

struct PlanEditView: View {
    @State var plan: PlanEntry
    var onSave: (PlanEntry) -> Void
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hasTime = false
    @State private var startTime = Date()
    @State private var endTime = Date()
    @State private var hours = 2
    @State private var minutes = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Dia") {
                    DatePicker("Data", selection: $plan.date,
                               displayedComponents: .date)
                }
                Section("Atividade") {
                    Picker("Tipo", selection: $plan.activity) {
                        ForEach(PlanActivity.allCases, id: \.self) { activity in
                            Label(activity.rawValue, systemImage: activity.icon)
                                .tag(activity)
                        }
                    }
                }
                Section("Horário (opcional)") {
                    Toggle("Definir horário", isOn: $hasTime)
                    if hasTime {
                        DatePicker("Início", selection: $startTime,
                                   displayedComponents: .hourAndMinute)
                        DatePicker("Fim", selection: $endTime,
                                   displayedComponents: .hourAndMinute)
                        Text("Duração programada: \(formatMinutes(durationFromTimes))")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                if !hasTime {
                    Section("Duração planejada") {
                        Stepper("Horas: \(hours)", value: $hours, in: 0...16)
                        Stepper("Minutos: \(minutes)", value: $minutes,
                                in: 0...55, step: 5)
                    }
                }
                Section("Anotação") {
                    TextField("Ex.: território 12, com o irmão…",
                              text: $plan.notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section {
                    Text("Isto é só uma previsão: não entra no relatório nem nas horas trabalhadas.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Button("Excluir da programação", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Programar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        save()
                        dismiss()
                    }
                }
            }
            .onAppear { load() }
        }
    }

    private var durationFromTimes: Int {
        let diff = minutesOfDay(endTime) - minutesOfDay(startTime)
        return diff > 0 ? diff : 0
    }

    private func minutesOfDay(_ date: Date) -> Int {
        let cal = Calendar.current
        return cal.component(.hour, from: date) * 60
            + cal.component(.minute, from: date)
    }

    private func dateWith(minutesOfDay: Int) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: plan.date)
        comps.hour = (minutesOfDay / 60) % 24
        comps.minute = minutesOfDay % 60
        return cal.date(from: comps) ?? plan.date
    }

    private func load() {
        hours = plan.plannedMinutes / 60
        minutes = plan.plannedMinutes % 60
        if let start = plan.startMinutes, let end = plan.endMinutes {
            hasTime = true
            startTime = dateWith(minutesOfDay: start)
            endTime = dateWith(minutesOfDay: end)
        } else {
            hasTime = false
            startTime = dateWith(minutesOfDay: 9 * 60)
            endTime = dateWith(minutesOfDay: 9 * 60 + max(plan.plannedMinutes, 30))
        }
    }

    private func save() {
        if hasTime {
            plan.startMinutes = minutesOfDay(startTime)
            plan.endMinutes = minutesOfDay(endTime)
            plan.plannedMinutes = max(durationFromTimes, 0)
        } else {
            plan.startMinutes = nil
            plan.endMinutes = nil
            plan.plannedMinutes = hours * 60 + minutes
        }
        onSave(plan)
    }
}
