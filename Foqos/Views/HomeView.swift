import SwiftData
import SwiftUI

struct HomeView: View {
  @Environment(\.modelContext) private var context
  @Environment(\.openURL) var openURL

  @Environment(\.scenePhase) private var scenePhase

  @EnvironmentObject var requestAuthorizer: RequestAuthorizer
  @EnvironmentObject var strategyManager: StrategyManager
  @EnvironmentObject var alertsManager: AlertsManager
  @EnvironmentObject var navigationManager: NavigationManager
  @EnvironmentObject var ratingManager: RatingManager

  // Profile management
  @Query(sort: [
    SortDescriptor(\BlockedProfiles.order, order: .forward),
    SortDescriptor(\BlockedProfiles.createdAt, order: .reverse),
  ]) private
    var profiles: [BlockedProfiles]
  @State private var isProfileListPresent = false

  // New profile view
  @State private var showNewProfileView = false
  @State private var showGuidedProfileCreationView = false
  @State private var showStartProfilePicker = false

  // Edit profile
  @State private var profileToEdit: BlockedProfiles? = nil

  // Stats sheet
  @State private var profileToShowStats: BlockedProfiles? = nil

  // Dashboard insights sheet
  @State private var dashboardInsightsContext: DashboardInsightsContext? = nil

  // Donation View
  @State private var showDonationView = false

  // Settings View
  @State private var showSettingsView = false

  // Active session view, for whichever running profile was tapped
  @State private var sessionProfileToShow: BlockedProfiles? = nil

  // Navigate to profile
  @State private var navigateToProfileId: UUID? = nil

  // Scan-for-a-break flow
  @State private var scanBreakScanner = NFCScannerUtil()
  @State private var showingScanBreakQR = false

  // Activity sessions
  @Query(
    filter: #Predicate<BlockedProfileSession> { $0.endTime != nil },
    sort: \BlockedProfileSession.endTime,
    order: .reverse
  ) private var recentCompletedSessions: [BlockedProfileSession]

  // Alerts
  @State private var showingAlert = false
  @State private var alertTitle = ""
  @State private var alertMessage = ""

  // Intro sheet
  @AppStorage("showIntroScreen") private var showIntroScreen = true

  // UI States
  @State private var opacityValue = 1.0

  /// Profiles that could still be started. The Start button has nothing to
  /// offer once every profile is already running.
  private var hasIdleProfiles: Bool {
    let activeProfileIds = strategyManager.activeProfileIds
    return profiles.contains { !activeProfileIds.contains($0.id) }
  }

  /// Profiles running an allowance right now; only those have anything to
  /// show or scan for.
  private var usageLimitProfiles: [BlockedProfiles] {
    return profiles.filter {
      $0.method.enforcement.allowanceMinutes != nil
        && $0.sessions.contains(where: { $0.isActive })
    }
  }

  var body: some View {
    ScrollView(showsIndicators: false) {
      VStack(alignment: .leading, spacing: 30) {
        HStack(alignment: .center) {
          AppTitle()
          Spacer()
          HStack(spacing: 8) {
            RoundedButton(
              "Support",
              action: {
                showDonationView = true
              },
              imageName: "SupportStickerLogo")
            RoundedButton(
              "",
              action: {
                showSettingsView = true
              }, iconName: "gear")
          }
        }
        .padding(.trailing, 16)
        .padding(.top, 16)

        HomeAlertsView(
          alerts: alertsManager.alerts,
          onAlertTapped: { alert in
            presentAlert(alert)
          }
        )
        .padding(.horizontal, 16)

        if profiles.isEmpty {
          Welcome(
            onGuidedTap: {
              showGuidedProfileCreationView = true
            },
            onAdvancedTap: {
              showNewProfileView = true
            }
          )
          .padding(.horizontal, 16)
        }

        if !strategyManager.activeSessions.isEmpty {
          HomeActiveSessionsView(
            sessions: strategyManager.activeSessions,
            displayTime: { session in
              strategyManager.displayTime(for: session)
            },
            onSessionTapped: { session in
              sessionProfileToShow = session.blockedProfile
            }
          )
          .padding(.horizontal, 16)
        }

        if !usageLimitProfiles.isEmpty {
          UsageLimitHomeSection(profiles: usageLimitProfiles)
            .padding(.horizontal, 16)
        }

        if !profiles.isEmpty {
          BlockedSessionsHabitTracker(
            sessions: recentCompletedSessions,
            profiles: profiles,
            onInsightsTapped: { context in
              dashboardInsightsContext = context
            }
          )
          .padding(.horizontal, 16)

          HomeProfilesListView(
            profiles: profiles,
            activeProfileIds: strategyManager.activeProfileIds,
            elapsedTime: { profile in
              strategyManager.elapsedTime(for: profile)
            },
            isPauseActive: { profile in
              strategyManager.session(for: profile)?.isPauseActive ?? false
            },
            onManageTapped: {
              isProfileListPresent = true
            },
            onStartTapped: { profile in
              startProfile(profile)
            },
            onStopTapped: { profile in
              strategyButtonPress(profile)
            },
            onEditTapped: { profile in
              profileToEdit = profile
            },
            onStatsTapped: { profile in
              profileToShowStats = profile
            }
          )
          .padding(.horizontal, 16)
        }
      }
    }
    .refreshable {
      loadApp()
    }
    .safeAreaInset(edge: .bottom) {
      if hasIdleProfiles {
        HomeProfileLauncher(
          onStartTapped: {
            showStartProfilePicker = true
          }
        )
      }
    }
    .padding(.top, 1)
    .sheet(
      isPresented: $isProfileListPresent,
    ) {
      BlockedProfileListView()
    }
    .frame(
      minWidth: 0,
      maxWidth: .infinity,
      minHeight: 0,
      maxHeight: .infinity,
      alignment: .topLeading
    )
    .onChange(of: navigationManager.profileId) { _, newValue in
      if let profileId = newValue, let url = navigationManager.link {
        toggleSessionFromDeeplink(profileId, link: url)
        navigationManager.clearNavigation()
      }
    }
    .onChange(of: navigationManager.navigateToProfileId) { _, newValue in
      if let profileId = newValue {
        navigateToProfileId = UUID(uuidString: profileId)
        showStartProfilePicker = true
        navigationManager.clearNavigation()
      }
    }
    .onChange(of: requestAuthorizer.isAuthorized) { _, newValue in
      if newValue {
        showIntroScreen = false
      }
      refreshAlerts()
    }
    .onChange(of: profiles) { oldValue, newValue in
      if !newValue.isEmpty {
        loadApp()
      }
      refreshAlerts()
    }
    .onChange(of: scenePhase) { oldPhase, newPhase in
      if newPhase == .active {
        requestAuthorizer.refreshAuthorizationStatus()
        loadApp()
        refreshAlerts()
      } else if newPhase == .background {
        unloadApp()
      }
    }
    .onChange(of: strategyManager.activeProfileIds) { _, activeProfileIds in
      // The session on screen ended, by hand or on its own.
      if let shownProfile = sessionProfileToShow, !activeProfileIds.contains(shownProfile.id) {
        sessionProfileToShow = nil
      }
    }
    .onReceive(strategyManager.$errorMessage) { errorMessage in
      guard let message = errorMessage, sessionProfileToShow == nil else { return }
      showErrorAlert(message: message)
    }
    .onAppear {
      onAppearApp()
    }
    .sheet(item: $alertsManager.selectedAlert) { alert in
      HomeAlertDetailView(
        alert: alert,
        disabledReason: disabledReason(for: alert),
        onPrimaryAction: {
          runAlertPrimaryAction(for: alert)
        }
      )
      .presentationDetents([.medium, .large])
    }
    .fullScreenCover(isPresented: $showIntroScreen) {
      IntroView {
        requestAuthorizer.requestAuthorization()
      }.interactiveDismissDisabled()
    }
    .fullScreenCover(item: $sessionProfileToShow) { activeProfile in
      let activeSession = strategyManager.session(for: activeProfile)

      Group {
        ActiveProfileSessionView(
          profile: activeProfile,
          elapsedTime: strategyManager.elapsedTime(for: activeProfile),
          displayTime: strategyManager.displayTime(for: activeProfile),
          isBreakAvailable: activeSession?.isBreakAvailable ?? false,
          isScanBreakAvailable: strategyManager.scanBreaksRemaining(for: activeProfile) != nil,
          isBreakActive: activeSession?.isBreakActive ?? false,
          isPauseActive: activeSession?.isPauseActive ?? false,
          onBreakTapped: {
            handleBreakTapped(for: activeProfile)
          },
          onStopTapped: {
            strategyButtonPress(activeProfile)
          }
        )
        .sheet(isPresented: $showingScanBreakQR) {
          VStack(spacing: 0) {
            LabeledCodeScannerView(
              heading: "Scan for a break",
              subtitle: "Point your camera at one of this profile's break codes."
            ) { result in
              showingScanBreakQR = false
              switch result {
              case .success(let scan):
                guard
                  activeProfile.accepts(code: scan.string, type: .qrCode, for: .breakTime)
                else {
                  showErrorAlert(message: "This code can't buy a break for this profile.")
                  return
                }
                strategyManager.startScanBreak(context: context, profile: activeProfile)
              case .failure(let error):
                showErrorAlert(message: error.localizedDescription)
              }
            }

            if activeProfile.hasCode(ofType: .nfc, for: .breakTime) {
              Button {
                showingScanBreakQR = false
                beginScanBreakNFC(for: activeProfile)
              } label: {
                Label("Scan an NFC tag instead", systemImage: "wave.3.right")
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 12)
              }
              .buttonStyle(.bordered)
              .padding(.horizontal, 20)
              .padding(.bottom, 16)
            }
          }
        }
      }
    }
    .sheet(item: $profileToShowStats) { profile in
      ProfileInsightsView(profile: profile)
    }
    .sheet(item: $profileToEdit) { profile in
      BlockedProfileView(profile: profile)
    }
    .sheet(item: $dashboardInsightsContext) { context in
      ProfileInsightsView(
        profile: context.profile,
        initialViewMode: context.viewMode,
        initialSelectedDate: context.selectedDate
      )
    }
    .sheet(
      isPresented: $showNewProfileView,
    ) {
      BlockedProfileView(profile: nil)
    }
    .sheet(
      isPresented: $showGuidedProfileCreationView,
    ) {
      GuidedBlockedProfileCreationView()
    }
    .sheet(isPresented: $showStartProfilePicker) {
      StartProfilePickerView(
        profiles: profiles,
        activeProfileIds: strategyManager.activeProfileIds,
        startingProfileId: navigateToProfileId,
        onGoTapped: { profile in
          startProfile(profile)
        }
      )
      .presentationDetents([.medium, .large])
    }
    .sheet(isPresented: strategyActionSheetBinding) {
      BlockingStrategyActionView(
        customView: strategyManager.customStrategyView,
        presentationDetents: strategyManager.customStrategyViewPresentationDetents
      )
    }
    .sheet(isPresented: $showDonationView) {
      SupportView()
    }
    .sheet(isPresented: $showSettingsView) {
      SettingsView()
    }
    .alert(alertTitle, isPresented: $showingAlert) {
      Button("OK", role: .cancel) { dismissAlert() }
    } message: {
      Text(alertMessage)
    }
  }

  private func toggleSessionFromDeeplink(_ profileId: String, link: URL) {
    strategyManager
      .toggleSessionFromDeeplink(profileId, url: link, context: context)
  }

  private func handleBreakTapped(for profile: BlockedProfiles) {
    let isBreakActive = strategyManager.session(for: profile)?.isBreakActive ?? false
    let scanBreaksRemaining = strategyManager.scanBreaksRemaining(for: profile)

    // An active break always stops the ordinary way.
    if isBreakActive || scanBreaksRemaining == nil {
      strategyManager.toggleBreak(context: context, profile: profile)
      return
    }

    if let remaining = scanBreaksRemaining, remaining <= 0 {
      showErrorAlert(message: "No scan breaks left this session.")
      return
    }

    let hasNFC = profile.hasCode(ofType: .nfc, for: .breakTime)
    let hasQR = profile.hasCode(ofType: .qrCode, for: .breakTime)

    // With nothing registered, either kind of scan is accepted; the camera is
    // the path that always exists.
    if hasNFC && !hasQR {
      beginScanBreakNFC(for: profile)
    } else if hasQR && !hasNFC {
      showingScanBreakQR = true
    } else if hasNFC && hasQR {
      showingScanBreakQR = true
    } else {
      showingScanBreakQR = true
    }
  }

  private func beginScanBreakNFC(for profile: BlockedProfiles) {
    scanBreakScanner.onTagScanned = { tag in
      let code = tag.url ?? tag.id
      DispatchQueue.main.async {
        guard profile.accepts(code: code, type: .nfc, for: .breakTime) else {
          showErrorAlert(message: "This NFC tag can't buy a break for this profile.")
          return
        }
        strategyManager.startScanBreak(context: context, profile: profile)
      }
    }
    scanBreakScanner.onError = { message in
      DispatchQueue.main.async { showErrorAlert(message: message) }
    }
    scanBreakScanner.scan(profileName: profile.name)
  }

  private func strategyButtonPress(_ profile: BlockedProfiles) {
    strategyManager
      .toggleBlocking(context: context, profile: profile)

    ratingManager.incrementLaunchCount()
  }

  private var strategyActionSheetBinding: Binding<Bool> {
    Binding(
      get: {
        strategyManager.showCustomStrategyView && sessionProfileToShow == nil
      },
      set: { isPresented in
        if !isPresented {
          strategyManager.showCustomStrategyView = false
        }
      }
    )
  }

  private func startProfile(_ profile: BlockedProfiles) {
    // Other profiles running is no obstacle; only this one already running is.
    guard !strategyManager.isActive(profile) else {
      showErrorAlert(message: "\(profile.name) is already running.")
      return
    }

    strategyButtonPress(profile)
  }

  private func loadApp() {
    strategyManager.loadActiveSessions(context: context)
  }

  private func onAppearApp() {
    requestAuthorizer.refreshAuthorizationStatus()
    strategyManager.loadActiveSessions(context: context)
    strategyManager.cleanUpGhostSchedules(context: context)
    refreshAlerts()
  }

  private func refreshAlerts() {
    alertsManager.refreshAlerts(
      profiles: profiles,
      authorizationStatus: requestAuthorizer.getAuthorizationStatus()
    )
  }

  private func presentAlert(_ alert: HomeAlert) {
    alertsManager.present(alert)
  }

  private func disabledReason(for alert: HomeAlert) -> String? {
    return alertsManager.disabledReason(
      for: alert,
      profiles: profiles
    )
  }

  private func runAlertPrimaryAction(for alert: HomeAlert) {
    alertsManager.runPrimaryAction(
      for: alert,
      profiles: profiles,
      requestAuthorizer: requestAuthorizer,
      onScheduleRepaired: {
        loadApp()
        refreshAlerts()
      }
    )
  }

  private func unloadApp() {
    strategyManager.stopTimer()
  }

  private func showErrorAlert(message: String) {
    alertTitle = "Whoops"
    alertMessage = message
    showingAlert = true
  }

  private func dismissAlert() {
    showingAlert = false
    strategyManager.errorMessage = nil
  }
}

#Preview {
  HomeView()
    .environmentObject(RequestAuthorizer())
    .environmentObject(TipManager())
    .environmentObject(AlertsManager())
    .environmentObject(NavigationManager())
    .environmentObject(StrategyManager())
    .defaultAppStorage(UserDefaults(suiteName: "preview")!)
    .onAppear {
      UserDefaults(suiteName: "preview")!.set(
        false,
        forKey: "showIntroScreen"
      )
    }
}
