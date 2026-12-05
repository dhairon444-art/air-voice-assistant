import Foundation

/// Where Juno keeps its files, and the one-time move from the old "Air" locations.
///
/// The move is a rename on the same volume (instant, nothing copied), followed by a symlink at the old
/// path, so anything that still points at ".../Air" (the Python venv's scripts, old notes, the engine of
/// an older build) keeps working. Nothing is ever deleted.
enum JunoPaths {
    static let appName = "Juno"
    static let legacyName = "Air"

    /// The user's home, or a test home given with JUNO_HOME (migration tests run on a copy).
    static var home: URL {
        if let h = ProcessInfo.processInfo.environment["JUNO_HOME"], !h.isEmpty { return URL(fileURLWithPath: h, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// ~/Library/Application Support/Juno (or JUNO_SUPPORT_DIR / AIR_SUPPORT_DIR for tests).
    static var support: URL {
        let env = ProcessInfo.processInfo.environment
        if let d = env["JUNO_SUPPORT_DIR"] ?? env["AIR_SUPPORT_DIR"], !d.isEmpty { return URL(fileURLWithPath: d, isDirectory: true) }
        return resolved("Library/Application Support")
    }
    static var logs: URL { resolved("Library/Logs") }
    static var caches: URL { resolved("Library/Caches") }
    static func support(_ name: String, isDirectory: Bool = false) -> URL { support.appendingPathComponent(name, isDirectory: isDirectory) }

    /// Exports: ~/Documents/Juno Exports, or Air's old folder while it exists (the owner's files stay put).
    static var exports: URL {
        let docs = home.appendingPathComponent("Documents", isDirectory: true)
        let old = docs.appendingPathComponent("Air Exports", isDirectory: true)
        return FileManager.default.fileExists(atPath: old.path) ? old : docs.appendingPathComponent("Juno Exports", isDirectory: true)
    }

    /// The engine's Python (the venv moved with the support folder).
    static var python: String {
        let p = support.appendingPathComponent("venv-smart/bin/python").path
        if FileManager.default.fileExists(atPath: p) { return p }
        if let b = Bundle.main.object(forInfoDictionaryKey: "JunoPythonPath") as? String, !b.isEmpty, !b.hasPrefix("__"),
           FileManager.default.fileExists(atPath: (b as NSString).expandingTildeInPath) {
            return (b as NSString).expandingTildeInPath
        }
        for name in [appName, legacyName] {   // the real Juno venv, or Air's before the move
            let q = home.appendingPathComponent("Library/Application Support/\(name)/venv-smart/bin/python").path
            if FileManager.default.fileExists(atPath: q) { return q }
        }
        return p
    }

    /// Juno's folder under `parent`, falling back to the old Air folder if (only) that one exists.
    private static func resolved(_ parent: String) -> URL {
        let base = home.appendingPathComponent(parent, isDirectory: true)
        let new = base.appendingPathComponent(appName, isDirectory: true)
        let old = base.appendingPathComponent(legacyName, isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) { return old }
        return new
    }

    /// Move Application Support, Logs and Caches from Air to Juno once, leaving symlinks behind.
    /// Returns a log of what happened (also saved next to the data as migration.log).
    /// Only the installed app (in /Applications) moves real data; test builds do it only under a test JUNO_HOME.
    static var installed: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }
    static var mayMigrate: Bool { ProcessInfo.processInfo.environment["JUNO_HOME"] != nil || installed }

    @discardableResult
    static func migrate() -> [String] {
        guard mayMigrate else { return ["skipped: not the installed app and no test JUNO_HOME"] }
        var log: [String] = []
        let fm = FileManager.default
        for parent in ["Library/Application Support", "Library/Logs", "Library/Caches"] {
            let base = home.appendingPathComponent(parent, isDirectory: true)
            let old = base.appendingPathComponent(legacyName, isDirectory: true)
            let new = base.appendingPathComponent(appName, isDirectory: true)
            let oldIsLink = (try? fm.destinationOfSymbolicLink(atPath: old.path)) != nil
            let oldExists = fm.fileExists(atPath: old.path)
            let newExists = fm.fileExists(atPath: new.path)
            if !oldExists || oldIsLink {
                if !oldExists && !newExists { continue }
                log.append("\(parent): nothing to move (\(oldIsLink ? "Air is already a link" : "no Air folder"))")
                continue
            }
            if newExists {
                // Both are real folders (e.g. an older build ran after the move): leave both, use Juno.
                log.append("\(parent): both Air and Juno exist; left both untouched, using Juno")
                continue
            }
            do {
                try fm.moveItem(at: old, to: new)
                do {
                    try fm.createSymbolicLink(atPath: old.path, withDestinationPath: appName)   // relative: "Air -> Juno"
                    log.append("\(parent): moved Air to Juno, left a link at Air")
                } catch {
                    // Without the link the venv's scripts would break: put the folder back.
                    try? fm.moveItem(at: new, to: old)
                    log.append("\(parent): couldn't create the link (\(error.localizedDescription)); moved back, still using Air")
                }
            } catch {
                log.append("\(parent): couldn't move (\(error.localizedDescription)); still using Air")
            }
        }
        if !log.isEmpty {
            let line = log.map { "\(Date()) \($0)" }.joined(separator: "\n") + "\n"
            let f = support.appendingPathComponent("migration.log")
            if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
            else { try? line.write(to: f, atomically: true, encoding: .utf8) }
        }
        return log
    }
}

/// Settings and launch arguments: keys named air…/aria… (Air's) become juno…; the old values are copied,
/// never removed. If the bundle identifier ever changes, the old app's settings are copied over too.
enum DefaultsMigration {
    static let legacyDomain = "local.personaplex.air"
    static let doneKey = "junoDefaultsMigrated"

    /// "airTheme" -> "junoTheme", "ariaBrain" -> "junoBrain", "AirVault" -> "JunoVault"; other keys unchanged.
    static func renamed(_ key: String) -> String {
        for (old, new) in [("aria", "juno"), ("air", "juno"), ("Aria", "Juno"), ("Air", "Juno")] where key.hasPrefix(old) {
            let rest = key.dropFirst(old.count)
            if let c = rest.first, c.isUppercase || c == "." { return new + rest }
        }
        return key
    }

    static func run(_ d: UserDefaults = .standard) {
        aliasArguments(d)
        let me = Bundle.main.bundleIdentifier ?? legacyDomain
        guard JunoPaths.installed else {
            // A test or dev build: read Air's settings under Juno's names in memory only; write nothing.
            var mapped: [String: Any] = [:]
            for src in [d.persistentDomain(forName: legacyDomain) ?? [:], d.persistentDomain(forName: me) ?? [:]] {
                for (k, v) in src { mapped[renamed(k)] = v }
            }
            d.register(defaults: mapped)
            return
        }
        guard !d.bool(forKey: doneKey) else { return }
        var source = d.persistentDomain(forName: me) ?? [:]
        if me != legacyDomain, let old = d.persistentDomain(forName: legacyDomain) {
            for (k, v) in old where source[k] == nil {
                source[k] = v
                d.set(v, forKey: k)       // the old key too, so nothing reads empty
            }
        }
        for (k, v) in source {
            let nk = renamed(k)
            if nk != k, d.persistentDomain(forName: me)?[nk] == nil { d.set(v, forKey: nk) }
        }
        d.set(true, forKey: doneKey)
    }

    /// Old launch arguments still work: -AirVault x also sets -JunoVault x (and -airOnboarded, -junoOnboarded).
    private static func aliasArguments(_ d: UserDefaults) {
        var args = d.volatileDomain(forName: UserDefaults.argumentDomain)
        var changed = false
        for (k, v) in args {
            let nk = renamed(k)
            if nk != k, args[nk] == nil { args[nk] = v; changed = true }
        }
        if changed { d.setVolatileDomain(args, forName: UserDefaults.argumentDomain) }
    }
}
