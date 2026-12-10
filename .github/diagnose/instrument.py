p = "Sources/ScipioKit/Producer/PIF/PIFGenerator.swift"
s = open(p).read()
a = "        let data = jsonString.data(using: .utf8)!\n"
assert s.count(a) == 1
s = s.replace(a, a + '''        if let dir = ProcessInfo.processInfo.environment["DIAG_DIR"] {
            let base = URL(filePath: dir).appending(path: String(Date().timeIntervalSince1970))
            try? data.write(to: base.appendingPathExtension("pif"))
            let state = packageLocator.packageDirectory.appending(path: ".build/workspace-state.json")
            try? FileManager.default.copyItem(at: state, to: base.appendingPathExtension("state"))
        }
''')
open(p, "w").write(s)
