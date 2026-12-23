import SwiftUI
import FamilyControls

@MainActor
struct AppBlockingView: View {
    @Environment(AppStore.self) private var store
    /// Lets the offer on the first Start open the same setup.
    @Binding var setupRequested: Bool
    @State private var blocker = AppBlocker.shared
    @State private var showPicker = false
    @State private var showDemoPermission = false

    init(setupRequested: Binding<Bool> = .constant(false)) { _setupRequested = setupRequested }

    var body: some View {
        @Bindable var blocker = blocker
        VStack(alignment: .leading, spacing: 10) {
            if blocker.isSetUp {
                Toggle("Block distracting apps", isOn: Binding(
                    get: { blocker.enabled },
                    set: { enabled in
                        blocker.enabled = enabled
                        if !enabled { blocker.stop() }
                    }))
                    .disabled(store.state.activeRun != nil)
                if blocker.enabled {
                    Button { configureBlocking() } label: {
                        Label("Change blocked apps", systemImage: "hand.raised.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(store.state.activeRun != nil)
                    Text(blocker.selectionSummary).font(.caption).foregroundStyle(.secondary)
                }
                Text("Selected apps are blocked during runs and unlock when the timer ends or you end the run.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("App blocking is off", systemImage: "hand.raised.slash").font(.headline)
                Text("Nothing is blocked until you allow Screen Time access and choose apps.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Set up app blocking") { configureBlocking() }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .disabled(blocker.requesting || store.state.activeRun != nil)
            }
            if AppBlocker.isSimulatorDemo {
                Label("Simulator demo · no apps are actually blocked", systemImage: "testtube.2")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: setupRequested) { _, requested in
            guard requested else { return }
            setupRequested = false
            configureBlocking()
        }
        #if targetEnvironment(simulator)
        .alert("Allow demo Screen Time access?", isPresented: $showDemoPermission) {
            Button("Not now", role: .cancel) {}
            Button("Allow demo access") {
                blocker.demoAuthorized = true
                showPicker = true
            }
        } message: {
            Text("This previews Roam’s setup flow in the simulator. It does not grant Apple Screen Time permission or block real apps.")
        }
        .sheet(isPresented: $showPicker) {
            NavigationStack {
                List {
                    Section {
                        ForEach(["Instagram", "TikTok", "YouTube", "Reddit", "Safari"], id: \.self) { name in
                            Toggle(name, isOn: Binding(
                                get: { blocker.demoApps.contains(name) },
                                set: { selected in
                                    if selected { blocker.demoApps.insert(name) }
                                    else { blocker.demoApps.remove(name) }
                                }))
                        }
                    } header: { Text("Sample apps") } footer: {
                        Text("Demo selections only. These do not represent apps installed on this simulator.")
                    }
                }
                .navigationTitle("Demo blocked apps")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showPicker = false } }
                }
            }
        }
        #else
        .familyActivityPicker(isPresented: $showPicker, selection: $blocker.selection)
        #endif
    }

    private func configureBlocking() {
        blocker.enabled = true
        #if targetEnvironment(simulator)
        if blocker.authorized { showPicker = true }
        else { showDemoPermission = true }
        #else
        Task {
            if blocker.authorized { showPicker = true }
            else if await blocker.authorize() { showPicker = true }
        }
        #endif
    }
}
