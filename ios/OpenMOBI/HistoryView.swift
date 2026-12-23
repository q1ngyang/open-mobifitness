import Charts
import SwiftUI
import UniformTypeIdentifiers

struct RecordFilter: Equatable {
    var owner = "current"
    var source = 0
    var machine = ""
    var text = ""
    var period = 0
    var anchor = Date()
    var day: Date?
    var requestedRange: DateInterval?
    var all = false
    var year = Calendar(identifier:.gregorian).component(.year,from:Date())
    var month = 0
    var calendar: Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = .current
        c.firstWeekday = 2
        return c
    }
    var component: Calendar.Component { [.weekOfYear,.month,.year][min(period,2)] }
    func interval(at now:Date,overview:Bool) -> DateInterval? {
        if let day { return calendar.dateInterval(of:.day,for:day) }
        if let requestedRange { return requestedRange }
        if all {
            if year == 0 { return nil }
            guard let date = calendar.date(from:DateComponents(year:year,month:max(1,month),day:1)) else { return nil }
            return calendar.dateInterval(of:month == 0 ? .year : .month,for:date)
        }
        if overview { return period == 3 ? nil : calendar.dateInterval(of:component,for:anchor) }
        guard let monthStart = calendar.dateInterval(of:.month,for:now)?.start,
              let start = calendar.date(byAdding:.month,value:-5,to:monthStart),
              let end = calendar.dateInterval(of:.day,for:now)?.end else { return nil }
        return DateInterval(start:start,end:end)
    }
    mutating func toggleArchive() {
        all.toggle()
        day = nil
        requestedRange = nil
    }
    func shifted(_ amount:Int,now:Date = Date()) -> Date? {
        guard !all,period != 3,let range = interval(at:now,overview:true) else { return nil }
        // Changing from a week to a month must keep the original weekday,
        // even if the Monday of that week falls in the previous month.
        let origin = period == 0 ? anchor : range.start
        guard let next = calendar.date(byAdding:component,value:amount,to:origin),
              calendar.compare(next,to:now,toGranularity:.day) != .orderedDescending else { return nil }
        return next
    }
    mutating func chooseYear(_ value:Int) {
        year = value
        if year == 0 { month = 0 }
    }
    mutating func chooseMonth(_ value:Int,now:Date = Date()) {
        month = value
        if year == 0 && month != 0 { year = calendar.component(.year,from:now) }
    }
    // Match HistoryStore's literal date search without treating "%" and "_"
    // as wildcards. Compute this once per query, outside the record loop.
    struct Search {
        let term:String
        let date:String
        init(_ text:String) {
            term = text.trimmingCharacters(in:.whitespacesAndNewlines)
            var normalized = term.replacingOccurrences(of:"/",with:"-")
                .replacingOccurrences(of:"年",with:"-").replacingOccurrences(of:"月",with:"-")
            if normalized.hasSuffix("日") { normalized.removeLast() }
            let parts = normalized.components(separatedBy:"-")
            if (2...3).contains(parts.count),parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
                normalized = parts.enumerated().map { index,part in
                    part.count == 1 && (index != 0 || parts.count != 3) ? "0"+part : part
                }.joined(separator:"-")
            }
            date = normalized
        }
    }
    func matches(_ w:Workout,library:UserLibrary,search:Search? = nil) -> Bool {
        guard w.end != nil, machine.isEmpty || machine == w.machine,
              source == 0 || w.demo == (source == 2) else { return false }
        switch owner {
        case "all": break
        case "current": guard let user = library.current,w.owner == user.id else { return false }
        case "unassigned": if w.owner != nil { return false }
        case "removed": if !library.profiles.contains(where: { $0.id == w.owner && !$0.available }) { return false }
        default: if w.owner != owner { return false }
        }
        let query = search ?? Search(text)
        if query.term.isEmpty || [w.device,w.machine,machineName(w.machine),w.workoutName ?? ""]
            .contains(where:{ $0.localizedCaseInsensitiveContains(query.term) }) { return true }
        let c = calendar.dateComponents([.year,.month,.day],from:w.start)
        return String(format:"%04d-%02d-%02d",c.year ?? 0,c.month ?? 0,c.day ?? 0).contains(query.date)
    }
    func rows(_ records:[Workout],overview:Bool,at date:Date = Date()) -> [Workout] {
        guard let range = interval(at:date,overview:overview) else { return records }
        return records.filter { $0.start >= range.start && $0.start < range.end }
    }
    struct Bucket:Identifiable,Equatable {
        let id:Date
        let label:String
        let minutes:Double

        // Match HistoryBars on Android. Thin only the labels, keeping every
        // day, including zero-minute days, available to the selection gesture.
        static func axisLabels(_ points:[Bucket]) -> [String] {
            guard points.count > 7 else { return points.map(\.label) }
            return (0...4).map { points[$0 * (points.count-1) / 4].label }
        }
    }
    func buckets(_ records:[Workout]) -> [Bucket] {
        let period = day != nil ? 0 : all ? (year == 0 ? 3 : month == 0 ? 2 : 1) : period
        let unit:Calendar.Component = period == 3 ? .year : period == 2 ? .month : .day
        let c = calendar
        let interval = interval(at:anchor,overview:true)
        var totals = [Date:Int]()
        if let interval, requestedRange == nil {
            var key = interval.start
            while key < interval.end {
                totals[key] = 0
                guard let next = c.date(byAdding:unit,value:1,to:key) else { break }
                key = next
            }
        }
        for w in records where w.end != nil {
            if let interval, w.start < interval.start || w.start >= interval.end { continue }
            if let key = c.dateInterval(of:unit,for:w.start)?.start {
                totals[key,default:0] += w.elapsed
            }
        }
        // A week can span two months or years, so day numbers are labels only.
        return totals.sorted(by:{ $0.key < $1.key }).map {
            Bucket(id:$0.key,label:String(c.component(unit,from:$0.key)),minutes:Double($0.value)/60000)
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    @Binding var filter: RecordFilter
    @Binding var recordID: UUID?
    @State private var searching = false
    @State private var page = 0
    @State private var assigning: Workout?
    @State private var deleting: Workout?
    @State private var confirming = false
    @State private var frozen:StatisticsReport?
    @State private var exportScope = ""
    @StateObject private var transfer = TransferModel()
    @FocusState private var focus: Bool
    private let pageSize = 20
    private var matches: [Workout] {
        let search = RecordFilter.Search(filter.text)
        let library = model.library
        return model.records.filter { filter.matches($0,library:library,search:search) }
    }
    private var years: [Int] {
        let c = filter.calendar
        return Set([c.component(.year,from:Date())]+model.records.map { c.component(.year,from:$0.start) }).sorted(by:>)
    }
    private var selectedOwner: String {
        switch filter.owner {
        case "current": return model.current?.name ?? label("user_current")
        case "unassigned": return label("history_unassigned")
        case "all": return label("history_all_users")
        case "removed": return label("user_removed")
        default: return model.library.displayName(filter.owner)
        }
    }
    private var periods: [String] { ["week","month","year","all_items"] }
    private func scopeDescription(_ count:Int) -> String {
        let equipment = filter.machine.isEmpty ? label("history_all_equipment") : machineName(filter.machine)
        var lines = [selectedOwner,equipment + " · " + label(["all_items","real_data","demo"][filter.source])]
        if let range = filter.interval(at:Date(),overview:false) {
            lines.append(rangeTitle(range))
        } else { lines.append(label("all_years")) }
        if !filter.text.isEmpty { lines.append(label("search_history") + " · " + filter.text) }
        lines.append(historyExportDetails(count))
        return lines.joined(separator:"\n")
    }
    var body: some View {
        let selected = recordID.flatMap { id in model.records.first { $0.id == id } }
        GeometryReader { geo in
            if let selected,geo.size.width >= 810,type < .xxLarge {
                // Both columns belong to the same tab. Two independent navigation
                // bars can place the detail actions underneath iPadOS's tab strip.
                NavigationStack {
                    HStack(spacing:0) {
                        ScrollViewReader { proxy in
                            historyList
                                .onAppear { proxy.scrollTo(selected.id,anchor:.center) }
                        }
                        .frame(width:min(470,max(350,geo.size.width * 0.44)))
                        Divider()
                        Detail(workout:selected,closePane:{ recordID = nil }).id(selected.id)
                    }.brandToolbar()
                }
            } else {
                NavigationStack {
                    historyList.brandToolbar()
                        .navigationDestination(isPresented:Binding(
                            get:{ selected != nil },
                            set:{ if !$0 { recordID = nil } }
                        )) {
                            if let selected { Detail(workout:selected).id(selected.id) }
                        }
                }
            }
        }
        .onChange(of:selected?.id) { id in if id == nil { recordID = nil } }
        .onChange(of:filter) { [filter] updated in
            var old = filter
            // The trend period is independent of the paged six-month list.
            old.anchor = updated.anchor
            old.period = updated.period
            if old != updated { page = 0; recordID = nil }
        }
        .onChange(of:model.current?.id) { _ in recordID = nil; reset() }
    }
    private var historyList:some View {
        let matching = matches
        let now = Date()
        let records = filter.rows(matching,overview:false,at:now)
        let totalPages = max(1,(records.count+pageSize-1)/pageSize)
        let current = min(page,totalPages-1)
        let visible = records.dropFirst(current*pageSize).prefix(pageSize)
        return List {
            Section {
                if type.isAccessibilitySize {
                    historyTitle
                    historyActions(records)
                } else {
                    HStack {
                        historyTitle
                        Spacer()
                        historyActions(records)
                    }
                }
                if searching || !filter.text.isEmpty {
                    HStack {
                        TextField(label("search_history"),text:$filter.text).accessibilityIdentifier("history-query").focused($focus)
                            .textFieldStyle(.roundedBorder).submitLabel(.search).autocorrectionDisabled()
                        if !filter.text.isEmpty {
                            Button { filter.text = ""; focus = true } label: {
                                Image(systemName:"xmark.circle.fill").frame(width:44,height:44)
                            }.accessibilityLabel(loc("clearSearch")).accessibilityIdentifier("history-clear")
                                .buttonStyle(.borderless)
                        }
                    }
                }
                ownerMenu
            }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            Section {
                if !filter.all {
                    periodSelection
                    datePicker
                } else if let day = filter.day {
                    Button { filter.day = nil } label: {
                        Label(dateText(day,"yyyy/MM/dd"),systemImage:"xmark.circle")
                    }
                } else if let range = filter.requestedRange {
                    Button { filter.requestedRange = nil } label: {
                        Label(rangeTitle(range),systemImage:"xmark.circle")
                    }.accessibilityIdentifier("history-requested-range")
                } else { archivePicker }
                Overview(filter:filter,records:filter.all ? records : filter.rows(matching,overview:true,at:now))
            } header: { if !filter.all { Text(label("history_overview")).textCase(nil) } }
            Section {
                if records.isEmpty {
                    Text(model.records.isEmpty ? loc("noHistory") : label("no_matches")).foregroundStyle(.secondary).accessibilityIdentifier("history-empty")
                    if !model.records.isEmpty {
                        Button(label("reset_filters"),action:reset).accessibilityIdentifier("history-reset")
                    }
                }
                ForEach(Array(visible.enumerated()),id:\.element.id) { offset,w in
                    if offset == 0 || !filter.calendar.isDate(w.start,equalTo:records[visible.startIndex+offset-1].start,toGranularity:.month) {
                        Text(dateText(w.start,"yyyy / MM")).font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary).listRowSeparator(.hidden)
                    }
                    Button {
                        focus = false
                        recordID = w.id
                    } label: {
                        HStack {
                            row(w)
                            Spacer(minLength:2)
                            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("record-"+w.id.uuidString)
                        .accessibilityAddTraits(recordID == w.id ? .isSelected : [])
                        .listRowBackground(recordID == w.id ? Color.accentColor.opacity(0.12) : Color(uiColor:.secondarySystemGroupedBackground))
                        .swipeActions {
                            if model.canModifyRecords {
                                Button(role:.destructive) { deleting = w } label: { Label(label("delete"),systemImage:"trash") }
                                Button { assigning = w } label: { Label(label("report_change_owner"),systemImage:"person.2") }.tint(.blue)
                            }
                        }
                }
                if !records.isEmpty {
                    HStack {
                        Button { page = current-1 } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                            .accessibilityLabel(label("previous_page")).disabled(current == 0)
                        Spacer()
                        Text(historyPageText(current+1,totalPages,records.count)).monospacedDigit().font(.caption)
                            .multilineTextAlignment(.center).accessibilityIdentifier("history-pages")
                        Spacer()
                        Button { page = current+1 } label: { Image(systemName:"chevron.right").frame(width:44,height:44) }
                            .accessibilityLabel(label("next_page")).disabled(current+1 >= totalPages)
                    }.buttonStyle(.borderless)
                }
                Button(label(filter.all ? "recent_records" : "all_records")) {
                    filter.toggleArchive()
                }.accessibilityIdentifier("history-archive")
            } header: {
                ViewThatFits(in:.horizontal) {
                    HStack { listTitle(records.count); Spacer(); machinePicker }
                    VStack(alignment:.leading) { listTitle(records.count); machinePicker }
                }.textCase(nil)
            }
        }.listStyle(.insetGrouped).scrollDismissesKeyboard(.interactively)
            .modifier(TransferPresentation(transfer:transfer))
            .alert(label("history_export_scope"),isPresented:$confirming) {
                Button(label("cancel"),role:.cancel) { frozen = nil }
                Button(label("confirm")) {
                    if let frozen { transfer.statistics(model,report:frozen) }
                    frozen = nil
                }
            } message: { Text(exportScope) }
            .recordDeletion($deleting) { model.modifyRecord($0,person:nil) }
            .sheet(item:$assigning) { w in
                RecordOwnerEditor(record:w)
            }
    }
    private func reset() { filter = RecordFilter(); searching = false; page = 0 }
    private func listTitle(_ count:Int) -> some View {
        Text(label(filter.all ? "all_records" : "recent_records") + " · \(count)")
            .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("history-list-title")
    }
    private var historyTitle: some View {
        HStack(spacing:4) {
            if filter.all {
                Button { filter.toggleArchive() } label: {
                    Image(systemName:"chevron.left").frame(width:44,height:44)
                }.accessibilityLabel(label("history")).accessibilityIdentifier("history-back").buttonStyle(.borderless)
            }
            Text(label(filter.all ? "all_records" : "history")).font(.title2.bold())
                .fixedSize(horizontal:false,vertical:true)
        }
    }
    private var ownerMenu: some View {
        Menu {
            Picker(label("history_scope"),selection:$filter.owner) {
                Text(label("user_current")).tag("current")
                Text(label("history_all_users")).tag("all")
                Text(label("history_unassigned")).tag("unassigned")
                Text(label("user_removed")).tag("removed")
                ForEach(model.library.profiles.filter { !$0.deleted }) { p in
                    Text(model.library.displayName(p.id)).tag(p.id)
                }
            }
        } label: {
            if type.isAccessibilitySize {
                VStack(alignment:.leading,spacing:4) {
                    Text(label("history_scope")).font(.footnote)
                    HStack {
                        Text(selectedOwner)
                        Spacer()
                        Image(systemName:"chevron.down").font(.caption)
                    }
                    sourceLabel
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
            } else {
                HStack {
                    Image(systemName:"person")
                    Text(label("history_scope") + " · " + selectedOwner)
                    Spacer()
                    sourceLabel
                    Image(systemName:"chevron.down")
                }
            }
        }.font(.subheadline).frame(minHeight:44).accessibilityIdentifier("history-owner")
    }
    @ViewBuilder private var sourceLabel: some View {
        if filter.source != 0 {
            Text(label(filter.source == 1 ? "real_data" : "demo")).font(.caption.bold())
                .accessibilityIdentifier("history-active-source")
        }
    }
    private var machinePicker: some View {
        Picker(label("machine_type"),selection:$filter.machine) {
            Text(label("history_all_equipment")).tag("")
            ForEach(machines + ["UNKNOWN"],id:\.self) { Text(machineName($0)).tag($0) }
        }.pickerStyle(.menu).accessibilityIdentifier("history-equipment")
    }
    private func historyActions(_ records:[Workout]) -> some View {
        HStack(spacing:12) {
            Button { searching.toggle(); focus = searching; if !searching { filter.text = "" } } label: {
                Image(systemName:"magnifyingglass").frame(minWidth:44,minHeight:44)
            }.accessibilityLabel(label("search_history")).accessibilityIdentifier("history-search")
            filterMenu
            Menu {
                Button(label("export_report")) {
                    frozen = StatisticsReport(records,library:model.library)
                    exportScope = scopeDescription(records.count)
                    confirming = true
                }.accessibilityIdentifier("history-export-report")
                Button(label(filter.all ? "recent_records" : "all_records")) {
                    filter.toggleArchive()
                }
                Button(label("export_backup")) { transfer.export(model,include:true) }.disabled(model.identityLocked)
                Button(label("export_exchange")) {
                    transfer.sessions(model,records:records)
                }
                Button(label("import_file")) { transfer.picking = true }.disabled(model.identityLocked)
                Button(label("reset_filters")) { reset() }
            } label: { Image(systemName:"ellipsis.circle").frame(minWidth:44,minHeight:44) }.accessibilityLabel(label("more_actions")).accessibilityIdentifier("history-more")
        }.buttonStyle(.borderless)
    }
    private var filterMenu: some View {
        Menu {
            machinePicker
            Picker(label("source_data"),selection:$filter.source) {
                Text(label("all_items")).tag(0)
                Text(label("real_data")).tag(1)
                Text(label("demo")).tag(2)
            }
            Button(label("reset_filters"),action:reset)
        } label: {
            Image(systemName:filter.source == 0 && filter.machine.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .frame(minWidth:44,minHeight:44)
        }.accessibilityLabel(label("filters")).accessibilityIdentifier("history-filters")
    }
    private func rangeTitle(_ range:DateInterval) -> String {
        let pattern = filter.requestedRange == nil ? "yyyy/MM/dd" : "yyyy/MM/dd HH:mm"
        return dateText(range.start,pattern) + " – " + dateText(range.end.addingTimeInterval(-0.001),pattern)
    }
    private func dateText(_ date:Date,_ format:String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:Catalog.language)
        formatter.calendar = filter.calendar
        formatter.dateFormat = format
        return formatter.string(from:date)
    }
    @ViewBuilder private var periodSelection: some View {
        if type.isAccessibilitySize {
            Picker(label("history_overview"),selection:$filter.period) {
                ForEach(periods.indices,id:\.self) { Text(label(periods[$0])).tag($0) }
            }.pickerStyle(.menu).labelsHidden()
                .accessibilityIdentifier("history-period-picker")
        } else {
            // A full-height target per interval, independent of the date
            // button directly below it (which can also read “All”).
            HStack(spacing:2) {
                ForEach(periods.indices,id:\.self) { i in
                    let selected = filter.period == i
                    Button { filter.period = i } label: {
                        Text(label(periods[i])).font(.subheadline.weight(selected ? .semibold : .regular))
                            .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,minHeight:44)
                            .background(selected ? Color.accentColor.opacity(0.16) : Color.clear,in:Capsule())
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("history-period-"+periods[i])
                }
            }.background(Color(uiColor:.tertiarySystemFill),in:Capsule())
        }
    }
    private var datePicker: some View {
        let now = Date()
        let range = filter.interval(at:now,overview:true)
        let previous = filter.shifted(-1,now:now)
        let next = filter.shifted(1,now:now)
        return HStack {
            Button { if let previous { filter.anchor = previous } } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }
                .disabled(previous == nil)
                .accessibilityLabel(label("previous_period")).accessibilityIdentifier("history-previous")
            Spacer()
            Button { filter.anchor = filter.calendar.startOfDay(for:Date()) } label: {
                Text(range.map { r in
                    filter.period == 0 ?
                    dateText(r.start,"yyyy/MM/dd") + " – " + dateText(r.end.addingTimeInterval(-1),"MM/dd") :
                    dateText(r.start,filter.period == 1 ? "yyyy / MM" : "yyyy")
                } ?? label("all_items"))
                .font(.subheadline.weight(.medium)).multilineTextAlignment(.center).frame(minHeight:44)
            }.accessibilityIdentifier("history-today")
            Spacer()
            Button { if let next { filter.anchor = next } } label: { Image(systemName:"chevron.right").frame(width:44,height:44) }
                .disabled(next == nil).accessibilityLabel(label("next_period"))
                .accessibilityIdentifier("history-next")
        }.buttonStyle(.borderless)
    }
    private var monthNames:[String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:Catalog.language)
        formatter.calendar = filter.calendar
        return formatter.shortMonthSymbols
    }
    @ViewBuilder private var archivePicker: some View {
        let names = monthNames
        Picker(label("select_year"),selection:Binding(get:{ filter.year },set:{ filter.chooseYear($0) })) {
            Text(label("all_years")).tag(0)
            ForEach(years,id:\.self) { Text(String($0)).tag($0) }
        }.pickerStyle(.menu).accessibilityIdentifier("history-year")
        Picker(label("month"),selection:Binding(get:{ filter.month },set:{ filter.chooseMonth($0) })) {
            Text(label("whole_year")).tag(0)
            ForEach(names.indices,id:\.self) { Text(names[$0]).tag($0+1) }
        }.pickerStyle(.menu).accessibilityIdentifier("history-month")
    }
    private func stats(_ w:Workout) -> String {
        let keys = ["JUMP_ROPE","DUMBBELL"].contains(w.machine) ? ["calories"] : ["calories","distance"]
        let metrics = keys.map {
            MetricValue.reading($0,machine:w.machine,family:w.family,live:nil,session:w,totals:nil,
                                imperial:model.preferences.imperial).visible
        }
        return ([recordDuration(w.elapsed)] + metrics).joined(separator:" · ")
    }
    private func row(_ w:Workout) -> some View {
        HStack(spacing:12) {
            Image(systemName:machineIcon(w.machine)).font(.title2).foregroundStyle(Color.accentColor).frame(width:34)
            VStack(alignment:.leading,spacing:4) {
                Text(machineName(w.machine) + (w.demo ? " · " + label("demo") : "")).font(.headline)
                Text(model.library.displayName(w.owner) + " · " + (w.recordedTitle ?? label("plan_unrecorded")))
                    .foregroundStyle(.secondary).font(.caption)
                Text(stats(w)).font(.caption.monospacedDigit())
                Text(dateText(w.start,"yyyy/MM/dd HH:mm")).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical,4)
    }
}

private struct Overview: View {
    let filter: RecordFilter
    let records: [Workout]
    @State private var selected: Date?
    @ScaledMetric(relativeTo:.caption2) private var plotHeight:CGFloat = 108
    var body: some View {
        let sum = ActivityTotals(records)
        let points = filter.all ? [] : filter.buckets(records)
        let hit = points.first { $0.id == selected }
        VStack(alignment:.leading,spacing:12) {
            ViewThatFits(in:.horizontal) {
                HStack { values(sum) }
                VStack(alignment:.leading) { values(sum) }
            }
            let caption = hit.map { $0.label + " · " + displayNumber($0.minutes,digits:1) + " " + label("minute_unit") } ?? label("chart_minutes")
            if !filter.all || sum.demo > 0 {
                let notes = [filter.all ? nil : caption,demoCountNote(sum.demo)]
                Text(notes.compactMap { $0 }.joined(separator:" · "))
                    .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("history-caption")
            }
            if sum.calorieCount < sum.count {
                Text(label("stats_partial")).font(.footnote).foregroundStyle(.secondary)
            }
            if !filter.all { chart(points,selected:hit) }
        }.padding(.vertical,8)
            .onChange(of:filter) { _ in selected = nil }
            .onChange(of:points) { _ in selected = nil }
    }
    private func chart(_ points:[RecordFilter.Bucket],selected hit:RecordFilter.Bucket?) -> some View {
        let maximum = max(1,points.map(\.minutes).max() ?? 0)
        let visibleLabels = Set(RecordFilter.Bucket.axisLabels(points))
        return Chart(points) { b in
                BarMark(x:.value(label("local_date"),b.label),y:.value(label("chart_minutes"),b.minutes))
                    .cornerRadius(3)
                    .opacity(hit == nil || hit?.id == b.id ? 1 : 0.4)
            }
            .chartYScale(domain:0...maximum)
            .chartXAxis {
                // Charts can supply every category even when AxisMarks is
                // given a subset. Filter at the label, not the data series.
                AxisMarks(values:points.map(\.label)) { tick in
                    if let day = tick.as(String.self), visibleLabels.contains(day) {
                        AxisValueLabel(centered:true,anchor:.top) {
                            Text(day).font(.caption.monospacedDigit()).fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values:[0.0,maximum/2,maximum]) { tick in
                    AxisGridLine()
                    if let minutes = tick.as(Double.self) {
                        AxisValueLabel {
                            Text(displayNumber(minutes,digits:1)).monospacedDigit().fixedSize()
                        }
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .chartOverlay { chart in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { touch in
                            let frame:CGRect
                            if #available(iOS 17,*),let plot = chart.plotFrame { frame = geo[plot] }
                            else { frame = geo[chart.plotAreaFrame] }
                            let x = touch.location.x-frame.minX
                            if let key:String = chart.value(atX:x) { selected = points.first { $0.label == key }?.id }
                        })
                }
            }
            .frame(height:min(182,max(108,plotHeight))).accessibilityLabel(label("history_overview"))
            .accessibilityIdentifier("history-bars")
    }
    @ViewBuilder private func values(_ sum:ActivityTotals) -> some View {
        metric(recordDuration(sum.time),label("duration"))
        metric((sum.calorieCount == 0 ? "—" : number(sum.knownCalories,0)) + " kcal",label("calories") + (sum.estimatedCalories ? " ≈" : ""))
        metric(String(sum.count),label("today_count"))
    }
    private func metric(_ value:String,_ key:String) -> some View {
        VStack(alignment:.leading) {
            Text(value).font(.headline.monospacedDigit()).fixedSize()
            Text(key).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).accessibilityElement(children:.combine)
    }
}

extension View {
    // Snapshot the record when the menu opens so that the transaction can
    // detect a change of owner in another window while the alert is visible.
    func recordDeletion(_ selection:Binding<Workout?>, confirm:@escaping (Workout) -> Void) -> some View {
        let shown = Binding(get:{ selection.wrappedValue != nil },
                            set:{ if !$0 { selection.wrappedValue = nil } })
        return alert(label("delete_confirmation"),isPresented:shown,presenting:selection.wrappedValue) { item in
            Button(label("cancel"),role:.cancel) {}
            Button(label("delete"),role:.destructive) { confirm(item) }
        } message: { item in
            Text(machineName(item.machine) + " · " + item.start.formatted() + " · " + elapsed(item.elapsed))
        }
    }
}

struct RecordOwnerEditor:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dismiss) private var dismiss
    let record:Workout
    @State private var selection:Profile?
    var body:some View {
        NavigationStack {
            List {
                Text(label("report_owner_help")).foregroundStyle(.secondary)
                if model.library.available.isEmpty { Text(label("user_empty")) }
                ForEach(model.library.available) { person in
                    let selected = (selection?.id ?? record.owner) == person.id
                    Button {
                        selection = person
                    } label: {
                        HStack(spacing:12) {
                            Avatar(person:person,size:40)
                            Text(model.library.displayName(person.id))
                            Spacer()
                            Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                        }.frame(minHeight:48).contentShape(Rectangle())
                    }.accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("record-owner-"+person.id)
                }
            }.navigationTitle(label("report_change_owner")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) {
                    Button(label("cancel")) { dismiss() }
                } }
                .safeAreaInset(edge:.bottom) {
                    Button {
                        guard let selection else { return }
                        model.modifyRecord(record,person:selection)
                        dismiss()
                    } label: {
                        Text(label("confirm")).frame(maxWidth:.infinity,minHeight:44)
                    }.buttonStyle(.borderedProminent).padding().background(.regularMaterial)
                        .disabled(!model.canModifyRecords || selection == nil || selection?.id == record.owner)
                        .accessibilityIdentifier("confirm-record-owner")
                }
        }
    }
}

extension History {
    func changeRecord(_ expected:Workout,person:Profile?) throws {
        try db.transaction {
            guard expected.end != nil,try db.count("SELECT count(*) FROM sessions WHERE ended IS NULL") == 0 else {
                throw UserLibrary.Problem.stale
            }
            var latest:Workout?
            try db.execute("SELECT body FROM sessions WHERE id=? AND ended IS NOT NULL",[.text(expected.id.uuidString)]) {
                latest = try JSONDecoder().decode(Workout.self,from:$0.data())
            }
            guard let latest,latest.owner == expected.owner,latest.start == expected.start,
                  latest.ownerHistory == expected.ownerHistory else { throw UserLibrary.Problem.stale }
            if let person {
                guard try library().available.contains(person) else { throw UserLibrary.Problem.stale }
                try assign(expected.id,to:person.id)
            } else { try remove(latest) }
        }
    }
}

extension TrainingModel {
    var canModifyRecords:Bool { !identityLocked && !readingRecords && selection == nil }
    func modifyRecord(_ workout:Workout, person:Profile?) {
        guard canModifyRecords,let store else { notice = "identity_locked"; return }
        do {
            try store.changeRecord(workout,person:person)
            try refreshHistory()
        } catch UserLibrary.Problem.stale {
            notice = "recordChanged"
            try? refreshHistory()
        } catch { storageError = true }
    }
}
