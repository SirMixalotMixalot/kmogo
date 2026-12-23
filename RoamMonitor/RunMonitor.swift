import DeviceActivity
import ManagedSettings

final class RunMonitor: DeviceActivityMonitor {
    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        let scheduled = DeviceActivityCenter().activities.map(\.rawValue)
        guard BlockingSchedule.endUnblocks(activity.rawValue, scheduled: scheduled) else { return }
        ManagedSettingsStore(named: .init("roam.focus")).clearAllSettings()
    }
}
