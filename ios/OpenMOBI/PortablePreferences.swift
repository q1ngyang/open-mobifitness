import Foundation
import CryptoKit
import ImageIO

enum PreferenceGroup:String,CaseIterable {
    case appearance = "APPEARANCE", metrics = "METRICS", hints = "HINTS", devices = "DEVICES", overlay = "OVERLAY"
    var title:String { label(self == .hints ? "personal_hints" : self == .overlay ? "floating_settings" : "backup_"+rawValue.lowercased()) }
}

enum PortablePreferences {
    typealias Values = [String:Any]
    static let metricNames = ["duration":"TIME","heart_rate":"HEART","jump_count":"JUMPS",
                              "jump_interruptions":"JUMP_INTERRUPTS","load_weight":"LOAD"]
    static let metricCodes = Dictionary(uniqueKeysWithValues:Set(machines.flatMap(MetricCatalog.choices)).map {
        (metricNames[$0] ?? $0.uppercased(),$0)
    })
    static let types = machines+["HEART","UNKNOWN"]
    static let policies:[String:IdentityPolicy] = ["STARTUP":.startup,"REMEMBER":.remember,"EACH_RECORDING":.each]
    static func personal(_ key:String) -> Bool {
        !["saved_devices","language","packet_logs","identity_policy","personal_hints","target_cadence"].contains(key)
    }
    static func group(_ key:String) -> PreferenceGroup? {
        switch key {
        case "theme","imperial","weight_kg","estimate_met","target_cadence": return .appearance
        case "favorite_workouts": return .metrics
        case "personal_hints": return .hints
        case "saved_devices","language","packet_logs","identity_policy": return .devices
        case "floating_enabled","auto_floating","overlay_position.portrait.x","overlay_position.portrait.y",
             "overlay_position.landscape.x","overlay_position.landscape.y": return .overlay
        default:
            if key.hasPrefix("presets."), (9...100).contains(key.utf16.count) { return .devices }
            let pair = key.components(separatedBy:".")
            if ["training_metrics","compact_metrics","expanded_metrics"].contains(pair[0]),
               pair.count == 1 || (pair.count == 2 && types.contains(pair[1])) { return .metrics }
            return nil
        }
    }
    static func json(_ obj:Any) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys,.withoutEscapingSlashes]),as:UTF8.self)
    }
    static func object(_ raw:Any?) throws -> Values {
        if let obj = raw as? Values { return obj }
        guard let s = raw as? String,let obj = try JSONSerialization.jsonObject(with:Data(s.utf8)) as? Values else { throw TransferError.format }
        return obj
    }
    private static func isBool(_ value:Any?) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }
    static func real(_ value:Any?,range:ClosedRange<Double>) throws -> Double {
        guard let n = value as? NSNumber,!isBool(n),range.contains(n.doubleValue) else { throw TransferError.format }
        return n.doubleValue
    }
    static func checkHints(_ input:Any?,legacy:Bool) throws {
        let hints = try object(input)
        let invalid = TransferError.format
        guard Set(hints.keys).isSubset(of:["frequency","heart","sound","vibration"]) else { throw invalid }
        for key in ["sound","vibration"] where !legacy || hints[key] != nil {
            guard isBool(hints[key]) else { throw invalid }
        }
        func range(_ value:Any?,heart:Bool) throws {
            let range = try object(value)
            guard isBool(range["enabled"]) else { throw invalid }
            func n(_ key:String) throws -> Double? {
                if range[key] == nil { return nil }
                return try real(range[key],range:0...Double.greatestFiniteMagnitude)
            }
            let b = try Bounds(mode:range["enabled"] as? Bool == true ? "CUSTOM" : "OFF",lower:n("lower"),upper:n("upper"))
            guard b.valid(heart:heart) else { throw invalid }
        }
        if !legacy || hints["heart"] != nil { try range(hints["heart"],heart:true) }
        if !legacy || hints["frequency"] != nil {
            for (key,v) in try object(hints["frequency"]) {
                guard (legacy ? types : Array(machines.prefix(5))).contains(key) else { throw invalid }
                try range(v,heart:false)
            }
        }
    }
    static func legacy(_ input:String) throws {
        guard !input.isEmpty else { return }
        let obj = try object(input)
        guard Set(obj.keys).isSubset(of:["version","personal_hints","target_cadence"]),try real(obj["version"],range:1...1) == 1 else { throw TransferError.format }
        if let v = obj["target_cadence"],!(v is NSNull) {
            let n = try real(v,range:1...300)
            guard n == n.rounded() else { throw TransferError.format }
        }
        if let v = obj["personal_hints"],!(v is NSNull) { try checkHints(v,legacy:true) }
    }
    static func validate(_ input:String,profile:Bool = false) throws -> Values {
        if input.isEmpty && profile { return [:] }
        let invalid = TransferError.format
        let root = try object(input)
        guard input.utf16.count <= 1048576,let version = root["version"] as? Int,[1,2].contains(version),!isBool(root["version"]),
              let groups = root["groups"] as? [String],groups.allSatisfy({PreferenceGroup(rawValue:$0) != nil}),
              let values = root["values"] as? Values,values.count <= 256 else { throw invalid }
        for (key,value) in values {
            guard let g = group(key),groups.contains(g.rawValue),!profile || personal(key) else { throw invalid }
            let text = value as? String
            switch key {
            case "language": guard let text, (Catalog.languages+[""]).contains(text) else { throw invalid }
            case "packet_logs","imperial","floating_enabled","auto_floating": guard isBool(value) else { throw invalid }
            case "theme": guard let text,["dark","system","light"].contains(text) else { throw invalid }
            case "identity_policy": guard let text,policies[text] != nil else { throw invalid }
            case "weight_kg": _ = try real(value,range:20...300)
            case "estimate_met": _ = try real(value,range:1...20)
            case "target_cadence":
                let n = try real(value,range:1...300)
                guard n.rounded() == n else { throw invalid }
            case "favorite_workouts":
                guard let ids = value as? [String],ids.count <= 10000,ids.allSatisfy(ProgramIndex.validID) else { throw invalid }
            case "saved_devices":
                guard let text,let devices = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [Values],devices.count <= 16 else { throw invalid }
                var ids = Set<String>()
                for d in devices {
                    guard let address = d["address"] as? String,ids.insert(address.uppercased()).inserted,
                          address.range(of:"^[a-fA-F0-9]{2}(:[a-fA-F0-9]{2}){5}$",options:.regularExpression) != nil,
                          let name = d["name"] as? String,name.utf16.count <= 120,(d["note"] as? String ?? "").utf16.count <= 80,
                          let machine = d["machine"] as? String,types.contains(machine),isBool(d["heart"]) else { throw invalid }
                }
            case "personal_hints":
                guard let text else { throw invalid }
                try checkHints(text,legacy:false)
            default:
                if g == .overlay { _ = try real(value,range:0...1); continue }
                guard let text else { throw invalid }
                if g == .devices {
                    let o = try object(text)
                    guard let kind = o["machine"] as? String,types.contains(kind),
                          let array = o["values"] as? [Any],array.count <= 4,
                          try Set(array.map { try real($0,range:0...3276.7) }).count == array.count else { throw invalid }
                } else {
                    let tokens = text.components(separatedBy:",")
                    let limit = key.hasPrefix("training") ? 12 : key.hasPrefix("compact") ? 2 : 6
                    let names = tokens.compactMap { metricCodes[$0] }
                    guard names.count == tokens.count,names.count <= limit,Set(names).count == names.count else { throw invalid }
                    if let machine = key.split(separator:".").dropFirst().first {
                        guard Set(names).isSubset(of:MetricCatalog.choices(String(machine))) else { throw invalid }
                    }
                }
            }
        }
        if let data = root["appleDisplays"] {
            guard groups.contains("OVERLAY"),let map = data as? Values,Set(map.keys).isSubset(of:types) else { throw invalid }
            _ = try JSONDecoder().decode([String:DisplayOptions].self,from:JSONSerialization.data(withJSONObject:data))
        }
        if root["appleDevices"] != nil || values["saved_devices"] != nil { _ = try saved(root,values) }
        return values
    }

    // Android addresses and Core Bluetooth identifiers occupy distinct namespaces.
    // The optional metadata carries no trust flag or authority to reconnect.
    static func saved(_ root:Values,_ values:Values) throws -> [SavedDevice] {
        var result = [SavedDevice]()
        if let raw = values["saved_devices"] as? String {
            for d in (try JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [Values] ?? []).reversed() {
                guard let id = d["address"] as? String,let name = d["name"] as? String,
                      let machine = d["machine"] as? String,let heart = d["heart"] as? Bool else { throw TransferError.format }
                result.append(SavedDevice(id:id,name:name,machine:machine,heart:heart,note:d["note"] as? String ?? ""))
            }
        }
        if let apple = root["appleDevices"] {
            guard let rows = apple as? [Values],rows.count + result.count <= 16,
                  (root["groups"] as? [String])?.contains("DEVICES") == true else { throw TransferError.format }
            for d in rows {
                guard let raw = d["id"] as? String,let id = UUID(uuidString:raw)?.uuidString,
                      !result.contains(where:{ $0.id == id }),let name = d["name"] as? String,
                      let note = d["note"] as? String,let machine = d["machine"] as? String,
                      isBool(d["heart"]),let heart = d["heart"] as? Bool else { throw TransferError.format }
                let row = SavedDevice(id:id,name:name,machine:machine,heart:heart,note:note)
                guard row.valid else { throw TransferError.format }
                result.append(row)
            }
        }
        return result
    }

    static func envelope(_ values:Values,groups:[PreferenceGroup] = PreferenceGroup.allCases) throws -> String {
        let p = try json(["version":2,"groups":groups.map(\.rawValue),"values":values])
        _ = try validate(p)
        return p
    }
    static func decode(_ raw:String) throws -> PersonalSettings {
        var result = PersonalSettings()
        let values = try validate(raw,profile:true)
        result.portable = raw
        if !raw.isEmpty,let data = try object(raw)["appleDisplays"] {
            result.displays = try JSONDecoder().decode([String:DisplayOptions].self,from:JSONSerialization.data(withJSONObject:data))
        }
        result.theme = values["theme"] as? String ?? "system"
        result.imperial = values["imperial"] as? Bool ?? false
        result.favorites = Set(values["favorite_workouts"] as? [String] ?? [])
        for (key,value) in values {
            if key.hasPrefix("presets.") {
                let item = try object(value)
                let address = String(key.dropFirst(8))
                if let machine = item["machine"] as? String,
                   address == "demo."+machine || address.hasPrefix(machine+".") {
                    result.quickLevels[address] = item["values"] as? [Double]
                }
            } else if key.contains("_metrics"),let tokens = value as? String {
                let name = key.replacingOccurrences(of:"_metrics",with:"")
                result.metrics[name] = tokens.components(separatedBy:",").compactMap { metricCodes[$0] }
            }
        }
        result.migrateDisplayFields()
        return result
    }
    static func encode(_ prefs:PersonalSettings) throws -> String {
        var values = try validate(prefs.portable ?? "",profile:true)
        // A missing Android preference inherits its default. Don't turn an
        // untouched group into explicit overrides on a round trip.
        if values["theme"] != nil || prefs.theme != "system" { values["theme"] = prefs.theme }
        if values["imperial"] != nil || prefs.imperial { values["imperial"] = prefs.imperial }
        if Set(values["favorite_workouts"] as? [String] ?? []) != prefs.favorites {
            values["favorite_workouts"] = prefs.favorites.sorted()
        }
        for (name,ids) in prefs.metrics {
            let parts = name.components(separatedBy:".")
            let key = parts[0]+"_metrics"+parts.dropFirst().map { "."+$0 }.joined()
            values[key] = ids.isEmpty ? nil : ids.map { metricNames[$0] ?? $0.uppercased() }.joined(separator:",")
        }
        for (address,levels) in prefs.quickLevels {
            let pair = address.components(separatedBy:".")
            guard pair.count == 2 else { throw TransferError.format }
            let machine = pair[0] == "demo" ? pair[1] : pair[0]
            values["presets."+address] = try json(["machine":machine,"values":levels])
        }
        var root = try object(envelope(values))
        if !prefs.displays.isEmpty {
            root["appleDisplays"] = try JSONSerialization.jsonObject(with:JSONEncoder().encode(prefs.displays))
        }
        let raw = try json(root)
        _ = try validate(raw,profile:true)
        return raw
    }
    static func shared(_ lib:UserLibrary) throws -> String {
        var v = try lib.sharedPreferences.map { try validate($0) } ?? [:]
        if v["identity_policy"] != nil || lib.policy != .each {
            v["identity_policy"] = policies.first { $0.value == lib.policy }?.key
        }
        if v["language"] != nil || !lib.language.isEmpty { v["language"] = lib.language }
        if v["packet_logs"] != nil || lib.packetLogs != nil { v["packet_logs"] = lib.packetLogs ?? true }
        var android = [Values](),apple = [Values]()
        for row in lib.saved {
            var d:Values = ["name":row.name,"machine":row.machine,"heart":row.heart,"note":row.note]
            if UUID(uuidString:row.id) != nil {
                d["id"] = row.id
                apple.append(d)
            } else {
                d["address"] = row.id
                android.insert(d,at:0)
            }
        }
        if v["saved_devices"] != nil || !android.isEmpty { v["saved_devices"] = try json(android) }
        var root = try object(envelope(v,groups:[.devices]))
        if !apple.isEmpty { root["appleDevices"] = apple }
        let raw = try json(root)
        _ = try validate(raw)
        return raw
    }
    static func restore(_ raw:String,groups:Set<PreferenceGroup>,library:inout UserLibrary) throws {
        let values = try validate(raw).filter { group($0.key).map(groups.contains) == true }
        if groups.contains(.devices) {
            let common = values.filter { group($0.key) == .devices && !personal($0.key) }
            library.devices = try saved(object(raw),common)
            library.language = common["language"] as? String ?? ""
            library.packetLogs = common["packet_logs"] as? Bool
            library.policy = policies[common["identity_policy"] as? String ?? ""] ?? .each
            library.sharedPreferences = try envelope(common,groups:[.devices])
        }
        // v1 stored settings without an owner. Never assign them to the selected user.
        let mine = values.filter { personal($0.key) }
        if !mine.isEmpty || values["personal_hints"] != nil || values["target_cadence"] != nil {
            let i = library.profiles.firstIndex { $0.id == Profile.legacy }
            var p = i.map { library.profiles[$0] } ?? Profile(id:Profile.legacy,name:"Legacy user")
            guard !p.deleted else { return }
            var merged = try validate(encode(p.preferences)).filter { group($0.key).map(groups.contains) != true }
            merged.merge(mine) { _,new in new }
            var prefs = try decode(envelope(merged))
            prefs.displays = p.preferences.displays
            p.preferences = prefs
            if let weight = mine["weight_kg"] as? Double { p.weight = weight }
            if let met = mine["estimate_met"] as? Double { p.met = met; p.metSource = "legacy" }
            var hints = try p.legacyHints.flatMap { $0.isEmpty ? nil : try object($0) } ?? ["version":1]
            for key in ["personal_hints","target_cadence"] where values[key] != nil { hints[key] = values[key] }
            p.legacyHints = try json(hints)
            if let i { library.profiles[i] = p } else { library.profiles.append(p) }
        }
    }
}

extension Profile {
    static func reference(_ data:Data) throws -> String {
        guard data.count <= 2*1024*1024, let source = CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              info[kCGImagePropertyPixelWidth] as? Int == 512,info[kCGImagePropertyPixelHeight] as? Int == 512,
              CGImageSourceCreateImageAtIndex(source,0,nil) != nil else { throw TransferError.format }
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()+".jpg"
    }
    func userRow(image:String) throws -> String {
        let portable = try deleted ? "" : PortablePreferences.encode(preferences)
        return Exchange.row(["1",id,"'"+name,Exchange.cell(weight),String(met),metSource,image,String(createdAt),
                             Exchange.cell(removedAt),String(deleted),"'"+portable,"'"+(legacyHints ?? "")])
    }
}
extension InputRow {
    func profile(image:(String) throws -> Data) throws -> Profile {
        guard let id = try uid(1),let created = try integer(7,Int.max),let met = try numeric(4,20,1) else { throw invalid }
        var p = Profile(id:id,name:string(2),weight:try numeric(3,300,20),met:met,metSource:self[5],
                        createdAt:created,removedAt:try integer(8,Int.max),deleted:try bool(9))
        guard p.valid else { throw invalid }
        if !self[6].isEmpty { p.avatar = try image(self[6]) }
        p.preferences = try PortablePreferences.decode(string(10))
        try PortablePreferences.legacy(string(11))
        p.legacyHints = string(11)
        return p
    }
}
