import SwiftUI
import UniformTypeIdentifiers

private let project = "https://github.com/q1ngyang/open-mobifitness"
private let feedbackLink = URL(string:project+"/issues/new?template=device-problem.yml")!
private let languages = ["":"", "zh-Hans":"简体中文", "zh-Hant":"繁體中文", "en":"English", "ja":"日本語", "ko":"한국어", "de":"Deutsch"]

struct SettingsView: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dynamicTypeSize) private var type
    let window: UUID
    @State private var editing: Profile?
    private func policy(_ value:IdentityPolicy) -> some View {
        Text(label(value.rawValue)).tag(value).accessibilityIdentifier(value.rawValue)
    }
    private func row(_ name:String,_ detail:String,_ symbol:String) -> some View {
        Label {
            VStack(alignment:.leading,spacing:3) {
                Text(name)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName:symbol) }
    }
    private func currentName(_ p:Profile) -> some View {
        VStack(alignment:.leading) {
            Text(model.library.displayName(p.id)).font(.headline).foregroundStyle(.primary)
            Text(label("user_current")).font(.caption).foregroundStyle(.secondary)
        }.foregroundStyle(Color.primary)
    }
    @ScaledMetric(relativeTo:.body) private var wideWidth:CGFloat = 800

    var body: some View {
        GeometryReader { area in
            if area.size.width >= wideWidth && !type.isAccessibilitySize {
                VStack(alignment:.leading,spacing:0) {
                    Text(label("settings")).font(.title2.bold()).padding(.horizontal,24).padding(.top,8)
                    account
                        .buttonStyle(.plain)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .padding(14)
                        .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
                        .padding(.horizontal,20).padding(.top,10)
                    HStack(alignment:.top,spacing:0) {
                        Form { personal }.accessibilityIdentifier("settings-personal")
                        Form { shared }.accessibilityIdentifier("settings-shared")
                    }
                }.frame(maxWidth:1120).frame(maxWidth:.infinity)
                    .background(Color(uiColor:.systemGroupedBackground))
            } else {
                Form {
                    Section { account } header: {
                        Text(label("settings")).font(.title2.bold()).foregroundStyle(.primary).textCase(nil)
                    }
                    personal
                    shared
                }
            }
        }.sheet(item:$editing) { ProfileEditor(original:$0) }
    }

    @ViewBuilder private var account:some View {
        if let p = model.current {
            Button { editing = p } label: {
                VStack(alignment:.leading,spacing:8) {
                    HStack(spacing:14) {
                        Avatar(person:p,size:54)
                        if !type.isAccessibilitySize { currentName(p) }
                        Spacer()
                        Image(systemName:"pencil").accessibilityLabel(label("user_edit"))
                    }
                    if type.isAccessibilitySize { currentName(p) }
                }
            }.disabled(model.identityLocked).accessibilityIdentifier("edit-current")
        } else {
            Button { model.chooseUser() } label: { Label(label("user_select"),systemImage:"person.crop.circle") }
        }
    }

    @ViewBuilder private var personal:some View {
        Section(label("user_personal_settings")) {
            Picker(selection:Binding(get:{ model.preferences.theme },set:{ value in
                model.updateLibrary { $0.preferences.theme = value }
            })) {
                Text(label("system")).tag("system")
                Text(label("light")).tag("light")
                Text(label("dark")).tag("dark")
            } label: { Label(label("theme"),systemImage:"circle.lefthalf.filled") }
                .accessibilityIdentifier("setting-theme")
            Picker(selection:Binding(get:{ model.preferences.imperial },set:{ value in
                model.updateLibrary { $0.preferences.imperial = value }
            })) {
                Text(label("metric")).tag(false)
                Text(label("imperial")).tag(true)
            } label: { Label(label("units"),systemImage:"ruler") }
                .accessibilityIdentifier("setting-units")
        }
        Section(label("train")) {
            NavigationLink { DisplaySettingsView() } label: { row(label("display_settings"),loc("displayHint"),"rectangle.grid.2x2") }
                .accessibilityIdentifier("setting-display")
            NavigationLink { DisplaySettingsView(pip:true) } label: { Label(loc("pip"),systemImage:"pip") }
                .accessibilityIdentifier("setting-pip")
        }
        Section {
            NavigationLink { ManageProfiles() } label: { Label(label("user_manage"),systemImage:"person.2") }
                .accessibilityIdentifier("setting-users").disabled(model.identityLocked)
            Picker(selection:Binding(get:{ model.library.policy },set:{ value in
                model.updateLibrary { $0.policy = value }
            })) {
                policy(.each)
                policy(.startup)
                policy(.remember)
            } label: { Label(label("user_identity_policy"),systemImage:"lock") }
                .pickerStyle(.navigationLink).disabled(model.identityLocked)
                .accessibilityIdentifier("setting-identity")
        }
    }

    @ViewBuilder private var shared:some View {
        Section(label("user_shared_settings")) {
            Picker(selection:Binding(get:{ model.library.language },set:{ value in
                model.updateLibrary { $0.language = value }
            })) {
                // Keep the menu's identity stable while its localized
                // system option changes. Other language names are native.
                Text(label("system")).tag("")
                ForEach(["zh-Hans","zh-Hant","en","ja","ko","de"],id:\.self) {
                    Text(languages[$0] ?? $0).tag($0)
                }
            } label: { Label(label("language"),systemImage:"globe") }
                .accessibilityIdentifier("setting-language")
        }
        NotificationsSetting(notifications:model.notifications)
        Section(label("support_group")) {
            NavigationLink { Records(window:window) } label: { row(label("data_management"),label("data_management_summary"),"externaldrive") }
                .accessibilityIdentifier("setting-data")
            NavigationLink { DiagnosticsView() } label: { row(label("diagnostics"),label("diagnostics_summary"),"stethoscope") }.accessibilityIdentifier("setting-diagnostics")
            SwiftUI.Link(destination:feedbackLink) { row(label("feedback"),label("feedback_summary"),"envelope") }.accessibilityIdentifier("setting-feedback")
            NavigationLink { AboutView() } label: { row(label("about")+" · OpenMOBI",Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "","info.circle") }.accessibilityIdentifier("setting-about")
        }
    }
}

struct DisplaySettingsView: View {
    @EnvironmentObject private var model: TrainingModel
    var pip = false
    var initialMachine:String? = nil
    @State private var machine = "ELLIPTICAL"
    @State private var initialized = false
    private func option<T>(_ path:WritableKeyPath<DisplayOptions,T>) -> Binding<T> {
        Binding(get:{ (model.preferences.displays[machine] ?? DisplayOptions())[keyPath:path] },set:{ newValue in
            model.updateLibrary { $0.preferences.displays[machine,default:DisplayOptions()][keyPath:path] = newValue }
        })
    }
    var body: some View {
        Form {
            Section {
                Picker(label("machine_type"),selection:$machine) {
                    ForEach(machines,id:\.self) { Text(machineName($0)).tag($0) }
                }
            } footer: { Text(label("display_settings_help")) }
            if !pip {
                Section(label("training_screen")) {
                    MetricSettings(machine:machine,scope:"training")
                    NavigationLink(loc("pip")) { DisplaySettingsView(pip:true,initialMachine:machine) }
                }
            }
            Section {
                Picker(loc("pip"),selection:option(\.selected)) {
                    ForEach(DisplayPage.allCases,id:\.self) { Text(loc($0.rawValue)).tag($0) }
                }.pickerStyle(.inline).accessibilityIdentifier("settings-pip-mode")
                MetricSettings(machine:machine,scope:"compact")
                MetricSettings(machine:machine,scope:"expanded")
            } footer: { Text("pipHelp") }
        }.navigationTitle(pip ? loc("pip") : label("display_settings"))
            .onAppear {
                guard !initialized else { return }
                initialized = true
                if let selected = initialMachine ?? (model.connected ? model.machine : nil),machines.contains(selected) { machine = selected }
            }
    }
}

struct ConnectionHelp: View {
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array([loc("bluetoothSteps"),label("connect_step2"),label("connect_step3")].enumerated()),id:\.offset) { index,step in
                        Label { Text(step) } icon: { Image(systemName:"\(index+1).circle.fill") }
                    }
                }
                Section(label("heart_source_help_title")) {
                    Text(label("heart_source_help"))
                    Text(label("check_feedback"))
                }
                Section {
                    NavigationLink { DiagnosticsView() } label: {
                        Label(label("open_diagnostics"),systemImage:"waveform.path.ecg")
                    }.accessibilityIdentifier("open-diagnostics")
                    SwiftUI.Link(label("feedback"),destination:feedbackLink)
                }
            }.navigationTitle(label("connection_help")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button(label("close")) { dismiss() }.accessibilityIdentifier("close-connection-help")
                    }
                }
        }
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var model: TrainingModel
    @State private var confirming = false
    @State private var document: CSV?
    @State private var exporting = false
    @State private var filename = ""
    @State private var details = false
    @State private var result:String?
    private var radio: Radio { model.radio }
    private var status:String {
        model.demo && model.connected ? loc("demo") : label(radio.channelStatus(heart:false))
    }
    private func counts(heart:Bool) -> some View {
        let channel = radio.packets(heart:heart)
        return Text(packetCounts(received:channel.received,parsed:channel.parsed))
            .font(.subheadline).monospacedDigit()
            .accessibilityIdentifier(heart ? "hr-counts" : "eq-counts")
    }
    var body: some View {
        Form {
            Section(label("connection_help")) {
                Text("bluetoothSteps")
                Text(label("connect_step2"))
                Text(label("connect_step3"))
                Text(loc("verificationScope"))
            }
            Section {
                Toggle(label("packet_logging"),isOn:Binding(get:{ radio.tracing },set:{ enabled in
                    model.updateLibrary { $0.packetLogs = enabled }
                })).accessibilityIdentifier("packet-logging")
            } footer: { Text("traceContents") }
            Section {
                ForEach(["capture_step1","capture_step2","capture_step3"],id:\.self) { Text(label($0)) }
                Button(label("export_diagnostics")) {
                    do {
                        document = try CSV(model.diagnostics())
                        filename = "OpenMOBI-diagnostics-\(UUID().uuidString.prefix(8)).txt"
                        exporting = true
                    } catch { result = "io_failed" }
                }.accessibilityIdentifier("export-diagnostics")
                SwiftUI.Link(label("feedback"),destination:feedbackLink)
            } header: { Text(label("capture_steps")) }
              footer: { Text(label("log_retention")) }
            Section {
                DisclosureGroup(isExpanded:$details) {
                    LabeledContent(loc("equipment"),value:machineName(model.machine))
                    counts(heart:false)
                    LabeledContent(label("heart_device"),value:label(radio.channelStatus(heart:true)))
                    counts(heart:true)
                    LabeledContent(loc("samples"),value:String(model.recorder?.recent.count ?? 0))
                    if radio.events.isEmpty { Text(label("no_connection_details")).foregroundStyle(.secondary) }
                    ForEach(Array(radio.events.suffix(32).enumerated()),id:\.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                } label: {
                    VStack(alignment:.leading,spacing:4) {
                        Text(label("connection_details"))
                        Text(model.family+" · "+status).font(.subheadline).foregroundStyle(.secondary)
                    }.accessibilityIdentifier("diagnostic-details")
                }
            }
            Section {
                Button(label("clear_logs"),role:.destructive) { confirming = true }.accessibilityIdentifier("clear-diagnostics")
            }
        }.navigationTitle(label("diagnostics"))
            .alert(label("clear_logs_confirmation"),isPresented:$confirming) {
                Button(label("confirm"),role:.destructive) {
                    do { try radio.clearEvents(); result = "logs_cleared" }
                    catch { result = "io_failed" }
                }.accessibilityIdentifier("confirm-clear-logs")
                Button(label("cancel"),role:.cancel) {}
            }
            .fileExporter(isPresented:$exporting,document:document,contentType:.plainText,defaultFilename:filename) {
                document = nil
                switch $0 {
                case .success: result = "saved"
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled { result = "io_failed" }
                }
            }
            .alert(result.map { label($0) } ?? "",isPresented:Binding(get:{ result != nil },set:{ if !$0 { result = nil } })) {
                Button(label("close"),role:.cancel) {}
            }
    }
}

struct StableRelease: Decodable {
    let tag_name: String
    let html_url: URL
    let draft: Bool
    let prerelease: Bool
    static func latest(_ bytes: Data,current:String) throws -> Self? {
        func version(_ text: String) -> [Int]? {
            let parts = (text.first == "v" ? String(text.dropFirst()) : text).split(separator:".",omittingEmptySubsequences:false)
            let digits = parts.compactMap { Int($0) }
            guard parts.count == 3, digits.count == 3, digits.allSatisfy({ $0 >= 0 }) else { return nil }
            return digits
        }
        guard let installed = version(current) else { return nil }
        return try JSONDecoder().decode([Self].self,from:bytes).filter {
            guard !$0.draft, !$0.prerelease, $0.html_url.absoluteString.hasPrefix(project+"/releases/tag/"),
                  let incoming = version($0.tag_name) else { return false }
            return installed.lexicographicallyPrecedes(incoming)
        }.max { (version($0.tag_name) ?? []).lexicographicallyPrecedes(version($1.tag_name) ?? []) }
    }
}

private struct AboutView: View {
    @State private var release: StableRelease?
    @State private var status = ""
    private let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
    private let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
    var body: some View {
        Form {
            Section("OpenMOBI") {
                Text("\(version) (\(build)) · iOS / iPadOS 16+")
                SwiftUI.Link(label("project_home"),destination:URL(string:project)!)
                SwiftUI.Link(label("feedback"),destination:feedbackLink)
                SwiftUI.Link(label("author") + " · q1ngyang",destination:URL(string:"https://x.com/q1ngyang")!)
            }
            Section(label("updates")) {
                #if DEBUG
                Text("debugDistribution")
                #else
                Text("standardDistribution")
                #endif
                Button(label("check_updates")) { Task { await check() } }.disabled(status == "checking").accessibilityIdentifier("check-updates")
                if !status.isEmpty { Text(label(status)) }
                if let release {
                    SwiftUI.Link(destination:release.html_url) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(label("update_available",release.tag_name))
                            Label(label("open_release"),systemImage:"arrow.up.right.square").font(.subheadline)
                        }.frame(minHeight:44)
                    }
                }
            }
            Section(label("privacy_local")) { Text(label("privacy_summary")) }
            Section(label("compatibility")) { Text(loc("verificationScope")); Text(label("compatibility_detail")) }
        }.navigationTitle(label("about"))
    }
    private func check() async {
        status = "checking"
        release = nil
        do {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-offlineFixture"),
               ProcessInfo.processInfo.environment["OPENMOBI_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil {
                throw URLError(.notConnectedToInternet)
            }
            #endif
            var request = URLRequest(url:URL(string:"https://api.github.com/repos/q1ngyang/open-mobifitness/releases?per_page=30")!,timeoutInterval:8)
            request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
            request.setValue("OpenMOBI/"+version,forHTTPHeaderField:"User-Agent")
            let (bytes,response) = try await URLSession.shared.bytes(for:request)
            if (response as? HTTPURLResponse)?.statusCode == 404 { status = "up_to_date";return }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await b in bytes {
                guard data.count < 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(b)
            }
            release = try StableRelease.latest(data,current:version)
            status = release == nil ? "up_to_date" : ""
        } catch { status = "network_unavailable" }
    }
}
