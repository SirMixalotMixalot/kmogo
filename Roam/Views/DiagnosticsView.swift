import SwiftUI

/// Opens the diagnostics text for review. Nothing is sent unless the person shares it.
struct DiagnosticsButton: View {
    @State private var showing = false

    var body: some View {
        Button("Share diagnostics") { showing = true }
            .sheet(isPresented: $showing) { DiagnosticsView() }
    }
}

struct DiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var report = Diagnostics.shared.report()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(report).font(.caption.monospaced()).textSelection(.enabled)
                } footer: {
                    Text("This is everything that will be shared. It never includes your email, username, password, study goals, links or position. Roam doesn’t send it anywhere; you choose who gets it.")
                }
                Section {
                    ShareLink("Share", item: report)
                    Button("Clear", role: .destructive) {
                        Diagnostics.shared.clear()
                        report = Diagnostics.shared.report()
                    }
                }
            }
            .roamPage()
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
