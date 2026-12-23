import Foundation

enum Exchange {
    static let sessionsHeader = "schema,session_id,start_utc,end_utc,time_zone,device,machine,protocol,elapsed_ms,distance_m,simulated,status,calories_kcal,calories_estimated,distance_estimated,weight_kg,met,workout_id,workout_title,archived,energy_model,owner_user_id,started_user_id,started_user_name,weight_source,met_source,workout_snapshot,capability_snapshot,identity_version,owner_history,entered_stage_ids,plan_completed_ms,completion_pending"
    static let samplesHeader = "schema,session_id,elapsed_ms,cadence_rpm,resistance,speed_mps,distance_m,heart_bpm,power_w,strokes,calories_kcal,incline_percent,stride_m,force_n,step_rate,step_count,target_cadence,power_estimated,jump_count,continuous_jumps,jump_interruptions,repetitions,load_kg,device_duration_sec,dumbbell_few_actions,dumbbell_action_number"

    static func row(_ cells:[String],quoteAll:Bool = true) -> String {
        cells.map { cell in
            // Match Android's Csv.write for reports, including CRLF inside a field.
            if !quoteAll && !cell.utf8.contains(where:{ ",\"\r\n".utf8.contains($0) }) {
                return cell
            }
            return "\"" + cell.replacingOccurrences(of:"\"",with:"\"\"") + "\""
        }.joined(separator:",") + "\r\n"
    }

    static func cell<T>(_ value: T?) -> String { value.map { String(describing: $0) } ?? "" }

    static let workoutsHeader = "schema,workout_id,title,step_index,condition,target,resistance_percent,owner_user_id,machine,stage_id,stage_kind,frequency_mode,frequency_lower,frequency_upper,heart_mode,heart_lower,heart_upper,default_frequency_enabled,default_frequency_lower,default_frequency_upper,default_heart_enabled,default_heart_lower,default_heart_upper,sound,vibration,speed_target_mps,incline_target_percent,legacy_unclassified,cloned_from"
    static let usersHeader = "schema,user_id,name,weight_kg,met,met_source,avatar,created_at,removed_at,deleted,preferences,legacy_hints"

    static func workouts(_ programs:[Program],snapshot:Bool = false) -> String {
        var output = "\u{feff}" + workoutsHeader + "\r\n"
        for p in programs {
            for (i,s) in p.stages.enumerated() {
                var a = ["2",p.id,"'"+p.title,String(i),s.condition,String(s.target),cell(s.percent),p.owner ?? "",p.machine ?? ""]
                a += [snapshot ? s.id : s.archiveID,s.kind,s.frequency.mode,cell(s.frequency.lower),cell(s.frequency.upper),s.heart.mode,cell(s.heart.lower),cell(s.heart.upper)]
                for r in [p.frequency,p.heart] { a += [String(r.enabled),cell(r.lower),cell(r.upper)] }
                a += [String(p.sound),String(p.vibration),cell(s.speed),cell(s.incline),String(p.machine == nil),"'"+(p.clonedFrom ?? "")]
                output += row(a)
            }
        }
        return output
    }

    static func sessionRow(_ w:Workout) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let version = w.identityVersion ?? (w.owner != nil && w.startedUser != nil ? 1 : 0)
        let plan = w.importedPlanID ?? w.program?.id ?? (w.staged ? "" : "free")
        let title = w.workoutName ?? (w.staged ? "10 min" : "")
        let snapshot = w.snapshot ?? w.program.map { workouts([$0],snapshot:true) } ?? ""
        let stageIDs = w.importedEnteredStages ?? w.enteredStages
        let completed = w.importedCompletedMs ?? w.position?.finished
        let status = w.status ?? (w.end == nil ? "active" : "completed")
        var cells = ["7",w.exchangeID,w.originalStart ?? iso.string(from:w.start),w.originalEnd ?? w.end.map(iso.string) ?? "",
                     w.zone,"'"+w.device,w.machine,w.family,String(w.elapsed),cell(w.distance),String(w.demo),status]
        cells += [cell(w.calories),String(w.estimatedCalories == true),String(w.estimatedDistance),cell(w.weight),cell(w.met)]
        cells += ["'"+plan,"'"+title,String(w.archived == true),w.energyModel ?? "",w.owner ?? "",w.startedUser ?? ""]
        cells += ["'"+(w.startedName ?? ""),w.weightSource ?? "",w.metSource ?? "","'"+snapshot,"'"+(w.capabilities ?? "")]
        cells += [String(version),"'"+(w.ownerHistory ?? ""),"'"+stageIDs,cell(completed),String(w.waitingForChoice)]
        return row(cells)
    }
    static func sessions(_ records:[Workout]) -> String {
        records.reduce(into:"\u{feff}"+sessionsHeader+"\r\n") { $0 += sessionRow($1) }
    }
    static func sessions(_ w: Workout) -> String {
        "\u{feff}" + sessionsHeader + "\r\n" + sessionRow(w)
    }

    static func sampleRow(_ session:String,_ point:Point) -> String {
        let m = point.value
        var cells = ["6",session,String(point.id),cell(m.cadence),cell(m.resistance),cell(m.speed),cell(m.distance),cell(m.heart),cell(m.watts)]
        cells += [cell(m.strokes),cell(m.calories),cell(m.incline),cell(m.stride),cell(m.force),cell(m.stepRate),cell(m.steps)]
        cells += [cell(m.targetCadence),String(m.estimated),cell(m.jumps),cell(m.continuousJumps),cell(m.interruptions)]
        cells += [cell(m.repetitions),cell(m.load),cell(m.deviceSeconds),cell(m.dumbbellFew),cell(m.dumbbellNumber)]
        return row(cells)
    }
    static func samples(_ w: Workout, points: [Point]) -> String {
        var result = "\u{feff}" + samplesHeader + "\r\n"
        for point in points { result += sampleRow(w.exchangeID,point) }
        return result
    }
}
