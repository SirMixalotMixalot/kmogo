import SwiftUI

struct CrewButton: View {
    @Environment(GroupRunStore.self) private var crew
    let invite: GroupInvite
    @State private var expanded = false

    var body: some View {
        Button { expanded = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.3.fill").foregroundStyle(Theme.orange)
                if let snapshot = crew.snapshot, snapshot.session.matches(invite) {
                    Text("\(snapshot.members.count) in your crew").font(.subheadline.bold())
                    Spacer(minLength: 4)
                    Text("\(Fmt.km(snapshot.combinedKm)) km together").font(.caption.monospacedDigit())
                } else {
                    Text("Your crew").font(.subheadline.bold())
                    Spacer()
                    Text("Connecting…").font(.caption)
                }
                Image(systemName: "chevron.up").font(.caption.bold())
                if crew.errorMessage != nil {
                    Image(systemName: "wifi.exclamationmark").font(.caption)
                        .accessibilityLabel("Crew updates unavailable")
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Show everyone's individual progress and virtual destination")
        .padding(.horizontal, 12)
        .sheet(isPresented: $expanded) {
            NavigationStack {
                ScrollView {
                    CrewContent(invite: invite).padding()
                }
                .navigationTitle("Your crew")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct CrewContent: View {
    @Environment(GroupRunStore.self) private var crew
    let invite: GroupInvite

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = crew.serverTime(context.date)
            VStack(alignment: .leading, spacing: 16) {
                if let snapshot = crew.snapshot, snapshot.session.matches(invite) {
                    CrewBoard(snapshot: snapshot, userID: crew.userID, now: now)
                } else {
                    Label("Your crew will appear here after you join.", systemImage: "person.3")
                        .foregroundStyle(.secondary)
                }
                if let error = crew.errorMessage {
                    Label(error, systemImage: "wifi.exclamationmark")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel(error)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One shared visual language for the lobby, live crew sheet and recap. The
/// progress lanes compare session contributions, never geographic proximity.
struct CrewBoard: View {
    let snapshot: CrewSnapshot
    let userID: UUID?
    let now: Date

    private var waiting: Bool { now < snapshot.session.startsAt }
    private var ended: Bool { now >= snapshot.session.endsAt }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Label(waiting ? "At the starting line" : "Moving together", systemImage: "person.3.fill")
                    .font(.headline)
                Spacer()
                Text("\(snapshot.members.count)/12").font(.caption).foregroundStyle(.secondary)
            }
            if waiting {
                startingLine
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Fmt.km(snapshot.combinedKm)) km together")
                        .font(.title2.bold().monospacedDigit()).foregroundStyle(Theme.orange)
                    Text(ended ? "Session ended · last synced contributions"
                         : "\(snapshot.studyingCount(at: now)) studying now · contributions add up")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(snapshot.members.enumerated()), id: \.element.id) { index, member in
                memberRow(member, index: index)
            }
            Text(waiting
                 ? "Different places. One start, one finish. Your own journey keeps moving."
                 : "Crew distance adds everyone's logged contribution. Your journey earns only your own distance. Updates about every 10 seconds while Roam is open.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 20))
    }

    private var startingLine: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .bottom, spacing: 14) {
                ForEach(Array(snapshot.members.enumerated()), id: \.element.id) { index, member in
                    VStack(spacing: 6) {
                        CrewAvatar(name: member.displayName, index: index)
                        Image(systemName: "figure.run").font(.title2).foregroundStyle(Theme.orange)
                        Text(member.userID == userID ? "You" : member.displayName)
                            .font(.caption).lineLimit(1).frame(width: 64)
                    }
                    .opacity(member.status == .left || member.isStale(at: now) ? 0.45 : 1)
                    .accessibilityElement(children: .combine)
                }
                Image(systemName: "flag.checkered").font(.title2).padding(.bottom, 22)
            }
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.orange).frame(height: 3).accessibilityHidden(true)
            }
        }
    }

    private func memberRow(_ member: CrewMember, index: Int) -> some View {
        let seconds = member.displaySeconds(at: now, session: snapshot.session)
        let fraction = min(1, max(0, seconds / snapshot.session.duration))
        let stale = member.isStale(at: now)
        let status = stale ? "Last seen over 35s ago" : (ended ? "Session ended" : member.status.label)
        return HStack(alignment: .top, spacing: 10) {
            CrewAvatar(name: member.displayName, index: index, size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(member.displayName + (member.userID == userID ? " (you)" : "")).font(.subheadline.bold())
                    Spacer(minLength: 4)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(member.origin) → \(member.destination)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if !waiting {
                    ProgressView(value: fraction).tint(member.userID == userID ? Theme.orange : .blue)
                        .accessibilityLabel("\(member.displayName)'s session contribution")
                    Text("\(Fmt.km(seconds / Double(snapshot.session.pace))) virtual km · \(Fmt.duration(seconds)) logged")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CrewAvatar: View {
    let name: String
    let index: Int
    var size: CGFloat = 40
    private var color: Color { [.orange, .blue, .purple, .teal, .pink, .indigo][index % 6] }

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .frame(width: size, height: size)
            .foregroundStyle(color).background(color.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}
