import SwiftData
import SwiftUI
import WidgetKit

/// Owns what is running.
///
/// Any number of profiles can run at the same time, each with a session of
/// its own. Nothing here assumes there is only one: every action names the
/// profile it is about, and starting or ending one profile leaves the others
/// exactly as they were.
class StrategyManager: ObservableObject {
  static var shared = StrategyManager()

  /// Every running session, newest first. A profile appears at most once.
  @Published var activeSessions: [BlockedProfileSession] = []

  /// Moves forward once a second while anything is running. Views read
  /// session clocks through it, so publishing it is what makes them tick.
  @Published var clock: Date = Date()
  @Published var timer: Timer?

  @Published var showCustomStrategyView: Bool = false
  @Published var customStrategyView: (any View)? = nil
  @Published var customStrategyViewPresentationDetents: Set<PresentationDetent> = [
    .medium, .large,
  ]

  @Published var errorMessage: String?

  private let liveActivityManager = LiveActivityManager.shared

  private let timersUtil = TimersUtil()
  private let appBlocker = AppBlockerUtil()

  /// A scan outlives the call that started it, and the scanner's callbacks
  /// only hold the strategy weakly. Without this the strategy is gone by the
  /// time a tag or code is read, and the scan silently does nothing.
  private var strategyInFlight: BlockingStrategy?

  private static let concurrentProfilesMigrationKey = "didMigrateToConcurrentProfiles"

  // MARK: - What is running

  /// Whether anything at all is running.
  var isBlocking: Bool {
    return !activeSessions.isEmpty
  }

  var activeProfileIds: Set<UUID> {
    return Set(activeSessions.map { $0.blockedProfile.id })
  }

  func session(forProfileId profileId: UUID) -> BlockedProfileSession? {
    return activeSessions.first { $0.blockedProfile.id == profileId }
  }

  func session(for profile: BlockedProfiles) -> BlockedProfileSession? {
    return session(forProfileId: profile.id)
  }

  func isActive(_ profile: BlockedProfiles) -> Bool {
    return session(for: profile) != nil
  }

  func elapsedTime(for session: BlockedProfileSession) -> TimeInterval {
    return SessionTimeCalculator.elapsedFocusTime(for: session, at: clock)
  }

  func displayTime(for session: BlockedProfileSession) -> TimeInterval {
    return SessionTimeCalculator.displayedTime(
      for: session,
      elapsedFocusTime: elapsedTime(for: session),
      at: clock
    )
  }

  func elapsedTime(for profile: BlockedProfiles) -> TimeInterval {
    guard let session = session(for: profile) else { return 0 }
    return elapsedTime(for: session)
  }

  func displayTime(for profile: BlockedProfiles) -> TimeInterval {
    guard let session = session(for: profile) else { return 0 }
    return displayTime(for: session)
  }

  func defaultReminderMessage(forProfile profile: BlockedProfiles?) -> String {
    let baseMessage = "Get back to productivity"
    guard let profile else {
      return baseMessage
    }
    return baseMessage + " by enabling \(profile.name)"
  }

  // MARK: - Loading

  func loadActiveSessions(context: ModelContext) {
    migrateFromSingleSessionIfNeeded(context: context)

    activeSessions = fetchActiveSessions(context: context)

    if activeSessions.isEmpty {
      stopTimer()
    } else {
      startTimer()
    }

    // Live activities can only be started while the app is in the foreground,
    // and a scheduled session may have started or ended while it was not.
    liveActivityManager.endActivities(exceptFor: activeProfileIds)
    for session in activeSessions {
      liveActivityManager.startSessionActivity(session: session)
    }

    // Reload widget to reflect any changes from extension (e.g., timer expiration)
    WidgetCenter.shared.reloadTimelines(ofKind: "ProfileControlWidget")
  }

  func startTimer() {
    stopTimer()
    clock = Date()

    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.clock = Date()
    }
  }

  func stopTimer() {
    timer?.invalidate()
    timer = nil
  }

  // MARK: - Starting and stopping

  /// Stops the profile if it is running, starts it if it is not. Other
  /// running profiles are not part of the decision.
  func toggleBlocking(context: ModelContext, profile: BlockedProfiles) {
    if let session = session(for: profile) {
      stopBlocking(context: context, session: session)
    } else {
      startBlocking(context: context, profile: profile)
    }
  }

  func toggleSessionFromDeeplink(
    _ profileId: String,
    url: URL,
    context: ModelContext
  ) {
    guard let profileUUID = UUID(uuidString: profileId) else {
      self.errorMessage = "failed to parse profile in tag"
      return
    }

    do {
      guard
        let profile: BlockedProfiles = try BlockedProfiles.findProfile(
          byID: profileUUID,
          in: context
        )
      else {
        self.errorMessage =
          "Failed to find a profile stored locally that matches the tag"
        return
      }

      let strategy = getStrategy(context: context)

      if let runningSession = fetchActiveSession(for: profile, context: context) {
        if profile.disableBackgroundStops {
          print(
            "profile: \(profile.name) has disable background stops enabled, not stopping it"
          )
          self.errorMessage =
            "profile: \(profile.name) has disable background stops enabled, not stopping it"
          return
        }

        _ = strategy.stopBlocking(
          context: context,
          session: runningSession
        )
      } else {
        _ = strategy.startBlocking(
          context: context,
          profile: profile,
          forceStart: true
        )
      }
    } catch {
      self.errorMessage = "Something went wrong fetching profile"
    }
  }

  func startSessionFromBackground(
    _ profileId: UUID,
    context: ModelContext,
    durationInMinutes: Int? = nil
  ) {
    do {
      guard
        let profile = try BlockedProfiles.findProfile(
          byID: profileId,
          in: context
        )
      else {
        self.errorMessage =
          "Failed to find a profile stored locally that matches the tag"
        return
      }

      if fetchActiveSession(for: profile, context: context) != nil {
        print("profile: \(profile.name) is already running, not starting it again")
        return
      }

      if let duration = durationInMinutes {
        if duration < 15 || duration > 1440 {
          self.errorMessage = "Duration must be between 15 and 1440 minutes"
          return
        }

        profile.method.autoEnd = .afterMinutes(duration)
        profile.updatedAt = Date()
        BlockedProfiles.updateSnapshot(for: profile)
        try context.save()
      }

      let strategy = getStrategy(context: context)
      _ = strategy.startBlocking(
        context: context,
        profile: profile,
        forceStart: true
      )
    } catch {
      self.errorMessage = "Something went wrong fetching profile"
    }
  }

  /// Pauses one running session. With several running, that is the newest
  /// one that can be paused; if none can, the error says why the newest
  /// cannot.
  func pauseActiveSessionFromBackground(
    context: ModelContext,
    schedulePause: (BlockedProfiles) throws -> Void =
      DeviceActivityCenterUtil.schedulePauseTimerActivity
  ) throws -> String {
    let sessions = fetchActiveSessions(context: context)
    guard let newestSession = sessions.first else {
      throw PauseActiveSessionError.noActiveSession
    }

    let session =
      sessions.first(where: { Self.pauseRefusal(for: $0) == nil }) ?? newestSession
    if let refusal = Self.pauseRefusal(for: session) {
      throw refusal
    }

    let profile = session.blockedProfile
    let profileName = profile.name

    do {
      try schedulePause(profile)
    } catch {
      throw PauseActiveSessionError.schedulingFailed(
        profileName: profileName,
        reason: error.localizedDescription
      )
    }

    return profileName
  }

  private static func pauseRefusal(for session: BlockedProfileSession) -> PauseActiveSessionError? {
    let profile = session.blockedProfile
    let profileName = profile.name

    if profile.method.interruption == InterruptionMode.none {
      return .unsupportedStrategy(profileName: profileName)
    }

    if session.isPauseActive {
      return .alreadyPaused(profileName: profileName)
    }

    if session.isBreakActive {
      return .breakActive(profileName: profileName)
    }

    return nil
  }

  func stopSessionFromBackground(
    _ profileId: UUID,
    context: ModelContext
  ) {
    do {
      guard
        let profile = try BlockedProfiles.findProfile(
          byID: profileId,
          in: context
        )
      else {
        self.errorMessage =
          "Failed to find a profile stored locally that matches the tag"
        return
      }

      guard let runningSession = fetchActiveSession(for: profile, context: context) else {
        print(
          "session is not active for profile: \(profile.name), not stopping it"
        )
        return
      }

      if profile.disableBackgroundStops {
        print(
          "profile: \(profile.name) has disable background stops enabled, not stopping it"
        )
        self.errorMessage =
          "profile: \(profile.name) has disable background stops enabled, not stopping it"
        return
      }

      let strategy = getStrategy(context: context)
      let _ = strategy.stopBlocking(
        context: context,
        session: runningSession
      )
    } catch {
      self.errorMessage = "Something went wrong fetching profile"
    }
  }

  private func startBlocking(
    context: ModelContext,
    profile: BlockedProfiles
  ) {
    let strategy = getStrategy(context: context)
    let view = strategy.startBlocking(
      context: context,
      profile: profile,
      forceStart: false
    )

    if let customView = view {
      presentCustomStrategyView(
        customView,
        presentationDetents: strategy.startViewPresentationDetents
      )
    }
  }

  private func stopBlocking(context: ModelContext, session: BlockedProfileSession) {
    let strategy = getStrategy(context: context)
    let view = strategy.stopBlocking(context: context, session: session)

    if let customView = view {
      presentCustomStrategyView(
        customView,
        presentationDetents: [.medium, .large]
      )
    }
  }

  // MARK: - Emergency release

  /// Emergency releases belong to the running session, so the allowance means
  /// "mistakes I can make during this stretch" and refills by starting again
  /// rather than by waiting out a calendar period.
  func getRemainingEmergencyUnblocks(for profile: BlockedProfiles) -> Int {
    guard let session = session(for: profile) else { return 0 }
    let policy = profile.method.emergency
    return max(policy.effectiveMaxUses - session.emergencyUsedCount, 0)
  }

  func emergencyUnblock(context: ModelContext, profile: BlockedProfiles) {
    guard let session = fetchActiveSession(for: profile, context: context) else { return }

    let policy = profile.method.emergency
    guard policy.effectiveMaxUses - session.emergencyUsedCount > 0 else { return }

    session.emergencyUsedCount += 1

    // End the session directly rather than through the profile's stop rule,
    // which is the whole point of an emergency release. Only this profile is
    // released; anything else running stays up.
    SessionEnforcement.end(profileId: profile.id)
    session.endSession()
    try? context.save()

    handleSessionEnded(profile: profile)
  }

  // MARK: - Strategies

  static func strategy(for method: BlockingMethod) -> BlockingStrategy {
    return ConfigurableBlockingStrategy(method: method)
  }

  private func getStrategy(context: ModelContext) -> BlockingStrategy {
    var strategy: BlockingStrategy = ConfigurableBlockingStrategy()

    strategy.onSessionCreation = { [weak self] session in
      guard let self else { return }
      switch session {
      case .paused:
        self.handlePauseStarted(context: context)
      case .started(let session):
        self.handleSessionStarted(session: session)
      case .ended(let endedProfile):
        self.handleSessionEnded(profile: endedProfile)
      }
    }

    strategy.onErrorMessage = { [weak self] message in
      guard let self else { return }
      self.dismissView()

      self.errorMessage = message
    }

    strategyInFlight = strategy
    return strategy
  }

  // MARK: - Breaks

  func toggleBreak(context: ModelContext, profile: BlockedProfiles) {
    guard let session = session(for: profile) else {
      print("active session does not exist")
      return
    }

    if session.isBreakActive {
      stopBreak(context: context, session: session)
    } else {
      startBreak(context: context, session: session)
    }
  }

  /// Whether the profile's running session trades scans for breaks, and how
  /// many are left. Unlimited when the method sets no cap.
  func scanBreaksRemaining(for profile: BlockedProfiles) -> Int? {
    guard let session = session(for: profile),
      case .grantByScan(_, let maxCount) = profile.method.interruption
    else { return nil }
    guard let maxCount else { return Int.max }
    return max(maxCount - session.scanBreaksUsedCount, 0)
  }

  /// Starts a break that was just paid for with a valid scan. The scan itself
  /// is collected and checked by the caller; this is the payoff.
  func startScanBreak(context: ModelContext, profile: BlockedProfiles) {
    guard let session = session(for: profile),
      case .grantByScan(let minutes, _) = profile.method.interruption
    else { return }

    if let remaining = scanBreaksRemaining(for: profile), remaining <= 0 {
      errorMessage = "No scan breaks left this session."
      return
    }

    session.scanBreaksUsedCount += 1
    session.startBreak()
    SessionEnforcement.suspend(for: BlockedProfiles.getSnapshot(for: profile))
    try? context.save()

    let durationInSeconds = TimeInterval(minutes * 60)
    DeviceActivityCenterUtil.startBreakTimerActivity(
      for: profile,
      durationInSeconds: durationInSeconds
    )
    scheduleBreakReminder(
      profile: profile,
      durationInSeconds: durationInSeconds
    )

    sessionDidChange(session)
  }

  private func startBreak(context: ModelContext, session: BlockedProfileSession) {
    let profile = session.blockedProfile

    if !session.isBreakAvailable {
      print("Breaks is not availble")
      return
    }

    let remainingBreakAllowance = session.remainingBreakAllowance()
    guard remainingBreakAllowance > 0 else {
      print("No break allowance remaining")
      return
    }

    session.startBreak()
    SessionEnforcement.suspend(for: BlockedProfiles.getSnapshot(for: profile))
    try? context.save()

    // Start the break timer activity
    DeviceActivityCenterUtil.startBreakTimerActivity(
      for: profile,
      durationInSeconds: remainingBreakAllowance
    )

    // Schedule a reminder to get back to the profile after the break
    scheduleBreakReminder(
      profile: profile,
      durationInSeconds: remainingBreakAllowance
    )

    sessionDidChange(session)
  }

  private func stopBreak(context: ModelContext, session: BlockedProfileSession) {
    let profile = session.blockedProfile

    if !session.isBreakActive {
      print("Breaks is not availble")
      return
    }

    session.endBreak()
    SessionEnforcement.resume(for: BlockedProfiles.getSnapshot(for: profile))
    try? context.save()

    // Remove the break timer activity
    DeviceActivityCenterUtil.removeBreakTimerActivity(for: profile)

    // Cancel the reminder that was scheduled for this break
    timersUtil.cancelNotifications(identifiers: [Self.breakNotificationId(for: profile)])

    sessionDidChange(session)
  }

  /// A running session's break or pause state moved: bring the widgets, the
  /// clocks and its Live Activity up to date.
  private func sessionDidChange(_ session: BlockedProfileSession) {
    WidgetCenter.shared.reloadTimelines(ofKind: "ProfileControlWidget")
    clock = Date()
    liveActivityManager.updateSessionActivity(session: session)
  }

  // MARK: - Session lifecycle callbacks

  private func handlePauseStarted(context: ModelContext) {
    self.dismissView()

    // load the active sessions since the pause start time was set in a different thread
    loadActiveSessions(context: context)
  }

  private func handleSessionStarted(session: BlockedProfileSession) {
    self.dismissView()

    let profile = session.blockedProfile

    // The reminder to come back to this profile has done its job. Other
    // profiles' reminders and timers are theirs to keep.
    timersUtil.cancelNotifications(identifiers: [Self.reminderNotificationId(for: profile)])

    // Update the snapshot of the profile in case some settings were changed
    BlockedProfiles.updateSnapshot(for: profile)

    self.errorMessage = nil

    activeSessions.removeAll { $0.blockedProfile.id == profile.id }
    activeSessions.insert(session, at: 0)
    self.startTimer()
    self.liveActivityManager.startSessionActivity(session: session)

    // Refresh widgets when session starts
    WidgetCenter.shared.reloadTimelines(ofKind: "ProfileControlWidget")
  }

  private func handleSessionEnded(profile: BlockedProfiles) {
    self.dismissView()

    // Everything timed that belonged to this profile's session goes with it.
    // Other running profiles keep their breaks, auto-ends and reminders.
    timersUtil.cancelNotifications(identifiers: [Self.breakNotificationId(for: profile)])
    DeviceActivityCenterUtil.removeSessionTimerActivities(for: profile)

    activeSessions.removeAll { $0.blockedProfile.id == profile.id }
    self.liveActivityManager.endSessionActivity(profileId: profile.id)
    self.scheduleReminder(profile: profile)

    if activeSessions.isEmpty {
      self.stopTimer()
    }

    // Refresh widgets when session ends
    WidgetCenter.shared.reloadTimelines(ofKind: "ProfileControlWidget")
  }

  private func dismissView() {
    showCustomStrategyView = false
    customStrategyView = nil
    customStrategyViewPresentationDetents = [.medium, .large]
  }

  private func presentCustomStrategyView(
    _ view: any View,
    presentationDetents: Set<PresentationDetent>
  ) {
    customStrategyView = view
    customStrategyViewPresentationDetents = presentationDetents
    showCustomStrategyView = true
  }

  // MARK: - Fetching and syncing

  /// The running sessions as the database has them, newest first, after
  /// folding in whatever the extensions started or ended meanwhile.
  private func fetchActiveSessions(context: ModelContext) -> [BlockedProfileSession] {
    // Before fetching the active sessions, sync any schedule sessions
    syncScheduleSessions(context: context)

    var sessions: [BlockedProfileSession] = []
    var seenProfileIds = Set<UUID>()
    var closedLeftover = false

    for session in BlockedProfileSession.activeSessions(in: context) {
      if seenProfileIds.insert(session.blockedProfile.id).inserted {
        sessions.append(session)
      } else {
        // A profile runs once at a time. An older open session behind a
        // newer one can only be a leftover that never got closed.
        session.endTime = session.startTime
        closedLeftover = true
      }
    }

    if closedLeftover {
      try? context.save()
    }

    return sessions
  }

  private func fetchActiveSession(
    for profile: BlockedProfiles,
    context: ModelContext
  ) -> BlockedProfileSession? {
    return fetchActiveSessions(context: context).first { $0.blockedProfile.id == profile.id }
  }

  private func syncScheduleSessions(context: ModelContext) {
    // Process any sessions the extensions know to be running
    for activeSharedSession in SharedData.getActiveSharedSessions() {
      BlockedProfileSession.upsertSessionFromSnapshot(
        in: context,
        withSnapshot: activeSharedSession
      )
    }

    // Process any sessions an extension ended
    let completedScheduleSessions = SharedData.getCompletedSessionsForSchedular()
    for completedScheduleSession in completedScheduleSessions {
      BlockedProfileSession.upsertSessionFromSnapshot(
        in: context,
        withSnapshot: completedScheduleSession
      )
    }

    // Flush completed scheduled sessions
    SharedData.flushCompletedSessionsForSchedular()
  }

  /// Runs once, the first time a build that can run profiles side by side
  /// opens data written by one that could not.
  private func migrateFromSingleSessionIfNeeded(context: ModelContext) {
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: Self.concurrentProfilesMigrationKey) else { return }
    defaults.set(true, forKey: Self.concurrentProfilesMigrationKey)

    syncScheduleSessions(context: context)
    let sessions = BlockedProfileSession.activeSessions(in: context)

    // Only one session could run back then, and only the newest was ever
    // treated as running. Anything older and still open is a leftover; left
    // alone it would now show up as a running profile.
    let survivor = sessions.first
    for leftover in sessions.dropFirst() {
      leftover.endTime = leftover.startTime
      if leftover.blockedProfile.id != survivor?.blockedProfile.id {
        SharedData.flushActiveSession(for: leftover.blockedProfile.id)
      }
    }
    if sessions.count > 1 {
      try? context.save()
    }

    // Restrictions used to live in one shared store that nothing lifts any
    // more. Clear it, and put the surviving session's back in its own store.
    appBlocker.clearLegacyStore()
    if let survivor, !survivor.isBreakActive, !survivor.isPauseActive {
      SessionEnforcement.resume(
        for: BlockedProfiles.getSnapshot(for: survivor.blockedProfile))
    }
  }

  // MARK: - Reminders

  private static func reminderNotificationId(for profile: BlockedProfiles) -> String {
    return "foqos.reminder.\(profile.id.uuidString)"
  }

  private static func breakNotificationId(for profile: BlockedProfiles) -> String {
    return "foqos.break.\(profile.id.uuidString)"
  }

  private func scheduleReminder(profile: BlockedProfiles) {
    guard let reminderTimeInSeconds = profile.reminderTimeInSeconds else {
      return
    }

    let profileName = profile.name
    let message = profile.customReminderMessage ?? defaultReminderMessage(forProfile: profile)
    timersUtil
      .scheduleNotification(
        title: profileName + " time!",
        message: message,
        seconds: TimeInterval(reminderTimeInSeconds),
        identifier: Self.reminderNotificationId(for: profile)
      )
  }

  private func scheduleBreakReminder(
    profile: BlockedProfiles,
    durationInSeconds: TimeInterval? = nil
  ) {
    let profileName = profile.name

    // Schedule a reminder to let the user know that the break is about to end
    let breakDurationInSeconds = durationInSeconds ?? TimeInterval(profile.breakTimeInMinutes * 60)
    let breakNotificationTimeInSeconds = breakDurationInSeconds - 60
    if breakNotificationTimeInSeconds > 0 {
      timersUtil.scheduleNotification(
        title: "Break almost over!",
        message: "Hope you enjoyed your break, starting " + profileName + " in 1 minute.",
        seconds: breakNotificationTimeInSeconds,
        identifier: Self.breakNotificationId(for: profile)
      )
    }
  }

  // MARK: - Maintenance

  func cleanUpGhostSchedules(context: ModelContext) {
    let allActivities = DeviceActivityCenterUtil.getDeviceActivities()
    let scheduleTimerActivity = ScheduleTimerActivity()
    let scheduleActivities = scheduleTimerActivity.getAllScheduleTimerActivities(
      from: allActivities)

    print(
      "Found \(scheduleActivities.count) schedule timer activities out of \(allActivities.count) total activities"
    )

    for activity in scheduleActivities {
      let rawValue = activity.rawValue
      guard let profileId = UUID(uuidString: rawValue) else {
        // This shouldn't happen since we filtered above, but print just in case
        print("Unexpected: failed to parse profile id from filtered activity: \(rawValue)")
        continue
      }

      do {
        if let profile = try BlockedProfiles.findProfile(byID: profileId, in: context) {
          if profile.schedule == nil {
            print(
              "Profile '\(profile.name)' has no schedule but has device activity registered. Removing ghost schedule..."
            )
            DeviceActivityCenterUtil.removeScheduleTimerActivities(for: profile)
          } else {
            print("Profile '\(profile.name)' has schedule - activity is valid ✅")
          }
        } else {
          // Profile truly doesn't exist in database
          print("No profile found for activity \(rawValue). Removing orphaned schedule...")
          DeviceActivityCenterUtil.removeScheduleTimerActivities(for: activity)
        }
      } catch {
        // Database error occurred - do NOT delete the schedule since we don't know the true state
        print(
          "Error fetching profile \(rawValue): \(error.localizedDescription). Skipping cleanup for safety."
        )
      }
    }
  }

  func resetBlockingState(context: ModelContext) {
    guard !isBlocking else {
      print("Cannot reset blocking state while a profile is active")
      return
    }

    print("Resetting blocking state...")

    // Clean up ghost schedules
    cleanUpGhostSchedules(context: context)

    // Clear every profile's restrictions, tap-to-open grants and usage limits
    appBlocker.deactivateAllRestrictions()
    SoftUnblockGrantScheduler.stopAll()
    SoftUnblockGrantStore.clearAll()
    for profileIdString in SharedData.profileSnapshots.keys {
      guard let profileId = UUID(uuidString: profileIdString) else { continue }
      UsageLimitScheduler.end(profileId: profileId)
    }

    // Remove all break timer activities
    DeviceActivityCenterUtil.removeAllBreakTimerActivities()

    // Remove all strategy timer activities
    DeviceActivityCenterUtil.removeAllStrategyTimerActivities()

    // Remove all pause timer activities
    DeviceActivityCenterUtil.removeAllPauseTimerActivities()

    print("Blocking state reset complete")
  }
}
