import AppKit
import JackCore
import SwiftUI

/// The code tab: the file the agent is writing, as it writes it. It watches the folder through FSEvents (no
/// polling) and exists only while the tab is on screen, so closed it costs nothing.
@MainActor final class CodeViewModel: ObservableObject {
    struct Document: Equatable {
        var path = ""
        var text = ""
        /// 1-based lines that differ from the last commit.
        var changed: Set<Int> = []
        /// Where to scroll: the first line that just changed, nil to stay put.
        var focus: Int?
        var note: String?
    }

    let root: String
    @Published private(set) var files: [String] = []
    @Published private(set) var document = Document()
    /// Jumps to whatever file changed last; off once the user picks one.
    @Published var follow = true { didSet { if follow && !oldValue { schedule() } } }
    private var watcher: FolderWatcher?
    private var refreshing: Task<Void, Never>?
    private var again = false
    private var lastEvent: String?
    private var pinned: String?

    init(root: String) {
        self.root = Self.canonical(root)
    }

    /// Git, FSEvents and the explorer spell `/var` and `/private/var` differently.
    nonisolated static func canonical(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }

    func start() {
        guard watcher == nil else { return }
        watcher = FolderWatcher(root) { [weak self] paths in
            guard let self else { return }
            let relevant = paths.map(Self.canonical).filter { Self.isSource($0, under: self.root) }
            guard let last = relevant.last else { return }
            self.lastEvent = last
            self.schedule()
        }
        schedule()
    }

    func stop() { watcher = nil; refreshing?.cancel(); refreshing = nil }

    func show(_ path: String) {
        pinned = Self.canonical(path)
        follow = false
        schedule()
    }

    /// Build output and Git's own files change constantly and are never what the user wants to read.
    nonisolated static func isSource(_ path: String, under root: String) -> Bool {
        let relative = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count)) : path
        return !["/.git/", "/.build/", "/node_modules/", "/DerivedData/", "/build/", "/.DS_Store"].contains { (relative + "/").contains($0) }
    }

    /// The new-file line numbers of every hunk in `git diff -U0`.
    nonisolated static func changedLines(inDiff diff: String) -> Set<Int> {
        var lines: Set<Int> = []
        for row in diff.split(separator: "\n") where row.hasPrefix("@@ ") {
            guard let added = row.split(separator: " ").first(where: { $0.hasPrefix("+") }) else { continue }
            let parts = added.dropFirst().split(separator: ",")
            guard let start = Int(parts[0]) else { continue }
            let count = parts.count > 1 ? Int(parts[1]) ?? 0 : 1
            if count > 0 { lines.formUnion(start..<start + count) }
        }
        return lines
    }

    private func schedule() {
        guard refreshing == nil else { again = true; return }
        refreshing = Task { [weak self] in
            repeat {
                self?.again = false
                await self?.refresh()
            } while self?.again == true && !Task.isCancelled
            self?.refreshing = nil
        }
    }

    func refresh() async {
        let top = await Git.run(["rev-parse", "--show-toplevel"], in: root, timeout: .seconds(20))
        let repository = top.succeeded ? Self.canonical(top.output.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
        var untracked: Set<String> = []
        if let repository {
            let status = await Git.run(["status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all"], in: repository, timeout: .seconds(30))
            let changes = Git.parseStatus(status.output).files
            untracked = Set(changes.filter(\.untracked).map { repository + "/" + $0.path })
            files = changes.map { repository + "/" + $0.path }.filter { FileManager.default.fileExists(atPath: $0) }
        }
        let modified: (String) -> Date = { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date ?? .distantPast }
        let latest = repository == nil ? lastEvent : files.max { modified($0) < modified($1) }
        guard let path = follow ? latest ?? document.path.nonEmpty : pinned else { return }

        var next = Document(path: path)
        let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int ?? 0
        if size > 600_000 {
            next.note = "Archivo demasiado grande para mostrarlo aquí."
        } else if let data = FileManager.default.contents(atPath: path), !data.prefix(4000).contains(0) {
            next.text = String(decoding: data, as: UTF8.self)
        } else {
            next.note = "No es un archivo de texto."
        }
        if next.note == nil, let repository {
            if untracked.contains(path) {
                next.changed = Set(1...max(1, next.text.split(separator: "\n", omittingEmptySubsequences: false).count))
            } else {
                let diff = await Git.run(["diff", "-U0", "--no-color", "--no-ext-diff", "HEAD", "--", path], in: repository, timeout: .seconds(30), outputLimit: 600_000)
                next.changed = Self.changedLines(inDiff: diff.output)
            }
        }
        if path != document.path {
            next.focus = next.changed.min() ?? 1
        } else if next.text != document.text {
            let old = document.text.split(separator: "\n", omittingEmptySubsequences: false)
            let new = next.text.split(separator: "\n", omittingEmptySubsequences: false)
            next.focus = (zip(old, new).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(old.count, new.count)) + 1
        }
        guard next.path != document.path || next.text != document.text || next.changed != document.changed || next.note != document.note else { return }
        document = next
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let changed: ([String]) -> Void

    init(_ path: String, changed: @escaping ([String]) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().changed(paths)
        }
        stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

struct CodePanel: View {
    @StateObject private var model: CodeViewModel
    /// A file picked in the explorer.
    let requested: String?

    init(projectPath: String, requested: String? = nil) {
        _model = StateObject(wrappedValue: CodeViewModel(root: projectPath))
        self.requested = requested
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu {
                    if model.files.isEmpty { Text("Sin archivos cambiados") }
                    ForEach(model.files, id: \.self) { path in Button(relative(path)) { model.show(path) } }
                } label: {
                    Text(model.document.path.isEmpty ? "Archivos cambiados" : relative(model.document.path))
                        .lineLimit(1).truncationMode(.head)
                }
                .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !model.document.changed.isEmpty {
                    Text("\(model.document.changed.count) líneas nuevas").foregroundStyle(JackPalette.faint)
                }
                Toggle("Seguir", isOn: $model.follow).toggleStyle(.switch).controlSize(.mini)
                    .help("Salta al último archivo que cambie")
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 10).frame(height: 30)
            Rectangle().fill(JackPalette.hairline).frame(height: 1)
            if model.document.path.isEmpty || model.document.note != nil {
                Text(model.document.note ?? "Cuando cambie un archivo del proyecto aparecerá aquí.")
                    .font(.system(size: 12)).foregroundStyle(JackPalette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                CodeTextView(document: model.document)
            }
        }
        .onAppear { model.start(); if let requested { model.show(requested) } }
        .onChange(of: requested) { _, path in if let path { model.show(path) } }
        .onDisappear { model.stop() }
    }

    private func relative(_ path: String) -> String {
        path.hasPrefix(model.root + "/") ? String(path.dropFirst(model.root.count + 1)) : path
    }
}

/// One AppKit text view: it lays out only what is visible, far lighter than a SwiftUI row per line.
private struct CodeTextView: NSViewRepresentable {
    let document: CodeViewModel.Document

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.isEditable = false
        text.drawsBackground = false
        scroll.drawsBackground = false
        text.textContainerInset = NSSize(width: 6, height: 8)
        // Long lines scroll sideways instead of wrapping.
        text.isHorizontallyResizable = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.hasHorizontalScroller = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.shown != document, let text = scroll.documentView as? NSTextView else { return }
        context.coordinator.shown = document
        let (content, starts) = Self.render(document)
        text.textStorage?.setAttributedString(content)
        if let line = document.focus, starts.indices.contains(line - 1) {
            // A few lines of context above the change.
            let start = starts[max(0, line - 5)], end = starts[min(starts.count - 1, line + 12)]
            DispatchQueue.main.async { text.scrollRangeToVisible(NSRange(location: start, length: max(0, end - start))) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var shown: CodeViewModel.Document? }

    // shortcut: line numbers are part of the text, so copying includes them; an NSRulerView would fix it.
    static func render(_ document: CodeViewModel.Document) -> (NSAttributedString, [Int]) {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let result = NSMutableAttributedString()
        var starts: [Int] = []
        let lines = document.text.split(separator: "\n", omittingEmptySubsequences: false)
        let colorize = document.text.utf8.count < 200_000
        let hashComments = ["py", "sh", "zsh", "rb", "yml", "yaml", "toml"].contains((document.path as NSString).pathExtension)
        for (index, line) in lines.enumerated() {
            starts.append(result.length)
            let row = NSMutableAttributedString(string: String(format: "%5d  ", index + 1), attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
            let code = NSMutableAttributedString(string: String(line), attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            if colorize, code.length < 2_000 { highlight(code, hashComments: hashComments) }
            row.append(code)
            row.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            if document.changed.contains(index + 1) {
                row.addAttribute(.backgroundColor, value: NSColor.systemGreen.withAlphaComponent(0.18), range: NSRange(location: 0, length: row.length))
            }
            result.append(row)
        }
        return (result, starts)
    }

    private static let keywords = "func|let|var|if|else|guard|return|for|while|switch|case|struct|class|enum|protocol|extension|import|public|private|static|async|await|try|catch|throw|const|function|export|from|def|self|nil|null|true|false|fn|pub|use|type|interface|new|in"
    private static let slashSyntax = try! NSRegularExpression(pattern: "(//.*)|(\"(?:\\\\.|[^\"\\\\])*\")|\\b(\(keywords))\\b|\\b(\\d+(?:\\.\\d+)?)\\b")
    private static let hashSyntax = try! NSRegularExpression(pattern: "(#.*)|(\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*')|\\b(\(keywords))\\b|\\b(\\d+(?:\\.\\d+)?)\\b")

    private static func highlight(_ code: NSMutableAttributedString, hashComments: Bool) {
        let colors: [NSColor] = [.secondaryLabelColor, .systemOrange, .systemPurple, .systemTeal]
        for match in (hashComments ? hashSyntax : slashSyntax).matches(in: code.string, range: NSRange(location: 0, length: code.length)) {
            for group in 1...4 where match.range(at: group).location != NSNotFound {
                code.addAttribute(.foregroundColor, value: colors[group - 1], range: match.range(at: group))
            }
        }
    }
}
