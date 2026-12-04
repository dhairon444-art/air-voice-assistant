import Foundation
import SwiftUI

/// Aria's language model. Fast is the default and the fallback.
enum Brain: String, CaseIterable, Identifiable {
    case fast = "mlx-community/Qwen3-4B-Instruct-2507-4bit"
    case deeper = "mlx-community/Qwen3-8B-4bit"
    var id: String { rawValue }
    var label: String { self == .fast ? "Fast · Qwen3 4B" : "Deeper · Qwen3 8B" }
    var footer: String {
        self == .fast ? "About 1-2 s to the first word, about 30 tokens/s on this Mac."
                      : "About 2-3.5 s to the first word, about 15 tokens/s."
    }
    /// Hybrid models that can reason before answering ("Think first").
    var canThink: Bool { self != .fast }
}

/// The five best Kokoro voices, by Kokoro's own quality grades (VOICES.md).
enum Voices {
    static let builtIn: [(id: String, name: String, note: String)] = [
        ("af_heart", "Heart", "warmest, highest-rated"),
        ("af_bella", "Bella", "bright, American"),
        ("af_nicole", "Nicole", "soft, made for headphones"),
        ("bf_emma", "Emma", "British"),
        ("af_sarah", "Sarah", "clear, American"),
    ]
    /// The five built-in voices plus any added from the Marketplace's Voices section.
    static var all: [(id: String, name: String, note: String)] {
        builtIn + VoiceCatalog.added.compactMap { id in
            guard !builtIn.contains(where: { $0.id == id }), let v = VoiceCatalog.voice(id) else { return nil }
            return (v.id, v.name, v.note)
        } + VoiceCatalog.extraVoices
    }
    static let defaultVoice = "af_heart"
    /// Display name for a voice id, including voices from older sessions.
    static func name(_ id: String) -> String {
        if let v = all.first(where: { $0.id == id }) { return v.name }
        if id.isEmpty { return "Voice" }
        let parts = id.split(separator: "_")
        return parts.count == 2 ? parts[1].capitalized : id
    }
    static func valid(_ v: String?) -> String { all.contains { $0.id == v } ? v! : defaultVoice }
}

/// Personalities: layered specs (identity, ranked values, epistemic and anti-sycophancy rules,
/// spoken style, memory and tool rules, examples) shipped in Resources/personas.json. The owner
/// can edit each one in Settings; edits are stored per personality. "Custom" is free text.
struct Personality: Identifiable, Decodable {
    let id: String
    let name: String
    let summary: String
    let text: String
}

enum Personas {
    /// Air's own personalities (Analyst, Sparring Partner, Mentor, Free Spirit, French Tutor, Jyotish
    /// Astrologer), each its own compact character spec (Resources/professionals.json).
    static let presets: [Personality] = ProSpecs.builtIns.map {
        Personality(id: $0.id, name: $0.name, summary: $0.role.prefix(1).uppercased() + $0.role.dropFirst(), text: $0.text ?? $0.compiled())
    }
    static let defaultID = "analyst"
    static let customID = "custom"
    static let customStarter = "IDENTITY\nYou are Aria. Describe who Aria should be here.\n\nVALUES, IN ORDER\n1. Truth. 2. Usefulness. 3. Comfort.\n\nRULES\n- Correct me plainly when I'm wrong. Never flatter me."
    static func preset(_ id: String) -> Personality? { presets.first { $0.id == id } }
    static func name(_ id: String) -> String {
        if id == customID { return "Custom" }
        if let p = preset(id) { return p.name }
        return MainActor.assumeIsolated { Marketplace.shared.item(id)?.name } ?? id
    }
    /// Which personality a saved persona text came from (older notes store only the text).
    static func nameForText(_ text: String) -> String {
        if let p = presets.first(where: { $0.text == text }) { return p.name }
        if text.hasPrefix("IDENTITY") {
            for p in presets where text.contains(p.text.split(separator: "\n").dropFirst().first.map(String.init) ?? "\u{0}") {
                return p.name
            }
        }
        // Presets from earlier versions of Air
        if text.contains("warm, kind and encouraging") || text.contains("warm and curious companion") { return "Warm companion" }
        if text.contains("wise and friendly teacher") { return "Thoughtful teacher" }
        if text.contains("life coach") { return "Coach" }
        return text.isEmpty ? "" : "Custom"
    }
}

/// The assistant's name, readable anywhere (labels, captions). Set from Prefs.assistantName.
enum AssistantName {
    nonisolated(unsafe) static var current: String = UserDefaults.standard.string(forKey: "airAssistantName") ?? "Juno"
}

/// User settings, stored in UserDefaults.
@MainActor
final class Prefs: ObservableObject {
    private let d = UserDefaults.standard

    @Published var voice: String { didSet { d.set(voice, forKey: "ariaVoice") } }
    @Published var brain: Brain { didSet { d.set(brain.rawValue, forKey: "ariaBrain") } }
    /// One assistant, no personalities: kept only so older code paths and saved notes still read.
    @Published var personality: String = "assistant"
    /// The assistant's name: one setting used in the prompt, captions, labels and the vault.
    @Published var assistantName: String = UserDefaults.standard.string(forKey: "airAssistantName") ?? "Juno" {
        didSet {
            let n = assistantName.trimmingCharacters(in: .whitespacesAndNewlines)
            if n.isEmpty { assistantName = "Juno"; return }
            UserDefaults.standard.set(n, forKey: "airAssistantName")
            AssistantName.current = n
        }
    }
    /// Reason before answering (hidden from speech). Only for brains that can think.
    @Published var thinkFirst: Bool { didSet { d.set(thinkFirst, forKey: "ariaThinkFirst") } }
    /// Check facts online when the Mac is online (search queries only). On by default.
    @Published var factCheck: Bool { didSet { d.set(factCheck, forKey: "ariaFactCheck") } }
    /// When fact-check is on: "smart" (only when needed, the default) or "always".
    @Published var factCheckPolicy: String = UserDefaults.standard.string(forKey: "airFactCheckPolicy") ?? "smart" {
        didSet { UserDefaults.standard.set(factCheckPolicy, forKey: "airFactCheckPolicy") }
    }
    /// Settings > Online: tabs Aria may open in one request, and above how many she asks first.
    @Published var maxTabs: Int = (UserDefaults.standard.object(forKey: "airMaxTabs") as? Int) ?? 15 {
        didSet { UserDefaults.standard.set(maxTabs, forKey: "airMaxTabs") }
    }
    @Published var confirmTabs: Int = (UserDefaults.standard.object(forKey: "airConfirmTabs") as? Int) ?? 10 {
        didSet { UserDefaults.standard.set(confirmTabs, forKey: "airConfirmTabs") }
    }
    /// Settings > General: keep the engine loaded with the window closed (unload after N idle hours).
    @Published var keepReady: Bool = (UserDefaults.standard.object(forKey: "airKeepReady") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(keepReady, forKey: "airKeepReady") }
    }
    @Published var idleUnloadHours: Double = (UserDefaults.standard.object(forKey: "airIdleUnloadHours") as? Double) ?? 2 {
        didSet { UserDefaults.standard.set(idleUnloadHours, forKey: "airIdleUnloadHours") }
    }
    /// Orchestrator: auto (bring in a specialist's lens when it fits), ask first, or off.
    @Published var orchestrator: String = UserDefaults.standard.string(forKey: "airOrchestrator") ?? "off" {
        didSet { UserDefaults.standard.set(orchestrator, forKey: "airOrchestrator") }
    }
    /// Settings > Online picker: Smart / Always / Off.
    var factCheckChoice: String {
        get { factCheck ? factCheckPolicy : "off" }
        set { if newValue == "off" { factCheck = false } else { factCheckPolicy = newValue; factCheck = true } }
    }
    /// Show Aria's reasoning and activity in a panel on the Talk screen (and the note). Remembered.
    @Published var showThinking: Bool { didSet { d.set(showThinking, forKey: "airShowThinking") } }
    /// Settings > Voice: how turn detection treats background sound, and how readily you can interrupt.
    @Published var noiseMode: String = UserDefaults.standard.string(forKey: "airNoiseMode") ?? "music" {
        didSet { UserDefaults.standard.set(noiseMode, forKey: "airNoiseMode") }
    }
    @Published var interruptSensitivity: Double = (UserDefaults.standard.object(forKey: "airInterruptSens") as? Double) ?? 0.5 {
        didSet { UserDefaults.standard.set(interruptSensitivity, forKey: "airInterruptSens") }
    }
    /// The model for typed Chat mode.
    @Published var chatModel: String = UserDefaults.standard.string(forKey: "airChatModel") ?? "mlx-community/Qwen3-8B-4bit" {
        didSet { d.set(chatModel, forKey: "airChatModel") }
    }
    /// Edited personality texts by id (only those the owner changed), plus the custom text.
    @Published private var edited: [String: String] { didSet { d.set(edited, forKey: "ariaPersonalityTexts") } }

    init() {
        voice = Voices.valid(d.string(forKey: "ariaVoice"))
        brain = Brain(rawValue: d.string(forKey: "ariaBrain") ?? "") ?? .fast
        var e = d.dictionary(forKey: "ariaPersonalityTexts") as? [String: String] ?? [:]
        // Migrate the single persona text from the previous version into "Custom" if the owner wrote one.
        if let old = d.string(forKey: "ariaPersona"), !old.hasPrefix("You enjoy having a good conversation. Your name is"),
           e[Personas.customID] == nil {
            e[Personas.customID] = old
        }
        edited = e
        // Personalities are gone: an old saved choice is simply ignored (nothing else depends on it).
        d.removeObject(forKey: "ariaPersonality")
        thinkFirst = d.bool(forKey: "ariaThinkFirst")
        factCheck = (d.object(forKey: "ariaFactCheck") == nil || d.bool(forKey: "ariaFactCheck"))
        showThinking = d.bool(forKey: "airShowThinking")
        // Leftovers from the earlier two-mode app (old mode, voice and persona keys).
        for old in ["ariaPersona", "persona", "voice", "mode"] { d.removeObject(forKey: old) }
        AssistantName.current = assistantName
    }

    func text(for id: String) -> String {
        if let t = edited[id] { return t }
        if id == Personas.customID { return Personas.customStarter }
        if let p = Personas.preset(id) { return p.text }
        return MainActor.assumeIsolated { Marketplace.shared.text(for: id) } ?? ""
    }
    func setText(_ t: String, for id: String) {
        if let p = Personas.preset(id), p.text == t { edited.removeValue(forKey: id) } else { edited[id] = t }
    }
    func isEdited(_ id: String) -> Bool { id != Personas.customID && edited[id] != nil }
    func reset(_ id: String) { edited.removeValue(forKey: id) }

    /// No persona text: the engine builds the one assistant's prompt from its name.
    var persona: String { "" }

    /// Settings the audio engine sends with each conversation.
    var engineConfig: [String: Any] {
        ["voice": voice, "persona": "", "personality": "",
         "personalityName": "",
         "think": thinkFirst, "web": factCheck, "showThinking": showThinking,
         "noise": noiseMode, "factcheck": factCheckPolicy, "maxtabs": maxTabs, "orch": orchestrator,
         "specialists": "", "confirmtabs": confirmTabs, "sens": (interruptSensitivity * 100).rounded() / 100,
         "temperature": 0.7]
    }
    /// Changes whenever engineConfig would change (for onChange).
    var engineConfigKey: String {
        "\(voice)|\(assistantName)|\(thinkFirst)|\(factCheck)|\(showThinking)|\(brain.rawValue)|\(personality)|\(noiseMode)|\(factCheckPolicy)|\(maxTabs)|\(orchestrator)|\(confirmTabs)|\(Int(interruptSensitivity * 100))"
    }

    @Published var globalHotkey: Bool = (UserDefaults.standard.object(forKey: "airGlobalHotkey") == nil || UserDefaults.standard.bool(forKey: "airGlobalHotkey")) {
        didSet { UserDefaults.standard.set(globalHotkey, forKey: "airGlobalHotkey"); onUIPrefsChanged?() }
    }
    @Published var menuBarIcon: Bool = (UserDefaults.standard.object(forKey: "airMenuBarIcon") == nil || UserDefaults.standard.bool(forKey: "airMenuBarIcon")) {
        didSet { UserDefaults.standard.set(menuBarIcon, forKey: "airMenuBarIcon"); onUIPrefsChanged?() }
    }
    var onUIPrefsChanged: (() -> Void)?
}
