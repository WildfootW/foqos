import Foundation

/// Tap-to-open bookkeeping shared between the app and the extensions: how many
/// opens each running profile has left, and which grants are live.
///
/// State is kept per profile, so several tap-to-open profiles can run at once
/// without spending each other's opens.
enum SoftUnblockGrantStore {
  struct DebugSnapshot: Equatable {
    let activeSessions: [SoftUnblockSessionState]
    let grants: [SoftUnblockGrant]
    let storedGrantEntryCount: Int
    let undecodableGrantKeys: [String]
  }

  private static let suite = UserDefaults(
    suiteName: "group.dev.ambitionsoftware.foqos"
  )!

  /// The single slot from before profiles could run side by side. Only read
  /// to migrate.
  private static let legacyActiveSessionKey = "softUnblock.activeSession"
  private static let sessionKeyPrefix = "softUnblock.session."
  private static let grantKeyPrefix = "softUnblock.grant."

  // MARK: - Sessions

  /// The profile's tap-to-open state, with the allowance window rolled
  /// forward if it has lapsed.
  static func session(
    for profileId: UUID,
    at date: Date = Date()
  ) -> SoftUnblockSessionState? {
    migrateLegacySession()

    guard let data = suite.data(forKey: sessionKey(for: profileId)),
      var session = try? JSONDecoder().decode(SoftUnblockSessionState.self, from: data)
    else {
      return nil
    }

    if session.resetAllowanceIfNeeded(at: date) {
      save(session)
    }

    return session
  }

  /// Every running tap-to-open session, oldest first.
  static var activeSessions: [SoftUnblockSessionState] {
    migrateLegacySession()

    let now = Date()
    let profileIds: [UUID] = suite.dictionaryRepresentation().keys.compactMap { key in
      guard key.hasPrefix(sessionKeyPrefix) else { return nil }
      return UUID(uuidString: String(key.dropFirst(sessionKeyPrefix.count)))
    }
    let sessions: [SoftUnblockSessionState] = profileIds.compactMap { session(for: $0, at: now) }
    return sessions.sorted { $0.allowanceWindowStartedAt < $1.allowanceWindowStartedAt }
  }

  static func beginSession(
    sessionId: String,
    profileId: UUID,
    maximumUnblockCount: Int,
    allowanceResetIntervalInHours: Int?,
    startedAt: Date
  ) {
    // Only this profile starts over; other profiles keep their opens.
    endSession(profileId: profileId)

    let resetInterval = normalizedResetInterval(allowanceResetIntervalInHours)
    let state = SoftUnblockSessionState(
      sessionId: sessionId,
      profileId: profileId,
      maximumUnblockCount: min(
        max(maximumUnblockCount, SoftUnblockSessionState.maximumUnblockCountRange.lowerBound),
        SoftUnblockSessionState.maximumUnblockCountRange.upperBound
      ),
      allowanceResetIntervalInHours: resetInterval,
      allowanceWindowStartedAt: startedAt,
      nextAllowanceResetAt: resetInterval.map {
        startedAt.addingTimeInterval(TimeInterval($0 * 60 * 60))
      },
      usedUnblockCount: 0
    )
    save(state)
  }

  static func endSession(profileId: UUID) {
    if let session = session(for: profileId) {
      removeGrants(for: session.sessionId)
    }
    suite.removeObject(forKey: sessionKey(for: profileId))
  }

  static func isActive(sessionId: String, profileId: UUID) -> Bool {
    session(for: profileId)?.sessionId == sessionId
  }

  static func clearAll() {
    for key in suite.dictionaryRepresentation().keys
    where key.hasPrefix(grantKeyPrefix) || key.hasPrefix(sessionKeyPrefix) {
      suite.removeObject(forKey: key)
    }
    suite.removeObject(forKey: legacyActiveSessionKey)
  }

  // MARK: - Grants

  static func issue(_ grant: SoftUnblockGrant) -> Bool {
    guard var session = session(for: grant.profileId, at: grant.createdAt),
      session.sessionId == grant.sessionId,
      session.remainingUnblockCount > 0,
      let grantData = try? JSONEncoder().encode(grant)
    else {
      return false
    }

    session.usedUnblockCount += 1
    guard let sessionData = try? JSONEncoder().encode(session) else { return false }

    suite.set(grantData, forKey: grantKey(sessionId: grant.sessionId, grantId: grant.id))
    suite.set(sessionData, forKey: sessionKey(for: grant.profileId))
    return true
  }

  static func rollbackIssuedGrant(id: UUID, sessionId: String) {
    guard let issuedGrant = grant(id: id, sessionId: sessionId) else { return }
    removeGrant(id: id, sessionId: sessionId)

    guard var session = session(for: issuedGrant.profileId),
      session.sessionId == sessionId,
      session.containsAllowanceUse(createdAt: issuedGrant.createdAt),
      session.usedUnblockCount > 0
    else {
      return
    }

    session.usedUnblockCount -= 1
    save(session)
  }

  static func grant(id: UUID, sessionId: String) -> SoftUnblockGrant? {
    let key = grantKey(sessionId: sessionId, grantId: id)
    guard let data = suite.data(forKey: key) else { return nil }
    return try? JSONDecoder().decode(SoftUnblockGrant.self, from: data)
  }

  static func activeGrants(
    for profileId: UUID,
    at date: Date = Date()
  ) -> [SoftUnblockGrant] {
    guard let session = session(for: profileId, at: date) else {
      return []
    }

    return grants(for: session.sessionId).filter { !$0.isExpired(at: date) }
  }

  static func hasActiveGrant(
    for resource: SoftUnblockResource,
    profileId: UUID,
    at date: Date = Date()
  ) -> Bool {
    activeGrants(for: profileId, at: date).contains { $0.resource == resource }
  }

  static func removeGrant(id: UUID, sessionId: String) {
    suite.removeObject(forKey: grantKey(sessionId: sessionId, grantId: id))
  }

  // MARK: - Debug

  static func debugSnapshot() -> DebugSnapshot {
    let storedValues = suite.dictionaryRepresentation()
    let grantEntries = storedValues.filter { key, _ in
      key.hasPrefix(grantKeyPrefix)
    }
    var grants: [SoftUnblockGrant] = []
    var undecodableGrantKeys: [String] = []

    for (key, value) in grantEntries {
      guard let data = value as? Data,
        let grant = try? JSONDecoder().decode(SoftUnblockGrant.self, from: data)
      else {
        undecodableGrantKeys.append(key)
        continue
      }

      grants.append(grant)
    }

    return DebugSnapshot(
      activeSessions: activeSessions,
      grants: grants.sorted { $0.createdAt < $1.createdAt },
      storedGrantEntryCount: grantEntries.count,
      undecodableGrantKeys: undecodableGrantKeys.sorted()
    )
  }

  // MARK: - Storage

  /// Moves the single pre-concurrency session under its profile's key the
  /// first time it is seen.
  private static func migrateLegacySession() {
    guard let data = suite.data(forKey: legacyActiveSessionKey) else { return }
    suite.removeObject(forKey: legacyActiveSessionKey)

    guard let session = try? JSONDecoder().decode(SoftUnblockSessionState.self, from: data)
    else {
      return
    }

    let key = sessionKey(for: session.profileId)
    if suite.data(forKey: key) == nil {
      suite.set(data, forKey: key)
    }
  }

  private static func grants(for sessionId: String) -> [SoftUnblockGrant] {
    let prefix = grantSessionKeyPrefix(sessionId: sessionId)

    return suite.dictionaryRepresentation().compactMap { key, value in
      guard key.hasPrefix(prefix), let data = value as? Data else { return nil }
      return try? JSONDecoder().decode(SoftUnblockGrant.self, from: data)
    }
  }

  private static func removeGrants(for sessionId: String) {
    let prefix = grantSessionKeyPrefix(sessionId: sessionId)
    for key in suite.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
      suite.removeObject(forKey: key)
    }
  }

  private static func sessionKey(for profileId: UUID) -> String {
    "\(sessionKeyPrefix)\(profileId.uuidString)"
  }

  private static func grantSessionKeyPrefix(sessionId: String) -> String {
    "\(grantKeyPrefix)\(sessionId)."
  }

  private static func grantKey(sessionId: String, grantId: UUID) -> String {
    "\(grantSessionKeyPrefix(sessionId: sessionId))\(grantId.uuidString)"
  }

  private static func save(_ session: SoftUnblockSessionState) {
    guard let data = try? JSONEncoder().encode(session) else { return }
    suite.set(data, forKey: sessionKey(for: session.profileId))
  }

  private static func normalizedResetInterval(_ interval: Int?) -> Int? {
    guard let interval,
      SoftUnblockSessionState.allowanceResetIntervalsInHours.contains(interval)
    else {
      return nil
    }
    return interval
  }
}
