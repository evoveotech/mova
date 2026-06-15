import Foundation
import WhoopProtocol

/// Curated WHOOP command set for *sending* to the strap.
///
/// Raw values are the on-wire command codes (from whoomp/scripts/packet.py `CommandNumber`).
/// The bulk of this enum is the SAFE subset. A small set of destructive commands the official
/// app exposes (reboot / power-cycle the device, erase its data via force-trim) lives in the
/// clearly-marked "⚠️ DANGEROUS" section below and is flagged by `isDangerous` — callers must
/// gate those behind an explicit confirmation. The most dangerous codes (firmware load,
/// ship-mode, fuel-gauge reset, BLE DFU) remain intentionally EXCLUDED so the in-app command
/// sender can never brick the device.
public enum WhoopCommand: UInt8, CaseIterable {
    case toggleRealtimeHR      = 3
    case reportVersionInfo     = 7
    case setClock              = 10
    case getClock              = 11
    case sendHistoricalData    = 22
    case historicalDataResult  = 23
    case getBatteryLevel       = 26
    case getDataRange          = 34
    case getHelloHarvard       = 35
    case getAdvertisingNameHarvard = 76
    /// SET_ADVERTISING_NAME_HARVARD (77) — rename the strap's BLE advertising name on a WHOOP 4.0
    /// (Harvard). Payload = `advertisingNamePayload(_:)` (a 2-byte header + UTF-8 name + trailing NUL,
    /// the form WHOOP 4.0 firmware accepts). The strap reboots to apply, so the new name shows on the
    /// next connect (the connect handshake re-reads it via cmd 76). WHOOP 4.0 only — a 5/MG uses puffin
    /// framing and a different device-config path. Reversible (rename again any time). Driven only by
    /// `BLEManager.renameStrap(_:)`.
    case setAdvertisingNameHarvard = 77
    case startRawData          = 81
    case stopRawData           = 82
    case enterHighFreqSync     = 96
    /// Leave high-frequency-sync mode. Sent defensively on connect to release a strap left parked in
    /// high-freq by an older app build (we no longer ENTER it — see the sync-hardening design). Payload
    /// [0x00]. Safe/reversible.
    case exitHighFreqSync      = 97
    case getExtendedBatteryInfo = 98
    case toggleIMUMode         = 106
    case enableOpticalData     = 107
    /// SET_CONFIG / SET_FF_VALUE (0x78) — write one persistent device feature-flag. Used by the
    /// WHOOP 5.0/MG "enable R22 packets" sequence that switches on the deep biometric streams the
    /// strap otherwise withholds from third-party apps (documented independently by judes.club and
    /// Asherlc/dofek; see Whoop5Config). Payload = `[0x01] + Whoop5Config.payload(name:value:)`
    /// (a 40-byte NUL-padded ASCII flag name + an ASCII '1'/'2' value byte). Reversible — it only
    /// toggles which data the strap emits, and is gated behind an opt-in. iOS/Android only on real
    /// hardware (macOS cannot complete the authenticated bond required to write commands).
    case setConfig             = 120
    /// SET_DEVICE_CONFIG (0x77) — writes ONE persistent device-config value (distinct from the
    /// feature-flag SET_CONFIG/0x78). Used for the "Broadcast HR" flag (`whoop_live_hr_in_adv_ind_pkt`),
    /// which makes the strap advertise its HR as a standard 0x180D BLE sensor. Reversible; gated behind
    /// the broadcast-HR opt-in. iOS/Android only (macOS can't bond a 5/MG). (#181)
    case setDeviceConfig       = 119
    /// Fire a preset haptic pattern. Payload = `[patternId, numLoops, 0, 0, 0]` (5 bytes, from
    /// the device's preset table). patternId indexes the device's preset patterns (GET_ALL_HAPTICS_PATTERN
    /// reports 7 on harvard); the official app fires id=2. Safe/reversible — just buzzes the motor.
    case runHapticsPattern     = 79
    /// Stop an in-progress haptic pattern. Payload `[0x00]`. Safe/reversible.
    case stopHaptics           = 122
    /// The REAL control for the type-43 "R10/R11" realtime-raw stream (payload [0x01]=on / [0x00]=off).
    /// STOP_RAW_DATA(82) does NOT affect it; this one does. Sending [0x00] on connect stops the ~2/s
    /// raw flood that otherwise eats BLE airtime and dominates the strap's flash (blocking dense
    /// biometric retention + disconnected operation). Safe/reversible (just a data stream). Verified
    /// on-device: 2.1/s → 0/s, and it persists across reconnect.
    case sendR10R11Realtime    = 63

    // MARK: Alarm commands (confirmed for interoperability)
    /// Arm the strap's FIRMWARE alarm for a specific UTC time. The strap will buzz at that time
    /// even if the app is backgrounded or killed (event STRAP_DRIVEN_ALARM_EXECUTED=57).
    /// Payload: `setAlarmPayload(epochSec:)` → [0x01] + u32 LE + [0x00, 0x00] (7 bytes).
    /// IMPORTANT: always send SET_CLOCK (cmd 10) immediately before this to ensure the strap RTC
    /// is UTC-correct, otherwise the alarm fires at the wrong wall-clock time.
    case setAlarmTime          = 66
    /// Read the currently armed firmware alarm time. Payload [0x01].
    /// The strap replies with the armed epoch on the cmd-notify characteristic.
    case getAlarmTime          = 67
    /// Trigger an app-driven immediate alarm buzz now (event APP_DRIVEN_ALARM_EXECUTED=58).
    /// Payload [0x01]. Use `runHapticsPattern` with patternId=2 for a haptic-only alternative.
    case runAlarm              = 68
    /// Cancel / disarm the currently-armed firmware alarm. Payload [0x01].
    case disableAlarm          = 69

    // MARK: - ⚠️ DANGEROUS commands (the official app's "Reboot" / "Erase data")
    //
    // These mirror the destructive controls the official WHOOP app exposes (reboot a device,
    // erase its data). They were deliberately excluded from the safe subset above; they are
    // included here ONLY behind this clearly-marked section so a caller can fire them
    // intentionally. The command sender UI must gate these behind an explicit confirmation
    // (see `WhoopCommand.isDangerous`). Do NOT add them to casual one-tap flows.

    /// Reboot the strap's firmware. The strap drops the BLE link and re-advertises after boot.
    /// Non-destructive to stored data, but interrupts any in-flight sync. Empty body (matches the
    /// official app's builder `rh0.C45476d0`, which passes a null payload).
    /// (CommandNumber.REBOOT_STRAP) — the app's "Reboot Device".
    case rebootStrap           = 29

    /// Hard power-cycle the strap (deeper than a firmware reboot). Empty body.
    /// (CommandNumber.POWER_CYCLE_STRAP).
    case powerCycleStrap       = 32

    /// ⚠️ IRREVERSIBLE: force-trim ALL stored biometric history on the strap. This is the
    /// destructive "erase data" — it deletes the strap's on-device history (the same trim the
    /// offload ACK does per-chunk, but forced across everything). Anything not already offloaded
    /// to the local DB is gone. (CommandNumber.FORCE_TRIM) — the app's "Erase Data".
    /// Payload = `forceTrimAllPayload` (two int32 = the app's 0xFEFEFEFE sentinel, NOT [0x00]).
    /// Same opcode on WHOOP 4 (harvard) and WHOOP 5/MG (puffin) — the official app's unified
    /// command enum (`EnumC58479e`) shares it across both families.
    case forceTrim             = 25

    /// True for the destructive commands in the dangerous section above. The command sender UI
    /// should require an explicit confirmation before sending any command where this is true.
    public var isDangerous: Bool {
        switch self {
        case .rebootStrap, .powerCycleStrap, .forceTrim: return true
        default: return false
        }
    }

    /// Human-readable label for the command sender UI.
    public var label: String {
        switch self {
        case .toggleRealtimeHR:      return "Toggle Realtime HR"
        case .reportVersionInfo:     return "Report Version Info"
        case .setClock:              return "Set Clock"
        case .getClock:              return "Get Clock"
        case .sendHistoricalData:    return "Send Historical Data"
        case .historicalDataResult:  return "Historical Data Result"
        case .getBatteryLevel:       return "Get Battery Level"
        case .getDataRange:          return "Get Data Range"
        case .getHelloHarvard:       return "Get Hello (Harvard)"
        case .getAdvertisingNameHarvard: return "Get Advertising Name (Harvard)"
        case .setAdvertisingNameHarvard: return "Set Advertising Name (Harvard)"
        case .startRawData:          return "Start Raw Data"
        case .stopRawData:           return "Stop Raw Data"
        case .enterHighFreqSync:     return "Enter High-Freq Sync"
        case .exitHighFreqSync:      return "Exit High-Freq Sync"
        case .getExtendedBatteryInfo:return "Get Extended Battery Info"
        case .toggleIMUMode:         return "Toggle IMU Mode"
        case .enableOpticalData:     return "Enable Optical Data"
        case .setConfig:             return "Set Config (R22 feature flag)"
        case .setDeviceConfig:       return "Set Device Config (broadcast HR)"
        case .runHapticsPattern:     return "Run Haptics Pattern"
        case .stopHaptics:           return "Stop Haptics"
        case .sendR10R11Realtime:    return "R10/R11 Realtime (raw stream)"
        case .setAlarmTime:          return "Set Alarm Time"
        case .getAlarmTime:          return "Get Alarm Time"
        case .runAlarm:              return "Run Alarm"
        case .disableAlarm:          return "Disable Alarm"
        case .rebootStrap:           return "⚠️ Reboot Device"
        case .powerCycleStrap:       return "⚠️ Power Cycle Device"
        case .forceTrim:             return "⚠️ Erase Data (force-trim)"
        }
    }

    // MARK: Payload builders

    /// SET_ALARM_TIME (66) payload: Rev1 form.
    /// Layout: `[0x01] + <epoch u32 LE> + [0x00, 0x00]` = 7 bytes total.
    /// The leading 0x01 is the sub-command / form byte; the 2-byte subseconds field is zero
    /// (the strap only uses the seconds portion). Always send SET_CLOCK (cmd 10) first so the
    /// strap RTC is UTC-correct, otherwise the alarm fires at the wrong wall-clock time.
    ///
    /// ⚠️ UNCONFIRMED — carries the wake TIME only, no haptic pattern or alarmId. On #428 the strap
    /// ACKed this and logged "armed", but never buzzed at the wake time (no STRAP_DRIVEN_ALARM_EXECUTED
    /// event). Contrast the WHOOP 5/MG REVISION_4 form (`AlarmPayload.setAlarmRev4`, 20 bytes) which
    /// EMBEDS the waveform pattern in the body — the 4.0 firmware most likely needs the same (an alarmId
    /// + waveform/loop/duration), and possibly a different leading form byte. There is no golden test
    /// pinning these bytes. Until a real wire capture from the official app confirms the layout, the
    /// WHOOP 4.0 smart alarm is presented as experimental (see AutomationsView) — do NOT add a guessed
    /// pattern here; reverse-engineer the real frame first.
    public static func setAlarmPayload(epochSec: UInt32) -> [UInt8] {
        [0x01,
         UInt8(epochSec & 0xFF),
         UInt8((epochSec >> 8) & 0xFF),
         UInt8((epochSec >> 16) & 0xFF),
         UInt8((epochSec >> 24) & 0xFF),
         0x00, 0x00]
    }

    /// Max UTF-8 byte length for a strap advertising name. BLE caps the whole advertising payload at
    /// 31 bytes; keeping the name ≤ 24 leaves room for the rest of the AD structure (flags + service
    /// UUID) the strap still has to broadcast.
    public static let maxAdvertisingNameBytes = 24

    /// SET_ADVERTISING_NAME_HARVARD (77) payload: `[0x00, 0x00] + <UTF-8 name> + [0x00]`.
    /// The 2-byte header + trailing NUL is the `h2z` layout verified against the whoop-rename prototype
    /// on WHOOP 4.0 firmware. The name is clamped to `maxAdvertisingNameBytes` on a Unicode-scalar
    /// boundary (never splitting a multibyte character) so it can't overflow the BLE advertising packet.
    public static func advertisingNamePayload(_ name: String) -> [UInt8] {
        var clamped = name
        while clamped.utf8.count > maxAdvertisingNameBytes { clamped.removeLast() }
        return [0x00, 0x00] + Array(clamped.utf8) + [0x00]
    }

    /// FORCE_TRIM (25) payload: the official app's "erase everything" form. The app builds it as
    /// two little-endian int32 range args both set to -16843010 (`0xFEFEFEFE`) — a sentinel that
    /// trims the entire stored range (decompiled `rh0.C45484g`: `new C45484g(-16843010, -16843010)`,
    /// 8-byte LE buffer). Byte order is moot here: 0xFEFEFEFE is a palindrome. Verified identical on
    /// WHOOP 4 (harvard) and WHOOP 5/MG (puffin) — same opcode, same payload via the unified builder.
    public static let forceTrimAllPayload: [UInt8] = [0xFE, 0xFE, 0xFE, 0xFE, 0xFE, 0xFE, 0xFE, 0xFE]

    /// COMMAND packet type byte (PacketType.COMMAND).
    static let commandType: UInt8 = 35

    /// Build a complete, framed COMMAND packet ready to write to char 61080002.
    ///
    /// Layout (verified against whoomp's WhoopPacket.framed_packet):
    /// `[0xAA][len u16 LE][crc8(len bytes)][type=35][seq][cmd][payload...][crc32 LE]`
    /// - `len` = (3 + payload.count) + 4  (inner type+seq+cmd+payload, plus the 4 envelope bytes)
    /// - `crc8` is over the 2 length bytes only
    /// - `crc32` (zlib) is over the inner `[type][seq][cmd][payload]`
    public func frame(seq: UInt8, payload: [UInt8] = [0x00]) -> [UInt8] {
        let inner: [UInt8] = [Self.commandType, seq, rawValue] + payload
        let length = UInt16(inner.count + 4)
        let lenBytes: [UInt8] = [UInt8(length & 0xFF), UInt8(length >> 8)]
        let headerCRC = crc8(lenBytes)
        let trailer = crc32(inner)
        let trailerBytes: [UInt8] = [
            UInt8(trailer & 0xFF),
            UInt8((trailer >> 8) & 0xFF),
            UInt8((trailer >> 16) & 0xFF),
            UInt8((trailer >> 24) & 0xFF),
        ]
        return [0xAA] + lenBytes + [headerCRC] + inner + trailerBytes
    }
}
