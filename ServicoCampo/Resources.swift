import SwiftUI
import UniformTypeIdentifiers

struct ResourcesView: View {
    @State private var webSheet: WebSheet? = nil
    @State private var showSearch = false

    var body: some View {
        NavigationStack {
            List {
                Section("Links oficiais") {
                    JWLinkButtons(libraryURL: JWLinks.wolLibrary,
                                  showAppNote: true)
                }
                Section("Texto diário") {
                    Button {
                        webSheet = WebSheet(url: JWLinks.dailyTextWeb(),
                                            title: "Texto diário")
                    } label: {
                        Label("Texto diário de hoje na Biblioteca On-line",
                              systemImage: "sun.max.fill")
                    }
                }
                Section("Estudo") {
                    Button {
                        webSheet = WebSheet(url: JWLinks.researchGuide,
                                            title: "Guia de Pesquisa")
                    } label: {
                        Label("Guia de Pesquisa", systemImage: "magnifyingglass.circle.fill")
                    }
                }
                Section("Pesquisar na Biblioteca On-line") {
                    Button {
                        showSearch = true
                    } label: {
                        Label("Pesquisar na wol.jw.org",
                              systemImage: "magnifyingglass")
                    }
                }
                Section {
                    Text("Todo o conteúdo espiritual abre nas fontes oficiais: o app JW Library e os sites jw.org e wol.jw.org. Este app não copia nem guarda esse conteúdo — ele só organiza seu relatório, suas revisitas e seus estudos.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Recursos")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                }
            }
            .sheet(isPresented: $showSearch) { WolSearchView() }
            .sheet(item: $webSheet) { sheet in
                NavigationStack {
                    SafariView(url: sheet.url)
                        .navigationTitle(sheet.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
    }
}

struct AppearanceView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var sync: SyncEngine
    @State private var pickingFolder = false
    @State private var importingBackup = false
    @State private var syncMessage = ""
    @State private var exportItem: ExportItem? = nil

    private var prefs: Prefs { store.data.prefs }

    var body: some View {
        NavigationStack {
            Form {
                Section("Meta de horas") {
                    Picker("Categoria", selection: categoryBinding) {
                        ForEach(Category.allCases, id: \.self) { category in
                            Text(category.rawValue).tag(category)
                        }
                    }
                    if prefs.category == .personalizada || prefs.category == .publicador {
                        Stepper("Meta pessoal: \(formatHours(prefs.customGoalHours)) por mês",
                                value: customGoalBinding, in: 0...200, step: 1)
                    } else {
                        LabeledContent("Meta mensal",
                                       value: formatHours(prefs.category.monthlyGoalHours))
                    }
                    Text(prefs.category.goalNote)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Section("Tema") {
                    Picker("Tema", selection: themeBinding) {
                        Text("Automático").tag("automatico")
                        Text("Claro").tag("claro")
                        Text("Escuro").tag("escuro")
                    }
                    .pickerStyle(.segmented)
                }
                Section("Fonte") {
                    Picker("Fonte do app", selection: fontBinding) {
                        ForEach(Fonts.options, id: \.name) { option in
                            Text(option.label)
                                .font(Fonts.font(named: option.name, size: 17))
                                .tag(option.name)
                        }
                    }
                    HStack {
                        Text("A").font(.footnote)
                        Slider(value: fontScaleBinding, in: 0.85...1.35, step: 0.05)
                        Text("A").font(.title3)
                    }
                    Text("Prévia: Serviço de campo, revisitas e estudos.")
                        .font(Fonts.font(named: prefs.fontName,
                                         size: 17 * prefs.fontScale))
                }
                Section("Sincronização entre aparelhos") {
                    HStack(spacing: 8) {
                        if sync.isSyncing { ProgressView() }
                        Text(sync.status)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    if let folder = sync.folderName {
                        LabeledContent("Pasta", value: folder)
                    }
                    Button {
                        pickingFolder = true
                    } label: {
                        Label(sync.folderName == nil
                              ? "Escolher pasta no iCloud Drive"
                              : "Trocar pasta",
                              systemImage: "folder.fill")
                    }
                    if sync.folderName != nil {
                        Toggle("Sincronização automática", isOn: syncEnabledBinding)
                        Button {
                            sync.syncNow()
                        } label: {
                            Label("Sincronizar agora", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button("Esquecer pasta", role: .destructive) {
                            sync.forgetFolder()
                        }
                    }
                    Text("Como funciona: crie uma pasta no iCloud Drive (ex.: “Serviço de Campo”) e escolha a mesma pasta neste app no iPhone e no iPad. Relatório, revisitas, estudos e preferências ficam iguais nos dois. Atenção: nomes, endereços e anotações das pessoas ficam guardados nessa pasta do seu iCloud — só você tem acesso a ela. Sem conta nova e sem servidor nosso.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Section("Backup") {
                    // Gerado só ao tocar, fora da thread principal —
                    // antes era refeito a cada redesenho desta tela.
                    Button {
                        sync.prepareExport(store: store) { url in
                            if let url = url { exportItem = ExportItem(url: url) }
                        }
                    } label: {
                        Label("Exportar backup", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        importingBackup = true
                    } label: {
                        Label("Importar backup", systemImage: "square.and.arrow.down")
                    }
                    if !syncMessage.isEmpty {
                        Text(syncMessage)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                Section {
                    Text("Privacidade: sem contas, sem servidor, sem analytics. Seus dados ficam neste aparelho e, se você ativar, na sua pasta do iCloud Drive.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Aparência e ajustes")
            .fileImporter(isPresented: $pickingFolder,
                          allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    sync.chooseFolder(url)
                }
            }
            .fileImporter(isPresented: $importingBackup,
                          allowedContentTypes: [.json]) { result in
                if case .success(let url) = result {
                    sync.importBackup(from: url, store: store) { message in
                        syncMessage = message
                    }
                }
            }
            .sheet(item: $exportItem) { item in
                NavigationStack {
                    VStack(spacing: 16) {
                        Text("Backup pronto pra compartilhar ou salvar onde quiser.")
                            .multilineTextAlignment(.center)
                        ShareLink(item: item.url) {
                            Label("Compartilhar backup",
                                  systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .navigationTitle("Exportar backup")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium])
            }
        }
    }

    private var categoryBinding: Binding<Category> {
        Binding(get: { prefs.category },
                set: { value in
                    var p = prefs
                    p.category = value
                    store.setPrefs(p)
                })
    }
    private var customGoalBinding: Binding<Double> {
        Binding(get: { prefs.customGoalHours },
                set: { value in
                    var p = prefs
                    p.customGoalHours = value
                    store.setPrefs(p)
                })
    }
    private var themeBinding: Binding<String> {
        Binding(get: { prefs.theme },
                set: { value in
                    var p = prefs
                    p.theme = value
                    store.setPrefs(p)
                })
    }
    private var fontBinding: Binding<String> {
        Binding(get: { prefs.fontName },
                set: { value in
                    var p = prefs
                    p.fontName = value
                    store.setPrefs(p)
                })
    }
    private var fontScaleBinding: Binding<Double> {
        Binding(get: { prefs.fontScale },
                set: { value in
                    var p = prefs
                    p.fontScale = value
                    store.setPrefs(p)
                })
    }
    private var syncEnabledBinding: Binding<Bool> {
        Binding(get: { sync.isEnabled },
                set: { value in
                    sync.setEnabled(value)
                    if value { sync.syncNow() }
                })
    }
}


// MARK: - Pesquisa na Biblioteca On-line (lupa)

struct WolSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var webSheet: WebSheet? = nil
    @State private var recents: [String] = []
    @FocusState private var focused: Bool

    private let recentsKey = "wolRecentSearches"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                        TextField("Assunto, texto bíblico ou publicação",
                                  text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                            .onSubmit { search(query) }
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    Button {
                        search(query)
                    } label: {
                        Label("Pesquisar na Biblioteca On-line",
                              systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(query.trimmingCharacters(
                        in: .whitespaces).isEmpty)
                }
                if !recents.isEmpty {
                    Section("Buscas recentes") {
                        ForEach(recents, id: \.self) { term in
                            Button {
                                search(term)
                            } label: {
                                Label(term, systemImage: "clock.arrow.circlepath")
                                    .foregroundColor(.primary)
                            }
                        }
                        Button("Limpar histórico", role: .destructive) {
                            recents = []
                            UserDefaults.standard.removeObject(
                                forKey: recentsKey)
                        }
                    }
                }
                Section {
                    Text("A pesquisa acontece dentro da Biblioteca On-line oficial (wol.jw.org) e os resultados abrem aqui no app.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Pesquisar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
            .onAppear {
                recents = UserDefaults.standard.stringArray(
                    forKey: recentsKey) ?? []
                focused = true
            }
            .sheet(item: $webSheet) { sheet in
                NavigationStack {
                    SafariView(url: sheet.url)
                        .navigationTitle(sheet.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
    }

    private func search(_ raw: String) {
        let term = raw.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        recents.removeAll { existing in existing == term }
        recents.insert(term, at: 0)
        recents = Array(recents.prefix(10))
        UserDefaults.standard.set(recents, forKey: recentsKey)
        webSheet = WebSheet(url: JWLinks.wolSearch(term), title: term)
    }
}

struct ExportItem: Identifiable {
    let id = UUID()
    let url: URL
}
