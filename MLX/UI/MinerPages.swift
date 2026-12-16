import AppKit
import SwiftUI

// The pages behind the 0.22 home screen (board N22Mining): Mining Activity (the card opened: the last jobs and
// today's checks) and This Mac (when it may mine). They take the screens that 0.21's For the network and More limits
// had, so links and the remembered place keep working.

/// Mining Activity: the same card as on the home screen, the last jobs with mlx.app's verdict, jobs and checks today.
struct MiningActivityPage: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let status = MinerStatusReader.status(m)
        PanelPage {
            PageHeader(Text("Mining Activity"))
        } content: {
            MiningActivityCard(live: AppModel.shared.live, status: status, opensPage: false)
            if m.phase == .ready {
                GroupLabel(Text("Last jobs"))
                PanelList {
                    let jobs = Array(m.recent.prefix(5))
                    if jobs.isEmpty {
                        PanelRow(Text("No jobs yet today."), divider: false)
                    } else {
                        ForEach(Array(jobs.enumerated()), id: \.element.id) { i, r in
                            LastJobRow(job: r, divider: i < jobs.count - 1)
                        }
                    }
                }
                let t = m.today.current()
                PanelList {
                    PanelRow(Text("Jobs today"), value: Text(verbatim: t.jobs.formatted()))
                    PanelRow(Text("Checks passed"), value: Text("\(t.passed.formatted()) of \(t.checked.formatted())"), divider: false)
                }
            }
        } footer: {
            Text("Your Mac answers small AI jobs. A second Mac answers the same job and the two are compared.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
        .animation(.smooth(duration: 0.35), value: m.recent)
    }
}

/// "✓ Check job · 160 tokens / Matched by a second Mac   09:41".
struct LastJobRow: View {
    let job: AppModel.Recent
    var divider = true

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(color).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(job.kind) · \(job.tokens) tokens").font(.system(size: 13)).lineLimit(1)
                Text(verdict).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Text(job.at.formatted(date: .omitted, time: .shortened)).font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
        .accessibilityElement(children: .combine)
    }

    private var icon: String { job.checked == false ? "xmark" : job.checked == true ? "checkmark" : "clock" }
    private var color: Color { job.checked == false ? .orange : job.checked == true ? .green : .secondary }
    private var verdict: LocalizedStringKey {
        switch job.checked {
        case true?: return "Matched by a second Mac"
        case false?: return "Didn't match a second Mac"
        case nil: return "Waiting for a second Mac"
        }
    }
}

/// This Mac: what it is and its seat, then when it may mine.
struct ThisMacPage: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        PanelPage {
            PageHeader(Text("This Mac"))
        } content: {
            PanelCard(spacing: 2) {
                Text(verbatim: SystemInfo.productName).font(.system(size: 13, weight: .semibold))
                Text(verbatim: macLine).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ThisMacLimits()
        } footer: {
            Text("Pause stops everything at once. These limits can also be changed from the MLX app on your iPhone.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
        .onAppear { m.refreshLoginItem() }
    }

    private var macLine: String {
        let base = "\(SystemInfo.chip) · \(SystemInfo.memoryGB) GB"
        if let e = m.earning, e.dedicated { return base + " · " + String(localized: "carries \(e.seatTitle)") }
        return base + " · " + String(localized: "a free seat")
    }
}

/// The four limits (This Mac and Settings → Mining): plugged in, login, pause while used, memory.
struct ThisMacLimits: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        PanelList {
            PanelRow(Text("Only when plugged in"), trailing: {
                Toggle("Only when plugged in", isOn: $m.limits.onlyOnAC).labelsHidden().toggleStyle(.switch).controlSize(.small)
            })
            PanelRow(Text("Start MLX Node at login"), trailing: {
                Toggle("Start MLX Node at login", isOn: Binding(get: { m.launchAtLogin }, set: { m.launchAtLogin = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            })
            menuRow(Text("Pause while I use the Mac"), value: PauseWhileUsed.text(m.limits.idleMinutes),
                    options: PauseWhileUsed.minutes.map(String.init), titles: PauseWhileUsed.minutes.map(PauseWhileUsed.title)) { v in
                if let n = Int(v) { m.limits.idleMinutes = n }
            }
            menuRow(Text("Memory MLX may use"), value: "\(m.limits.memoryPct)%",
                    options: stride(from: 20, through: 75, by: 5).map(String.init), titles: stride(from: 20, through: 75, by: 5).map { "\($0)%" }, divider: false) { v in
                if let n = Int(v) { m.limits.memoryPct = n }
            }
        }
        .animation(.smooth(duration: 0.3), value: m.limits)
    }

    private func menuRow(_ title: Text, value: String, options: [String], titles: [String], divider: Bool = true, pick: @escaping (String) -> Void) -> some View {
        MenuField(options: options, titles: titles, pick: pick) {
            HStack(spacing: 8) {
                title.font(.system(size: 13)).foregroundStyle(.primary)
                Spacer(minLength: 6)
                Text(verbatim: value).font(.system(size: 13)).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 40)
        }
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.7) } }
    }
}

/// "Pause while I use the Mac": Off (mining runs until you pause it), or start again after 1–30 minutes away.
enum PauseWhileUsed {
    static let minutes = [0, 1, 3, 5, 10, 30]
    static func text(_ n: Int) -> String {
        n == 0 ? String(localized: "Off") : n == 1 ? String(localized: "1 min") : String(localized: "\(n) min")
    }
    static func title(_ n: Int) -> String {
        switch n {
        case 0: return String(localized: "Off")
        case 1: return String(localized: "On · mine again after 1 minute away")
        default: return String(localized: "On · mine again after \(n) minutes away")
        }
    }
}
