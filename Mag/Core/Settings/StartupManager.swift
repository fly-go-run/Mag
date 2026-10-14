import Foundation
import ServiceManagement

enum StartupManagerError: Error {
    case registrationFailed(String)
}

final class StartupManager {
    /// Re-registers the login item when the saved setting says it should be on
    /// but the system has no record of it — e.g. after settings were migrated
    /// from the app's previous name, whose login item belonged to the old bundle.
    func reconcileLaunchAtLogin(enabled: Bool) {
        // A bare debug binary has no bundle to register.
        guard enabled, Bundle.main.bundleIdentifier != nil else {
            return
        }
        guard SMAppService.mainApp.status != .enabled else {
            return
        }
        do {
            try SMAppService.mainApp.register()
            Logger.info("Launch at login re-registered from saved settings")
        } catch {
            Logger.warning("Launch at login reconcile failed: \(error)")
        }
    }

    func setLaunchAtLogin(enabled: Bool) throws {
        if enabled {
            do {
                try SMAppService.mainApp.register()
                Logger.info("Launch at login registered")
            } catch {
                throw StartupManagerError.registrationFailed("register failed: \(error)")
            }
        } else {
            do {
                try SMAppService.mainApp.unregister()
                Logger.info("Launch at login unregistered")
            } catch {
                throw StartupManagerError.registrationFailed("unregister failed: \(error)")
            }
        }
    }
}
