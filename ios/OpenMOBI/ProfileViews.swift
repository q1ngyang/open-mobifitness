import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

struct Avatar: View {
    let person: Profile?
    var size: CGFloat = 40
    var body: some View {
        Group {
            if let data = person?.avatar, let image = UIImage(data:data) {
                Image(uiImage:image).resizable().scaledToFill()
            } else if let initial = person?.initial, !initial.isEmpty {
                Text(initial).font(.system(size:size * 0.4,weight:.semibold)).foregroundStyle(Color.accentColor)
            } else {
                Image(systemName:"person.crop.circle").font(.system(size:size * 0.7)).foregroundStyle(Color.accentColor)
            }
        }.frame(width:size,height:size).background(Color.accentColor.opacity(0.11)).clipShape(Circle())
            .accessibilityHidden(true)
    }
}

struct ProfilePicker: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    let request: SelectionRequest
    @State private var chosen: String?
    @State private var adding = false
    var body: some View {
        NavigationStack {
            List {
                if request.recording { Text(label("user_start_help")) }
                if model.library.available.isEmpty { Text(label("user_empty")).foregroundStyle(.secondary) }
                ForEach(model.library.available) { p in
                    Button { chosen = p.id } label: {
                        HStack {
                            Avatar(person:p)
                            VStack(alignment:.leading) {
                                Text(model.library.displayName(p.id)).bold()
                                Text(p.id == model.current?.id ? label("user_current") :
                                        p.weight.map { number($0) + " kg" } ?? label("user_weight_unknown"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }.foregroundStyle(.primary)
                            Spacer()
                            Image(systemName:chosen == p.id ? "checkmark.circle.fill" : "circle")
                        }.frame(minHeight:48).contentShape(Rectangle())
                    }.accessibilityAddTraits(chosen == p.id ? .isSelected : [])
                }
                Button { adding = true } label: { Label(label("user_add"),systemImage:"person.badge.plus") }
                    .accessibilityIdentifier("user-add")
                if !request.recording {
                    NavigationLink(label("user_manage")) { ManageProfiles() }
                        .accessibilityIdentifier("picker-manage")
                }
            }
            .safeAreaInset(edge:.bottom) {
                Button {
                    if let p = model.library.available.first(where: { $0.id == chosen }) {
                        model.choose(p,request:request)
                    }
                } label: {
                    Text(label(request.recording ? "user_confirm_start" : "user_use")).frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(.borderedProminent).padding().background(.regularMaterial)
                    .disabled(!model.library.available.contains { $0.id == chosen })
                    .accessibilityIdentifier("confirm-user")
            }
            .navigationTitle(label("user_select")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {
                Button(label("cancel")) { dismiss() }.accessibilityIdentifier("picker-cancel")
            } }
            .sheet(isPresented:$adding) {
                ProfileEditor(original:nil) { chosen = $0.id }
            }
        }.onAppear { chosen = model.current?.id }
    }
}

struct ProfileEditor: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    let original: Profile?
    let saved: (Profile) -> Void
    @State private var person: Profile
    @State private var bodyStep = false
    @State private var advanced = false
    @State private var metEdited = false
    @State private var mass: String
    @State private var met: String
    @State private var error: String?
    @State private var picked: PhotosPickerItem?
    @State private var fromFiles = false
    @State private var loading = false
    @State private var preview: Data?
    @State private var confirmDiscard = false
    @FocusState private var focus: Int?

    init(original: Profile?, saved: @escaping (Profile) -> Void = { _ in }) {
        self.original = original
        self.saved = saved
        _person = State(initialValue:original ?? Profile(name:""))
        _mass = State(initialValue:original?.weight.map { number($0, 8) } ?? "")
        _met = State(initialValue:number(original?.met ?? 5, 8))
    }
    private var changed: Bool {
        person.name != (original?.name ?? "") || person.avatar != original?.avatar ||
        mass != (original?.weight.map { number($0, 8) } ?? "") || metEdited
    }
    private func commit() {
        person.name = person.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard person.validName else { error = "user_invalid_name"; return }
        if model.library.available.contains(where: { $0.id != person.id && $0.normalized == person.normalized }) {
            error = "user_duplicate"; return
        }
        focus = nil
        error = nil
        guard bodyStep || original != nil else { bodyStep = true; return }
        let value = mass.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let metValue = numeric(met), (1...20).contains(metValue),
              value.isEmpty || (20...300).contains(numeric(value) ?? 0) else { error = "user_invalid_body"; return }
        if metEdited {
            person.metSource = "user"
            person.met = metValue
        }
        person.weight = value == (original?.weight.map { number($0, 8) } ?? "") ? original?.weight : numeric(value)
        guard !model.identityLocked,
              original == model.library.profiles.first(where:{ $0.id == person.id }) else { error = "identity_locked"; return }
        guard model.updateLibrary({ try $0.save(person) }) else { error = "storage_failed"; return }
        saved(person)
        dismiss()
    }
    nonisolated static func avatarData(_ data: Data) -> Data? {
        guard data.count <= 20*1024*1024, let source = CGImageSourceCreateWithData(data as CFData,nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 120_000_000 / height else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceThumbnailMaxPixelSize:2048] as [CFString:Any]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
        let side = min(cg.width,cg.height)
        let rect = CGRect(x:(cg.width-side)/2, y:(cg.height-side)/2, width:side, height:side)
        guard let crop = cg.cropping(to:rect),
              let bitmap = CGContext(data:nil, width:512,height:512,bitsPerComponent:8,bytesPerRow:0,
                                     space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        bitmap.interpolationQuality = .high
        // JPEG has no alpha. Match the white matte used by Android's AvatarStore.
        bitmap.setFillColor(red:1,green:1,blue:1,alpha:1)
        bitmap.fill(CGRect(x:0,y:0,width:512,height:512))
        bitmap.draw(crop,in:CGRect(x:0,y:0,width:512,height:512))
        guard let image = bitmap.makeImage() else { return nil }
        return UIImage(cgImage:image).jpegData(compressionQuality:0.88)
    }
    nonisolated static func avatarFile(_ url:URL) throws -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        let limit = 20*1024*1024
        var data = Data()
        while data.count <= limit {
            guard let chunk = try file.read(upToCount:min(65536,limit+1-data.count)), !chunk.isEmpty else {
                return avatarData(data)
            }
            data.append(chunk)
        }
        return nil
    }

    private func bodyInput(_ title:String,value:Binding<String>,placeholder:String,id:String,index:Int) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(label(title)).font(.subheadline)
            TextField(placeholder,text:value).keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder).focused($focus,equals:index)
                .accessibilityLabel(label(title)).accessibilityIdentifier(id)
                .frame(minHeight:44)
        }.contentShape(Rectangle()).onTapGesture { focus = index }
    }

    private func showPreview(_ data:Data?) {
        loading = false
        if let data { error = nil;preview = data }
        else { error = "user_photo_failed";picked = nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Avatar(person:person,size:72)
                        if bodyStep { Text(person.name).font(.headline) }
                        else {
                            VStack(alignment:.leading) {
                                PhotosPicker(selection:$picked,matching:.images) {
                                    Text(label("user_photo")).frame(minHeight:44)
                                }.accessibilityIdentifier("choose-avatar")
                                Button { fromFiles = true } label: {
                                    Text("avatarFromFiles").frame(minHeight:44)
                                }.accessibilityIdentifier("avatar-files")
                                if loading { ProgressView() }
                                if person.avatar != nil {
                                    Button { person.avatar = nil } label: {
                                        Text(label("user_photo_clear")).frame(minHeight:44)
                                    }.accessibilityIdentifier("avatar-clear")
                                }
                            }.buttonStyle(.borderless).disabled(loading)
                        }
                    }
                    if !bodyStep {
                        TextField(label("user_name"),text:$person.name).focused($focus,equals:0)
                            .textContentType(.nickname).autocorrectionDisabled()
                            .accessibilityIdentifier("user-name").submitLabel(original == nil ? .next : .done)
                            .onSubmit { if original == nil { commit() } else { focus = nil } }
                        Text(label("user_name_help")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if bodyStep || original != nil {
                        bodyInput("user_weight_optional",value:$mass,placeholder:"—",id:"user-weight",index:1)
                        Text(label("user_estimates_help")).font(.footnote).foregroundStyle(.secondary)
                        Button {
                            if advanced && focus == 2 { focus = nil }
                            advanced.toggle()
                        } label: {
                            HStack {
                                Text(label("user_met"))
                                Spacer()
                                Image(systemName:advanced ? "chevron.up" : "chevron.down")
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.borderless).accessibilityIdentifier("user-met-expand")
                        if advanced {
                            bodyInput("user_met",value:Binding(get:{ met },set:{ metEdited = true; met = $0 }),
                                      placeholder:"5",id:"user-met",index:2)
                        }
                        Text(label("user_met_help")).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    if original == nil { Text((bodyStep ? "2 / 2 · " : "1 / 2 · ") + label(bodyStep ? "user_energy" : "user_basic")) }
                }
            }.scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge:.bottom) {
                    if let error {
                        Text(label(error)).foregroundStyle(.red).padding()
                            .frame(maxWidth:.infinity).background(.regularMaterial)
                            .accessibilityIdentifier("profile-error")
                    }
                }
                .onChange(of:mass) { _ in if error == "user_invalid_body" { error = nil } }
                .onChange(of:met) { _ in if error == "user_invalid_body" { error = nil } }
                .onChange(of:person.name) { _ in
                    if error == "user_duplicate" || error == "user_invalid_name" { error = nil }
                }
                .navigationTitle(label(original == nil ? "user_add" : "user_edit"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button(label(bodyStep ? "back" : "cancel")) {
                            focus = nil
                            if bodyStep { bodyStep = false; error = nil }
                            else if changed { confirmDiscard = true } else { dismiss() }
                        }
                    }
                    ToolbarItem(placement:.confirmationAction) {
                        Button(label(bodyStep || original != nil ? "save" : "user_next"),action:commit).disabled(loading)
                            .accessibilityIdentifier("profile-next")
                    }
                }
                .alert(label("plan_unsaved"), isPresented:$confirmDiscard) {
                    Button(label("plan_discard"),role:.destructive) { dismiss() }
                    Button(label("plan_keep_editing"),role:.cancel) {}
                }
        }.interactiveDismissDisabled(changed)
            .task(id:picked) {
                guard let picked else { return }
                loading = true
                let bytes = try? await picked.loadTransferable(type:Data.self)
                let image = await Task.detached { bytes.flatMap(Self.avatarData) }.value
                guard !Task.isCancelled else { return }
                showPreview(image)
            }
            .fileImporter(isPresented:$fromFiles,allowedContentTypes:[.image]) { result in
                switch result {
                case .failure(let problem):
                    if (problem as NSError).code != NSUserCancelledError { error = "user_photo_failed" }
                case .success(let url):
                    loading = true
                    Task {
                        let image = await Task.detached { try? Self.avatarFile(url) }.value
                        showPreview(image)
                    }
                }
            }
            .sheet(isPresented:Binding(get:{ preview != nil },set:{ if !$0 { preview = nil; picked = nil } })) {
                if let preview, let image = UIImage(data:preview) {
                    ScrollView {
                        VStack(spacing:24) {
                            Text(label("user_photo_preview")).font(.headline)
                            Image(uiImage:image).resizable().scaledToFit().clipShape(Circle()).frame(maxWidth:300)
                                .accessibilityLabel(label("user_photo_preview"))
                            Button { person.avatar = preview; self.preview = nil; picked = nil } label: {
                                Text(label("user_photo_apply")).frame(minHeight:44)
                            }.buttonStyle(.borderedProminent).accessibilityIdentifier("avatar-apply")
                            Button { self.preview = nil; picked = nil } label: {
                                Text(label("cancel")).frame(minHeight:44)
                            }.accessibilityIdentifier("avatar-cancel")
                        }.padding().frame(maxWidth:.infinity)
                    }
                }
            }
    }
}

struct ManageProfiles: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Profile?
    @State private var adding = false
    @State private var removing: OwnershipPreview?
    @State private var claiming = false
    @State private var showRemoved = false
    @State private var chooseAgain = false
    var body: some View {
        let retired = model.library.profiles.filter { !$0.available && !$0.deleted }
        let unassigned = model.records.filter { $0.owner == nil }.count
        List {
            if model.managementLocked { Text(label("identity_locked")) }
            if model.library.available.isEmpty { Text(label("user_empty")).foregroundStyle(.secondary) }
            ForEach(model.library.available) { person in
                Section {
                    Button { editing = person } label: {
                        HStack {
                            Avatar(person:person)
                            VStack(alignment:.leading) {
                                Text(model.library.displayName(person.id)).foregroundStyle(.primary)
                                if person.id == model.current?.id { Text(label("user_current")).font(.caption) }
                            }
                            Spacer()
                            Image(systemName:"pencil").accessibilityLabel(label("user_edit"))
                        }.frame(minHeight:44)
                    }
                    Button(label("user_remove"),role:.destructive) { removing = model.preview(person,unassigned:false) }
                        .accessibilityIdentifier("remove-user-"+person.id)
                }
            }
            if unassigned > 0 {
                Section(label("history_unassigned")) {
                    Text(label("user_claim_help"))
                    Button(unassigned == 1 ? loc("reviewOneRecording") : label("user_claim_count",unassigned)) { claiming = true }
                        .disabled(model.library.available.isEmpty).accessibilityIdentifier("claim-records")
                }
            }
            Button { adding = true } label: { Label(label("user_add"),systemImage:"plus") }
                .accessibilityIdentifier("manage-add")
            DisclosureGroup(isExpanded:$showRemoved) {
                ForEach(retired) { p in
                    HStack {
                        Avatar(person:p)
                        Text(model.library.displayName(p.id))
                        Spacer()
                        Button(label("user_restore")) {
                            guard !model.managementLocked else { return }
                            model.updateLibrary { try $0.restore(p.id) }
                        }.buttonStyle(.borderless).frame(minHeight:44)
                            .accessibilityLabel(label("user_restore")+" "+model.library.displayName(p.id))
                            .accessibilityIdentifier("restore-user-"+p.id)
                    }
                }
            } label: {
                Text(label("user_removed")+" · "+String(retired.count))
                    .accessibilityIdentifier("removed-users")
            }
        }.navigationTitle(label("user_manage"))
            .disabled(model.managementLocked)
            .sheet(isPresented:$adding) { ProfileEditor(original:nil) }
            .sheet(item:$editing) { ProfileEditor(original:$0) }
            .sheet(item:$removing,onDismiss:{
                guard chooseAgain else { return }
                chooseAgain = false
                if model.selection == nil { model.chooseUser() }
                else if model.selection?.recording == false { dismiss() }
            }) { expected in
                RemovalSheet(expected:expected,chooseAgain:$chooseAgain)
            }
            .sheet(isPresented:$claiming) { ClaimRecordings() }
    }
}

private struct ClaimRecordings:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected:String?
    @State private var expected:OwnershipPreview?
    var body:some View {
        NavigationStack {
            List {
                if let expected {
                    let name = expected.displayName
                    Text(expected.sessions.count == 1 ? label("claimOne",name) :
                        label("user_claim_preview",expected.sessions.count,name))
                        .font(.headline).accessibilityIdentifier("claim-preview")
                    Text(label("report_owner_help")).foregroundStyle(.secondary)
                    ForEach(model.records.filter { expected.sessions.contains($0.id) }) { w in
                        Text(w.start.formatted()+" · "+machineName(w.machine)+" · "+elapsed(w.elapsed))
                    }
                } else {
                    ForEach(model.library.available) { person in
                        Button {
                            selected = person.id
                        } label: {
                            HStack {
                                Avatar(person:person,size:36)
                                Text(model.library.displayName(person.id))
                                Spacer()
                                Image(systemName:selected == person.id ? "checkmark.circle.fill" : "circle")
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.accessibilityAddTraits(selected == person.id ? .isSelected : [])
                    }
                }
            }.navigationTitle(label("user_claim")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.confirmationAction) {
                        Button(label(expected == nil ? "user_next" : "confirm")) {
                            if let expected {
                                model.changeOwnership(.claim,expected)
                                dismiss()
                            } else if let person = model.library.available.first(where:{ $0.id == selected }) {
                                expected = model.preview(person,unassigned:true)
                            }
                        }.disabled(model.managementLocked || !model.library.available.contains { $0.id == selected })
                            .accessibilityIdentifier(expected == nil ? "claim-next" : "claim-confirm")
                    }
                    ToolbarItem(placement:.cancellationAction) {
                        Button { dismiss() } label: {
                            Label(label("cancel"),systemImage:"xmark")
                        }.labelStyle(.iconOnly).accessibilityIdentifier("claim-cancel")
                    }
                }
        }.onAppear { selected = model.current?.id }
    }
}

private struct RemovalSheet: View {
    @EnvironmentObject private var model: TrainingModel
    @Environment(\.dismiss) private var dismiss
    let expected: OwnershipPreview
    @Binding var chooseAgain:Bool
    @State private var erase = false
    @State private var acknowledged = false
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(expected.displayName).font(.headline)
                    Text(label("removal_counts",expected.sessions.count,expected.plans.count))
                        .accessibilityIdentifier("removal-summary")
                    Picker(label("user_remove"),selection:$erase) {
                        Text(label("user_remove_keep")).tag(false)
                        Text(label("user_remove_delete")).tag(true).accessibilityIdentifier("removal-erase")
                    }.pickerStyle(.inline).onChange(of:erase) { _ in acknowledged = false; confirm = false }
                }
                if erase {
                    Text(label("user_delete_warning")).foregroundStyle(.red)
                    Toggle(label("user_delete_confirm"),isOn:$acknowledged).accessibilityIdentifier("acknowledge-removal")
                }
                Button(label(erase ? "user_remove_delete" : "user_remove_keep"),role:.destructive) {
                    if erase { confirm = true } else { remove(.retire) }
                }.disabled(model.managementLocked || (erase && !acknowledged)).accessibilityIdentifier("remove-confirm")
            }.navigationTitle(label("user_remove"))
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button(label("cancel")) { dismiss() } } }
                .alert(label("user_delete_warning"),isPresented:$confirm) {
                    Button(label("delete"),role:.destructive) { if erase && acknowledged { remove(.erase) } }
                    Button(label("cancel"),role:.cancel) {}
                }
        }
    }
    private func remove(_ action:History.OwnershipChange) {
        guard !model.managementLocked else { return }
        chooseAgain = model.changeOwnership(action,expected) && model.current == nil
        dismiss()
    }
}
