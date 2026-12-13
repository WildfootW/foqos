import FamilyControls
import Foundation

enum SharedData {
  private static let suite = UserDefaults(
    suiteName: "group.dev.ambitionsoftware.foqos"
  )!

  // MARK: – Keys
  private enum Key: String {
    case profileSnapshots
    /// The single slot from before profiles could run side by side. Only read
    /// to migrate; see `migrateLegacyActiveSession`.
    case activeScheduleSession
    case completedScheduleSessions
  }

  // MARK: – Serializable snapshot of a profile (no sessions)
  struct ProfileSnapshot: Codable, Equatable {
    var id: UUID
    var name: String
    var selectedActivity: FamilyActivitySelection
    var createdAt: Date
    var updatedAt: Date
    var order: Int

    var enableLiveActivity: Bool
    var reminderTimeInSeconds: UInt32?
    var customReminderMessage: String?
    var enableStrictMode: Bool
    var enableBlockAppInstallation: Bool = false
    var enableAllowMode: Bool
    var enableAllowModeDomains: Bool
    var enableSafariBlocking: Bool
    var enableAdultContentBlocking: Bool? = nil

    var domains: [String]?

    @available(*, deprecated, message: "Use physicalUnblockItems instead")
    var physicalUnblockNFCTagId: String? = nil

    @available(*, deprecated, message: "Use physicalUnblockItems instead")
    var physicalUnblockQRCodeId: String? = nil

    var physicalUnblockItems: [PhysicalUnblockItem]? = nil

    var schedule: BlockedProfileSchedule?

    var disableBackgroundStops: Bool?

    var blockingMethod: BlockingMethod? = nil

    var method: BlockingMethod { blockingMethod ?? BlockingMethod() }

    var enableBreaks: Bool {
      if case .timedBreak = method.interruption { return true }
      return false
    }

    var breakTimeInMinutes: Int {
      if case .timedBreak(let minutes, _) = method.interruption { return minutes }
      return 15
    }

    var allowMultipleBreaks: Bool? {
      if case .timedBreak(_, let allowMultiple) = method.interruption { return allowMultiple }
      return false
    }

    var enableEmergencyUnblock: Bool? { method.emergency.isEnabled }
  }

  // MARK: – Serializable snapshot of a session (no profile object)
  struct SessionSnapshot: Codable, Equatable {
    var id: String
    var tag: String
    var blockedProfileId: UUID

    var startTime: Date
    var endTime: Date?

    var breakStartTime: Date?
    var breakEndTime: Date?
    var usedBreakDurationInSeconds: TimeInterval? = nil

    var pauseStartTime: Date?
    var pauseEndTime: Date?

    var forceStarted: Bool

    var isBreakActive: Bool { breakStartTime != nil && breakEndTime == nil }
    var isPauseActive: Bool { pauseStartTime != nil && pauseEndTime == nil }

    /// On a break or paused: the session is running but holding nothing shut.
    var isReleased: Bool { isBreakActive || isPauseActive }
  }

  // MARK: – Persisted snapshots keyed by profile ID (UUID string)
  static var profileSnapshots: [String: ProfileSnapshot] {
    get {
      guard let data = suite.data(forKey: Key.profileSnapshots.rawValue) else { return [:] }
      return (try? JSONDecoder().decode([String: ProfileSnapshot].self, from: data)) ?? [:]
    }
    set {
      if let data = try? JSONEncoder().encode(newValue) {
        suite.set(data, forKey: Key.profileSnapshots.rawValue)
      } else {
        suite.removeObject(forKey: Key.profileSnapshots.rawValue)
      }
    }
  }

  static func snapshot(for profileID: String) -> ProfileSnapshot? {
    profileSnapshots[profileID]
  }

  static func setSnapshot(_ snapshot: ProfileSnapshot, for profileID: String) {
    var all = profileSnapshots
    all[profileID] = snapshot
    profileSnapshots = all
  }

  static func removeSnapshot(for profileID: String) {
    var all = profileSnapshots
    all.removeValue(forKey: profileID)
    profileSnapshots = all
  }

  // MARK: – Sessions an extension ended, waiting for the app to record them
  static var completedSessionsInSchedular: [SessionSnapshot] {
    get {
      guard let data = suite.data(forKey: Key.completedScheduleSessions.rawValue) else { return [] }
      return (try? JSONDecoder().decode([SessionSnapshot].self, from: data)) ?? []
    }
    set {
      if let data = try? JSONEncoder().encode(newValue) {
        suite.set(data, forKey: Key.completedScheduleSessions.rawValue)
      } else {
        suite.removeObject(forKey: Key.completedScheduleSessions.rawValue)
      }
    }
  }

  // MARK: – Active sessions, one per running profile
  //
  // Each running profile keeps its session under its own key. The app and the
  // extensions all write here, and a single shared blob would let one
  // process's write wipe out another profile's update.
  private static let activeSessionKeyPrefix = "activeSession."

  private static func activeSessionKey(for profileID: UUID) -> String {
    activeSessionKeyPrefix + profileID.uuidString
  }

  /// Builds from before profiles could run side by side kept the one running
  /// session in a single slot. Fold it into the per-profile keys the first
  /// time it is seen.
  private static func migrateLegacyActiveSession() {
    guard let data = suite.data(forKey: Key.activeScheduleSession.rawValue) else { return }
    suite.removeObject(forKey: Key.activeScheduleSession.rawValue)

    guard let session = try? JSONDecoder().decode(SessionSnapshot.self, from: data) else {
      return
    }

    let key = activeSessionKey(for: session.blockedProfileId)
    if suite.data(forKey: key) == nil {
      suite.set(data, forKey: key)
    }
  }

  static func activeSharedSession(for profileID: UUID) -> SessionSnapshot? {
    migrateLegacyActiveSession()

    guard let data = suite.data(forKey: activeSessionKey(for: profileID)) else { return nil }
    return try? JSONDecoder().decode(SessionSnapshot.self, from: data)
  }

  /// Every running session, newest first.
  static func getActiveSharedSessions() -> [SessionSnapshot] {
    migrateLegacyActiveSession()

    let sessions: [SessionSnapshot] = suite.dictionaryRepresentation().compactMap {
      (key, value) -> SessionSnapshot? in
      guard key.hasPrefix(activeSessionKeyPrefix), let data = value as? Data else { return nil }
      return try? JSONDecoder().decode(SessionSnapshot.self, from: data)
    }
    return sessions.sorted { $0.startTime > $1.startTime }
  }

  private static func setActiveSharedSession(_ session: SessionSnapshot) {
    guard let data = try? JSONEncoder().encode(session) else { return }
    suite.set(data, forKey: activeSessionKey(for: session.blockedProfileId))
  }

  private static func updateActiveSharedSession(
    for profileID: UUID,
    _ update: (inout SessionSnapshot) -> Void
  ) {
    guard var session = activeSharedSession(for: profileID) else { return }
    update(&session)
    setActiveSharedSession(session)
  }

  @discardableResult
  static func createSessionForSchedular(for profileID: UUID) -> SessionSnapshot {
    let session = SessionSnapshot(
      id: UUID().uuidString,
      tag: profileID.uuidString,
      blockedProfileId: profileID,
      startTime: Date(),
      forceStarted: true)
    setActiveSharedSession(session)
    return session
  }

  static func createActiveSharedSession(for session: SessionSnapshot) {
    setActiveSharedSession(session)
  }

  /// Ends the profile's session from an extension. The app picks the result
  /// up from the completed list the next time it syncs.
  static func endActiveSharedSession(for profileID: UUID) {
    guard var existingSession = activeSharedSession(for: profileID) else { return }

    existingSession.endTime = Date()
    completedSessionsInSchedular.append(existingSession)

    flushActiveSession(for: profileID)
  }

  static func flushActiveSession(for profileID: UUID) {
    suite.removeObject(forKey: activeSessionKey(for: profileID))
  }

  static func flushAllActiveSessions() {
    suite.removeObject(forKey: Key.activeScheduleSession.rawValue)
    for key in suite.dictionaryRepresentation().keys where key.hasPrefix(activeSessionKeyPrefix) {
      suite.removeObject(forKey: key)
    }
  }

  static func getCompletedSessionsForSchedular() -> [SessionSnapshot] {
    completedSessionsInSchedular
  }

  static func flushCompletedSessionsForSchedular() {
    completedSessionsInSchedular = []
  }

  static func setBreakStartTime(date: Date, for profileID: UUID) {
    updateActiveSharedSession(for: profileID) { $0.breakStartTime = date }
  }

  static func setBreakEndTime(date: Date, for profileID: UUID) {
    updateActiveSharedSession(for: profileID) { $0.breakEndTime = date }
  }

  static func resetBreak(for profileID: UUID) {
    updateActiveSharedSession(for: profileID) {
      $0.breakStartTime = nil
      $0.breakEndTime = nil
    }
  }

  static func setUsedBreakDurationInSeconds(_ duration: TimeInterval, for profileID: UUID) {
    updateActiveSharedSession(for: profileID) { $0.usedBreakDurationInSeconds = duration }
  }

  static func endBreak(
    date: Date,
    allowMultipleBreaks: Bool,
    totalAllowanceInSeconds: TimeInterval,
    for profileID: UUID
  ) {
    updateActiveSharedSession(for: profileID) { session in
      if allowMultipleBreaks, let breakStartTime = session.breakStartTime {
        let activeBreakDuration = max(0, date.timeIntervalSince(breakStartTime))
        let existingUsedDuration = session.usedBreakDurationInSeconds ?? 0
        session.usedBreakDurationInSeconds = min(
          totalAllowanceInSeconds,
          existingUsedDuration + activeBreakDuration
        )
      }

      session.breakEndTime = date
    }
  }

  static func setEndTime(date: Date, for profileID: UUID) {
    updateActiveSharedSession(for: profileID) { $0.endTime = date }
  }

  static func resetPause(for profileID: UUID) {
    updateActiveSharedSession(for: profileID) {
      $0.pauseStartTime = nil
      $0.pauseEndTime = nil
    }
  }

  static func setPauseStartTime(date: Date, for profileID: UUID) {
    updateActiveSharedSession(for: profileID) { $0.pauseStartTime = date }
  }

  static func setPauseEndTime(date: Date, for profileID: UUID) {
    updateActiveSharedSession(for: profileID) { $0.pauseEndTime = date }
  }
}
