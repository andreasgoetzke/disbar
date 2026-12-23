import AppKit
import ApplicationServices
import SwiftUI

/// Starts and stops Disbar's background work: hiding the fallback menu bar icon, and watching for
/// apps that start a Protection Override Live Activity.
@MainActor
final class MenuBarHidingManager {
    static let shared = MenuBarHidingManager()

    private static let enabledKey = "coverMenuBarIconEnabled"
    private static let setupCompleteKey = "onboardingCompletedV1"
    private static let untrustedKey = "menuBarIconForUntrustedApps"

    private init() {}

    /// Disbar hides the fallback menu bar icon. With `showsIconForUntrustedApps`, it's shown again
    /// while an app outside the Trusted Apps list uses Protection Override.
    var hidesMenuBarIcon: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            untrustedInControl = []
            untrustedKnown = false
            applyIconState()
            evaluateUntrusted()
        }
    }

    /// Menu Bar Icon for Untrusted Apps: Live Activities stay hidden for every app, and the menu bar
    /// icon comes back only while an untrusted app is in control.
    var showsIconForUntrustedApps: Bool {
        get { UserDefaults.standard.bool(forKey: Self.untrustedKey) }
        set {
            guard newValue != showsIconForUntrustedApps else { return }
            UserDefaults.standard.set(newValue, forKey: Self.untrustedKey)
            untrustedInControl = []
            untrustedKnown = false
            if hidesMenuBarIcon { applyIconState() }
            evaluateUntrusted()
        }
    }

    /// Untrusted apps using Protection Override right now (only tracked for the menu bar icon).
    private(set) var untrustedInControl: [String] = []
    /// False until a check has run since the last change or Protection Override activity. Until then
    /// Disbar neither hides nor restores the icon, so it doesn't hide an icon it's about to bring back.
    private var untrustedKnown = false
    /// The icon state last applied, so repeated checks with the same result change nothing.
    private var appliedHides: Bool?
    private var evaluating = false
    private var evaluateAgain = false

    /// Showing the icon for untrusted apps only: Live Activity hidden, icon hidden for trusted apps.
    private var tellsAppsApart: Bool { showsIconForUntrustedApps && hidesMenuBarIcon }

    /// Waiting for the first check: neither hide nor restore the icon.
    private var holdingIcon: Bool { tellsAppsApart && !untrustedKnown }

    /// Whether the icon should be hidden right now. Telling apps apart needs no Protection Override:
    /// clients come from DisplayInUseState and the event tap list, and without it the hider removes
    /// and restores the icon using MenuBarAgent's log.
    var effectiveHidesIcon: Bool {
        guard hidesMenuBarIcon else { return false }
        guard showsIconForUntrustedApps else { return true }
        return untrustedKnown && untrustedInControl.isEmpty
    }

    private func applyIconState() {
        let hider = ControlCenterMenuBarHider.shared
        if holdingIcon {
            hider.hidesIcon = false
            start()
            return
        }
        let hides = effectiveHidesIcon
        hider.hidesIcon = hides
        if hides {
            if appliedHides != true { hider.expectIcon() }
            appliedHides = true
            start()
        } else if appliedHides != false {
            appliedHides = false
            // Restoring stops the watchers; restart them if Live Activities still need hiding.
            hider.disableAndRestore { [weak self] in
                // A failed restore (no access yet) is tried again on the next change or check.
                if hider.statusError != nil { self?.appliedHides = nil }
                self?.startIfActive()
            }
        }
    }

    /// Try Again after hiding or restoring the icon failed.
    func retryIconChange() {
        if effectiveHidesIcon && !holdingIcon {
            ControlCenterMenuBarHider.shared.ensureHidden(forceRestart: true)
        } else {
            appliedHides = nil
            applyIconState()
        }
    }

    /// macOS reported Protection Override activity: hold the icon as it is and check who's in control.
    /// The 15 s verify timer passes `hold: false`: it only checks, so nothing new appears meanwhile.
    private func noteClientActivity(hold: Bool) {
        guard tellsAppsApart else { return }
        if hold && untrustedKnown {
            untrustedKnown = false
            ControlCenterMenuBarHider.shared.hidesIcon = false
        }
        evaluateUntrusted()
    }

    /// Checks which apps are in control and shows or hides the icon to match. Runs when macOS reports
    /// Protection Override activity (the hider's watchers) and on its 15 s verify timer. Checks that
    /// arrive while one is running are folded into one more pass.
    func evaluateUntrusted() {
        guard tellsAppsApart, isActive else {
            evaluateAgain = false
            return
        }
        guard !evaluating else {
            evaluateAgain = true
            return
        }
        evaluating = true
        let tapOwners = Set(ProtectionOverrideManager.activeModifyingTapBundleIDs())
        ProtectionOverrideManager.loadDetectedClients { [weak self] clients in
            guard let self else { return }
            self.evaluating = false
            // Something changed while this check ran: its result may be stale, so check again.
            if self.evaluateAgain {
                self.evaluateAgain = false
                self.evaluateUntrusted()
                return
            }
            guard self.tellsAppsApart, self.isActive else { return }
            TrustStore.noteSeen(clients,
                                autoTrust: UserDefaults.standard.bool(forKey: ProtectionOverrideManager.hideNewAppsKey))
            let trusted = TrustStore.trusted
            var ids = Set(TrustStore.untrustedInControl(clients, trusted: trusted, tapOwners: tapOwners).map(\.id))
            // A brand-new app can own an event tap before macOS lists it as a client.
            let listed = Set(clients.map(\.id))
            ids.formUnion(tapOwners.filter {
                !listed.contains($0) && !trusted.contains($0) && $0 != Bundle.main.bundleIdentifier
            })
            self.untrustedInControl = ids.sorted()
            self.untrustedKnown = true
            self.applyIconState()
        }
    }

    private static let migratedKey = "indicatorSettingsMigratedV1"

    /// Before the Protection Override Indicator picker, two combinations were possible that it can't
    /// show. Moves them to the closest choice, once:
    /// - Live Activity hidden for selected apps with the icon shown: trusted apps now stay quiet, so
    ///   the icon is hidden too (Live Activity for Untrusted Apps).
    /// - Live Activity shown with the icon hidden: the icon only appears when a Live Activity is
    ///   hidden, so this was already Disbar off (Live Activity for All Apps).
    func migrateIndicatorSettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.migratedKey) else { return }
        defaults.set(true, forKey: Self.migratedKey)
        guard hasCompletedOnboarding else { return }
        // Older installs may count as set up only because the icon is hidden; keep them set up.
        hasCompletedOnboarding = true
        switch ProtectionOverrideManager.mode {
        case .selectedApps where !hidesMenuBarIcon: hidesMenuBarIcon = true
        case .shown where hidesMenuBarIcon: hidesMenuBarIcon = false
        default: break
        }
    }

    /// Whether Disbar is configured to hide at least one supported indicator.
    var wantsAnyHiding: Bool {
        hidesMenuBarIcon || (ProtectionOverrideManager.mode.hides && ProtectionOverrideManager.isPrivateAPIAvailable)
    }

    /// Disbar has something to keep hidden, so it keeps running after its window closes.
    /// Nothing runs before setup is done, so a fresh install doesn't start hiding before the user
    /// has chosen what to hide.
    var isActive: Bool {
        hasCompletedOnboarding && wantsAnyHiding
    }

    var hasCompletedOnboarding: Bool {
        get {
            if UserDefaults.standard.bool(forKey: Self.setupCompleteKey) {
                return true
            }
            // Existing users who already enabled hiding and granted access skip setup automatically.
            return hidesMenuBarIcon && FileAccess.controlCenterReadable()
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.setupCompleteKey)
        }
    }

    var statusError: LocalizedStringResource? {
        ControlCenterMenuBarHider.shared.statusError
    }

    /// The user just hid a Live Activity, so macOS is about to show the menu bar icon in its place.
    func startExpectingIcon() {
        ControlCenterMenuBarHider.shared.expectIcon()
        startIfActive()
    }

    func startIfActive(forceReapply: Bool = false) {
        ControlCenterMenuBarHider.shared.hidesIcon = holdingIcon ? false : effectiveHidesIcon
        guard isActive else {
            ControlCenterMenuBarHider.shared.stopWatchers()
            // Nothing to keep hidden, but Live Activities Disbar hid earlier (or a change made
            // without access) must still come back, at launch and once access is granted.
            if hasCompletedOnboarding && ProtectionOverrideManager.mode == .shown {
                ProtectionOverrideManager.applyInBackground()
            }
            return
        }
        start(forceRestart: forceReapply)
        evaluateUntrusted()
    }

    /// Returns once every Live Activity and menu bar change made so far is saved.
    func pendingWrites() async {
        await withCheckedContinuation { continuation in
            ProtectionOverrideManager.afterPendingWrites {
                ControlCenterMenuBarHider.shared.afterPendingWrites { continuation.resume() }
            }
        }
    }

    func handleApplicationWillTerminate() {
        // Keep Control Center preference intact across quits/reboots; only stop watchers.
        ControlCenterMenuBarHider.shared.stopForTermination()
    }

    private func start(forceRestart: Bool = false) {
        ControlCenterMenuBarHider.shared.onClientActivity = { [weak self] hold in self?.noteClientActivity(hold: hold) }
        ProtectionOverrideManager.applyInBackground()
        ControlCenterMenuBarHider.shared.start(forceRestart: forceRestart)
        // Already running (for Live Activities): apply the icon change now.
        ControlCenterMenuBarHider.shared.ensureHidden()
    }
}
