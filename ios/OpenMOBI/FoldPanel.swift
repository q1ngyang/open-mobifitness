import SwiftUI

// The two valid status values are opaque. They do not establish which way
// the equipment would move. A review is scoped to one live connection.
struct FoldSafety {
    struct Review:Equatable,Identifiable {
        let connection:UUID
        let position:Int
        var id:UUID { connection }
    }
    let connection:UUID
    var position:Int?
    var verified:Bool
    var connected:Bool
    var busy:Bool
    var fault:Bool
    var motorStopped:Bool
    var motion:Reading?

    func review(_ state:FoldReadback) -> Review? {
        guard case .idle = state, verified, connected, !busy, !fault, motorStopped,
              let position, (0...1).contains(position), let motion else { return nil }
        let values = [motion.speed,motion.cadence,motion.stepRate].compactMap { $0 }
        guard !values.isEmpty, values.allSatisfy({ $0 == 0 }) else { return nil }
        return Review(connection:connection,position:position)
    }
}

struct FoldPanel:View {
    let name:String
    let state:FoldReadback
    let safety:FoldSafety
    let refresh:(() -> Void)?
    var waiting = false
    var simulate:((FoldSafety.Review) -> Void)? = nil
    @State private var reviewing:FoldSafety.Review?

    private var status:String {
        if waiting { return "fold_pending" }
        if safety.verified, state == .idle, safety.position != nil, safety.review(state) == nil {
            return "fold_blocked"
        }
        return state.message(known:safety.position != nil)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Label(label("fold_title"),systemImage:"figure.walk").font(.headline)
            Text(label(status)).accessibilityIdentifier("fold-status")
            if !safety.verified { Text("foldNoHardware").font(.footnote).foregroundStyle(.secondary) }
            if waiting || state.pending { ProgressView() }
            if state == .idle && safety.position != nil && !waiting {
                Button {
                    reviewing = safety.review(state)
                } label: { Text(label("fold_action")).frame(maxWidth:.infinity,minHeight:44) }
                    .disabled(simulate == nil || safety.review(state) == nil).accessibilityIdentifier("fold-action")
            }
            if !safety.verified || state != .idle || safety.position == nil || waiting {
                Button { refresh?() } label: {
                    Text(label("fold_refresh")).frame(maxWidth:.infinity,minHeight:44)
                }.disabled(refresh == nil || state.pending || waiting || safety.busy || !safety.connected)
                    .accessibilityIdentifier("fold-refresh")
            }
        }.buttonStyle(.bordered)
            .alert(label("fold_confirm"),isPresented:Binding(get:{ reviewing != nil },
                set:{ if !$0 { reviewing = nil } }),presenting:reviewing) { expected in
                Button(label("cancel"),role:.cancel) {}
                Button(label("fold_action")) {
                    guard !waiting, safety.review(state) == expected else { return }
                    simulate?(expected)
                }.disabled(waiting || safety.review(state) != expected).accessibilityIdentifier("fold-confirm")
            } message: { _ in Text(name+"\n"+label("fold_help")) }
            .onChange(of:safety.review(state)) { current in
                if current != reviewing { reviewing = nil }
            }
    }
}

#if DEBUG && targetEnvironment(simulator)
// This isolated UI fixture has no radio, peripheral or callable transport.
// A simulated confirmation never produces a packet or a successful movement.
struct FoldSimulation:View {
    @EnvironmentObject private var model:TrainingModel
    @State private var connection = UUID()
    @State private var state = FoldReadback.idle
    @State private var waiting = false
    @State private var position:Int? = 1
    @State private var confirmations = 0
    private var safety:FoldSafety {
        FoldSafety(connection:connection,position:position,verified:true,connected:model.demo,
                   busy:model.inUse || model.busy || model.selection != nil,fault:false,
                   motorStopped:true,motion:Reading(speed:0,stepRate:0))
    }
    var body:some View {
        FoldPanel(name:loc("demo"),state:state,safety:safety,refresh:{
            guard !waiting,let token = state.start(available:true) else { return }
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                guard state == .reading(token) else { return }
                position = nil
                state.receive(Data([3,1,10]))
            }
        },waiting:waiting,simulate:{ expected in
            guard !waiting,safety.review(state) == expected else { return }
            confirmations += 1
            waiting = true
            DispatchQueue.main.asyncAfter(deadline:.now()+8) {
                guard waiting,connection == expected.connection else { return }
                waiting = false
                state = .timedOut
            }
        }).accessibilityValue("reviewed=\(confirmations)")
    }
}
#endif
