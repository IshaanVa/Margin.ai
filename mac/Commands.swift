import Cocoa
import Carbon

// Physical letter/digit keys shared by the system hotkey and the WebKit recorder.
struct Binding: Codable, Equatable {
    static let keys = [
        "A":0,"S":1,"D":2,"F":3,"H":4,"G":5,"Z":6,"X":7,"C":8,"V":9,"B":11,
        "Q":12,"W":13,"E":14,"R":15,"Y":16,"T":17,"1":18,"2":19,"3":20,"4":21,
        "6":22,"5":23,"9":25,"7":26,"8":28,"0":29,"O":31,"U":32,"I":34,"P":35,
        "L":37,"J":38,"K":40,"N":45,"M":46
    ]
    let key: String
    let flags: Int
    var valid: Bool {
        guard Self.keys[key] != nil, (1...15).contains(flags), flags & 7 != 0 else { return false }
        return !(flags == 1 && "ACVXZQ".contains(key))
    }
    var carbon: UInt32 {
        var mask = 0
        if flags & 1 != 0 { mask |= cmdKey }
        if flags & 2 != 0 { mask |= optionKey }
        if flags & 4 != 0 { mask |= controlKey }
        if flags & 8 != 0 { mask |= shiftKey }
        return UInt32(mask)
    }
    func matches(_ event:NSEvent) -> Bool {
        let f = event.modifierFlags
        let bits = (f.contains(.command) ? 1 : 0) | (f.contains(.option) ? 2 : 0) |
            (f.contains(.control) ? 4 : 0) | (f.contains(.shift) ? 8 : 0)
        return flags == bits && Self.keys[key] == Int(event.keyCode)
    }
}

@MainActor
final class Commands {
    static let shared = Commands()
    static let defaults = ["toggle":Binding(key:"M",flags:9), "search":Binding(key:"K",flags:1),
                           "new":Binding(key:"N",flags:1), "collapse":Binding(key:"M",flags:3),
                           "history":Binding(key:"H",flags:9)]
    private(set) var bindings = defaults
    private var hotKey: EventHotKeyRef?
    private(set) var warning = ""
    var hint: Bool { !UserDefaults.standard.bool(forKey:"usedSearchShortcut") }

    func start() {
        if let data = UserDefaults.standard.data(forKey:"commands"),
           let saved = try? JSONDecoder().decode([String:Binding].self,from:data) {
            bindings = Self.defaults.merging(saved) { _,new in new }
        }
        do { try apply(bindings) } catch { warning = error.localizedDescription }
    }

    func apply(_ next:[String:Binding]) throws {
        guard next.keys.sorted() == Self.defaults.keys.sorted(), next.values.allSatisfy({$0.valid}),
              let toggle = next["toggle"], let code = Binding.keys[toggle.key] else {
            throw failure("Use a modified letter or number. Keep editing and Quit shortcuts available.")
        }
        for (name, binding) in next where next.contains(where: { $0.key != name && $0.value == binding }) {
            throw failure("Two commands use the same shortcut.")
        }
        let data = try JSONEncoder().encode(next)
        if hotKey == nil || toggle != bindings["toggle"] {
            var replacement: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(code),toggle.carbon,
                EventHotKeyID(signature:0x4d415247,id:1),GetApplicationEventTarget(),0,&replacement)
            guard status == noErr else { throw failure("That system shortcut is taken. Choose another.") }
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = replacement
        }
        warning = ""
        bindings = next
        UserDefaults.standard.set(data,forKey:"commands")
    }
}
