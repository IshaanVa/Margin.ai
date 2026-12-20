import Cocoa
import ScreenCaptureKit
import Vision

func selectedText(_ app: NSRunningApplication, at point:NSPoint? = nil) -> String {
    guard AXIsProcessTrusted(), app != NSRunningApplication.current else { return "" }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.15)
    var focused: CFTypeRef?
    if AXUIElementCopyAttributeValue(ax,kAXFocusedUIElementAttribute as CFString,&focused) == .success,
       let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
        let element = focused as! AXUIElement
        if let text = selection(in:element), !text.isEmpty { return text }
        if isSecure(element) { return "" }
    }
    // Documents and embedded web views can expose a selection only at the pointer.
    if let point {
        var hit: AXUIElement?
        let y = NSScreen.screens[0].frame.maxY-point.y
        if AXUIElementCopyElementAtPosition(ax,Float(point.x),Float(y),&hit) == .success, let hit {
            return selection(in:hit) ?? ""
        }
    }
    return ""
}

private func isSecure(_ element:AXUIElement) -> Bool {
    var role: CFTypeRef?
    AXUIElementCopyAttributeValue(element,kAXSubroleAttribute as CFString,&role)
    return role as? String == "AXSecureTextField"
}

private func selection(in element:AXUIElement) -> String? {
    var value: CFTypeRef?
    AXUIElementSetMessagingTimeout(element, 0.15)
    guard !isSecure(element) else { return nil }
    var target = element
    for _ in 0..<5 {
        if AXUIElementCopyAttributeValue(target,kAXSelectedTextAttribute as CFString,&value) == .success,
           let text = value as? String, !text.isEmpty {
            return String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(2400))
        }
        var range: CFTypeRef?
        if AXUIElementCopyAttributeValue(target,kAXSelectedTextRangeAttribute as CFString,&range) == .success,
           let range, AXUIElementCopyParameterizedAttributeValue(target,kAXStringForRangeParameterizedAttribute as CFString,range,&value) == .success,
           let text = value as? String, !text.isEmpty {
            return String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(2400))
        }
        var parent: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target,kAXParentAttribute as CFString,&parent) == .success,
              let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        target = parent as! AXUIElement
    }
    return ""
}

enum ContextError: LocalizedError {
    case permission, missing, empty
    var errorDescription: String? {
        switch self {
        case .permission: return "Use Choose window or Choose display, or check this copy in Permissions."
        case .missing: return "Source unavailable. Open Margin again from the page or choose Selection only."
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
    return try await recognizeSource(filter)
}

func recognizeSource(_ filter:SCContentFilter) async throws -> String {
    let config = SCStreamConfiguration()
    config.showsCursor = false
    guard filter.contentRect.width > 0, filter.contentRect.height > 0 else { throw ContextError.missing }
    let scale = min(CGFloat(filter.pointPixelScale), 3600 / max(filter.contentRect.width, filter.contentRect.height))
    config.width = Int(filter.contentRect.width * scale)
    config.height = Int(filter.contentRect.height * scale)
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    return try recognize(image)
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
    static func ask(_ prompt: String, model: String) async throws -> String {
        guard await installed().contains(model) else { throw failure("Start Ollama or choose Apple Intelligence.") }
        var request = URLRequest(url: base.appending(path: "chat"), timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String:Any] = ["model":model,"stream":false,"messages":[
            ["role":"system","content":studyInstructions],["role":"user","content":prompt]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              let message = result["message"] as? [String:Any],
              let text = message["content"] as? String, !text.isEmpty else {
            throw failure("No answer from Ollama. Try another model.")
        }
        return text
    }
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
    guard AXIsProcessTrusted(), app.isActive, app != .current else { return "" }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    var field: CFTypeRef?
    if AXUIElementCopyAttributeValue(ax,kAXFocusedUIElementAttribute as CFString,&field) == .success,
       let field, CFGetTypeID(field) == AXUIElementGetTypeID(), isSecure(field as! AXUIElement) { return "" }
    let pasteboard = NSPasteboard.general
    let before = pasteboard.changeCount
    for down in [true,false] {
        guard let event = CGEvent(keyboardEventSource:nil,virtualKey:8,keyDown:down) else { return "" }
        event.flags = .maskCommand
        event.postToPid(app.processIdentifier)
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
