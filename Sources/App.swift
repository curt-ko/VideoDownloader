import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    // 按紅色叉叉只關視窗、App 繼續在背景跑（下載不中斷），⌘Q 或 Dock「結束」才真的退出
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // 第一次開啟時提醒使用範圍
    func applicationDidFinishLaunching(_ notification: Notification) {
        let key = "didShowUsageNotice"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "使用前提醒"
            alert.informativeText = """
            請只下載你自己的作品、已取得授權的內容，或法律允許你個人保存的內容。

            下載的影片請不要重新上傳、散布或拿來營利。各平台的服務條款可能不允許下載，使用登入狀態下載也可能影響你的帳號。
            """
            alert.addButton(withTitle: "我了解")
            alert.runModal()
            UserDefaults.standard.set(true, forKey: key)
        }
    }
}

@main
struct VideoDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = DownloaderModel()

    var body: some Scene {
        Window("影片下載器", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 560, minHeight: 380)
        }
        .defaultSize(width: 680, height: 460)
        .windowToolbarStyle(.unified(showsTitle: true))

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

// MARK: - Model

enum JobStatus { case waiting, downloading, converting, done, failed, cancelled }

struct QualityOption: Identifiable, Equatable {
    let id: String      // "original" 或短邊高度，例如 "1080"
    let label: String
    let hint: String
}

enum ProbeState: Equatable { case idle, loading, ready, failed, drive }

/// YouTube 播放清單／合輯連結
struct PlaylistLink: Equatable {
    let listID: String
    let videoID: String?      // 連結指定的那支影片；純播放清單連結沒有

    /// 下載整個清單用的網址
    var fullURL: String {
        if let v = videoID { return "https://www.youtube.com/watch?v=\(v)&list=\(listID)" }
        return "https://www.youtube.com/playlist?list=\(listID)"
    }
    var isMix: Bool { listID.hasPrefix("RD") }
}

struct Job: Identifiable {
    let id = UUID()
    let url: String
    var quality: String = "original"
    var resultInfo: String = ""   // 例如「4K・H.264」
    var playlistMode: String = "single"   // single | playlist | first
    var playlistProgress: String = ""     // 例如「第 3／25 支」
    var status: JobStatus = .waiting
    var progress: Double = 0
    var title: String = ""
    var files: [String] = []
    var message: String = ""
}

/// 把 Pipe 讀到的資料切成一行一行（\n 或 \r 都算換行）
final class LineReader {
    private var buffer = Data()
    func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let i = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let lineData = Data(buffer[buffer.startIndex..<i])
            buffer.removeSubrange(buffer.startIndex...i)
            if let s = String(data: lineData, encoding: .utf8) {
                let t = s.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { lines.append(t) }
            }
        }
        return lines
    }
}

final class DownloaderModel: ObservableObject {
    @Published var jobs: [Job] = [] {
        didSet { updateDockBadge() }
    }
    @Published var log: String = ""
    @Published var playSound: Bool {
        didSet { UserDefaults.standard.set(playSound, forKey: "playSound") }
    }

    // MARK: 畫質

    /// 4K、2K、1080p…（以短邊計算，直式影片也適用）
    static func resLabel(_ side: Int) -> String {
        if side >= 4320 { return "8K" }
        if side >= 2160 { return "4K" }
        if side >= 1440 { return "2K" }
        return "\(side)p"
    }

    static func qualityName(_ id: String) -> String {
        if id == "original" { return "原始畫質" }
        if let h = Int(id) { return resLabel(h) }
        return id
    }

    static func codecName(_ vcodec: String) -> String {
        let v = vcodec.lowercased()
        if v.hasPrefix("avc") || v.hasPrefix("h264") { return "H.264" }
        if v.hasPrefix("vp09") || v.hasPrefix("vp9") { return "VP9" }
        if v.hasPrefix("av01") || v.hasPrefix("av1") { return "AV1" }
        if v.hasPrefix("hev") || v.hasPrefix("hvc") || v.hasPrefix("h265") { return "HEVC" }
        return vcodec.split(separator: ".").first.map { String($0).uppercased() } ?? vcodec
    }

    /// 從 yt-dlp 的 JSON 整理出這支影片可選的畫質
    static func parseOptions(_ data: Data) -> [QualityOption]? {
        guard let text = String(data: data, encoding: .utf8),
              let line = text.split(separator: "\n").first,
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        var sides = Set<Int>()
        var best = 0
        var bestCodec = ""
        for f in (obj["formats"] as? [[String: Any]]) ?? [] {
            let vcodec = f["vcodec"] as? String ?? ""
            if vcodec == "none" { continue }
            guard let w = (f["width"] as? NSNumber)?.intValue,
                  let h = (f["height"] as? NSNumber)?.intValue, w > 0, h > 0 else { continue }
            let side = min(w, h)
            sides.insert(side)
            if side > best { best = side; bestCodec = vcodec }
        }
        if best == 0,
           let w = (obj["width"] as? NSNumber)?.intValue,
           let h = (obj["height"] as? NSNumber)?.intValue, w > 0, h > 0 {
            best = min(w, h)
            bestCodec = obj["vcodec"] as? String ?? ""
        }
        guard best > 0 else { return nil }

        let codec = bestCodec.isEmpty ? "" : "・\(codecName(bestCodec))"
        var opts = [QualityOption(id: "original",
                                  label: "原始（\(resLabel(best))）",
                                  hint: "最高畫質\(codec)，保留原本編碼，不轉檔")]
        for std in [2160, 1440, 1080, 720] where std < best {
            if sides.contains(where: { abs($0 - std) <= std / 20 }) {
                opts.append(QualityOption(id: String(std), label: resLabel(std),
                                          hint: "\(resLabel(std))，轉成 H.264，剪輯軟體直接開"))
            }
        }
        return opts
    }

    static let fallbackOptions: [QualityOption] = [
        QualityOption(id: "original", label: "原始", hint: "讀不到畫質清單・最高畫質，保留原本編碼"),
        QualityOption(id: "1080", label: "1080p", hint: "讀不到畫質清單・最高 1080p，H.264"),
        QualityOption(id: "720", label: "720p", hint: "讀不到畫質清單・最高 720p，H.264"),
    ]

    static let browsers: [(id: String, name: String)] = [
        ("chrome", "Chrome"), ("safari", "Safari"), ("firefox", "Firefox"),
        ("edge", "Edge"), ("brave", "Brave"), ("none", "不使用登入")
    ]

    var activeCount: Int {
        jobs.filter { [JobStatus.waiting, .downloading, .converting].contains($0.status) }.count
    }
    var hasFinished: Bool {
        jobs.contains { [JobStatus.done, .failed, .cancelled].contains($0.status) }
    }

    private func updateDockBadge() {
        let n = activeCount
        NSApp?.dockTile.badgeLabel = n > 0 ? "\(n)" : nil
    }
    @Published var saveDir: URL {
        didSet { UserDefaults.standard.set(saveDir.path, forKey: "saveDir") }
    }
    @Published var browser: String {
        didSet { UserDefaults.standard.set(browser, forKey: "browser") }
    }
    @Published var quality: String = "original"
    @Published var probeState: ProbeState = .idle
    @Published var options: [QualityOption] = []
    @Published var playlist: PlaylistLink? = nil
    @Published var downloadAll = false
    @Published var playlistCount: Int? = nil
    @Published var countingPlaylist = false
    private var lastRaw = ""
    private var countProcess: Process?

    var playlistAllLabel: String {
        let name = playlist?.isMix == true ? "整個合輯" : "整個清單"
        if let n = playlistCount { return "\(name)（\(n) 支）" }
        return countingPlaylist ? "\(name)（計算中）" : name
    }
    private var probeURL = ""
    private var probeProcess: Process?

    var currentHint: String {
        let hint = options.first { $0.id == quality }?.hint ?? ""
        return hint
    }

    private var process: Process?
    private var currentID: UUID?
    private var currentStart = Date()

    init() {
        let d = UserDefaults.standard
        if let p = d.string(forKey: "saveDir") {
            saveDir = URL(fileURLWithPath: p)
        } else {
            saveDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        browser = d.string(forKey: "browser") ?? "chrome"
        playSound = d.object(forKey: "playSound") as? Bool ?? true
    }

    /// YouTube 合輯（list=RD + 影片 ID，沒有 v=）→ 改成那支影片本身
    static func normalize(_ url: String) -> String {
        guard var c = URLComponents(string: url),
              let host = c.host?.lowercased(), host.contains("youtube.com") else { return url }
        let items = c.queryItems ?? []
        let hasVideo = items.contains { $0.name == "v" }
        if !hasVideo, let list = items.first(where: { $0.name == "list" })?.value,
           list.hasPrefix("RD"), list.count == 13 {
            let vid = String(list.dropFirst(2))
            c.host = "www.youtube.com"
            c.path = "/watch"
            c.queryItems = [URLQueryItem(name: "v", value: vid)]
            return c.string ?? url
        }
        return url
    }

    /// 只有播放清單、沒有指定影片的連結
    static func isPlaylistOnly(_ url: String) -> Bool {
        guard let c = URLComponents(string: url),
              let host = c.host?.lowercased(), host.contains("youtube.com") else { return false }
        let items = c.queryItems ?? []
        return items.contains { $0.name == "list" } && !items.contains { $0.name == "v" }
    }

    /// 從原始連結讀出播放清單資訊
    static func playlistLink(for raw: String) -> PlaylistLink? {
        guard let c = URLComponents(string: raw),
              let host = c.host?.lowercased(),
              host.contains("youtube.com") || host.contains("youtu.be") else { return nil }
        let items = c.queryItems ?? []
        guard let list = items.first(where: { $0.name == "list" })?.value, !list.isEmpty else { return nil }
        var vid = items.first(where: { $0.name == "v" })?.value
        if vid == nil, host.contains("youtu.be") {
            let p = c.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !p.isEmpty { vid = p }
        }
        if vid == nil, list.hasPrefix("RD"), list.count == 13 { vid = String(list.dropFirst(2)) }
        return PlaylistLink(listID: list, videoID: vid)
    }

    static func rawURLs(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
    }

    static func extractURLs(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map(String.init)
            .filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
            .map { normalize($0) }
    }

    /// 輸入框的連結一變，就去讀這支影片有哪些畫質
    func probe(text: String) {
        let raw = Self.rawURLs(text).first ?? ""
        if raw != lastRaw {
            lastRaw = raw
            countProcess?.terminate()
            countProcess = nil
            playlistCount = nil
            countingPlaylist = false
            playlist = Self.playlistLink(for: raw)
            downloadAll = (playlist != nil && playlist?.videoID == nil)
            if let pl = playlist { countPlaylist(pl) }
        }
        guard let url = Self.extractURLs(text).first else {
            probeURL = ""
            probeProcess?.terminate()
            probeProcess = nil
            probeState = .idle
            options = []
            quality = "original"
            return
        }
        if url == probeURL { return }
        probeURL = url
        probeProcess?.terminate()
        probeProcess = nil

        if url.contains("drive.google.com") || url.contains("docs.google.com") || url.contains("drive.usercontent.google.com") {
            probeState = .drive
            options = []
            quality = "original"
            return
        }
        guard let script = Bundle.main.path(forResource: "probe", ofType: "sh") else {
            useFallback(); return
        }
        probeState = .loading
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script, url, browser]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        probeProcess = p
        do { try p.run() } catch { useFallback(); return }

        // 30 秒還讀不到就放棄，改用預設選項
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self, self.probeURL == url, self.probeState == .loading else { return }
            self.probeProcess?.terminate()
            self.probeProcess = nil
            self.useFallback()
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let opts = DownloaderModel.parseOptions(data)
            DispatchQueue.main.async {
                guard let self = self, self.probeURL == url, self.probeState == .loading else { return }
                self.probeProcess = nil
                if let opts = opts {
                    self.options = opts
                    self.probeState = .ready
                    if !opts.contains(where: { $0.id == self.quality }) { self.quality = "original" }
                } else {
                    self.useFallback()
                }
            }
        }
    }

    private func useFallback() {
        options = Self.fallbackOptions
        probeState = .failed
        if !options.contains(where: { $0.id == quality }) { quality = "original" }
    }

    /// 背景計算清單有幾支影片
    private func countPlaylist(_ pl: PlaylistLink) {
        guard let script = Bundle.main.path(forResource: "probe", ofType: "sh") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script, pl.fullURL, browser, "count"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        countProcess = p
        countingPlaylist = true
        do { try p.run() } catch { countingPlaylist = false; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in
            guard let self = self, self.playlist == pl, self.countingPlaylist else { return }
            self.countProcess?.terminate()
            self.countingPlaylist = false
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            var n: Int? = nil
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let entries = obj["entries"] as? [Any], !entries.isEmpty { n = entries.count }
                else if let c = (obj["playlist_count"] as? NSNumber)?.intValue { n = c }
            }
            DispatchQueue.main.async {
                guard let self = self, self.playlist == pl else { return }
                self.countProcess = nil
                self.countingPlaylist = false
                self.playlistCount = n
            }
        }
    }

    @discardableResult
    func add(_ text: String) -> Bool {
        let raws = Self.rawURLs(text)
        guard !raws.isEmpty else {
            appendLog("⚠️ 沒有找到連結：\(text)")
            return false
        }
        for raw in raws {
            if let pl = Self.playlistLink(for: raw) {
                if downloadAll {
                    jobs.append(Job(url: pl.fullURL, quality: quality, playlistMode: "playlist"))
                } else if pl.videoID == nil {
                    jobs.append(Job(url: pl.fullURL, quality: quality, playlistMode: "first"))
                } else {
                    jobs.append(Job(url: Self.normalize(raw), quality: quality))
                }
            } else {
                jobs.append(Job(url: Self.normalize(raw), quality: quality))
            }
        }
        runNext()
        return true
    }

    private func index(of id: UUID) -> Int? { jobs.firstIndex { $0.id == id } }

    func runNext() {
        guard process == nil,
              let i = jobs.firstIndex(where: { $0.status == .waiting }) else { return }
        guard let script = Bundle.main.path(forResource: "download", ofType: "sh") else {
            appendLog("❌ App 內找不到 download.sh，請重新安裝")
            return
        }
        let id = jobs[i].id
        jobs[i].status = .downloading
        jobs[i].progress = 0
        currentID = id
        currentStart = Date()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script, jobs[i].url, saveDir.path, browser, jobs[i].quality, jobs[i].playlistMode]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice

        let reader = LineReader()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            let lines = reader.feed(data)
            guard !lines.isEmpty else { return }
            DispatchQueue.main.async {
                for l in lines { self?.handle(line: l, id: id) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            // 稍等一下，讓最後幾行輸出先處理完
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self?.finish(id: id, code: code)
            }
        }

        do {
            try p.run()
            process = p
        } catch {
            jobs[i].status = .failed
            jobs[i].message = error.localizedDescription
            currentID = nil
            runNext()
        }
    }

    private func handle(line: String, id: UUID) {
        guard let i = index(of: id) else { return }

        // 清單進度：[download] Downloading item 3 of 25
        if let r = line.range(of: "Downloading item ") {
            let parts = line[r.upperBound...].split(separator: " ")
            if parts.count >= 3, let a = Int(parts[0]), let b = Int(parts[2]) {
                jobs[i].playlistProgress = "第 \(a)／\(b) 支"
                jobs[i].progress = 0
            }
        }
        // 進度：[download]  45.3% of ...
        if line.hasPrefix("[download]") {
            let rest = line.dropFirst("[download]".count).trimmingCharacters(in: .whitespaces)
            if let pctEnd = rest.firstIndex(of: "%"), let v = Double(rest[..<pctEnd]) {
                jobs[i].progress = v / 100
                return   // 進度行不寫進記錄，避免洗版
            }
            if let r = line.range(of: "Destination: ") {
                let name = (String(line[r.upperBound...]) as NSString).lastPathComponent
                if jobs[i].title.isEmpty { jobs[i].title = name }
            }
        }
        if line.hasPrefix("INFO:") {   // INFO:codec,寬,高
            let parts = line.dropFirst(5).split(separator: ",").map(String.init)
            if parts.count >= 3, let h = Int(parts[2]) {
                let res = h >= 2160 ? "4K" : (h >= 1440 ? "2K" : "\(h)p")
                let codec = parts[0] == "h264" ? "H.264" : parts[0].uppercased()
                jobs[i].resultInfo = "\(res)・\(codec)"
            }
            return
        }
        if line.hasPrefix("FILE:") {
            let path = String(line.dropFirst(5))
            jobs[i].files.append(path)
            jobs[i].title = (path as NSString).lastPathComponent
            return
        }
        if line.hasPrefix("🔄") { jobs[i].status = .converting }
        if line.hasPrefix("ERROR") {
            jobs[i].message = line          // 顯示 yt-dlp 的真正錯誤原因
        } else if line.hasPrefix("❌") && !jobs[i].message.hasPrefix("ERROR") {
            jobs[i].message = line
        }
        appendLog(line)
    }

    private func finish(id: UUID, code: Int32) {
        process = nil
        currentID = nil
        if let i = index(of: id) {
            if jobs[i].status == .cancelled {
                removePartialFiles(since: currentStart)
            } else if code == 0 {
                jobs[i].status = .done
                jobs[i].progress = 1
                if playSound { NSSound(named: "Glass")?.play() }
            } else {
                jobs[i].status = .failed
                if jobs[i].message.isEmpty {
                    jobs[i].message = "下載失敗，展開下方「詳細記錄」看原因"
                }
            }
        }
        runNext()
    }

    /// 取消後清掉這次下載留下的暫存檔（.part / .ytdl），不動其他檔案
    private func removePartialFiles(since start: Date) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: saveDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for url in items where ["part", "ytdl"].contains(url.pathExtension) {
            let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if mod >= start.addingTimeInterval(-5) {
                try? fm.removeItem(at: url)
            }
        }
    }

    func cancel(_ id: UUID) {
        guard let i = index(of: id) else { return }
        if currentID == id, let p = process {
            jobs[i].status = .cancelled
            // 先結束子程序（yt-dlp / ffmpeg），再結束 zsh
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-TERM", "-P", String(p.processIdentifier)]
            try? killer.run()
            killer.waitUntilExit()
            p.terminate()
        } else if jobs[i].status == .waiting {
            jobs[i].status = .cancelled
        }
    }

    func retry(_ id: UUID) {
        guard let i = index(of: id) else { return }
        jobs[i].status = .waiting
        jobs[i].progress = 0
        jobs[i].message = ""
        jobs[i].files = []
        jobs[i].resultInfo = ""
        runNext()
    }

    func clearFinished() {
        jobs.removeAll { [JobStatus.done, .failed, .cancelled].contains($0.status) }
    }

    func reveal(_ job: Job) {
        let urls = job.files.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if urls.isEmpty {
            NSWorkspace.shared.open(saveDir)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = saveDir
        panel.prompt = "選擇"
        if panel.runModal() == .OK, let url = panel.url {
            saveDir = url
        }
    }

    func appendLog(_ line: String) {
        log += line + "\n"
        if log.count > 80_000 { log = String(log.suffix(50_000)) }
    }
}

// MARK: - Views

/// 介面狀態（不用 @State，命令列工具沒有 SwiftUI macro 外掛也能編譯）
final class ContentState: ObservableObject {
    @Published var input = ""
    @Published var lastClip = ""
    @Published var dropTargeted = false
    @Published var showLog = false
}

final class HoverState: ObservableObject {
    @Published var hovering = false
}

struct ContentView: View {
    @EnvironmentObject var model: DownloaderModel
    @StateObject private var ui = ContentState()
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            inputBar
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider()

            Group {
                if model.jobs.isEmpty {
                    EmptyStateView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(model.jobs) { job in
                            JobRow(job: job)
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .overlay {
                if ui.dropTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(Color.accentColor.opacity(0.06))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }

            if ui.showLog {
                Divider()
                LogPanel()
                    .frame(height: 160)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: ui.showLog)
        .navigationTitle("影片下載器")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    NSWorkspace.shared.open(model.saveDir)
                } label: {
                    Label("打開下載資料夾", systemImage: "folder")
                }
                .help("打開下載資料夾")

                Button {
                    model.clearFinished()
                } label: {
                    Label("清除已完成", systemImage: "eraser")
                }
                .help("把已完成、失敗和取消的項目從清單移除（不會刪檔案）")
                .disabled(!model.hasFinished)

                Toggle(isOn: $ui.showLog) {
                    Label("詳細記錄", systemImage: "text.alignleft")
                }
                .help("顯示 yt-dlp 的詳細記錄")
            }
        }
        .onDrop(of: [UTType.url, UTType.plainText], isTargeted: $ui.dropTargeted) { providers in
            handleDrop(providers)
        }
        .onChange(of: ui.input) { text in
            model.probe(text: text)
        }
        .onAppear {
            inputFocused = true
            autofill()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            autofill()
        }
    }

    private var subtitle: String {
        let n = model.activeCount
        if n > 0 { return "\(n) 個項目進行中" }
        return "儲存到「\(FileManager.default.displayName(atPath: model.saveDir.path))」"
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            linkRow
            qualityRow
            if let pl = model.playlist {
                playlistRow(pl)
            }
        }
    }

    // 清單：貼上播放清單／合輯連結時，選只下載一支或整個清單
    private func playlistRow(_ pl: PlaylistLink) -> some View {
        HStack(spacing: 10) {
            Text(pl.isMix ? "合輯" : "清單")
                .font(.callout)
                .foregroundStyle(.secondary)
            Picker("清單", selection: $model.downloadAll) {
                Text(pl.videoID == nil ? "只下載第一支" : "只下載這一支").tag(false)
                Text(model.playlistAllLabel).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if model.downloadAll {
                Text("會依序下載每一支影片")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    // 畫質：貼上連結後，列出這支影片實際有的畫質
    private var qualityRow: some View {
        HStack(spacing: 10) {
            Text("畫質")
                .font(.callout)
                .foregroundStyle(.secondary)
            switch model.probeState {
            case .idle:
                Text("貼上連結後，會列出這支影片可以選的畫質")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .loading:
                ProgressView().controlSize(.small)
                Text("讀取可用畫質…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .drive:
                Text("Google Drive：直接下載原始檔")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .ready, .failed:
                Picker("畫質", selection: $model.quality) {
                    ForEach(model.options) { o in
                        Text(o.label).tag(o.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text(model.currentHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    private var linkRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                TextField("貼上影片連結", text: $ui.input)
                    .textFieldStyle(.plain)
                    .focused($inputFocused)
                    .onSubmit(submit)
                if !ui.input.isEmpty {
                    Button {
                        ui.input = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .help("清除")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(inputFocused ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor),
                                  lineWidth: inputFocused ? 2 : 1)
            )

            Button("下載", action: submit)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(ui.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func submit() {
        let text = ui.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if model.add(text) { ui.input = "" }
    }

    /// 切回 App 時，如果剪貼簿裡有新的連結，自動填進輸入框
    private func autofill() {
        guard ui.input.isEmpty,
              let s = NSPasteboard.general.string(forType: .string),
              s != ui.lastClip else { return }
        let urls = DownloaderModel.extractURLs(s)
        guard !urls.isEmpty,
              !model.jobs.contains(where: { urls.contains($0.url) }) else { return }
        ui.lastClip = s
        ui.input = urls.joined(separator: " ")
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for p in providers {
            if p.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let u = url {
                        DispatchQueue.main.async { model.add(u.absoluteString) }
                    }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                handled = true
                _ = p.loadObject(ofClass: String.self) { s, _ in
                    if let s = s {
                        DispatchQueue.main.async { model.add(s) }
                    }
                }
            }
        }
        return handled
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 52, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text("貼上連結開始下載")
                .font(.title3.weight(.semibold))
            Text("支援 Instagram、YouTube、Bilibili、Facebook、X、Google Drive")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("在瀏覽器複製連結後切回來，會自動帶入；也可以直接把連結拖進視窗。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .padding()
    }
}

struct LogPanel: View {
    @EnvironmentObject var model: DownloaderModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.log.isEmpty ? "還沒有記錄" : model.log)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(model.log.isEmpty ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: model.log) { _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
    }
}

struct JobRow: View {
    let job: Job
    @EnvironmentObject var model: DownloaderModel
    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(spacing: 12) {
            statusIcon
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(job.title.isEmpty ? job.url : job.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                detail
            }

            Spacer(minLength: 8)

            actions
                .buttonStyle(.borderless)
                .font(.title3)
                .foregroundStyle(.secondary)
                .opacity(hover.hovering || job.status == .failed || job.status == .done ? 1 : 0.5)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { hover.hovering = $0 }
        .onTapGesture(count: 2) {
            if job.status == .done { model.reveal(job) }
        }
        .contextMenu {
            if job.status == .done {
                Button("在 Finder 中顯示") { model.reveal(job) }
                Divider()
            }
            Button("拷貝連結") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(job.url, forType: .string)
            }
            if job.status == .failed || job.status == .cancelled {
                Button("重試") { model.retry(job.id) }
            }
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch job.status {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.secondary)
        case .downloading, .converting:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .cancelled:
            Image(systemName: "xmark.circle").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var detail: some View {
        switch job.status {
        case .downloading:
            HStack(spacing: 8) {
                if !job.playlistProgress.isEmpty {
                    Text(job.playlistProgress)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: job.progress)
                    .controlSize(.small)
                Text("\(Int(job.progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
        case .converting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在轉成 H.264…")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .waiting:
            caption("等待中・\(DownloaderModel.qualityName(job.quality))")
        case .done:
            caption(job.files.count > 1 ? "已完成・\(job.files.count) 個檔案" : (job.resultInfo.isEmpty ? "已完成" : "已完成・\(job.resultInfo)"))
        case .failed:
            caption(job.message, color: .orange)
        case .cancelled:
            caption("已取消")
        }
    }

    private func caption(_ s: String, color: Color = .secondary) -> some View {
        Text(s).font(.caption).foregroundStyle(color).lineLimit(2)
    }

    @ViewBuilder private var actions: some View {
        switch job.status {
        case .waiting, .downloading, .converting:
            Button { model.cancel(job.id) } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .help("取消")
        case .done:
            Button { model.reveal(job) } label: {
                Image(systemName: "magnifyingglass.circle.fill")
            }
            .help("在 Finder 中顯示")
        case .failed, .cancelled:
            Button { model.retry(job.id) } label: {
                Image(systemName: "arrow.clockwise.circle.fill")
            }
            .help("重試")
        }
    }
}

// MARK: - 設定視窗（⌘,）

struct SettingsView: View {
    @EnvironmentObject var model: DownloaderModel

    var body: some View {
        Form {
            Section {
                LabeledContent("儲存位置") {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: model.saveDir.path))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(FileManager.default.displayName(atPath: model.saveDir.path))
                            .help(model.saveDir.path)
                        Button("更改…") { model.chooseFolder() }
                    }
                }
            }

            Section {
                Picker("使用登入狀態", selection: $model.browser) {
                    ForEach(DownloaderModel.browsers, id: \.id) { b in
                        Text(b.name).tag(b.id)
                    }
                }
            } footer: {
                Text("Instagram 和 Bilibili 的高畫質需要登入。App 會讀取所選瀏覽器的登入狀態，不會儲存你的帳號密碼。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("下載完成時播放音效", isOn: $model.playSound)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
