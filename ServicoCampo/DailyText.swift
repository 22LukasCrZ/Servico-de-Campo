import SwiftUI

// MARK: - Texto diário dentro do app
//
// O app busca, em tempo de execução, a página oficial do dia na
// Biblioteca On-line (wol.jw.org). O endpoint /wol/dt/ responde JSON
// com items[0].content (HTML com <h2>, p.themeScrp e div.bodyTxt);
// se vier HTML puro, o mesmo extrator funciona. Nada do texto fica
// embutido no código: só um cache local dos últimos dias, pra abrir
// offline. Se a extração falhar, a tela oferece a página oficial.

struct DailyTextEntry: Codable {
    var dateKey: String        // AAAA-MM-DD
    var heading: String        // ex.: "Quinta-feira, 24 de dezembro"
    var scripture: String      // texto temático + referência
    var comment: String        // comentário (parágrafos separados por \n\n)
    var fetchedAt: Date
}

final class DailyTextStore: ObservableObject {
    @Published var entries: [String: DailyTextEntry] = [:]
    @Published var loadingKey: String? = nil
    @Published var failedKeys: Set<String> = []

    private var cacheURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
        return docs.appendingPathComponent("daily-text-cache.json")
    }

    init() {
        if let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode([String: DailyTextEntry].self,
                                                   from: data) {
            entries = decoded
        }
    }

    static func key(for date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    func entry(for date: Date) -> DailyTextEntry? {
        entries[DailyTextStore.key(for: date)]
    }

    func load(date: Date, force: Bool = false) {
        let key = DailyTextStore.key(for: date)
        if !force, entries[key] != nil { return }
        if loadingKey == key { return }
        loadingKey = key
        failedKeys.remove(key)

        var request = URLRequest(url: JWLinks.dailyTextWeb(date: date))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ServicoCampo-iOS/1.0 (uso pessoal)",
                         forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            var parsed: DailyTextEntry? = nil
            if let data = data, let text = String(data: data, encoding: .utf8) {
                parsed = DailyTextParser.parse(response: text, dateKey: key)
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loadingKey = nil
                if let parsed = parsed {
                    self.entries[key] = parsed
                    self.saveCache()
                } else if self.entries[key] == nil {
                    self.failedKeys.insert(key)
                }
            }
        }.resume()
    }

    private func saveCache() {
        // Mantém só os últimos 21 dias.
        let keys = entries.keys.sorted()
        if keys.count > 21 {
            for key in keys.prefix(keys.count - 21) {
                entries.removeValue(forKey: key)
            }
        }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }
}

enum DailyTextParser {
    static func parse(response: String, dateKey: String) -> DailyTextEntry? {
        var html = response
        // Resposta JSON: { "items": [ { "content": "<h2>..." } ] }
        if let data = response.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data),
           let dict = object as? [String: Any],
           let items = dict["items"] as? [[String: Any]],
           let content = items.first?["content"] as? String {
            html = content
        }
        let heading = extract(html, pattern: "<h2[^>]*>(.*?)</h2>") ?? ""
        let scripture = extract(html,
                                pattern: "class=\"themeScrp\"[^>]*>(.*?)</p>") ?? ""
        var comment = ""
        if let bodyRange = html.range(of: "class=\"bodyTxt\"") {
            let tail = String(html[bodyRange.upperBound...])
            let paragraphs = extractAll(tail, pattern: "<p[^>]*>(.*?)</p>")
            comment = paragraphs
                .map { clean($0) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        let cleanScripture = clean(scripture)
        guard !cleanScripture.isEmpty, !comment.isEmpty else { return nil }
        return DailyTextEntry(dateKey: dateKey,
                              heading: clean(heading),
                              scripture: cleanScripture,
                              comment: comment,
                              fetchedAt: Date())
    }

    private static func extract(_ text: String, pattern: String) -> String? {
        extractAll(text, pattern: pattern).first
    }

    private static func extractAll(_ text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.dotMatchesLineSeparators, .caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        var results: [String] = []
        for match in regex.matches(in: text, range: range) {
            if match.numberOfRanges > 1,
               let r = Range(match.range(at: 1), in: text) {
                results.append(String(text[r]))
            }
        }
        return results
    }

    static func clean(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: "<br[^>]*>", with: "\n",
                                         options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "",
                                         options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"),
            ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&lsquo;", "‘"), ("&rsquo;", "’")
        ]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        // Entidades numéricas &#123; / &#x1F600;
        if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9A-Fa-f]+);") {
            let range = NSRange(text.startIndex..., in: text)
            var rebuilt = ""
            var lastEnd = text.startIndex
            for match in regex.matches(in: text, range: range) {
                guard let full = Range(match.range, in: text),
                      let codeRange = Range(match.range(at: 1), in: text)
                else { continue }
                rebuilt += text[lastEnd..<full.lowerBound]
                let code = String(text[codeRange])
                let value: UInt32?
                if code.hasPrefix("x") || code.hasPrefix("X") {
                    value = UInt32(code.dropFirst(), radix: 16)
                } else {
                    value = UInt32(code)
                }
                if let value = value, let scalar = UnicodeScalar(value) {
                    rebuilt += String(Character(scalar))
                }
                lastEnd = full.upperBound
            }
            rebuilt += text[lastEnd...]
            text = rebuilt
        }
        // Espaços repetidos e linhas em branco
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ",
                                         options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n",
                                         options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Cartão do texto diário (tela inicial)

struct DailyTextCard: View {
    @StateObject private var store = DailyTextStore()
    @State private var dayOffset = 0
    @State private var expanded = false
    @State private var webSheet: WebSheet? = nil

    private var date: Date {
        Calendar.current.date(byAdding: .day, value: dayOffset, to: Date())
            ?? Date()
    }
    private var entry: DailyTextEntry? { store.entry(for: date) }
    private var isLoading: Bool {
        store.loadingKey == DailyTextStore.key(for: date)
    }
    private var failed: Bool {
        store.failedKeys.contains(DailyTextStore.key(for: date))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Texto diário", systemImage: "sun.max.fill")
                    .font(.headline)
                Spacer()
                Button {
                    dayOffset -= 1
                    expanded = false
                } label: {
                    Image(systemName: "chevron.left")
                }
                Button {
                    if dayOffset < 0 { dayOffset += 1 }
                    expanded = false
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(dayOffset >= 0)
            }
            Text(entry?.heading.isEmpty == false
                 ? entry!.heading
                 : dayFormatter.string(from: date).capitalized)
                .foregroundColor(.secondary)

            if let entry = entry {
                Text(entry.scripture)
                    .italic()
                Text(expanded ? entry.comment : preview(entry.comment))
                    .foregroundColor(.primary.opacity(0.9))
                if entry.comment.count > 280 {
                    Button(expanded ? "Mostrar menos" : "Ler comentário completo") {
                        expanded.toggle()
                    }
                    .font(.footnote)
                }
            } else if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Buscando o texto de hoje na Biblioteca On-line…")
                        .foregroundColor(.secondary)
                }
            } else if failed {
                Text("Não consegui carregar o texto agora (sem internet?). Ele fica guardado no aparelho depois da primeira leitura.")
                    .foregroundColor(.secondary)
                Button("Tentar de novo") { store.load(date: date, force: true) }
                    .font(.footnote)
            }

            HStack(spacing: 12) {
                Button {
                    webSheet = WebSheet(url: JWLinks.dailyTextWeb(date: date),
                                        title: "Texto diário")
                } label: {
                    Label("Biblioteca On-line", systemImage: "book.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    JWLinks.openJWLibraryDailyText(date: date)
                } label: {
                    Label("JW Library", systemImage: "arrow.up.forward.app.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Text("Fonte: Biblioteca On-line das Testemunhas de Jeová (wol.jw.org), buscado na hora e guardado só neste aparelho pra leitura offline.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
        .onAppear { store.load(date: date) }
        .onChange(of: dayOffset) { _, _ in store.load(date: date) }
        .sheet(item: $webSheet) { sheet in
            NavigationStack {
                SafariView(url: sheet.url)
                    .navigationTitle(sheet.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func preview(_ comment: String) -> String {
        if comment.count <= 280 { return comment }
        return String(comment.prefix(280)) + "…"
    }
}
