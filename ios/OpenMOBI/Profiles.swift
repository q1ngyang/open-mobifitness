import Foundation

struct Profile: Codable, Identifiable, Equatable {
    static let legacy = "95785d7e-77bb-4622-a641-6171369af043"
    var id = freshID()
    var name: String
    var weight: Double?
    var met = 5.0
    var metSource = "default"
    var avatar: Data?
    var createdAt = Int(Date().timeIntervalSince1970 * 1000)
    var removedAt: Int?
    var deleted = false
    var preferences = PersonalSettings()
    var legacyHints: String?
    var available: Bool { removedAt == nil && !deleted }
    var initial: String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count == 2, value.first == "小" { return String(value.suffix(1)) }
        return String(value.prefix(1)).uppercased()
    }
    var normalized: String { name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping.lowercased() }
    var validName: Bool {
        !normalized.isEmpty && name.unicodeScalars.count <= 24 &&
        !name.unicodeScalars.contains { $0.value <= 31 || (127...159).contains($0.value) }
    }
    var valid: Bool {
        validName && (1...20).contains(met) && ["default", "user", "legacy"].contains(metSource) &&
        (weight.map { (20...300).contains($0) } ?? true) &&
        UUID(uuidString: id)?.uuidString.lowercased() == id && createdAt >= 0 && (removedAt ?? 0) >= 0 && (!deleted || removedAt != nil)
    }
}

struct PersonalSettings: Codable, Equatable {
    var imperial = false
    var theme = "system"
    var favorites = Set<String>()
    var displays = [String: DisplayOptions]()
    var metrics = [String: [String]]()
    var quickLevels = [String: [Double]]()
    var portable: String?
}

extension PersonalSettings {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        imperial = try fields.decode(Bool.self,forKey:.imperial)
        theme = try fields.decode(String.self,forKey:.theme)
        favorites = try fields.decode(Set<String>.self,forKey:.favorites)
        displays = try fields.decode([String:DisplayOptions].self,forKey:.displays)
        metrics = try fields.decode([String:[String]].self,forKey:.metrics)
        quickLevels = try fields.decode([String:[Double]].self,forKey:.quickLevels)
        portable = try fields.decodeIfPresent(String.self,forKey:.portable)
        migrateDisplayFields()
    }

    // A previously hidden heart rate must not surface automatically on
    // upgrade. Move that choice into the two editable lists exactly once.
    mutating func migrateDisplayFields() {
        for (machine,options) in displays where options.legacyHeartExclusion {
            for page in DisplayPage.allCases {
                let fields = MetricCatalog.selected(self,machine:machine,scope:page.scope).filter { $0 != "heart_rate" }
                let defaults = MetricCatalog.selected(PersonalSettings(),machine:machine,scope:page.scope)
                metrics[page.scope+"."+machine] = fields.isEmpty ? defaults.filter { $0 != "heart_rate" } : fields
            }
            displays[machine] = DisplayOptions(selected:options.selected)
        }
    }
}

enum IdentityPolicy: String, Codable, CaseIterable {
    case each = "user_policy_recording"
    case startup = "user_policy_startup"
    case remember = "user_policy_remember"
}

struct UserLibrary: Codable, Equatable {
    var profiles = [Profile]()
    var selected: String?
    var policy = IdentityPolicy.each
    var language = ""
    var plans = [Program]()
    var unassignedPreferences = PersonalSettings()
    var sharedPreferences: String?
    var packetLogs:Bool?
    var devices:[SavedDevice]?
    var current: Profile? { profiles.first { $0.id == selected && $0.available } }
    var available: [Profile] { profiles.filter(\.available) }
    var preferences: PersonalSettings {
        get { current?.preferences ?? unassignedPreferences }
        set {
            if let i = profiles.firstIndex(where: { $0.id == selected && $0.available }) {
                profiles[i].preferences = newValue
            } else { unassignedPreferences = newValue }
        }
    }
    var personal: [Program] { plans.filter { $0.owner == current?.id && $0.owner != nil } }
    func displayName(_ id: String?) -> String {
        guard let p = profiles.first(where: { $0.id == id && !$0.deleted }) else { return label("history_unassigned") }
        let suffix = profiles.filter { $0.normalized == p.normalized && !$0.deleted }.count > 1 ? " · " + p.id.prefix(8) : ""
        return p.name + suffix + (p.available ? "" : " · " + label("user_removed"))
    }
    enum Problem: Error { case invalid, duplicate, locked, stale }
    mutating func save(_ p: Profile) throws {
        guard p.valid, p.available else { throw Problem.invalid }
        guard !available.contains(where: { $0.id != p.id && $0.normalized == p.normalized }) else { throw Problem.duplicate }
        if let i = profiles.firstIndex(where: { $0.id == p.id }) {
            guard profiles[i].available else { throw Problem.stale }
            profiles[i] = p
        } else {
            profiles.append(p)
        }
    }
    mutating func save(_ p: Program) throws {
        guard let current, current.id == p.owner, !p.builtin, p.valid, p.machine != nil,
              !Catalog.shared.programs.contains(where: { $0.id == p.id }) else { throw Problem.invalid }
        if let i = plans.firstIndex(where: { $0.id == p.id }) {
            guard plans[i].owner == current.id else { throw Problem.stale }
            plans[i] = p
        } else { plans.append(p) }
    }
    mutating func remove(_ id: String, erase: Bool) throws {
        guard let i = profiles.firstIndex(where: { $0.id == id && !$0.deleted }) else { throw Problem.stale }
        profiles[i].removedAt = Int(Date().timeIntervalSince1970 * 1000)
        if erase {
            let ids = Set(plans.filter { $0.owner == id }.map(\.id))
            plans.removeAll { $0.owner == id }
            profiles[i].deleted = true
            profiles[i].preferences = PersonalSettings()
            profiles[i].avatar = nil
            profiles[i].legacyHints = nil
            profiles[i].weight = nil
            profiles[i].met = 5
            profiles[i].metSource = "default"
            profiles[i].name = "—"
            for k in profiles.indices { profiles[k].preferences.favorites.subtract(ids) }
        }
        if selected == id { selected = nil }
    }
    mutating func restore(_ id: String) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id && !$0.deleted }) else { throw Problem.stale }
        guard !available.contains(where:{ $0.id != id && $0.normalized == profiles[index].normalized }) else {
            throw Problem.duplicate
        }
        profiles[index].removedAt = nil
    }
}

struct OwnershipPreview: Equatable, Identifiable {
    let person: Profile
    let displayName: String
    let unassigned: Bool
    let sessions: Set<UUID>
    let plans: [Program]
    var id: String { person.id }
}

extension History {
    func library() throws -> UserLibrary {
        var result = UserLibrary()
        try db.execute("SELECT body FROM library WHERE id=1") {
            result = try JSONDecoder().decode(UserLibrary.self, from: $0.data())
        }
        return result
    }
    func writeLibrary(_ library: UserLibrary) throws {
        try db.execute("INSERT OR REPLACE INTO library(id,body) VALUES(1,?)", [.bytes(try JSONEncoder().encode(library))])
    }
    func preview(_ id: String, _ library: UserLibrary, unassigned: Bool) throws -> OwnershipPreview {
        guard let person = library.profiles.first(where: { $0.id == id && !$0.deleted }) else {
            throw UserLibrary.Problem.stale
        }
        var ids = Set<UUID>()
        let filter = unassigned ? "owner IS NULL" : "owner=?"
        try db.execute("SELECT id FROM sessions WHERE ended IS NOT NULL AND " + filter, unassigned ? [] : [.text(id)]) {
            guard let key = UUID(uuidString: $0.text() ?? "") else { throw UserLibrary.Problem.invalid }
            ids.insert(key)
        }
        // Another window may edit a plan or profile without changing its ID
        // or the number of items shown in the removal sheet.
        return OwnershipPreview(person:person,displayName:library.displayName(id),unassigned:unassigned,sessions:ids,
                                plans:unassigned ? [] : library.plans.filter { $0.owner == id })
    }
    enum OwnershipChange { case retire, erase, claim }
    func change(_ action: OwnershipChange, expected: OwnershipPreview) throws -> UserLibrary {
        try db.transaction {
            var lib = try library()
            guard try db.count("SELECT count(*) FROM sessions WHERE ended IS NULL") == 0,
                  try preview(expected.id, lib, unassigned: action == .claim) == expected else {
                throw UserLibrary.Problem.stale
            }
            if action == .claim {
                guard lib.available.contains(where: { $0.id == expected.id }) else { throw UserLibrary.Problem.stale }
                for id in expected.sessions { try assign(id, to: expected.id) }
            } else {
                try lib.remove(expected.id, erase: action == .erase)
                if action == .erase {
                    try db.execute("DELETE FROM sessions WHERE owner=? AND ended IS NOT NULL", [.text(expected.id)])
                }
            }
            try writeLibrary(lib)
            return lib
        }
    }
    func assign(_ id: UUID, to owner: String) throws {
        var value: Workout?
        try db.execute("SELECT body FROM sessions WHERE id=? AND ended IS NOT NULL", [.text(id.uuidString)]) {
            value = try JSONDecoder().decode(Workout.self, from: $0.data())
        }
        guard var value else { throw UserLibrary.Problem.stale }
        if value.owner == owner { return }
        let data = Data((value.ownerHistory.flatMap { $0.isEmpty ? nil : $0 } ?? "[]").utf8)
        guard var events = try JSONSerialization.jsonObject(with:data) as? [[String:Any]], events.count < 1000 else {
            throw UserLibrary.Problem.invalid
        }
        let previous:Any = value.owner as Any? ?? NSNull()
        events.append(["id":freshID(),"at":ISO8601DateFormatter().string(from:Date()),"from":previous,"to":owner])
        value.ownerHistory = String(decoding:try JSONSerialization.data(withJSONObject:events,options:.sortedKeys),as:UTF8.self)
        value.owner = owner
        try writeHeader(value, body: JSONEncoder().encode(value))
    }
}
