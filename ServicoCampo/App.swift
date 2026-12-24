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

    static func openJWLibraryDailyText(date: Date = Date()) {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        let stamp = f.string(from: date)
        let deep = URL(string: "jwlibrary:///finder?srcid=jwlshare&wtlocale=T&prefer=lang&alias=daily-text&date=\(stamp)")!
        UIApplication.shared.open(deep, options: [:]) { ok in
            if !ok {
                let web = URL(string: "https://www.jw.org/finder?srcid=jwlshare&wtlocale=T&prefer=lang&alias=daily-text&date=\(stamp)")!
                UIApplication.shared.open(web)
            }
        }
    }

    static func openJWLibrary() {
        let app = URL(string: "jwlibrary://")!
        UIApplication.shared.open(app, options: [:]) { ok in
            if !ok { UIApplication.shared.open(jwOrg) }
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
