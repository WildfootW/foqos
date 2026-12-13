import Foundation
import ManagedSettings

/// The only writer of regular blocking restrictions.
///
/// Every profile has a `ManagedSettingsStore` of its own. iOS applies the
/// union of all stores, so profiles running side by side each add what they
/// block, and lifting one profile's restrictions never opens anything another
/// profile is still holding shut.
class AppBlockerUtil {
  /// The single store every profile shared before profiles could run side by
  /// side. Nothing writes to it any more; it is only ever cleared.
  private static let legacyStoreName = "foqosAppRestrictions"
  private static let storeNamePrefix = "foqosProfile_"

  private func store(for profileId: UUID) -> ManagedSettingsStore {
    ManagedSettingsStore(
      named: ManagedSettingsStore.Name(Self.storeNamePrefix + profileId.uuidString)
    )
  }

  func activateRestrictions(for profile: SharedData.ProfileSnapshot) {
    let selection = profile.selectedActivity
    applyRestrictions(
      for: profile,
      applicationTokens: selection.applicationTokens,
      categoryTokens: selection.categoryTokens,
      categoryApplicationExceptions: []
    )
  }

  func activateSoftUnblockRestrictions(
    for profile: SharedData.ProfileSnapshot,
    unblockedApplicationTokens: Set<ApplicationToken>,
    unblockedCategoryTokens: Set<ActivityCategoryToken>
  ) {
    let selection = profile.selectedActivity
    let applicationTokens: Set<ApplicationToken>
    let categoryTokens: Set<ActivityCategoryToken>

    if profile.enableAllowMode {
      applicationTokens = selection.applicationTokens.union(unblockedApplicationTokens)
      categoryTokens = selection.categoryTokens
    } else {
      applicationTokens = selection.applicationTokens.subtracting(unblockedApplicationTokens)
      categoryTokens = selection.categoryTokens.subtracting(unblockedCategoryTokens)
    }

    applyRestrictions(
      for: profile,
      applicationTokens: applicationTokens,
      categoryTokens: categoryTokens,
      categoryApplicationExceptions: unblockedApplicationTokens
    )
  }

  private func applyRestrictions(
    for profile: SharedData.ProfileSnapshot,
    applicationTokens: Set<ApplicationToken>,
    categoryTokens: Set<ActivityCategoryToken>,
    categoryApplicationExceptions: Set<ApplicationToken>
  ) {
    print("Starting restrictions for \(profile.id.uuidString)...")

    let store = store(for: profile.id)
    let selection = profile.selectedActivity
    let allowOnlyApps = profile.enableAllowMode
    let allowOnlyDomains = profile.enableAllowModeDomains
    let strict = profile.enableStrictMode
    let enableSafariBlocking = profile.enableSafariBlocking
    let enableAdultContentBlocking = profile.enableAdultContentBlocking == true
    let domains = getWebDomains(from: profile)

    let webTokens = selection.webDomainTokens

    if allowOnlyApps {
      store.shield.applications = nil
      store.shield.applicationCategories = .all(except: applicationTokens)

      if enableSafariBlocking {
        store.shield.webDomains = nil
        store.shield.webDomainCategories = .all(except: webTokens)
      } else {
        store.shield.webDomains = nil
        store.shield.webDomainCategories = nil
      }

    } else {
      store.shield.applications = applicationTokens.isEmpty ? nil : applicationTokens
      store.shield.applicationCategories =
        categoryTokens.isEmpty
        ? nil
        : .specific(
          categoryTokens,
          except: categoryApplicationExceptions
        )

      if enableSafariBlocking {
        store.shield.webDomainCategories = .specific(selection.categoryTokens)
        store.shield.webDomains = webTokens
      } else {
        store.shield.webDomains = nil
        store.shield.webDomainCategories = nil
      }
    }

    if allowOnlyDomains {
      store.webContent.blockedByFilter = .all(except: domains)
    } else if enableAdultContentBlocking {
      store.webContent.blockedByFilter = .auto(domains)
    } else if !domains.isEmpty {
      store.webContent.blockedByFilter = .specific(domains)
    } else {
      store.webContent.blockedByFilter = nil
    }

    store.application.denyAppRemoval = strict
    store.application.denyAppInstallation = profile.enableBlockAppInstallation
  }

  /// Lifts everything this profile is holding. Other running profiles keep
  /// their own restrictions.
  func deactivateRestrictions(for profileId: UUID) {
    print("Stopping restrictions for \(profileId.uuidString)...")

    clear(store(for: profileId))
  }

  func deactivateRestrictionsForBreak(for profile: SharedData.ProfileSnapshot) {
    print("Stopping restrictions for break (strict mode: \(profile.enableStrictMode))...")

    let store = store(for: profile.id)

    store.shield.applications = nil
    store.shield.applicationCategories = nil
    store.shield.webDomains = nil
    store.shield.webDomainCategories = nil

    store.webContent.blockedByFilter = nil
    store.application.denyAppInstallation = false

    if !profile.enableStrictMode {
      store.application.denyAppRemoval = false
    }
  }

  /// The escape hatch behind "Reset Blocking State": clears every profile's
  /// store, and the old shared one, whether or not anything is running.
  func deactivateAllRestrictions() {
    clearLegacyStore()

    for profileIdString in SharedData.profileSnapshots.keys {
      guard let profileId = UUID(uuidString: profileIdString) else { continue }
      clear(store(for: profileId))
    }
  }

  /// Restrictions written by a build from before each profile had a store of
  /// its own would otherwise stay up with nothing left that knows to lift them.
  func clearLegacyStore() {
    clear(ManagedSettingsStore(named: ManagedSettingsStore.Name(Self.legacyStoreName)))
  }

  private func clear(_ store: ManagedSettingsStore) {
    store.shield.applications = nil
    store.shield.applicationCategories = nil
    store.shield.webDomains = nil
    store.shield.webDomainCategories = nil

    store.application.denyAppRemoval = false
    store.application.denyAppInstallation = false

    store.webContent.blockedByFilter = nil

    store.clearAllSettings()
  }

  func getWebDomains(from profile: SharedData.ProfileSnapshot) -> Set<WebDomain> {
    if let domains = profile.domains {
      return Set(domains.map { WebDomain(domain: $0) })
    }

    return []
  }
}
