import DeviceActivity
import OSLog

private let log: Logger = Logger(subsystem: "com.foqos.monitor", category: StrategyTimerActivity.id)

class StrategyTimerActivity: TimerActivity {
  static var id: String = "StrategyTimerActivity"

  func getDeviceActivityName(from profileId: String) -> DeviceActivityName {
    return DeviceActivityName(rawValue: "\(StrategyTimerActivity.id):\(profileId)")
  }

  func getAllStrategyTimerActivities(from activities: [DeviceActivityName]) -> [DeviceActivityName]
  {
    return activities.filter { $0.rawValue.starts(with: StrategyTimerActivity.id) }
  }

  func start(for profile: SharedData.ProfileSnapshot) {
    // The app created the session and put its restrictions in place before
    // scheduling this; the interval exists only for its end.
    log.info("Start strategy timer activity for \(profile.id.uuidString)")
  }

  func stop(for profile: SharedData.ProfileSnapshot) {
    let profileId = profile.id.uuidString

    guard SharedData.activeSharedSession(for: profile.id) != nil else {
      log.info("Stop strategy timer activity for \(profileId), profile is not running")
      return
    }

    log.info("Stop strategy timer activity for \(profileId), ending its session")
    SessionEnforcement.end(profileId: profile.id)
    SharedData.endActiveSharedSession(for: profile.id)
  }
}
