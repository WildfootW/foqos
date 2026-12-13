import SwiftData
import XCTest

@testable import foqos

@MainActor
final class PauseActiveSessionTests: XCTestCase {
  private enum SchedulerError: LocalizedError {
    case unavailable

    var errorDescription: String? {
      return "Device Activity is unavailable"
    }
  }

  override func setUp() {
    super.setUp()
    SharedData.flushAllActiveSessions()
  }

  override func tearDown() {
    SharedData.flushAllActiveSessions()
    super.tearDown()
  }

  func testNFCPauseStrategySchedulesPause() throws {
    let context = try makeContext()
    let profile = try makeActiveSession(
      strategyId: "session-tag",
      context: context
    ).blockedProfile
    var scheduledProfileId: UUID?

    let profileName = try StrategyManager().pauseActiveSessionFromBackground(
      context: context,
      schedulePause: { scheduledProfileId = $0.id }
    )

    XCTAssertEqual(profileName, profile.name)
    XCTAssertEqual(scheduledProfileId, profile.id)
  }

  func testQRPauseStrategySchedulesPause() throws {
    let context = try makeContext()
    let profile = try makeActiveSession(
      strategyId: "session-tag",
      context: context
    ).blockedProfile
    var scheduledProfileId: UUID?

    let profileName = try StrategyManager().pauseActiveSessionFromBackground(
      context: context,
      schedulePause: { scheduledProfileId = $0.id }
    )

    XCTAssertEqual(profileName, profile.name)
    XCTAssertEqual(scheduledProfileId, profile.id)
  }

  func testNoActiveSessionThrows() throws {
    let context = try makeContext()
    var didSchedule = false

    XCTAssertThrowsError(
      try StrategyManager().pauseActiveSessionFromBackground(
        context: context,
        schedulePause: { _ in didSchedule = true }
      )
    ) { error in
      XCTAssertEqual(error as? PauseActiveSessionError, .noActiveSession)
    }
    XCTAssertFalse(didSchedule)
  }

  func testProfilesWithoutReleasesThrow() throws {
    for strategyId in ["session-tag", UUID().uuidString] {
      SharedData.flushAllActiveSessions()
      let context = try makeContext()
      _ = try makeActiveSession(
        strategyId: strategyId,
        includePauseConfiguration: false,
        context: context
      )

      XCTAssertThrowsError(
        try StrategyManager().pauseActiveSessionFromBackground(
          context: context,
          schedulePause: { _ in XCTFail("Pause should not be scheduled") }
        )
      ) { error in
        XCTAssertEqual(
          error as? PauseActiveSessionError,
          .unsupportedStrategy(profileName: "Focus")
        )
      }
    }
  }

  func testAlreadyPausedSessionThrows() throws {
    let context = try makeContext()
    let session = try makeActiveSession(
      strategyId: "session-tag",
      context: context
    )
    session.startPause()
    try context.save()

    XCTAssertThrowsError(
      try StrategyManager().pauseActiveSessionFromBackground(
        context: context,
        schedulePause: { _ in XCTFail("Pause should not be scheduled") }
      )
    ) { error in
      XCTAssertEqual(
        error as? PauseActiveSessionError,
        .alreadyPaused(profileName: "Focus")
      )
    }
  }

  func testActiveBreakThrows() throws {
    let context = try makeContext()
    let session = try makeActiveSession(
      strategyId: "session-tag",
      context: context
    )
    session.startBreak()
    try context.save()

    XCTAssertThrowsError(
      try StrategyManager().pauseActiveSessionFromBackground(
        context: context,
        schedulePause: { _ in XCTFail("Pause should not be scheduled") }
      )
    ) { error in
      XCTAssertEqual(
        error as? PauseActiveSessionError,
        .breakActive(profileName: "Focus")
      )
    }
  }

  func testReleaseLengthDefaultsToFifteenMinutes() throws {
    let context = try makeContext()
    let profile = try makeActiveSession(
      strategyId: "session-tag",
      context: context
    ).blockedProfile
    var scheduledProfileId: UUID?

    let profileName = try StrategyManager().pauseActiveSessionFromBackground(
      context: context,
      schedulePause: { scheduledProfileId = $0.id }
    )
    XCTAssertEqual(profileName, profile.name)
    XCTAssertEqual(scheduledProfileId, profile.id)
    XCTAssertEqual(profile.method.interruption.releaseMinutes, 15)
  }

  func testSchedulerFailureThrowsLocalizedError() throws {
    let context = try makeContext()
    _ = try makeActiveSession(
      strategyId: "session-tag",
      context: context
    )

    XCTAssertThrowsError(
      try StrategyManager().pauseActiveSessionFromBackground(
        context: context,
        schedulePause: { _ in throw SchedulerError.unavailable }
      )
    ) { error in
      XCTAssertEqual(
        error as? PauseActiveSessionError,
        .schedulingFailed(
          profileName: "Focus",
          reason: "Device Activity is unavailable"
        )
      )
    }
  }

  private func makeContext() throws -> ModelContext {
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(
      for: BlockedProfileSession.self,
      BlockedProfiles.self,
      configurations: configuration
    )
    return ModelContext(container)
  }

  private func makeActiveSession(
    strategyId: String,
    includePauseConfiguration: Bool = true,
    context: ModelContext
  ) throws -> BlockedProfileSession {
    let profile = BlockedProfiles(
      name: "Focus",
      blockingMethod: BlockingMethod(
        interruption: includePauseConfiguration
          ? .timedBreak(minutes: 15, allowMultiple: false)
          : .none
      )
    )
    context.insert(profile)

    let session = BlockedProfileSession.createSession(
      in: context,
      withTag: strategyId,
      withProfile: profile
    )
    try context.save()
    return session
  }
}

/// Several profiles running at once: each has a session of its own, and
/// acting on one leaves the others alone.
@MainActor
final class ConcurrentSessionTests: XCTestCase {
  override func setUp() {
    super.setUp()
    SharedData.flushAllActiveSessions()
  }

  override func tearDown() {
    SharedData.flushAllActiveSessions()
    super.tearDown()
  }

  func testEachRunningProfileKeepsItsOwnSharedSession() throws {
    let context = try makeContext()
    let first = try makeActiveSession(named: "Socials", context: context)
    let second = try makeActiveSession(named: "Focus", context: context)

    let running = SharedData.getActiveSharedSessions()

    XCTAssertEqual(running.count, 2)
    XCTAssertEqual(
      SharedData.activeSharedSession(for: first.blockedProfile.id)?.id,
      first.id
    )
    XCTAssertEqual(
      SharedData.activeSharedSession(for: second.blockedProfile.id)?.id,
      second.id
    )
  }

  func testEndingOneSessionLeavesTheOtherRunning() throws {
    let context = try makeContext()
    let first = try makeActiveSession(named: "Socials", context: context)
    let second = try makeActiveSession(named: "Focus", context: context)

    second.endSession()
    try context.save()

    XCTAssertNotNil(SharedData.activeSharedSession(for: first.blockedProfile.id))
    XCTAssertNil(SharedData.activeSharedSession(for: second.blockedProfile.id))
    XCTAssertEqual(
      BlockedProfileSession.activeSessions(in: context).map(\.id),
      [first.id]
    )
  }

  func testBreakOnOneProfileDoesNotTouchAnother() throws {
    let context = try makeContext()
    let first = try makeActiveSession(named: "Socials", context: context)
    let second = try makeActiveSession(named: "Focus", context: context)

    second.startBreak()

    XCTAssertNil(SharedData.activeSharedSession(for: first.blockedProfile.id)?.breakStartTime)
    XCTAssertNotNil(
      SharedData.activeSharedSession(for: second.blockedProfile.id)?.breakStartTime)
  }

  func testPauseSkipsRunningProfilesThatCannotBePaused() throws {
    let context = try makeContext()
    let pausable = try makeActiveSession(named: "Focus", context: context)
    // Started later, but has no releases, so it cannot be the one paused.
    _ = try makeActiveSession(named: "Socials", interruption: .none, context: context)
    var scheduledProfileId: UUID?

    let profileName = try StrategyManager().pauseActiveSessionFromBackground(
      context: context,
      schedulePause: { scheduledProfileId = $0.id }
    )

    XCTAssertEqual(profileName, "Focus")
    XCTAssertEqual(scheduledProfileId, pausable.blockedProfile.id)
  }

  func testTapToOpenAllowancesAreKeptPerProfile() {
    let firstProfileId = UUID()
    let secondProfileId = UUID()
    let firstSessionId = UUID().uuidString
    let start = Date()
    defer { SoftUnblockGrantStore.clearAll() }

    SoftUnblockGrantStore.clearAll()
    SoftUnblockGrantStore.beginSession(
      sessionId: firstSessionId,
      profileId: firstProfileId,
      maximumUnblockCount: 2,
      allowanceResetIntervalInHours: 24,
      startedAt: start
    )
    SoftUnblockGrantStore.beginSession(
      sessionId: UUID().uuidString,
      profileId: secondProfileId,
      maximumUnblockCount: 3,
      allowanceResetIntervalInHours: 24,
      startedAt: start
    )

    // Starting the second profile must not wipe the first one's state.
    XCTAssertEqual(SoftUnblockGrantStore.activeSessions.count, 2)
    XCTAssertEqual(
      SoftUnblockGrantStore.session(for: firstProfileId)?.remainingUnblockCount, 2)
    XCTAssertEqual(
      SoftUnblockGrantStore.session(for: secondProfileId)?.remainingUnblockCount, 3)

    SoftUnblockGrantStore.endSession(profileId: firstProfileId)

    XCTAssertNil(SoftUnblockGrantStore.session(for: firstProfileId))
    XCTAssertEqual(
      SoftUnblockGrantStore.session(for: secondProfileId)?.remainingUnblockCount, 3)
  }

  private func makeContext() throws -> ModelContext {
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try ModelContainer(
      for: BlockedProfileSession.self,
      BlockedProfiles.self,
      configurations: configuration
    )
    return ModelContext(container)
  }

  private func makeActiveSession(
    named name: String,
    interruption: InterruptionMode = .timedBreak(minutes: 15, allowMultiple: false),
    context: ModelContext
  ) throws -> BlockedProfileSession {
    let profile = BlockedProfiles(
      name: name,
      blockingMethod: BlockingMethod(interruption: interruption)
    )
    context.insert(profile)

    let session = BlockedProfileSession.createSession(
      in: context,
      withTag: "session-tag",
      withProfile: profile
    )
    try context.save()
    return session
  }
}
