import Foundation

struct SavedDevice:Identifiable,Codable,Equatable {
    let id:String
    var name:String
    var machine:String
    var heart:Bool
    var note = ""
    // A restored identifier is descriptive. Only a connection established on
    // this installation may supply a Core Bluetooth reconnect identifier.
    var local = false
    var peripheral:UUID? { local ? UUID(uuidString:id) : nil }
    var title:String { !note.isEmpty ? note : name.isEmpty ? loc("unnamed") : name }
    var valid:Bool {
        (UUID(uuidString:id) != nil || id.range(of:"^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$",options:.regularExpression) != nil)
        && name.utf16.count <= 120 && note.utf16.count <= 80 && PortablePreferences.types.contains(machine)
    }
}

extension UserLibrary {
    var saved:[SavedDevice] { devices ?? [] }
    mutating func remember(_ row:SavedDevice) {
        guard row.valid else { return }
        var entry = row
        let prior = saved.first { $0.id == row.id }
        if let prior { entry.note = prior.note }
        if entry == prior { return }
        devices = Array((saved.filter { $0.id != row.id }+[entry]).suffix(16))
    }
    mutating func rename(_ device:SavedDevice,note:String?) throws {
        guard let i = saved.firstIndex(where:{ $0 == device }) else { throw Problem.stale }
        if let note {
            guard note.utf16.count <= 80 else { throw Problem.invalid }
            devices?[i].note = note.trimmingCharacters(in:.whitespacesAndNewlines)
        } else {
            devices?.remove(at:i)
            let keys = [device.id,device.machine+"."+device.id]
            var prefs = preferences
            for key in keys { prefs.quickLevels.removeValue(forKey:key) }
            if let encoded = prefs.portable {
                var v = try PortablePreferences.validate(encoded,profile:true)
                for key in keys { v.removeValue(forKey:"presets."+key) }
                prefs.portable = try PortablePreferences.envelope(v)
            }
            preferences = prefs
        }
    }

    mutating func migrateSaved(_ defaults:UserDefaults) {
        guard devices == nil else { return }
        devices = []
        for heart in [false,true] {
            guard let key = defaults.string(forKey:"id-\(heart)"),let uuid = UUID(uuidString:key) else { continue }
            remember(SavedDevice(id:uuid.uuidString,name:defaults.string(forKey:"name-\(heart)") ?? "",
                                 machine:heart ? "HEART" : "UNKNOWN",heart:heart,local:true))
        }
    }
}

extension TrainingModel {
    var recordingEquipment:UUID? {
        if let w = recorder?.workout,!w.demo {
            if let id = w.peripheralID { return id }
            let matches = library.saved.filter { !$0.heart && $0.local && $0.name == w.device }
            return matches.count == 1 ? matches[0].peripheral : nil
        }
        return nil
    }
    func permitsDevice(_ id:UUID,heart:Bool) -> Bool {
        guard !demo,!busy,selection == nil else { return false }
        if heart || recorder == nil { return true }
        return recordingEquipment == id
    }
    func remember(_ item:Nearby,heart:Bool,machine:String) {
        guard !demo else { return }
        let entry = SavedDevice(id:item.id.uuidString,name:item.name,machine:heart ? "HEART" : machine,heart:heart,local:true)
        updateLibrary { $0.remember(entry) }
    }
}
