import SwiftUI
import UniformTypeIdentifiers

struct TransferFile:Identifiable {
    let id = UUID()
    let folder:TransferDirectory
    let url:URL
    let reportCancellation:Bool
    init(_ name:String,reportCancellation:Bool = false) throws {
        self.reportCancellation = reportCancellation
        folder = try TransferDirectory()
        url = folder.path.appendingPathComponent(name)
    }
}

// Give Files a URL so a large sample export never passes through FileWrapper.
struct SaveDocument:UIViewControllerRepresentable {
    let file:TransferFile
    let completion:(Bool)->Void
    final class Coordinator:NSObject,UIDocumentPickerDelegate {
        let file:TransferFile
        let done:(Bool)->Void
        init(_ file:TransferFile,_ done:@escaping (Bool)->Void) { self.file = file; self.done = done }
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) { done(!urls.isEmpty) }
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) { done(false) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(file,completion) }
    func makeUIViewController(context:Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting:[file.url],asCopy:true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController:UIDocumentPickerViewController,context:Context) {}
}

@MainActor final class TransferModel:ObservableObject {
    @Published var picking = false
    @Published var file:TransferFile?
    @Published var preview:BackupTransfer?
    @Published var message:String?
    @Published var phase = ""
    @Published private(set) var progress:TransferProgress?
    var progressText:String? {
        switch progress {
        case let .bytes(n):
            let amount = Double(n)/1_048_576
            return amount.formatted(.number.precision(.fractionLength(1)))+" MB"
        case let .rows(n): return label("transferRows",n.formatted())
        case .comparing(0): return label("transferChecking")
        case let .comparing(n): return label("transferCompare",n.formatted())
        case let .samples(n): return label("transferSamples",n.formatted())
        default: return nil
        }
    }
    var resultTitle:String {
        switch message {
        case "backup_preferences_done": return "backup_complete"
        case "backup_complete": return "backup_complete"
        case "backup_cancelled": return "backup_cancelled"
        default: return "backup_failed_title"
        }
    }
    var cancel:(()->Void)?
    private var generation = UUID()
    func error(_ error:Error,writing:Bool = false) {
        let ns = error as NSError
        let causes = [ns,ns.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
        func matches(_ cocoa:[CocoaError.Code],_ posix:[POSIXErrorCode]) -> Bool {
            causes.contains { cause in
                (cause.domain == NSCocoaErrorDomain && cocoa.contains { $0.rawValue == cause.code }) ||
                (cause.domain == NSPOSIXErrorDomain && posix.contains { Int($0.rawValue) == cause.code })
            }
        }
        if error is CancellationError || ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError {
            message = "backup_cancelled"
        } else if (error as? Database.Failure)?.code == 13 || matches([.fileWriteOutOfSpace],[.ENOSPC,.EDQUOT]) {
            message = "backup_space"
        } else if matches([.fileReadNoPermission,.fileWriteNoPermission,.fileWriteVolumeReadOnly],[.EACCES,.EPERM,.EROFS]) {
            message = "transfer_permission"
        } else {
            switch error {
            case TransferError.active: message = "backup_active"
            case TransferError.capacity: message = "backup_capacity"
            case TransferError.space: message = "backup_space"
            case TransferError.changed: message = "plan_stale_user"
            case TransferError.conflict: message = "backup_conflict_help"
            default: message = writing || phase == "backup_exporting" ? "io_failed" : "import_failed"
            }
        }
    }
    private func run<Result>(_ model:TrainingModel,_ title:String,readOnly:Bool = false,
                             operation:@escaping (URL,@escaping (TransferProgress)->Void) throws -> Result,
                             done:@escaping (Result) throws -> Void) {
        guard let root = model.store?.root else { message = "storageError"; return }
        guard !model.busy,!model.readingRecords,model.selection == nil else { message = "identity_locked"; return }
        if readOnly { model.readingRecords = true } else { model.managingData = true }
        phase = title
        progress = nil
        let token = UUID()
        generation = token
        let update:(TransferProgress)->Void = { [weak self] value in
            DispatchQueue.main.async {
                guard let self,self.generation == token else { return }
                self.progress = value
                if value == .finalizing { self.phase = "backup_finalizing"; self.cancel = nil }
            }
        }
        let task = Task.detached(priority:.userInitiated) { try operation(root,update) }
        cancel = { task.cancel() }
        Task {
            defer {
                generation = UUID()
                cancel = nil
                progress = nil
                if readOnly { model.readingRecords = false } else { model.managingData = false }
                phase = ""
            }
            do { try done(await task.value) }
            catch { self.error(error) }
        }
    }
    func statistics(_ model:TrainingModel,report:StatisticsReport) {
        run(model,"backup_exporting",readOnly:true) { root,progress in
            let file = try TransferFile("OpenMOBI-statistics-"+String(freshID().prefix(8))+".csv",reportCancellation:true)
            try report.write(file.url,history:History(root:root)) { progress(.rows($0)) }
            return file
        } done: { self.file = $0 }
    }
    func sessions(_ model:TrainingModel,records:[Workout]) {
        run(model,"backup_exporting",readOnly:true) { root,progress in
            let file = try TransferFile("OpenMOBI-sessions.csv")
            try History(root:root).writeSessions(records,to:file.url) { progress(.rows($0)) }
            return file
        } done: { self.file = $0 }
    }
    func samples(_ model:TrainingModel,record:Workout) {
        run(model,"backup_exporting",readOnly:true) { root,progress in
            let file = try TransferFile("samples.csv")
            try History(root:root).writeSamples(record,to:file.url) { progress(.samples($0)) }
            return file
        } done: { self.file = $0 }
    }
    func export(_ model:TrainingModel,include:Bool) {
        run(model,"backup_exporting") { root,progress in
            let file = try TransferFile("OpenMOBI-backup-"+String(Int(Date().timeIntervalSince1970))+".zip")
            try History(root:root).fullBackup(file.url,preferences:include) { progress(.bytes($0)) }
            return file
        } done: { self.file = $0 }
    }
    func stage(_ model:TrainingModel,_ url:URL) {
        run(model,"backup_reading") { root,progress in
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            return try BackupTransfer.stage(url,base:History(root:root),progress:progress)
        } done: { self.preview = $0 }
    }
    func restore(_ model:TrainingModel,_ transfer:BackupTransfer,_ groups:Set<PreferenceGroup>,overwrite:Bool) {
        preview = nil
        run(model,"backup_restoring") { root,progress in
            let store = try History(root:root)
            return try transfer.restore(into:store,selected:groups,overwrite:overwrite,progress:progress)
        } done: { _ in
            if let store = model.store {
                model.applyLibrary(try store.library())
                try model.refreshHistory()
            }
            self.message = groups.isEmpty ? "backup_complete" : "backup_preferences_done"
        }
    }
}

struct BackupSection:View {
    @EnvironmentObject private var model:TrainingModel
    @ObservedObject var transfer:TransferModel
    @State private var include = true
    var body:some View {
        Section {
            Text(label("backup_all_users"))
            Toggle(label("backup_shared_optional"),isOn:$include)
            if include { Text(label("user_shared_settings")).font(.footnote).foregroundStyle(.secondary) }
            if model.recorder != nil { Text(label("backup_active")).font(.footnote) }
            Button { transfer.export(model,include:include) } label: {
                Label(label("export_backup"),systemImage:"square.and.arrow.up")
            }.accessibilityIdentifier("export-backup").disabled(model.identityLocked)
            Button {
                do {
                    let out = try TransferFile("OpenMOBI-workouts.csv")
                    try Data(Exchange.workouts(model.library.personal).utf8).write(to:out.url)
                    transfer.file = out
                } catch { transfer.error(error,writing:true) }
            } label: { Label(label("export_workouts"),systemImage:"doc.plaintext") }
                .disabled(model.busy)
            Button { transfer.picking = true } label: {
                Label(label("import_file"),systemImage:"square.and.arrow.down")
            }.accessibilityIdentifier("import-backup").disabled(model.identityLocked)
        } header: { Text(label("export_backup")) }
    }
}

struct TransferPresentation:ViewModifier {
    @EnvironmentObject private var model:TrainingModel
    @ObservedObject var transfer:TransferModel
    private var status:some View {
        VStack(spacing:16) {
            ProgressView().controlSize(.large)
            Text(label(transfer.phase)).font(.headline)
            if let detail = transfer.progressText { Text(detail).monospacedDigit() }
            if transfer.phase != "backup_finalizing" {
                Button(label("cancel"),role:.cancel) { transfer.cancel?() }.buttonStyle(.bordered)
            }
        }.multilineTextAlignment(.center).padding(20)
         .background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
         .accessibilityAddTraits(.isModal)
    }
    func body(content:Content) -> some View {
        content
            .fileImporter(isPresented:$transfer.picking,allowedContentTypes:[.zip,.commaSeparatedText,.plainText]) { result in
                do { transfer.stage(model,try result.get()) } catch { transfer.error(error) }
            }
            .sheet(item:$transfer.preview) { item in
                TransferPreview(transfer:item) { groups,overwrite in
                    transfer.restore(model,item,groups,overwrite:overwrite)
                }
            }
            .sheet(item:$transfer.file) { file in
                SaveDocument(file:file) { saved in
                    transfer.file = nil
                    if saved { transfer.message = "backup_complete" }
                    else if file.reportCancellation { transfer.message = "backup_cancelled" }
                }
            }
            .disabled(!transfer.phase.isEmpty)
            .navigationBarBackButtonHidden(!transfer.phase.isEmpty)
            .overlay {
                if !transfer.phase.isEmpty {
                    Color.black.opacity(0.16).ignoresSafeArea()
                    ViewThatFits(in:.vertical) {
                        status.fixedSize(horizontal:false,vertical:true)
                        ScrollView { status }
                    }.padding(12)
                }
            }
            .alert(label(transfer.resultTitle),isPresented:Binding(
                get:{ transfer.message != nil && transfer.phase.isEmpty },set:{ shown in
                    guard !shown,let message = transfer.message else { return }
                    DispatchQueue.main.async {
                        if transfer.message == message && transfer.phase.isEmpty { transfer.message = nil }
                    }
                })) {
                    Button(label("close"),role:.cancel) {}
                } message: {
                    if let key = transfer.message,key != transfer.resultTitle { Text(label(key)) }
                }
    }
}

struct TransferPreview:View {
    @EnvironmentObject private var model:TrainingModel
    @Environment(\.dismiss) private var dismiss
    @State private var overwrite = false
    @State private var selected = Set<PreferenceGroup>()
    let transfer:BackupTransfer
    let confirm:(Set<PreferenceGroup>,Bool)->Void
    var body:some View {
        let p = transfer.summary
        NavigationStack {
            Form {
                Section {
                    Text(label("import_summary",p.sessions.formatted(),p.samples.formatted(),p.programs.formatted()))
                    if p.profiles > 0 {
                        Text(label("backup_profile_summary",p.profiles,p.removed))
                        Toggle(label("backup_overwrite_profiles"),isOn:$overwrite)
                            .accessibilityIdentifier("backup-overwrite")
                        Text(label("backup_removed_priority")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    LabeledContent(label("backup_new"),value:p.added.formatted())
                    LabeledContent(label("backup_duplicate"),value:p.duplicates.formatted())
                    LabeledContent(label("backup_conflict"),value:p.conflicts.formatted())
                    if p.conflicts > 0 { Text(label("backup_conflict_help")).foregroundStyle(.red) }
                    else if p.duplicates > 0 { Text(label("backup_duplicates_help")).foregroundStyle(.secondary) }
                }
                if !transfer.groups.isEmpty {
                    Section {
                        ForEach(transfer.groups,id:\.self) { g in
                            Toggle(transfer.sharedSettingsOnly ? loc("sharedRestoreContents") : g.title,
                                   isOn:Binding(get:{ selected.contains(g) },set:{ on in
                                if on { selected.insert(g) } else { selected.remove(g) }
                            })).accessibilityIdentifier("group-"+g.rawValue)
                        }
                    } header:{
                        Text(transfer.sharedSettingsOnly ? loc("sharedRestoreTitle") : label("restore_preferences"))
                    }
                      footer:{ if !selected.isEmpty { Text(label("backup_overwrite")) } }
                }
            }
            .navigationTitle(label("import_preview")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button(label("cancel")) { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(label("confirm")) { confirm(selected,overwrite) }
                        .disabled(p.conflicts > 0 || model.identityLocked).accessibilityIdentifier("confirm-restore")
                }
            }
        }
    }
}
