import Foundation
import CoreBluetooth
import WhoopProtocol
import WhoopStore

/// iOS-specific BLE manager extension that enables state restoration for background BLE.
extension BLEManager {
    /// Initialize the central manager with state restoration for iOS background BLE.
    /// This should be called from the iOS app target instead of the default init.
    public static func createWithStateRestoration(state: LiveState, router: FrameRouter) -> BLEManager {
        let manager = BLEManager(state: state, router: router)
        // Re-create the central with restoration identifier for iOS
        manager.central = CBCentralManager(
            delegate: manager,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: BLEManager.restoreID]
        )
        return manager
    }
}
