import Cocoa
import ScreenCaptureKit
import Vision
import FoundationModels

private func axAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

// Walk once. A secure field may expose a child as the focused or hit-tested element.
private func selectionPath(_ element: AXUIElement) -> [AXUIElement]? {
    var path = [AXUIElement]()
    var target = element
    for _ in 0..<8 {
        AXUIElementSetMessagingTimeout(target, 0.12)
        let role = axAttribute(target, kAXRoleAttribute) as? String
        if role == "AXSecureTextField" || axAttribute(target, kAXSubroleAttribute) as? String == "AXSecureTextField" { return nil }
        if role == kAXWindowRole || role == kAXApplicationRole { break }
        path.append(target)
        guard let parent = axAttribute(target, kAXParentAttribute),
              CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        target = parent as! AXUIElement
    }
    return path
}

struct TextSelection: Equatable {
    let pid: pid_t
    let element: AXUIElement
    let rangeLocation: Int?
    let rangeLength: Int
    let markerRange: CFTypeRef?
    let text: String

    static func == (lhs: TextSelection, rhs: TextSelection) -> Bool {
        guard lhs.pid == rhs.pid,
              CFEqual(lhs.element, rhs.element),
              lhs.rangeLocation == rhs.rangeLocation,
              lhs.rangeLength == rhs.rangeLength,
              lhs.text == rhs.text else { return false }
        switch (lhs.markerRange, rhs.markerRange) {
        case (nil, nil): return true
        case let (a?, b?): return CFEqual(a, b)
        default: return false
        }
    }
}

private func isTextInputRole(_ role: String?) -> Bool {
    role == kAXTextFieldRole || role == kAXTextAreaRole || role == "AXSearchField" || role == kAXComboBoxRole
}

func noteSourcePID(_ reported: pid_t, fallback: @autoclosure () -> pid_t) -> pid_t? {
    let pid = reported > 0 ? reported : fallback()
    return pid > 0 ? pid : nil
}

// Launch Services can return a record whose processIdentifier is -1 (seen with TextEdit
// on macOS 27). Accessibility rejects every call for that pid, so find the real process
// from the element under the pointer or the app's frontmost window.
func axPID(_ app: NSRunningApplication, at point: NSPoint? = nil) -> pid_t {
    guard app.processIdentifier <= 0, let name = app.localizedName,
          let top = NSScreen.screens.first?.frame.maxY else { return app.processIdentifier }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let owners = windows.compactMap { w -> pid_t? in
        guard w["kCGWindowOwnerName"] as? String == name, w["kCGWindowLayer"] as? Int == 0 else { return nil }
        return w["kCGWindowOwnerPID"] as? pid_t
    }
    let p = point ?? NSEvent.mouseLocation
    var hit: AXUIElement?, owner: pid_t = 0
    if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(top - p.y), &hit) == .success,
       let hit, AXUIElementGetPid(hit, &owner) == .success, owners.contains(owner) { return owner }
    return owners.first ?? app.processIdentifier
}

func currentTextSelection(_ app: NSRunningApplication, at point: NSPoint? = nil, fallback: NSPoint? = nil) -> TextSelection? {
    guard AXIsProcessTrusted(), app != .current else { return nil }
    let pid = axPID(app, at: point ?? fallback)
    let ax = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(ax, 0.15)
    var visited = Set<AXUIElement>()
    if let focused = axAttribute(ax, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() {
        guard let path = selectionPath(focused as! AXUIElement) else { return nil }
        if let found = selection(in: path, pid: pid, visited: &visited) { return found }
    }
    // Documents and embedded web views can expose a selection only at the pointer.
    if let top = NSScreen.screens.first?.frame.maxY {
        for candidate in [point, fallback].compactMap({ $0 }) {
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(ax, Float(candidate.x), Float(top - candidate.y), &hit) == .success,
               let hit, let path = selectionPath(hit),
               let found = selection(in: path, pid: pid, visited: &visited) {
                return found
            }
        }
    }
    return nil
}

// Chromium browsers and Electron apps hide their web text from Accessibility until a
// client asks: Chromium answers to AXEnhancedUserInterface, Electron to AXManualAccessibility.
// Margin holds the switch only while it can capture in that app: from the moment the app
// comes forward (or a press in it) while the bubble is on, until another app comes forward,
// the bubble is turned off or Margin quits. Then it puts back the value it found, so the app
// stops paying for a full accessibility tree and Chrome's window animations are left alone.
// Chrome waits about two seconds before honouring the switch, so turning it on only at the
// highlight would miss the first highlight; the same delay makes a shorter hold pointless.
// It never turns the switch off while VoiceOver runs. Main thread only.
final class TextAccess {
    static let shared = TextAccess()
    static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium", "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
        "company.thebrowser.Browser", "company.thebrowser.dia", "com.brave.Browser", "com.brave.Browser.beta",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "ai.perplexity.comet"]
    // How long the switch stays on after the last read once the app is no longer in front.
    let hold: TimeInterval = 8

    private struct Lease { let attribute: String; let element: AXUIElement; let restore: Bool; let since: Date; var until: Date }
    private var leases: [pid_t: Lease] = [:]
    private var electron: [String: Bool] = [:]
    private var timer: Timer?

    func attribute(for app: NSRunningApplication) -> String? {
        if Self.chromium.contains(app.bundleIdentifier ?? "") { return "AXEnhancedUserInterface" }
        guard let url = app.bundleURL else { return nil }
        let found = electron[url.path] ?? FileManager.default.fileExists(
            atPath: url.appending(path: "Contents/Frameworks/Electron Framework.framework").path)
        electron[url.path] = found
        return found ? "AXManualAccessibility" : nil
    }

    // Turns text access on if the app needs it. True when it was off until now,
    // so the app may still be building its tree.
    @discardableResult func begin(_ app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted(), app != .current, let name = attribute(for: app) else { return false }
        let pid = axPID(app)
        guard pid > 0 else { return false }
        if var lease = leases[pid] {
            lease.until = Date() + hold
            leases[pid] = lease
            // An app that was still launching can drop the switch; set it again.
            if lease.restore, (axAttribute(lease.element, name) as? Bool) != true {
                AXUIElementSetAttributeValue(lease.element, name as CFString, kCFBooleanTrue)
                leases[pid] = Lease(attribute: name, element: lease.element, restore: true, since: Date(), until: lease.until)
                return true
            }
            return Date().timeIntervalSince(lease.since) < 0.3 && lease.restore
        }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.12)
        let wasOn = (axAttribute(ax, name) as? Bool) == true
        if !wasOn { AXUIElementSetAttributeValue(ax, name as CFString, kCFBooleanTrue) }
        leases[pid] = Lease(attribute: name, element: ax, restore: !wasOn, since: Date(), until: Date() + hold)
        schedule()
        return !wasOn
    }

    // Reads through the switch. When it was just turned on, retry briefly while the tree builds.
    func read<T>(_ app: NSRunningApplication, _ body: () -> T?) -> T? {
        let fresh = begin(app)
        var result = body()
        if result == nil && fresh {
            for _ in 0..<3 {
                usleep(60_000)
                result = body()
                if result != nil { break }
            }
        }
        if attribute(for: app) != nil, var lease = leases[axPID(app)] {
            lease.until = Date() + hold
            leases[axPID(app)] = lease
        }
        return result
    }

    // Another app came forward: give back the switch everywhere else now.
    func activated(_ app: NSRunningApplication) {
        let keep = axPID(app)
        for pid in leases.keys where pid != keep { end(pid) }
        schedule()
    }

    func endAll() { for pid in Array(leases.keys) { end(pid) } }

    private func end(_ pid: pid_t) {
        guard let lease = leases.removeValue(forKey: pid) else { return }
        if lease.restore && !NSWorkspace.shared.isVoiceOverEnabled {
            AXUIElementSetAttributeValue(lease.element, lease.attribute as CFString, kCFBooleanFalse)
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        // The front app's switch ends when another app comes forward, not on a timer.
        let front = NSWorkspace.shared.frontmostApplication.map { axPID($0) }
        guard let next = leases.filter({ $0.key != front }).map(\.value.until).min() else { return }
        timer = Timer.scheduledTimer(withTimeInterval: max(0.05, next.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            let front = NSWorkspace.shared.frontmostApplication.map { axPID($0) }
            for (pid, lease) in self.leases where lease.until <= now && pid != front { self.end(pid) }
            self.schedule()
        }
    }

    // For tests and diagnostics: is the switch held for this app?
    func holding(_ app: NSRunningApplication) -> Bool { leases[axPID(app)] != nil }
}

// Some apps draw a highlight that Accessibility cannot read: SwiftUI selectable text
// exposes no selection attributes, and an app's AX can stop answering altogether.
// A drag or multi-click over text there still earns the bubble; clicking it copies.
func unreadableHighlight(_ app: NSRunningApplication, points: [NSPoint]) -> Bool {
    guard AXIsProcessTrusted(), app != .current, let top = NSScreen.screens.first?.frame.maxY else { return false }
    let pid = axPID(app, at: points.first)
    let ax = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(ax, 0.15)
    let textRoles: Set<String> = [kAXStaticTextRole, kAXTextAreaRole, kAXTextFieldRole, "AXHeading", "AXLink"]
    for point in points {
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(top - point.y), &hit)
        if status == .success, let hit {
            AXUIElementSetMessagingTimeout(hit, 0.12)
            guard textRoles.contains(axAttribute(hit, kAXRoleAttribute) as? String ?? ""),
                  axAttribute(hit, kAXSubroleAttribute) as? String != "AXSecureTextField" else { continue }
            // If anything on the path can report a selection, AX already answered: nothing is selected.
            var element = hit, reportable = false
            for _ in 0..<8 {
                var names: CFArray?
                AXUIElementCopyAttributeNames(element, &names)
                let list = names as? [String] ?? []
                if list.contains(kAXSelectedTextRangeAttribute) || list.contains("AXSelectedTextMarkerRange") { reportable = true; break }
                guard let parent = axAttribute(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                element = parent as! AXUIElement
            }
            if !reportable { return true }
        } else if status != .noValue && status != .success {
            // The app's AX is not answering. Allow it, but never for a title-bar drag.
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let y = top - point.y
            let inBody = windows.contains { w in
                guard w["kCGWindowOwnerPID"] as? Int32 == pid, w["kCGWindowLayer"] as? Int == 0,
                      let b = w["kCGWindowBounds"] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
                return r.contains(CGPoint(x: point.x, y: y)) && y > r.minY + 32
            }
            if inBody { return true }
        }
    }
    return false
}

func selectedText(_ app: NSRunningApplication, at point:NSPoint? = nil) -> String {
    TextAccess.shared.read(app) { currentTextSelection(app, at: point) }?.text ?? ""
}

private func selection(in path:[AXUIElement], pid: pid_t, visited:inout Set<AXUIElement>) -> TextSelection? {
    func excerpt(_ value:CFTypeRef?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return String(text.prefix(2400))
    }
    for target in path {
        let role = axAttribute(target, kAXRoleAttribute) as? String
        if !visited.insert(target).inserted {
            if isTextInputRole(role) { return nil }
            continue
        }
        var hasCharRange = false
        var cfRange = CFRange(location: 0, length: 0)
        if let rawRange = axAttribute(target, kAXSelectedTextRangeAttribute),
           CFGetTypeID(rawRange) == AXValueGetTypeID(),
           AXValueGetValue(rawRange as! AXValue, .cfRange, &cfRange) {
            hasCharRange = true
            if cfRange.length <= 0 {
                if isTextInputRole(role) { return nil }
                continue
            }
            var parameterized: CFTypeRef?
            let rawText = axAttribute(target, kAXSelectedTextAttribute) ?? (
                AXUIElementCopyParameterizedAttributeValue(target, kAXStringForRangeParameterizedAttribute as CFString, rawRange, &parameterized) == .success ? parameterized : nil
            )
            if let text = excerpt(rawText) {
                return TextSelection(pid: pid, element: target, rangeLocation: cfRange.location, rangeLength: cfRange.length, markerRange: nil, text: text)
            }
            continue
        }
        // WebKit and Chromium can expose a text marker range instead of a character range.
        var hasMarkerRange = false
        if let markerRange = axAttribute(target, "AXSelectedTextMarkerRange") {
            var rawLength: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(target, "AXLengthForTextMarkerRange" as CFString, markerRange, &rawLength) == .success,
               let len = rawLength as? Int {
                hasMarkerRange = true
                if len <= 0 { continue }
            }
            var parameterized: CFTypeRef?
            let copied = AXUIElementCopyParameterizedAttributeValue(target, "AXStringForTextMarkerRange" as CFString, markerRange, &parameterized) == .success
            if copied { hasMarkerRange = true }
            let rawText = (copied ? parameterized : nil) ?? axAttribute(target, kAXSelectedTextAttribute)
            if let text = excerpt(rawText) {
                let len = (rawLength as? Int) ?? text.utf16.count
                guard len > 0 else { continue }
                return TextSelection(pid: pid, element: target, rangeLocation: nil, rangeLength: len, markerRange: markerRange, text: text)
            }
            if hasMarkerRange { continue }
        }
        if !hasCharRange, !hasMarkerRange, let text = excerpt(axAttribute(target, kAXSelectedTextAttribute)) {
            return TextSelection(pid: pid, element: target, rangeLocation: nil, rangeLength: text.utf16.count, markerRange: nil, text: text)
        }
    }
    return nil
}

enum ContextError: LocalizedError {
    case permission, missing, empty
    var errorDescription: String? {
        switch self {
        case .permission: return "Screen capture is off. Open ••• → Permissions & shortcuts → Screen settings, then add this copy and reopen Margin."
        case .missing: return "No source window. Open Margin from the page or use Choose window…"
        case .empty: return "No readable text. Choose Selection only to continue."
        }
    }
}

func recognize(_ image: CGImage) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: image).perform([request])
    let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    guard !text.isEmpty else { throw ContextError.empty }
    return text
}

// Ask the actual capture API. The legacy preflight can disagree after local rebuilds.
func captureSources() async throws -> SCShareableContent {
    do { return try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true) }
    catch where (error as NSError).code == SCStreamError.Code.userDeclined.rawValue {
        throw ContextError.permission
    }
}

// One frame per initial question. Never write the image or OCR transcript to disk.
func readContext(mode: String, window: CGWindowID?, pid: pid_t?, display: CGDirectDisplayID?) async throws -> String {
    let content = try await captureSources()
    let filter: SCContentFilter
    if mode == "screen", let screen = content.displays.first(where: { $0.displayID == display }) {
        let own = content.applications.filter { $0.processID == getpid() }
        filter = SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
    } else if mode == "window", let target = content.windows.first(where: {
        $0.windowID == window && $0.owningApplication?.processID == pid
    }) {
        filter = SCContentFilter(desktopIndependentWindow: target)
    } else { throw ContextError.missing }
    return try recognize(await captureSource(filter))
}

func captureSource(_ filter:SCContentFilter) async throws -> CGImage {
    let config = SCStreamConfiguration()
    config.showsCursor = false
    guard filter.contentRect.width > 0, filter.contentRect.height > 0 else { throw ContextError.missing }
    let scale = min(CGFloat(filter.pointPixelScale), 3600 / max(filter.contentRect.width, filter.contentRect.height))
    config.width = Int(filter.contentRect.width * scale)
    config.height = Int(filter.contentRect.height * scale)
    let image: CGImage
    do { image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
    catch where (error as NSError).code == SCStreamError.Code.userDeclined.rawValue {
        throw ContextError.permission
    }
    return image
}

// Ask only the loopback Ollama daemon and skip remote/cloud model aliases.
enum LocalModels {
    static let base = URL(string: "http://127.0.0.1:11434/api/")!
    static func installed() async -> [String] {
        let request = URLRequest(url: base.appending(path: "tags"), timeoutInterval: 2)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let result = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              let models = result["models"] as? [[String:Any]] else { return [] }
        return models.compactMap { model in
            guard let name = model["name"] as? String, model["remote_host"] == nil,
                  model["remote_model"] == nil, !name.contains("cloud") else { return nil }
            let details = model["details"] as? [String:Any]
            let families = details?["families"] as? [String] ?? []
            let identifiers = [name, details?["family"] as? String ?? ""] + families
            guard !identifiers.contains(where: { $0.localizedCaseInsensitiveContains("qwen") }) else { return nil }
            return name
        }
    }
    static func ask(_ prompt: String, model: String, system: String = studyInstructions) async throws -> String {
        guard await installed().contains(model) else { throw failure("Start Ollama or choose Apple Intelligence.") }
        var request = URLRequest(url: base.appending(path: "chat"), timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String:Any] = ["model":model,"stream":false,"messages":[
            ["role":"system","content":system],["role":"user","content":prompt]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              let message = result["message"] as? [String:Any],
              let text = message["content"] as? String, !text.isEmpty else {
            throw failure("No answer from Ollama. Try another model.")
        }
        return text
    }

    // onUpdate receives the complete answer so far. Cancel the calling Task to stop.
    static func stream(_ prompt: String, model: String, system: String = studyInstructions, onUpdate: @MainActor (String) -> Void) async throws -> String {
        guard await installed().contains(model) else { throw failure("Start Ollama or choose Apple Intelligence.") }
        try Task.checkCancellation()
        var request = URLRequest(url: base.appending(path: "chat"), timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model":model,"stream":true,"messages":[
            ["role":"system","content":system],["role":"user","content":prompt]]])
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw failure("Ollama could not answer. Try another model.")
        }
        var text = ""
        var done = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if line.isEmpty { continue }
            guard let data = line.data(using:.utf8),
                  let result = try JSONSerialization.jsonObject(with:data) as? [String:Any] else {
                throw failure("Invalid response from Ollama.")
            }
            if let error = result["error"] as? String { throw failure(error) }
            if let message = result["message"] as? [String:Any], let chunk = message["content"] as? String, !chunk.isEmpty {
                text += chunk
                await onUpdate(text)
            }
            if result["done"] as? Bool == true { done = true; break }
        }
        try Task.checkCancellation()
        guard done, !text.isEmpty else { throw failure("No complete answer from Ollama. Try another model.") }
        return text
    }
}

// Foundation Models emits snapshots, matching LocalModels.stream's callback contract.
func streamAnswer(_ prompt: String, system: String = studyInstructions, onUpdate: @MainActor (String) -> Void) async throws -> String {
    guard SystemLanguageModel.default.isAvailable else {
        throw failure("Enable Apple Intelligence in System Settings and wait for the model to download.")
    }
    let session = LanguageModelSession(instructions: system)
    var text = ""
    for try await snapshot in session.streamResponse(to: prompt) {
        try Task.checkCancellation()
        text = snapshot.content
        await onUpdate(text)
    }
    try Task.checkCancellation()
    return text
}

// The page shows model failures as "kind|message": a short plain sentence plus a kind
// that picks its actions. Kinds: stopped, timeout, offline, ollama, apple, model.
func describeFailure(_ error: Error, cloud: String? = nil) -> String {
    if error is CancellationError { return "stopped|Stopped." }
    if let cloud, let url = error as? URLError,
       [.cannotConnectToHost, .cannotFindHost, .secureConnectionFailed, .badURL].contains(url.code) {
        return "model|Couldn't reach \(cloud). Check the base URL or your connection."
    }
    if let url = error as? URLError {
        switch url.code {
        case .cancelled: return "stopped|Stopped."
        case .timedOut: return "timeout|The model took too long to answer."
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return "offline|You're offline, so the model couldn't be reached."
        case .cannotConnectToHost, .cannotFindHost:
            return "ollama|Ollama isn't running. Open Ollama, or switch to Apple Intelligence."
        default: break
        }
    }
    if let generation = error as? LanguageModelSession.GenerationError {
        switch generation {
        case .assetsUnavailable:
            return "apple|Apple Intelligence isn't ready. Turn it on in System Settings and let it finish downloading."
        case .exceededContextWindowSize:
            return "model|That's too much text for this model. Choose Selection only or ask something shorter."
        case .guardrailViolation, .refusal:
            return "model|Apple Intelligence declined to answer. Rephrase the question or switch models."
        case .rateLimited, .concurrentRequests:
            return "model|Apple Intelligence is busy. Retry in a moment."
        case .unsupportedLanguageOrLocale:
            return "model|Apple Intelligence doesn't support this language yet. Switch models."
        default: break
        }
    }
    let text = error.localizedDescription
    // Cloud model errors arrive already worded as "kind|message".
    if text.range(of: "^[a-z]+\\|", options: .regularExpression) != nil { return text }
    if text.hasPrefix("Enable Apple Intelligence") {
        return "apple|Apple Intelligence isn't available. Turn it on in System Settings, or switch to a local model."
    }
    if text.hasPrefix("Start Ollama") {
        return "ollama|Ollama isn't running or doesn't have this model. Open Ollama, or switch to Apple Intelligence."
    }
    return "model|The model couldn't answer. " + String(text.prefix(160))
}

func failure(_ message: String) -> NSError {
    NSError(domain:"Margin",code:1,userInfo:[NSLocalizedDescriptionKey:message])
}
// Each panel submits just the changed conversation. The main actor serializes disk updates.
@MainActor
struct Library {
    let file: URL
    typealias Note = [String:Any]
    func load() throws -> [Note] {
        guard FileManager.default.fileExists(atPath:file.path) else { return [] }
        guard var notes = try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [Note] else {
            throw failure("Could not read note history.")
        }
        var changed = false
        for i in notes.indices where notes[i]["id"] == nil {
            notes[i]["id"] = UUID().uuidString
            changed = true
        }
        if changed { try write(notes) }
        return notes
    }
    func write(_ notes: [Note]) throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:notes).write(to:file,options:.atomic)
    }
    func update(_ text:String, delete:Bool) throws {
        guard let note = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? Note,
              let id = note["id"] as? String else { throw failure("Missing note ID.") }
        var notes = try load()
        let index = notes.firstIndex { $0["id"] as? String == id }
        let previous = index.flatMap { notes[$0]["revision"] as? Int } ?? 0
        guard previous == (note["revision"] as? Int ?? 0), index != nil || note["revision"] == nil else {
            throw failure("This note changed in another pane. Reopen it from History.")
        }
        if let index { notes.remove(at:index) }
        if !delete {
            var updated = note
            updated["revision"] = previous + 1
            notes.insert(updated,at:0)
        }
        try write(notes)
    }
}

// Only after an explicit bubble click. Never attach the previous clipboard.
@MainActor
func copySelection(_ app:NSRunningApplication) async -> String {
    guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), app.isActive, app != .current else { return "" }
    let pid = axPID(app)
    let ax = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(ax,0.15)
    if let field = axAttribute(ax,kAXFocusedUIElementAttribute), CFGetTypeID(field) == AXUIElementGetTypeID(),
       selectionPath(field as! AXUIElement) == nil { return "" }
    guard app.isActive else { return "" }
    let pasteboard = NSPasteboard.general
    let before = pasteboard.changeCount
    for down in [true,false] {
        guard let event = CGEvent(keyboardEventSource:nil,virtualKey:8,keyDown:down) else { return "" }
        event.flags = .maskCommand
        event.postToPid(pid)
    }
    for _ in 0..<30 {
        try? await Task.sleep(for:.milliseconds(30))
        guard app.isActive else { break }
        if pasteboard.changeCount != before, let text = pasteboard.string(forType:.string) {
            return String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(2400))
        }
    }
    return ""
}
