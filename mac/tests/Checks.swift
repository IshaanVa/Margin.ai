import Cocoa
import WebKit

let suite = "local.margin.tests." + UUID().uuidString
let testDefaults = UserDefaults(suiteName: suite)!

@MainActor func runTests() async throws {
    var total = 0, failures = 0
    func check(_ name: String, _ passed: Bool) {
        total += 1
        if !passed { failures += 1; print("FAIL", name) }
    }
    var callbacks = Companion.LoadCallbacks()
    var sequence: [String] = []
    callbacks.add { sequence.append("pool") }
    callbacks.add { sequence.append("picker") }
    callbacks.take().forEach { $0() }
    callbacks.take().forEach { $0() }
    check("borrowed spare finishes both callbacks once",sequence == ["pool","picker"])
    check("source PID fallback",noteSourcePID(-1,fallback:123) == 123)
    check("unresolved PID",noteSourcePID(-1,fallback:-1) == nil)
    check("valid source PID",noteSourcePID(456,fallback:123) == 456)
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    let d = testDefaults
    let legacy = WindowSize(width: 330, height: 290)
    legacy.save(d)
    check("legacy migration", NoteSizes.load(d).response == legacy)
    let pair = NoteSizes(empty: legacy, response: WindowSize(width: 450, height: 500))
    pair.save(d)
    let fresh = NoteSizes.load(UserDefaults(suiteName: suite)!)
    check("reopened picker sizes", fresh.empty == pair.empty && fresh.response == pair.response)
    var picker = Panel.Picker(area: CGRect(x:0,y:0,width:480,height:360), sizes: fresh)
    picker.displayed = CGSize(width:250,height:190)
    picker.record(picker.displayed)
    check("clipped preview keeps original",picker.sizes.empty == legacy)
    picker.record(CGSize(width:310,height:210))
    picker.response = true
    picker.record(CGSize(width:410,height:490))
    check("separate draft sizes",picker.sizes.empty.width == 310 && picker.sizes.response.height == 490)
    check("discard draft",NoteSizes.load(d).empty == legacy && NoteSizes.load(d).response == pair.response)
    check("opacity bounds", GlassOpacity.clamp(-1) == 0.10 && GlassOpacity.clamp(2) == 0.92 && GlassOpacity.clamp(0.66) == 0.66)
    let area = CGRect(x: -900, y: 20, width: 800, height: 600)
    let frame = CGRect(x: -600, y: 200, width: 300, height: 200)
    check("picker on secondary display", PickerGeometry.fit(.init(x: 0,y: 0,width: 2000,height: 1500), in: area) == area)
    for x in [frame.minX,frame.midX,frame.maxX] {
        for y in [frame.minY,frame.midY,frame.maxY] {
            let drag = EdgeDrag(CGPoint(x:x,y:y), frame:frame, picker:true)
            if x == frame.midX && y == frame.midY { check("interior",drag == nil); continue }
            let result = drag?.target(CGPoint(x: x+10,y: y+10), minimum: .init(width:220,height:180), maximum:area.size, area:area)
            check("picker edge \(x),\(y)", result?.minX == frame.minX + (x == frame.minX ? 10 : 0) &&
                  result?.maxX == frame.maxX + (x == frame.maxX ? 10 : 0) &&
                  result?.minY == frame.minY + (y == frame.minY ? 10 : 0) &&
                  result?.maxY == frame.maxY + (y == frame.maxY ? 10 : 0))
        }
    }
    var config = try CloudModels.make(["provider":"openai","model":"example"])
    do { try CloudModels.add(config,key:""); check("required credential",false) }
    catch { check("required credential",CloudModels.all().isEmpty) }
    do {
        _ = try await CloudModels.complete(config,system:"",prompt:"")
        check("missing key",false)
    } catch { check("missing key",error.localizedDescription.hasPrefix("model|") && error.localizedDescription.contains("Settings")) }
    for url in ["https://user@host.test/v1","https://host.test/v1?token","https://host.test/v1#fragment","http://host.test"] {
        check("reject unsafe endpoint", (try? CloudModels.make(["provider":"compatible","model":"example","baseURL":url])) == nil)
    }
    let dummy = UUID().uuidString
    check("generic provider error", CloudModels.httpFailure(400,model:config) == "model|example couldn't answer (400).")
    check("provider credential error",CloudModels.httpFailure(401,model:config).contains("Settings"))
    try CloudModels.add(config,key:dummy)
    check("fake vault lookup", CloudModels.key(for:config.id) == dummy && CloudModels.all() == [config])
    check("no secret in config", d.data(forKey:CloudModels.storeKey)?.range(of:Data(dummy.utf8)) == nil)
    config.provider = "compatible"
    config.baseURL = "https://example.test/v1"
    try CloudModels.add(config,key:"")
    check("keyless replacement forgets old secret",CloudModels.key(for:config.id) == nil)
    CloudModels.defaultChoice = "cloud:" + config.id
    try CloudModels.remove(config.id)
    check("remove clears default",CloudModels.defaultChoice.isEmpty && CloudModels.all().isEmpty)

    var dream: Dreaming!
    var action = ""
    dream = Dreaming(folder:folder,defaults:d) {
        if action == "reset" { dream.reset() }
        if action == "edit" { dream.save("manual") }
        if action == "offline" { throw failure("offline") }
        return "- Use examples"
    }
    let now = Date().timeIntervalSince1970
    let old = [8,31].map { ["kind":"followup","t":now-Double($0)*86400,"phrasing":"old"] as [String:Any] }
    try JSONSerialization.data(withJSONObject:old).write(to:dream.signalsFile)
    check("expire on read",dream.signals().count == 1 && dream.signals().first?["phrasing"] == nil)
    dream.reset()
    let sample = #"{"kind":"ask","answer":"excluded","asks":["example","unknown"]}"#
    dream.log(sample)
    check("signal allowlist",dream.signals().first?["answer"] == nil && dream.signals().first?["asks"] as? [String] == ["example"])
    dream.enabled = false
    check("disabled dream",await dream.dream() == false && dream.signals().count == 1)
    dream.enabled = true
    for scenario in ["offline","edit","reset","success"] {
        dream.reset(); dream.log(sample); action = scenario
        let ok = await dream.dream()
        switch action {
        case "offline": check(action,!ok && dream.signals().count == 1 && dream.profile.isEmpty)
        case "edit": check(action,!ok && dream.profile == "manual" && dream.signals().count == 1)
        case "reset": check(action,!ok && dream.record.isEmpty && dream.signals().isEmpty)
        default: check(action,ok && dream.profile == "- Use examples" && dream.signals().isEmpty)
        }
    }
    for _ in 0..<5 { dream.log(sample) }
    check("daily limit",!dream.eligible(busy:false,idle:181))
    dream.reset()
    for _ in 0..<4 { dream.log(sample) }
    check("minimum signal count",!dream.eligible(busy:false,idle:181))
    dream.log(sample)
    check("idle threshold",!dream.eligible(busy:false,idle:179) && dream.eligible(busy:false,idle:180))
    check("busy gate",!dream.eligible(busy:true,idle:200))
    action = "offline"
    _ = await dream.dream()
    check("failed cycle cooldown",!dream.eligible(busy:false,idle:200))
    let icon = Process()
    icon.executableURL = folder.appendingPathComponent("icon")
    icon.standardOutput = FileHandle.nullDevice
    icon.standardError = FileHandle.nullDevice
    try icon.run(); icon.waitUntilExit()
    check("failed icon conversion exits nonzero",icon.terminationStatus == 1)

    let configWeb = WKWebViewConfiguration()
    configWeb.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame:CGRect(x:0,y:0,width:480,height:360),configuration:configWeb)
    let html = try String(contentsOfFile:"index.html",encoding:.utf8)
    let mock = try String(contentsOfFile:"tests/Bridge.js",encoding:.utf8)
    web.loadHTMLString(html.replacingOccurrences(of:"<script>",with:"<script>\n"+mock+"\n"),baseURL:URL(string:"https://margin.test/"))
    for _ in 0..<300 where web.isLoading { try await Task.sleep(for:.milliseconds(20)) }
    let body = try String(contentsOfFile:"tests/Page.js",encoding:.utf8)
    let result = try await web.callAsyncJavaScript(body,arguments:["version":PickerBridge.version,"command":PickerBridge.open],in:nil,contentWorld:.page)
    guard let rows = result as? [String:Bool], !rows.isEmpty else { throw failure("Missing page test results") }
    for (name, passed) in rows.sorted(by: { $0.key < $1.key }) { check(name,passed) }
    testDefaults.removePersistentDomain(forName:suite)
    print("\(total - failures)/\(total) passed, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
