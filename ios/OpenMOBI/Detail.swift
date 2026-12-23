import SwiftUI
import Charts
import UniformTypeIdentifiers

// Grid's equally flexible columns can overflow a List cell even when its
// ideal width passes ViewThatFits. Reserve each column's widest actual value
// (including units) first, and share only the space left over.
private struct PerformanceTable: Layout {
    struct Measurements {
        var widths = [CGFloat](repeating:0,count:4)
        var heights:[CGFloat]
        var minimum:CGFloat { widths.reduce(0,+) }
    }

    func makeCache(subviews:Subviews) -> Measurements {
        var measured = Measurements(heights:Array(repeating:0,count:(subviews.count+3)/4))
        for (index,cell) in subviews.enumerated() {
            let size = cell.sizeThatFits(.unspecified)
            let column = index%4, row = index/4
            measured.widths[column] = max(measured.widths[column],ceil(size.width))
            measured.heights[row] = max(measured.heights[row],ceil(size.height))
        }
        return measured
    }

    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Measurements) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? cache.minimum
        return CGSize(width:max(cache.minimum,width),height:cache.heights.reduce(0,+))
    }

    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Measurements) {
        let extra = max(0,bounds.width-cache.minimum)/4
        var x = bounds.minX, y = bounds.minY
        for (index,cell) in subviews.enumerated() {
            let column = index%4
            let width = cache.widths[column]+extra, height = cache.heights[index/4]
            cell.place(at:CGPoint(x:x,y:y),anchor:.topLeading,proposal:ProposedViewSize(width:width,height:height))
            if column == 3 {
                x = bounds.minX
                y += height
            }
            else { x += width }
        }
    }
}

struct Detail:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let workout:Workout
    var justSaved = false
    var closePane:(() -> Void)? = nil
    @State private var summary:SessionSummary?
    @State private var choosing:Workout?
    @State private var deleting:Workout?
    @State private var actionRecord:Workout?
    @State private var pendingAction:(RecordAction,Workout)?
    private enum RecordAction { case statistics, samples, correct, delete }
    @StateObject private var transfer = TransferModel()
    @State private var failed = false
    @State private var choice:SeriesMetric?
    @State private var selectedMark:Int?
    @State private var showPlan = false
    @State private var showSource = false
    private var w:Workout { model.records.first { $0.id == workout.id } ?? workout }
    private var imperial:Bool { model.preferences.imperial }

    private var heading:some View {
        Text(label(justSaved ? "workout_saved" : "workout_detail"))
            .font(.headline).accessibilityAddTraits(.isHeader)
            .fixedSize(horizontal:false,vertical:true)
    }

    var body:some View {
        if let closePane {
            // The Duo scrolls a confirmation toolbar item off the screen with
            // the title. Keep both pane actions outside the scrolling lists.
            VStack(spacing:0) {
                HStack(spacing:8) {
                    Button(action:closePane) {
                        Image(systemName:"xmark").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel(label("close")).accessibilityIdentifier(justSaved ? "close-report" : "close-detail")
                    if type.isAccessibilitySize {
                        Spacer()
                    } else {
                        heading.multilineTextAlignment(.center).frame(maxWidth:.infinity)
                    }
                    actions.labelStyle(.iconOnly)
                }.padding(.horizontal,8)
                Divider()
                content
            }.background(Color(uiColor:.systemGroupedBackground))
        } else {
            content.navigationTitle(label("workout_detail")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.navigationBarTrailing) { actions } }
        }
    }

    private var actions:some View {
        Button {
            pendingAction = nil
            actionRecord = w
        } label: {
            let title = Label(label("more_actions"),systemImage:"ellipsis.circle")
            if closePane == nil { title }
            else { title.frame(minWidth:44,minHeight:44).contentShape(Rectangle()) }
        }
            .accessibilityIdentifier("record-more")
    }

    private func actionSheet(_ item:Workout) -> some View {
        func select(_ action:RecordAction) {
            pendingAction = (action,item)
            actionRecord = nil
        }
        return NavigationStack {
            List {
                Section {
                    Button(label("export_report")) { select(.statistics) }
                        .disabled(exportDisabled).accessibilityIdentifier("record-menu-statistics")
                    Button(label("export_samples")) { select(.samples) }
                        .disabled(exportDisabled).accessibilityIdentifier("record-menu-samples")
                }
                Section {
                    Button(label("report_change_owner")) { select(.correct) }
                        .disabled(!model.canModifyRecords).accessibilityIdentifier("record-correct")
                    Button(label("delete"),role:.destructive) { select(.delete) }
                        .disabled(!model.canModifyRecords).accessibilityIdentifier("record-delete")
                }
            }
            .navigationTitle(machineName(item.machine)+" · "+recordDuration(item.elapsed))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(label("cancel")) { actionRecord = nil }.accessibilityIdentifier("record-actions-cancel")
                }
            }
        }.presentationDetents(type.isAccessibilitySize ? [.large] : [.medium,.large])
    }

    // Present the next sheet or confirmation only after the previous one has
    // gone away. The store checks the snapshot again before a mutation.
    private func performPendingAction() {
        guard let (action,snapshot) = pendingAction else { return }
        pendingAction = nil
        guard snapshot.id == workout.id,let item = model.records.first(where:{ $0.id == snapshot.id }),
              item.owner == snapshot.owner,item.start == snapshot.start,item.ownerHistory == snapshot.ownerHistory else {
            model.notice = "recordChanged"
            return
        }
        switch action {
        case .statistics: if !exportDisabled { exportStatistics() }
        case .samples: if !exportDisabled { transfer.samples(model,record:item) }
        case .correct: if model.canModifyRecords { choosing = item }
        case .delete: if model.canModifyRecords { deleting = item }
        }
    }

    private var exportDisabled:Bool { model.busy || model.readingRecords || summary == nil }
    private func exportStatistics() {
        transfer.statistics(model,report:StatisticsReport([w],library:model.library))
    }
    private var keys:[SeriesMetric] {
        guard let summary else { return [] }
        return w.reportSeries.filter { $0 == .heart || summary.available.contains($0) }
    }
    @ViewBuilder private var measurements:some View {
        Section {
            if closePane != nil && type.isAccessibilitySize { heading }
            overview
        }
        if let summary {
            if summary.samples == 0 { Text(label("no_samples")).foregroundStyle(.secondary) }
            else {
                Section {
                    performance(summary)
                        .listRowInsets(EdgeInsets(top:14,leading:12,bottom:14,trailing:12))
                        .listRowSeparator(.hidden)
                    if w.machine == "DUMBBELL" { Text(label("report_no_sets")) }
                }
            }
        } else if !failed {
            ProgressView()
        }
    }

    @ViewBuilder private var analysis:some View {
        if let summary {
            if summary.samples > 0 {
                Section(label("workout_metrics")) { plot(keys,summary) }
            }
            Section {
                DisclosureGroup(label("report_plan_snapshot"),isExpanded:$showPlan) { snapshot }
                DisclosureGroup(isExpanded:$showSource) {
                    quality(summary)
                } label: {
                    VStack(alignment:.leading,spacing:3) {
                        Text(label("source_quality"))
                        Text(w.device).font(.footnote).foregroundStyle(.secondary)
                    }.accessibilityIdentifier("record-source")
                }
            }
        }
        Section {
            Button(label("export_report"),action:exportStatistics).accessibilityIdentifier("detail-export-report")
            Button("sessions.csv") { transfer.sessions(model,records:[w]) }
            Button(label("export_samples")) { transfer.samples(model,record:w) }.accessibilityIdentifier("samples.csv")
        } header:{ Text("export") } footer:{ Text(label("export_help")) }
            .disabled(exportDisabled)
    }

    private var content:some View {
        GeometryReader { geo in
            if geo.size.width >= 840 && type <= .xLarge {
                HStack(spacing:0) {
                    List { measurements }
                    Divider()
                    List { analysis }
                }
            } else {
                List { measurements; analysis }
            }
        }
        .task(id:workout.id) {
            guard let root = model.store?.root else { failed = true; return }
            let original = workout
            let worker = Task.detached(priority:.userInitiated) { try History(root:root).summary(original) }
            do {
                summary = try await withTaskCancellationHandler(operation:{ try await worker.value },onCancel:{ worker.cancel() })
            } catch is CancellationError {} catch { failed = true }
        }
        .sheet(item:$actionRecord,onDismiss:performPendingAction,content:actionSheet)
        .onChange(of:model.owner) { _ in
            pendingAction = nil
            actionRecord = nil
            deleting = nil
            choosing = nil
        }
        .recordDeletion($deleting) { expected in
            model.modifyRecord(expected,person:nil)
            if !model.records.contains(where:{ $0.id == expected.id }) {
                if let closePane { closePane() } else { dismiss() }
            }
        }
        .sheet(item:$choosing) { snapshot in
            RecordOwnerEditor(record:snapshot)
        }
        .modifier(TransferPresentation(transfer:transfer))
        .alert("storageError",isPresented:$failed) { Button("ok",role:.cancel) {} }
    }

    private var overview:some View {
        VStack(alignment:.leading,spacing:8) {
            Label(machineName(w.machine)+(w.demo ? " · "+label("demo") : ""),systemImage:machineIcon(w.machine)).font(.title2.bold())
            Text(w.recordedTitle ?? label("plan_unrecorded")).font(.headline)
            Text(w.start.formatted()).font(.footnote).foregroundStyle(.secondary)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) { owner; Spacer(minLength:0); correctOwner }
                VStack(alignment:.leading,spacing:4) { owner; correctOwner }
            }
            if summary?.samples == 0 || failed {
                LabeledContent(label("status_label"),value:label(w.reportStatus))
            }
            Divider()
            Text(recordDuration(w.elapsed)).font(.largeTitle.bold()).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
            ForEach(w.distanceApplicable ? ["distance","calories","average_speed"] : ["calories"],id:\.self) { key in
                let value = MetricValue.reading(key,machine:w.machine,family:w.family,live:nil,session:w,totals:nil,imperial:imperial)
                if key != "average_speed" || value.text != "—" {
                    let calories = w.calories.map { (w.estimatedCalories == true ? "≈" : "")+number($0,0)+" kcal" } ?? "—"
                    LabeledContent(label(key == "average_speed" ? "report_overall_speed" : key),value:key == "calories" ? calories : value.visible)
                        .accessibilityIdentifier("report-"+key)
                }
            }
            if let summary {
                ForEach(w.reportCounts,id:\.self) { key in
                    if let n = summary.counts[key] { LabeledContent(label(key),value:String(n)).accessibilityIdentifier("report-"+key) }
                    else if key == "jump_count" || key == "repetitions" { LabeledContent(label(key),value:"—") }
                }
            }
            if let completed = w.position?.finished ?? w.importedCompletedMs {
                LabeledContent(label("plan_time"),value:elapsed(completed))
                LabeledContent(label("manual_time"),value:elapsed(w.elapsed-completed))
            }
        }.padding(.vertical,6)
    }

    private var owner:some View {
        HStack(spacing:8) {
            Avatar(person:model.library.profiles.first { $0.id == w.owner && !$0.deleted },size:34)
            VStack(alignment:.leading,spacing:2) {
                Text(label("report_owner")).font(.caption).foregroundStyle(.secondary)
                Text(model.library.displayName(w.owner)).font(.body)
            }
        }.accessibilityElement(children:.combine).accessibilityIdentifier("record-current-owner")
    }
    private var correctOwner:some View {
        Button(label("report_change_owner")) { choosing = w }
            .buttonStyle(.borderless).frame(minHeight:44)
            .disabled(!model.canModifyRecords).accessibilityIdentifier("correct-owner-inline")
    }

    @ViewBuilder private func plot(_ keys:[SeriesMetric],_ stats:SessionSummary) -> some View {
        let ordered = keys.contains(.power) ? [.power] + keys.filter { $0 != .power } : keys
        let initial = ordered.first { stats.available.contains($0) }
        if let selected = choice ?? initial ?? ordered.first, let series = stats.metrics[selected] {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(ordered,id:\.self) { key in
                        Button(key.title(w.machine)) { choice = key; selectedMark = nil }
                            .buttonStyle(.bordered).controlSize(.large).tint(key == selected ? Color.accentColor : .secondary)
                            .accessibilityIdentifier("report-series-"+key.code)
                            .accessibilityAddTraits(key == selected ? .isSelected : [])
                    }
                }
            }
            if series.points.isEmpty { Text(label("no_samples")).foregroundStyle(.secondary) }
            else {
                ReportPlot(series:series,machine:w.machine,duration:w.elapsed,imperial:imperial,mark:$selectedMark)
                    .id(selected)
            }
            readings(series,summary:stats)
            Text(label("coverage_format",recordDuration(series.coverage),recordDuration(w.elapsed))).font(.footnote)
            if selected == .pace { Text(label("report_pace_basis")).font(.footnote) }
        }
    }
    private func metricTitle(_ key:SeriesMetric,_ summary:SessionSummary) -> String {
        let estimated = ([.pace,.speed].contains(key) && summary.estimatedSpeed) ||
            (key == .power && summary.estimatedPower) || (key == .stride && w.family == "V2")
        return key.title(w.machine) + (estimated ? " ≈" : "")
    }

    private func performance(_ summary:SessionSummary) -> some View {
        let rows = keys.compactMap { summary.metrics[$0] }
        let title = Text(label("report_performance")).font(.headline)
        let status = Text(label(w.reportStatus)).font(.caption).foregroundStyle(.secondary)
        return VStack(alignment:.leading,spacing:12) {
            ViewThatFits(in:.horizontal) {
                HStack { title.fixedSize(); Spacer(); status.fixedSize() }
                VStack(alignment:.leading,spacing:4) { title; status }
            }
            ViewThatFits(in:.horizontal) {
                PerformanceTable {
                    ForEach(["report_metric_heading","average_value","maximum_value","minimum_value"],id:\.self) { name in
                        let mean = name == "average_value"
                        let first = name == "report_metric_heading"
                        Text(label(name)).font(.caption.weight(.medium)).fixedSize()
                            .foregroundStyle(mean ? Color.accentColor : Color.secondary)
                            .padding(.horizontal,3).padding(.vertical,10)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:first ? .leading : .center)
                            .background(mean ? Color.accentColor.opacity(0.1) : Color.clear)
                    }
                    ForEach(rows,id:\.metric) { row in
                        Text(metricTitle(row.metric,summary)).font(.subheadline)
                            .fixedSize().padding(.trailing,4)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                            .overlay(alignment:.top) { Divider() }
                            .accessibilityIdentifier("report-key-"+row.metric.code)
                        performanceValue(row,summary:summary,kind:"average_value")
                        performanceValue(row,summary:summary,kind:"maximum_value")
                        performanceValue(row,summary:summary,kind:"minimum_value")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius:9))
                .accessibilityElement(children:.contain).accessibilityIdentifier("report-table")
                VStack(alignment:.leading,spacing:8) {
                    ForEach(rows,id:\.metric) { series in
                        Divider()
                        readings(series,summary:summary)
                    }
                }.accessibilityElement(children:.contain).accessibilityIdentifier("report-stacked")
            }
            if summary.estimatedPower && summary.measuredPower {
                Text(label("energy_mixed")).font(.footnote)
            }
        }
    }

    private func performanceValue(_ series:MetricSeries,summary:SessionSummary,kind:String) -> some View {
        let key = series.metric
        let average = kind == "average_value"
        let high = kind == "maximum_value"
        let value = average ? series.average : (high ? series.high : series.low)
        let rendered = key.format(value,imperial:imperial,average:average,limit:key == .resistance ? w.reportedMaximum : nil)
        let unit = average ? key.unit(w.machine,imperial:imperial) : ""
        let pace = key == .pace && !average
        let heading = pace ? (high ? "report_slowest_short" : "report_fastest_short") : kind
        let parts = rendered.components(separatedBy:" · ")
        let suffix = parts.count == 2 ? "· "+parts[1] : unit
        return VStack(spacing:1) {
            if pace { Text(label(heading)).font(.caption2).foregroundStyle(.secondary) }
            HStack(alignment:.lastTextBaseline,spacing:3) {
                Text(parts[0]).font(average ? .title3.bold() : .body.weight(.medium))
                    .monospacedDigit().foregroundStyle(average ? Color.primary : Color.secondary)
                if !suffix.isEmpty { Text(suffix).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .fixedSize().padding(.horizontal,4).padding(.vertical,11)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(average ? Color.accentColor.opacity(0.1) : Color.clear)
        .overlay(alignment:.top) { Divider() }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(metricTitle(key,summary)+" · "+label(heading))
        .accessibilityValue(rendered+(unit.isEmpty ? "" : " "+unit))
        .accessibilityIdentifier((average ? "report-mean-" : high ? "report-high-" : "report-low-")+key.code)
    }

    private func readings(_ series:MetricSeries,summary:SessionSummary) -> some View {
        let key = series.metric
        let limit = key == .resistance ? w.reportedMaximum : nil
        let maximum = key == .pace ? "report_slowest_short" : "maximum_value"
        let minimum = key == .pace ? "report_fastest_short" : "minimum_value"
        let mean = key.format(series.average,imperial:imperial,average:true,limit:limit)
        let high = key.format(series.high,imperial:imperial,limit:limit)
        let low = key.format(series.low,imperial:imperial,limit:limit)
        return VStack(alignment:.leading,spacing:7) {
            Text(metricTitle(key,summary)+"  "+key.unit(w.machine,imperial:imperial)).font(.headline)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) {
                    column("average_value",mean).accessibilityElement(children:.combine).accessibilityIdentifier("report-mean-"+key.code)
                    column(maximum,high)
                    column(minimum,low)
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack {
                    LabeledContent(label("average_value"),value:mean).font(.headline).accessibilityIdentifier("report-mean-"+key.code)
                    LabeledContent(label(maximum),value:high)
                    LabeledContent(label(minimum),value:low)
                }
            }
        }.padding(.vertical,5)
    }
    private func column(_ key:String,_ value:String) -> some View {
        VStack(alignment:.leading) {
            Text(label(key)).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font((key == "average_value" ? Font.title3.bold() : Font.body.weight(.medium)).monospacedDigit())
        }.fixedSize().frame(maxWidth:.infinity,alignment:.leading)
    }
    private func source(_ tag:String?) -> String {
        label(["user":"report_user_entered","default":"report_default","legacy":"report_legacy"][tag ?? ""] ?? "plan_unrecorded")
    }
    @ViewBuilder private func quality(_ stats:SessionSummary) -> some View {
        Text(label("quality_note"))
        let starter = w.startedName.flatMap { $0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil : $0 }
        LabeledContent(label("report_started_user"),value:starter ?? label("plan_unrecorded")).accessibilityIdentifier("record-starter")
        LabeledContent(label("energy_source"),value:label(w.energySourceKey))
        let weight = w.weight.map { displayNumber($0,digits:1)+" kg" } ?? "—"
        let met = w.met.map { displayNumber($0,digits:1) } ?? "—"
        LabeledContent(label("user_weight_optional"),value:weight+" · "+source(w.weightSource))
        LabeledContent(label("user_met"),value:met+" · "+source(w.metSource))
        LabeledContent(label("sample_count"),value:String(stats.samples))
        if w.reportSeries.contains(.power),stats.available.contains(.power) {
            let key = stats.estimatedPower ? (stats.measuredPower ? "energy_mixed" : "estimated_label") : "measured_label"
            LabeledContent(label("power_source"),value:label(key)).accessibilityIdentifier("record-power-source")
        }
        LabeledContent("protocol",value:w.family+" · "+w.zone)
        if let caps = w.captured {
            LabeledContent(label("resistance_control"),value:label(caps.resistanceWrite == "supported" ? "control_available" : "summary_unavailable"))
            if let lo = caps.resistanceMin, let hi = caps.resistanceMax { Text(label("range_format",number(lo),number(hi))) }
            Text(caps.evidence).font(.caption)
        }
    }
    @ViewBuilder private var snapshot:some View {
        if let program = w.program {
            Text(program.title).font(.headline)
            ForEach(Array(program.stages.enumerated()),id:\.element.id) { i,step in
                VStack(alignment:.leading,spacing:5) {
                    Text(label("stage_format",i+1,program.stages.count)+" · "+Stage.name(step.kind)).bold()
                    Text(step.description)
                    if let percent = step.percent { Text(label("stage_target",percent)) }
                    if let speed = step.speed { Text(label("speed")+" · "+number(speed*(imperial ? 2.236936 : 3.6))+(imperial ? " mph" : " km/h")) }
                    if let incline = step.incline { Text(label("incline")+" · "+number(incline)+"%") }
                    Text(label("report_frequency")+" · "+step.frequency.resolved(program.frequency).text(StageOptions.rateUnit(w.machine)))
                    Text(label("heart_rate")+" · "+step.heart.resolved(program.heart).text("bpm"))
                }.font(.subheadline)
            }
            LabeledContent(label("hint_sound"),value:label(program.sound ? "enabled" : "disabled"))
            LabeledContent(label("hint_vibration"),value:label(program.vibration ? "enabled" : "disabled"))
        } else { Text(label("report_no_snapshot")) }
    }

}

private struct ReportPlot:View {
    let series:MetricSeries
    let machine:String
    let duration:Int
    let imperial:Bool
    @Binding var mark:Int?
    @Environment(\.dynamicTypeSize) private var type

    private var metric:SeriesMetric { series.metric }
    private var tint:Color { metric == .heart ? .pink : .accentColor }
    private var unit:String { metric == .pace ? "s / 500 m" : metric.unit(machine,imperial:imperial) }
    private var title:String { metric.title(machine) + (unit.isEmpty ? "" : " ("+unit+")") }
    private var selection:DataMark? { series.points.first { $0.id == mark } }
    private var ticks:[Double] {
        let end = Double(max(1,duration))
        return type.isAccessibilitySize || duration < 2000 ? [0,end] : [0,end/2,end]
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(selection?.readout(metric,machine:machine,imperial:imperial) ?? title)
                .font(.subheadline.monospacedDigit())
                .accessibilityIdentifier("detail-chart-readout")
                .accessibilityAdjustableAction { direction in
                    guard !series.points.isEmpty else { return }
                    let index = series.points.firstIndex { $0.id == mark }
                    let forward = direction == .increment
                    let next = (index ?? (forward ? -1 : series.points.count)) + (forward ? 1 : -1)
                    mark = series.points[min(max(0,next),series.points.count-1)].id
                }
            Chart {
                ForEach(series.points) { point in
                    LineMark(x:.value(label("duration"),Double(point.id)),
                             y:.value(metric.title(machine),metric.convert(point.value,imperial:imperial)),
                             series:.value("Segment",point.segment))
                        .lineStyle(StrokeStyle(lineWidth:2))
                        .foregroundStyle(tint)
                    PointMark(x:.value(label("duration"),Double(point.id)),
                              y:.value(metric.title(machine),metric.convert(point.value,imperial:imperial)))
                        .symbolSize(mark == point.id ? 45 : 5).foregroundStyle(tint)
                }
                if let selection {
                    RuleMark(x:.value(label("duration"),Double(selection.id))).foregroundStyle(tint.opacity(0.35))
                }
            }
            .chartXScale(domain:0...Double(max(1,duration)),range:.plotDimension(padding:0))
            .chartXAxis {
                AxisMarks(values:ticks) { axis in
                    if let ms = axis.as(Double.self),let t = Int(exactly:ms.rounded(.down)) {
                        AxisValueLabel(anchor:ms == 0 ? .topLeading : (ms == ticks.last ? .topTrailing : .top)) {
                            Text(recordDuration(t)).monospacedDigit()
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks(position:.leading,values:.automatic(desiredCount:4)) }
            .chartOverlay { chart in
                GeometryReader { geo in
                    let bounds = plotFrame(chart,in:geo)
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .frame(width:max(0,bounds.width),height:max(0,bounds.height))
                        .gesture(SpatialTapGesture().onEnded { tap in
                            if let ms:Double = chart.value(atX:tap.location.x) {
                                mark = series.nearest(to:ms)?.id
                            }
                        })
                        .position(x:bounds.midX,y:bounds.midY)
                }
            }
            .frame(height:210)
            .accessibilityLabel(title)
            .accessibilityIdentifier("detail-chart")
        }.padding(.vertical,4)
    }

    private func plotFrame(_ proxy:ChartProxy,in geometry:GeometryProxy) -> CGRect {
        if #available(iOS 17,*),let anchor = proxy.plotFrame { return geometry[anchor] }
        return geometry[proxy.plotAreaFrame]
    }
}
