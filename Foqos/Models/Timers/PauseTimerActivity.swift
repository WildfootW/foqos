import DeviceActivity
import OSLog

private let log = Logger(subsystem: "com.foqos.monitor", category: PauseTimerActivity.id)

class PauseTimerActivity: TimerActivity {
  static var id: String = "PauseScheduleActivity"

  func getDeviceActivityName(from profileId: String) -> DeviceActivityName {
    return DeviceActivityName(rawValue: "\(PauseTimerActivity.id):\(profileId)")
  }

  func getAllPauseTimerActivities(from activities: [DeviceActivityName]) -> [DeviceActivityName] {
    return activities.filter { $0.rawValue.starts(with: PauseTimerActivity.id) }
  }

  func start(for profile: SharedData.ProfileSnapshot) {
    let profileId = profile.id.uuidString

    guard SharedData.activeSharedSession(for: profile.id) != nil else {
      log.info("Start pause timer activity for \(profileId), profile is not running")
      return
    }

    // End restrictions for pause, preserving strict mode if enabled
    SessionEnforcement.suspend(for: profile)

    // Track pause start time
    let now = Date()

    SharedData.resetPause(for: profile.id)
    SharedData.setPauseStartTime(date: now, for: profile.id)

    log.info("Started pause for profile \(profileId)")
  }

  func stop(for profile: SharedData.ProfileSnapshot) {
    let profileId = profile.id.uuidString

    guard let activeSession = SharedData.activeSharedSession(for: profile.id) else {
      log.info("Stop pause timer activity for \(profileId), profile is not running")
      return
    }

    // Check if a pause is active before stopping the pause
    if activeSession.pauseStartTime != nil && activeSession.pauseEndTime == nil {
      // Start restrictions again since pause is ended
      SessionEnforcement.resume(for: profile)

      // Set the pause end time
      let now = Date()
      SharedData.setPauseEndTime(date: now, for: profile.id)
    }

    log.info("Ended pause for profile \(profileId)")
  }
}
