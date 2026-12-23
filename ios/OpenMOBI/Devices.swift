import SwiftUI

struct Devices: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.openURL) private var openURL
    let demoHistory: (DateInterval) -> Void
    let train: () -> Void
    private var radio: Radio { model.radio }
    @State private var editing:SavedDevice?
    @State private var heartHelp = false
    @State private var help = false
    private var noRadio: Bool { !radio.available || model.demo }

    @ScaledMetric(relativeTo:.body) private var wideWidth:CGFloat = 780
    var body: some View {
        GeometryReader { area in
            let wide = !type.isAccessibilitySize && (area.size.width >= wideWidth ||
                (area.size.height < 440 && area.size.width >= wideWidth * 600 / 780))
            if wide {
                VStack(alignment:.leading,spacing:0) {
                    Text(label("devices")).font(.title2.bold()).padding(.horizontal,24).padding(.top,8)
                    HStack(alignment:.top,spacing:0) {
                        List {
                            equipment(wide:true)
                            #if DEBUG
                            discovery
                            #endif
                        }.accessibilityIdentifier("device-connections")
                        List {
                            #if !DEBUG
                            discovery
                            #endif
                            accessories
                            demoSettings
                            support
                        }.accessibilityIdentifier("device-list")
                    }
                }.background(Color(uiColor:.systemGroupedBackground))
            } else {
                List {
                    equipment(wide:false)
                    accessories
                    demoSettings
                    discovery
                    support
                }
            }
        }.onAppear { if !model.demo { radio.enable() } }
            .sheet(item:$editing) { DeviceEditor(device:$0) }
            .sheet(isPresented:$help) { ConnectionHelp() }
            .onChange(of:model.demo) { if !$0 { radio.enable() } }
    }

    @ViewBuilder private func equipment(wide:Bool) -> some View {
        Section {
            if model.demo {
                HStack {
                    Label(machineName(model.machine) + " · " + label("demo"), systemImage:machineIcon(model.machine))
                    Spacer()
                    Button(label("train"),action:train).keyboardShortcut("t",modifiers:.command)
                }.frame(minHeight:44)
                if let feedback = model.feedback { ResistanceFeedback(feedback:feedback,now:model.now) }
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-foldFixture"),
                   UUID(uuidString:ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"] ?? "") != nil {
                    FoldSimulation()
                }
                #endif
            } else if let link = radio.links[false] { connection(link) }
            else {
                if type.isAccessibilitySize {
                    connectionStatus(false)
                } else {
                    HStack {
                        Image(systemName:"figure.elliptical").font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment:.leading,spacing:3) {
                            Text(label("connect_equipment")).bold()
                            connectionStatus(false)
                        }
                    }
                    if !radio.pending(false) { Text(label("scan_help")).font(.subheadline) }
                }
                if radio.status == "denied" {
                    Button("settings") { if let url = URL(string:UIApplication.openSettingsURLString) { openURL(url) } }
                }
                if radio.pending(false) {
                    cancelRequest(false)
                } else if let last = available(false).first(where:{ $0.peripheral != nil }),let id = last.peripheral {
                    ViewThatFits(in:.horizontal) {
                        HStack { scanButton; reconnect(last,id) }
                        VStack(alignment:.leading) { scanButton; reconnect(last,id) }
                    }
                } else { scanButton }
                if type.isAccessibilitySize && !radio.pending(false) { Text(label("scan_help")).font(.subheadline) }
            }
        } header: {
            VStack(alignment:.leading,spacing:14) {
                if !wide { Text(label("devices")).font(.title2.bold()).foregroundStyle(.primary) }
                Text(label("equipment_connection"))
            }.textCase(nil)
        }
        if !model.demo {
            let savedEquipment = available(false)
            if !savedEquipment.isEmpty {
                Section(label("saved_devices")) {
                    ForEach(savedEquipment) { saved($0) }
                }
            }
        }
    }

    @ViewBuilder private var accessories:some View {
        if !model.demo {
            Section(label("heart_device")) {
                if let link = radio.links[true] { connection(link) }
                else {
                    if radio.issue(true) != nil || radio.pending(true) { connectionStatus(true) }
                    if radio.pending(true) { cancelRequest(true) }
                    else { Button { radio.scan() } label: {
                        Label {
                            VStack(alignment:.leading,spacing:4) {
                                Text(label("add_heart")).bold()
                                Text(label("optional_heart")).font(.footnote).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName:"heart.fill") }
                    }.disabled(noRadio || radio.scanning || radio.pending(false)).accessibilityIdentifier("add-heart") }
                }
                if let pulse = model.equipment?.pulse,pulse > 0 {
                    Text(label("heart_from_equipment",pulse))
                }
                DisclosureGroup(label("heart_source_help_title"),isExpanded:$heartHelp) {
                    Text(label("heart_source_help")).font(.footnote)
                }
                ForEach(available(true)) { saved($0) }
            }
        }
    }

    @ViewBuilder private var demoSettings:some View {
        #if DEBUG
        Section {
            Toggle("demo",isOn:Binding(get:{ model.demo },set:{ enabled in
                model.switchMode(enabled)
                if enabled && model.demo { train() }
            })).disabled(model.identityLocked || model.selection != nil).accessibilityIdentifier("demo")
            // As on Android, selecting a machine starts its simulation
            // here. The main demo switch enters the training tab directly.
            Menu {
                ForEach(machines.prefix(4),id:\.self) { machine in
                    Button { model.switchMode(true,type:machine) } label: {
                        if model.demo && model.demoMachine == machine {
                            Label(machineName(machine),systemImage:"checkmark")
                        } else { Text(machineName(machine)) }
                    }
                }
            } label: {
                VStack(alignment:.leading,spacing:4) {
                    if model.demo {
                        Text(label("machine_type")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(model.demo ? machineName(model.demoMachine) : label("start_demo"))
                            .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Image(systemName:"chevron.up.chevron.down").font(.caption)
                    }
                }.frame(minHeight:44).contentShape(Rectangle())
            }.disabled(model.identityLocked || model.selection != nil).accessibilityIdentifier("demo-machine")
            DebugSampleControls(viewRecords:demoHistory)
        } footer: { Text(label("demo_description")) }
        #else
        EmptyView()
        #endif
    }

    @ViewBuilder private var discovery:some View {
        if !model.demo {
            Section(label("nearby_devices")) {
                if radio.links[false] != nil { scanButton }
                if radio.status == "ble_scan_rate_limit" {
                    if radio.channelStatus(heart:false) != radio.status {
                        Text(label(radio.status)).foregroundStyle(.red)
                    }
                } else if radio.nearby.isEmpty {
                    Text(label(radio.scanning ? "scanning" : "no_devices")).foregroundStyle(.secondary)
                        .accessibilityIdentifier("discovery-result")
                }
                if radio.scanning { ProgressView() }
                ForEach(radio.nearby) { item in
                    Button { radio.connect(item,heart:item.heart) } label: {
                        VStack(alignment:.leading,spacing:5) {
                            Text(item.name.isEmpty ? loc("unnamed") : item.name).bold()
                            Text(loc(item.heart ? "heart" : "equipment") + " · \(item.rssi) dBm · …" + String(item.id.uuidString.suffix(4)))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.frame(minHeight:44)
                    }.disabled(radio.pending(item.heart) || radio.links[!item.heart]?.item.id == item.id ||
                        !model.permitsDevice(item.id,heart:item.heart))
                }
            }
        }
    }

    private var support:some View {
        Section {
            Button { help = true } label: {
                Label(label("connection_help"),systemImage:"questionmark.circle").frame(minHeight:44)
            }.accessibilityIdentifier("connection-help")
        } footer: { Text(loc("verificationScope")) }
    }

    private var scanButton: some View {
        Button { if radio.scanning { radio.stop() } else { radio.scan() } } label: {
            let name = label(radio.scanning ? "stop_scan" : "scan")
            if type.isAccessibilitySize {
                Text(name).fixedSize(horizontal:false,vertical:true).frame(minHeight:44)
            } else {
                Label(name,systemImage:radio.scanning ? "stop" : "magnifyingglass").frame(minHeight:44)
            }
        }.buttonStyle(.borderedProminent).disabled(noRadio || (!radio.scanning && radio.links[false]?.ready == false))
            .accessibilityIdentifier("scan")
    }
    private func connectionStatus(_ heart:Bool) -> some View {
        let failure = radio.issue(heart).map { $0 != .cancelled } ?? false
        return Text(label(radio.channelStatus(heart:heart)))
            .font(.subheadline).foregroundStyle(failure ? Color.red : Color.secondary)
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityIdentifier(heart ? "pulse-state" : "equipment-state")
    }
    @ViewBuilder private func cancelRequest(_ heart:Bool) -> some View {
        Text(label("ble_connection_pending_help")).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal:false,vertical:true)
        Button { radio.disconnect(heart,issue:.cancelled) } label: {
            Label(label("cancel"),systemImage:"xmark.circle").frame(minHeight:44)
        }.buttonStyle(.bordered).accessibilityIdentifier(heart ? "cancel-pulse" : "cancel-equipment")
    }
    private func reconnect(_ device:SavedDevice,_ id:UUID) -> some View {
        Button(label("reconnect")) { radio.reconnect(id,name:device.name,heart:device.heart) }
            .disabled(noRadio || radio.scanning || radio.pending(device.heart) || !model.permitsDevice(id,heart:device.heart))
            .frame(minHeight:44)
    }
    private func available(_ heart:Bool) -> [SavedDevice] {
        model.library.saved.reversed().filter { row in
            row.heart == heart && !radio.links.values.contains { $0.item.id.uuidString == row.id }
        }
    }
    private func saved(_ device:SavedDevice) -> some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(device.title).bold()
                Spacer()
                Button { editing = device } label: {
                    Image(systemName:"ellipsis.circle").frame(minWidth:44,minHeight:44)
                }.accessibilityLabel(label("device_note")).accessibilityIdentifier("note-"+device.id)
            }
            if !device.note.isEmpty { Text(device.name).font(.caption) }
            Text((device.heart ? loc("heart") : machineName(device.machine))+" · …"+String(device.id.suffix(4)))
                .font(.footnote).foregroundStyle(.secondary)
            if let id = device.peripheral {
                Text(label(device.heart ? "optional_heart" : "replace_equipment")).font(.footnote).foregroundStyle(.secondary)
                reconnect(device,id)
                    .accessibilityIdentifier("reconnect-"+device.id)
            } else { Text("rescanTransferred").font(.footnote).foregroundStyle(.secondary) }
        }.buttonStyle(.borderless)
    }
    @ViewBuilder private func connection(_ link:Link) -> some View {
        VStack(alignment:.leading,spacing:6) {
            if let device = model.library.saved.first(where:{ $0.id == link.item.id.uuidString }) {
                Text(device.title).font(.headline)
                Button(label("device_note")) { editing = device }.frame(minHeight:44)
            } else { Text(link.item.name.isEmpty ? loc("unnamed") : link.item.name).font(.headline) }
            connectionStatus(link.heart)
            if !link.ready {
                cancelRequest(link.heart)
            } else if link.heart { Text(link.pulse.map { "\($0) bpm" } ?? label("waiting_heart")) }
            else {
                let receiving = link.receivingMotion
                LabeledContent(label("motion_data"),value:label(receiving ? "receiving_data" : "waiting_motion"))
                if !receiving {
                    Text(label("waiting_data_help")).font(.footnote).foregroundStyle(.secondary)
                }
                LabeledContent(label("resistance_control"),value:label(link.scale != nil ? "control_available" : "read_only"))
                if let feedback = model.feedback { ResistanceFeedback(feedback:feedback,now:model.now) }
                if let decoder = link.decoder {
                    LabeledContent(loc("protocol"),value:decoder.family)
                    LabeledContent(label("machine_type"),value:machineName(decoder.equipment))
                    if let battery = decoder.details.battery {
                        LabeledContent(loc("batteryStatus"),value:"\(battery.intValue)%")
                    }
                    if let range = decoder.levels {
                        Text(label("range_format",number(range.min),number(range.max)))
                    }
                    if link.scale != nil && !decoder.feedbackExpected && model.feedback == nil { Text(label("resistance_commanded_help")) }
                    if decoder.details.emergencyStop || (decoder.details.errorCode?.intValue ?? 0) != 0 {
                        Label(loc("deviceFault"),systemImage:"exclamationmark.triangle").foregroundStyle(.red)
                    }
                    if decoder.foldReported {
                        Divider()
                        FoldPanel(name:link.item.name, state:link.foldState,
                            safety:FoldSafety(connection:link.connectionID,position:decoder.foldPosition?.intValue,
                                verified:decoder.mechanicalWriteAllowed,connected:link.current && link.ready,
                                busy:model.inUse || model.busy || model.selection != nil,
                                fault:decoder.details.emergencyStop || (decoder.details.errorCode?.intValue ?? 0) != 0,
                                motorStopped:false, motion:model.live),
                            refresh:link.canRefreshFold && !model.inUse && !model.busy ? {
                                link.refreshFold(inUse:model.inUse || model.busy)
                            } : nil)
                    }
                }
                Button(label("train"),action:train).keyboardShortcut("t",modifiers:.command).frame(minHeight:44)
            }
            if link.ready {
                Button(label("disconnect"),role:.destructive) { radio.disconnect(link.heart) }.frame(minHeight:44)
            }
        }.buttonStyle(.borderless)
    }
}

private struct DeviceEditor:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dismiss) private var dismiss
    let device:SavedDevice
    @State private var note:String
    @State private var removing = false
    init(device:SavedDevice) {
        self.device = device
        _note = State(initialValue:device.note)
    }
    private func save(_ text:String?) {
        if model.updateLibrary({ try $0.rename(device,note:text) }) { dismiss() }
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Text(device.name.isEmpty ? loc("unnamed") : device.name)
                    TextField(label("device_note"),text:$note).accessibilityIdentifier("device-note")
                    Text("\(note.utf16.count) / 80").font(.footnote)
                        .foregroundStyle(note.utf16.count > 80 ? Color.red : Color.secondary)
                }
                Button(label("remove_device"),role:.destructive) { removing = true }
                    .accessibilityIdentifier("forget-device")
                    .disabled(model.busy || model.radio.seeking?.uuidString == device.id ||
                              model.radio.pending(device.heart) || model.recordingEquipment?.uuidString == device.id)
                    .alert(label("remove_device"),isPresented:$removing) {
                        Button(label("cancel"),role:.cancel) {}
                        Button(label("remove_device"),role:.destructive) { save(nil) }.accessibilityIdentifier("confirm-forget-device")
                    }
            }.navigationTitle(label("device_note")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button(label("cancel")) { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button(label("confirm")) { save(note) }.disabled(note.utf16.count > 80 || model.busy)
                    }
                }
        }
    }
}
