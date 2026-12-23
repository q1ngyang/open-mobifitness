import SwiftUI

// Some machines subscribe before the first counter arrives. Check the whole
// program, including later stages, before committing even the initial row.
struct PendingProgramStart {
    static let timeout: TimeInterval = 8
    let id = UUID()
    let program: Program
    let userID: String
    let connectionID: UUID
    let requestedAt: TimeInterval

    enum Decision { case wait, start, expired, invalidated }

    static func hasCounters(for program: Program, in reading: Reading?) -> Bool {
        program.stages.allSatisfy { stage in
            switch stage.condition {
            case "DISTANCE": return reading?.distance != nil
            case "STROKES": return reading?.strokes != nil
            default: return true
            }
        }
    }

    func decision(at time: TimeInterval, user: String?, machine: String,
                  connection: UUID?, reading: Reading?) -> Decision {
        guard user == userID, machine == program.machine, connection == connectionID else { return .invalidated }
        guard time - requestedAt < Self.timeout else { return .expired }
        return Self.hasCounters(for:program,in:reading) ? .start : .wait
    }
}

struct SelectionRequest: Identifiable {
    let id = UUID()
    let window: UUID?
    var recording = false
    var program: Program?
    var machine: String?
    var generation: UUID?
    var connection: ObjectIdentifier?
}

extension TrainingModel {
    var current: Profile? { library.current }
    var preferences: PersonalSettings { library.preferences }
    var identityLocked: Bool { recorder != nil || busy }
    var managementLocked: Bool { identityLocked || readingRecords || selection?.recording == true }
    var inUse: Bool { recorder != nil || controlOnly }
    var theme: ColorScheme? {
        switch preferences.theme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
    var locale: Locale { library.language.isEmpty ? .autoupdatingCurrent : Locale(identifier: library.language) }

    func applyLibrary(_ updated: UserLibrary) {
        let switched = updated.selected != library.selected
        let weightChanged = updated.current?.weight != current?.weight
        // HuanTong receives the person's weight during connection setup.
        // Editing it in place also invalidates that setup.
        let reconnect = (switched || weightChanged) && family == "HUANTONG" && equipment != nil
        if switched {
            display.clear()
            monitoringID = UUID()
            radio.disconnect(true)
            if radio.pending(false) { radio.disconnect(false) }
            clearLevel()
            equipment?.clearUser()
            live = nil
        }
        if reconnect {
            radio.disconnect(false)
            notice = "user_reconnect_required"
        }
        Catalog.override = updated.language
        library = updated
        radio.tracing = updated.packetLogs ?? true
        reloadDisplay()
    }

    func reloadDisplay() {
        let value = preferences.displays[recorder?.workout.machine ?? machine] ?? DisplayOptions()
        if value != displayOptions {
            applyingPreferences = true
            displayOptions = value
            applyingPreferences = false
        }
    }

    @discardableResult func updateLibrary(_ change: (inout UserLibrary) throws -> Void) -> Bool {
        guard !busy, let store else { return false }
        do {
            var updated = library
            try change(&updated)
            try store.writeLibrary(updated)
            applyLibrary(updated)
            return true
        } catch UserLibrary.Problem.duplicate { notice = "user_duplicate" }
        catch UserLibrary.Problem.invalid { notice = "invalid_input" }
        catch UserLibrary.Problem.stale { notice = "plan_stale_user" }
        catch { storageError = true }
        return false
    }

    func preview(_ person: Profile, unassigned: Bool) -> OwnershipPreview? {
        guard !managementLocked, let store else { return nil }
        do { return try store.preview(person.id, library, unassigned: unassigned) }
        catch { storageError = true; return nil }
    }
    @discardableResult func changeOwnership(_ action: History.OwnershipChange, _ preview: OwnershipPreview) -> Bool {
        guard !managementLocked, let store else { return false }
        do {
            applyLibrary(try store.change(action, expected: preview))
            try refreshHistory()
            return true
        } catch UserLibrary.Problem.stale {
            notice = "ownership_preview_changed"
            return false
        } catch { storageError = true; return false }
    }
    func chooseUser() {
        guard !identityLocked, selection == nil else { return }
        selection = SelectionRequest(window: owner)
    }
    func choose(_ profile: Profile, request: SelectionRequest) {
        guard !identityLocked, let selected = selection, selected.id == request.id,
              selected.window == owner, library.available.contains(where: { $0.id == profile.id }) else { return }
        if selected.recording && (selected.machine != machine || !connected || selected.generation != monitoringID ||
                                  selected.connection != equipment.map(ObjectIdentifier.init)) {
            selection = nil
            notice = "connection_lost"
            return
        }
        guard updateLibrary({ $0.selected = profile.id }) else { return }
        startupConfirmed = true
        selection = nil
        if selected.recording { beginRecording(selected.program) }
    }
    func favorite(_ program: Program) {
        guard current != nil else { chooseUser(); return }
        guard program.builtin || program.owner == current?.id else { return }
        updateLibrary { lib in
            if !lib.preferences.favorites.insert(program.id).inserted { lib.preferences.favorites.remove(program.id) }
        }
    }

    func start(_ program: Program? = nil) {
        guard !identityLocked, selection == nil, connected, machines.contains(machine) else { return }
        if current == nil || library.policy == .each || (library.policy == .startup && !startupConfirmed) {
            selection = SelectionRequest(window: owner, recording: true, program: program,
                                         machine: machine, generation: monitoringID, connection: equipment.map(ObjectIdentifier.init))
        } else { beginRecording(program) }
    }
    func enterControl() {
        guard !inUse, connected, !busy, selection == nil else { return }
        monitoringID = UUID()
        controlOnly = true
        showTraining = true
    }
    func exitControl() {
        guard controlOnly, recorder == nil else { return }
        selection = nil
        controlOnly = false
        display.clear()
        monitoringID = UUID()
        clearLevel()
        radio.disconnect(true)
        radio.disconnect(false)
        showTraining = false
    }
}
