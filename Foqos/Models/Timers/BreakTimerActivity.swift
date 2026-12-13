import DeviceActivity
import OSLog

private let log = Logger(subsystem: "com.foqos.monitor", category: BreakTimerActivity.id)

class BreakTimerActivity: TimerActivity {
  static var id: String = "BreakScheduleActivity"

  func getDeviceActivityName(from profileId: String) -> DeviceActivityName {
    return DeviceActivityName(rawValue: "\(BreakTimerActivity.id):\(profileId)")
  }

  func getAllBreakTimerActivities(from activities: [DeviceActivityName]) -> [DeviceActivityName] {
    return activities.filter { $0.rawValue.starts(with: BreakTimerActivity.id) }
  }

  func start(for profile: SharedData.ProfileSnapshot) {
    let profileId = profile.id.uuidString

    guard let activeSession = SharedData.activeSharedSession(for: profile.id) else {
      log.info(
        "Start break timer activity for \(profileId), profile is not running, no break to start")
      return
    }

    // End restrictions for break, preserving strict mode if enabled
    SessionEnforcement.suspend(for: profile)

    if activeSession.breakStartTime == nil || activeSession.breakEndTime != nil {
      if profile.allowMultipleBreaks == true {
        SharedData.resetBreak(for: profile.id)
      }

      let now = Date()
      SharedData.setBreakStartTime(date: now, for: profile.id)
    }
  }

  func stop(for profile: SharedData.ProfileSnapshot) {
    let profileId = profile.id.uuidString

    guard let activeSession = SharedData.activeSharedSession(for: profile.id) else {
      log.info(
        "Stop break timer activity for \(profileId), profile is not running, no break to stop")
      return
    }

    // Check is a break is active before stopping the break
    if activeSession.breakStartTime != nil && activeSession.breakEndTime == nil {
      // Start restrictions again since break is ended
      SessionEnforcement.resume(for: profile)

      // Set the break end time
      let now = Date()
      SharedData.endBreak(
        date: now,
        allowMultipleBreaks: profile.allowMultipleBreaks == true,
        totalAllowanceInSeconds: TimeInterval(profile.breakTimeInMinutes * 60),
        for: profile.id
      )
    }
  }
}
