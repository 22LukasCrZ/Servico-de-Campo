import SwiftUI
import SafariServices

@main
struct ServicoCampoApp: App {
    @StateObject private var store = Store()
    @StateObject private var sync = SyncEngine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(sync)
                .preferredColorScheme(colorScheme)
                .environment(\.font, appFont)
                .onAppear { sync.attach(store: store) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { sync.scheduleSync() }
                }
        }
    }

    private var colorScheme: ColorScheme? {
        switch store.data.prefs.theme {
        case "claro": return .light
        case "escuro": return .dark
        default: return nil
        }
    }

    private var appFont: Font {
        Fonts.font(named: store.data.prefs.fontName,
                   size: 17 * store.data.prefs.fontScale)
    }
}

enum Fonts {
    static let options: [(name: String, label: String)] = [
        ("SF", "Padrão (SF)"),
        ("SF Rounded", "Arredondada"),
        ("New York", "Serifada (New York)"),
        ("SF Mono", "Monoespaçada"),
        ("Avenir Next", "Avenir Next"),
        ("Futura", "Futura"),
        ("Georgia", "Georgia"),
        ("Menlo", "Menlo")
    ]

    static func font(named name: String, size: CGFloat) -> Font {
        switch name {
        case "SF Rounded":
            return .system(size: size, design: .rounded)
        case "New York":
            return .system(size: size, design: .serif)
        case "SF Mono":
            return .system(size: size, design: .monospaced)
        case "SF":
            return .system(size: size)
        default:
            return .custom(name, size: size)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Início", systemImage: "house.fill") }
            ReportView()
                .tabItem { Label("Relatório", systemImage: "doc.text.fill") }
            PeopleView()
                .tabItem { Label("Revisitas", systemImage: "person.2.fill") }
            ResourcesView()
                .tabItem { Label("Recursos", systemImage: "books.vertical.fill") }
            AppearanceView()
                .tabItem { Label("Aparência", systemImage: "paintbrush.fill") }
        }
        .tint(Color(red: 0.05, green: 0.42, blue: 0.55))
    }
}

// MARK: - Links oficiais (jw.org / wol.jw.org / JW Library)

enum JWLinks {
    static let jwOrg = URL(string: "https://www.jw.org/pt/")!
    static let wolHome = URL(string: "https://wol.jw.org/pt/wol/h/r5/lp-t")!
    static let wolLibrary = URL(string: "https://wol.jw.org/pt")!

    static func dailyTextWeb(date: Date = Date()) -> URL {
        let cal = Calendar.current
        let y = cal.component(.year, from: date)
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        return URL(string: "https://wol.jw.org/pt/wol/dt/r5/lp-t/\(y)/\(m)/\(d)")!
    }

    static func wolSearch(_ query: String) -> URL {
        var comps = URLComponents(string: "https://wol.jw.org/pt/wol/l/r5/lp-t")!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        return comps.url ?? wolHome
    }

    // Guia de Pesquisa na Biblioteca On-line (busca oficial pelo título).
    static var researchGuide: URL { wolSearch("Guia de Pesquisa") }

    static let jwLibraryAppStore = URL(string: "https://apps.apple.com/br/app/jw-library/id672417831")!

    // Abre SOMENTE o app JW Library (jwlibrary://), sem link finder
    // que redirecionava pro site. completion(false) = não instalado.
    static func openJWLibraryApp(completion: @escaping (Bool) -> Void) {
        let app = URL(string: "jwlibrary://")!
        guard UIApplication.shared.canOpenURL(app) else {
            completion(false)
            return
        }
        UIApplication.shared.open(app, options: [:]) { ok in
            DispatchQueue.main.async { completion(ok) }
        }
    }
}


// Três links separados, como Lucas pediu: site, biblioteca e app.
struct JWLinkButtons: View {
    var libraryURL: URL
    var libraryTitle: String = "Biblioteca On-line"
    @State private var webSheet: WebSheet? = nil
    @State private var showNotInstalled = false

    var body: some View {
        VStack(spacing: 8) {
            Button {
                webSheet = WebSheet(url: JWLinks.jwOrg, title: "Site jw.org")
            } label: {
                Label("Site jw.org", systemImage: "globe")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button {
                webSheet = WebSheet(url: libraryURL, title: libraryTitle)
            } label: {
                Label("Biblioteca On-line", systemImage: "building.columns.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button {
                JWLinks.openJWLibraryApp { ok in
                    if !ok { showNotInstalled = true }
                }
            } label: {
                Label("App JW Library", systemImage: "books.vertical.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .sheet(item: $webSheet) { sheet in
            NavigationStack {
                SafariView(url: sheet.url)
                    .navigationTitle(sheet.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .alert("JW Library não encontrado", isPresented: $showNotInstalled) {
            Button("Baixar na App Store") {
                UIApplication.shared.open(JWLinks.jwLibraryAppStore)
            }
            Button("Abrir o site jw.org") {
                webSheet = WebSheet(url: JWLinks.jwOrg, title: "Site jw.org")
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O app JW Library não parece estar instalado neste aparelho.")
        }
    }
}

// Navegador embutido pras páginas oficiais.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

struct WebSheet: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}
