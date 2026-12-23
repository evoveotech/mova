import Foundation
import WhoopProtocol

/// Curated, SAFE WHOOP command set for *sending* to the strap.
///
/// Raw values are the on-wire command codes (from community research/scripts/packet.py `CommandNumber`).
/// This is intentionally a *subset*: DESTRUCTIVE commands that wipe data or brick the strap
/// (firmware load/DFU, force-trim, ship-mode, fuel-gauge reset) stay deliberately EXCLUDED so the
/// in-app command sender can never form those bytes.
///
/// `rebootStrap` (29) is non-destructive (a restart keeps the strap's stored data) and
/// user-initiated + confirmation-gated, never sent automatically. See `BLEManager.rebootStrap()`.
/// See the "Destructive commands" note in docs/PROTOCOL.md.
public enum WhoopCommand: UInt8, CaseIterable {
    case toggleRealtimeHR      = 3
    case reportVersionInfo     = 7
    case setClock              = 10
    case getClock              = 11
    /// ABORT_HISTORICAL_TRANSMITS (20) — ask the strap to stop streaming the offload it is part-way
    /// through. NON-DESTRUCTIVE, and specifically not a trim: the strap only frees banked records when
    /// MOVA acks a HISTORY_END, so anything unacked when the abort lands stays in flash and re-offloads
    /// on the next sync. Nothing is deleted and no cursor moves.
    ///
    /// The counterpart to `sendHistoricalData` (22), which MOVA has always had with no way to stop it:
    /// until now a drain ran to completion, the 15-minute timeout, or a dropped link.
    ///
    /// `BLEManager.abortBackfill()` tears the session down LOCALLY whether or not the strap honours the
    /// opcode, so a firmware that ignores 20 degrades to exactly today's behaviour rather than leaving
    /// the UI stuck. Confirmed in use on WHOOP 4.0 by OpenStrap Edge (`Cmd.abortHistoricalTransmits`);
    /// the 5/MG form is the same opcode over puffin framing and is NOT hardware-confirmed here.
    case abortHistoricalTransmits = 20
    case sendHistoricalData    = 22
    case historicalDataResult  = 23
    case getBatteryLevel       = 26
    /// REBOOT_STRAP (29) — restart the strap. Payload is an **empty body** (the official app's builder
    /// `rh0.C45476d0` passes a null payload). The strap drops the BLE link and re-advertises after boot;
    /// **stored data is kept** (non-destructive), but any in-flight offload is interrupted (chunk-acked,
    /// so nothing is lost — it re-offloads on reconnect). Opcode 29 is shared across WHOOP 4.0 (harvard,
    /// crc8) and 5/MG (puffin, crc16). The **5.0 form is hardware-confirmed** (fw 50.40.1.0, #227). The
    /// **4.0 form is NOT confirmed** — it was decoded from the app builder but a real 4.0 silently ignores
    /// this empty-body frame (#235): no reboot, no disconnect, no COMMAND_RESPONSE. The correct 4.0 frame
    /// (a payload byte? a different opcode?) needs an HCI capture. `BLEManager.rebootStrap()` logs the
    /// strap's COMMAND_RESPONSE + a no-disconnect watchdog so a strap log shows which case it hit.
    /// User-initiated + confirmation-gated only; never sent automatically. Driven only by `BLEManager.rebootStrap()`.
    case rebootStrap           = 29
    case getDataRange          = 34
    case getHelloHarvard       = 35
    /// WHOOP 5.0/MG hello (the puffin generation's GET_HELLO). The response carries the device name
    /// and the firmware version (`fw_version` a.b.c.d), which we surface on the Devices card. A WHOOP
    /// 4.0 answers "unsupported" and ignores it, so this is only sent to a 5/MG strap. Read-only.
    case getHello              = 145
    case getAdvertisingNameHarvard = 76
    /// SET_ADVERTISING_NAME_HARVARD (77) — rename the strap's BLE advertising name on a WHOOP 4.0
    /// (Harvard). Payload = `advertisingNamePayload(_:)` (a 2-byte header + UTF-8 name + trailing NUL,
    /// the form WHOOP 4.0 firmware accepts). The strap reboots to apply, so the new name shows on the
    /// next connect (the connect handshake re-reads it via cmd 76). WHOOP 4.0 only — a 5/MG uses puffin
    /// framing and a different device-config path. Reversible (rename again any time). Driven only by
    /// `BLEManager.renameStrap(_:)`.
    case setAdvertisingNameHarvard = 77
    /// Leave high-frequency-sync mode. Sent defensively on connect to release a strap left parked in
    /// high-freq by a PREVIOUS app (not this codebase — see 96's note; straps found parked in the field
    /// were a real failure mode per the sync-hardening notes). Payload [0x00]. Safe/reversible. Sent on
    /// every connect; note the release EFFECT on a genuinely-parked strap is not separately documented, so
    /// this exercises the opcode without fully confirming its semantics (#592).
    case exitHighFreqSync      = 97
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
    /// Payload: `setAlarmPayload(epochSec:)` → [0x01] + u32 LE + [0x00, 0x00] + [0x00, 0x00] (9 bytes).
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

    /// Human-readable label for the command sender UI.
    public var label: String {
        switch self {
        case .toggleRealtimeHR:      return "Toggle Realtime HR"
        case .reportVersionInfo:     return "Report Version Info"
        case .setClock:              return "Set Clock"
        case .getClock:              return "Get Clock"
        case .abortHistoricalTransmits: return "Abort Historical Transmits"
        case .sendHistoricalData:    return "Send Historical Data"
        case .historicalDataResult:  return "Historical Data Result"
        case .getBatteryLevel:       return "Get Battery Level"
        case .rebootStrap:           return "Reboot Strap"
        case .getDataRange:          return "Get Data Range"
        case .getHelloHarvard:       return "Get Hello (Harvard)"
        case .getHello:              return "Get Hello (5/MG)"
        case .getAdvertisingNameHarvard: return "Get Advertising Name (Harvard)"
        case .setAdvertisingNameHarvard: return "Set Advertising Name (Harvard)"
        case .exitHighFreqSync:      return "Exit High-Freq Sync"
        case .runHapticsPattern:     return "Run Haptics Pattern"
        case .stopHaptics:           return "Stop Haptics"
        case .sendR10R11Realtime:    return "R10/R11 Realtime (raw stream)"
        case .setAlarmTime:          return "Set Alarm Time"
        case .getAlarmTime:          return "Get Alarm Time"
        case .runAlarm:              return "Run Alarm"
        case .disableAlarm:          return "Disable Alarm"
        }
    }

    // MARK: Payload builders

    /// SET_ALARM_TIME (66) payload: Rev1 form.
    /// Layout: `[0x01] + <epoch u32 LE> + [0x00, 0x00] + [0x00, 0x00]` = 9 bytes total.
    /// The leading 0x01 is the sub-command / form byte; bytes 5-6 are subseconds (always 0 — this is a
    /// minute-precision alarm); bytes 7-8 are a haptic-mode field. Always send SET_CLOCK (cmd 10) first
    /// so the strap RTC is UTC-correct, otherwise the alarm fires at the wrong wall-clock time.
    ///
    /// The earlier 7-byte form dropped the trailing 2-byte haptic-mode field. On #428 the strap ACKed
    /// that shorter frame and logged "armed" but never buzzed (no STRAP_DRIVEN_ALARM_EXECUTED event).
    /// the btsnoop capture of the official WHOOP app on a real 4.0 (PR #535) shows the official app
    /// always sends 9 bytes — the two trailing zero bytes are the missing haptic-mode field. The byte
    /// layout is now pinned by SetAlarmPayloadTests against that capture.
    ///
    /// CONFIRMED WORKING on WHOOP 4.0: the capture author tested this 9-byte frame on a real strap and
    /// the alarm buzzes at the specified time (PR #535, 2026-06-20) - wire capture plus on-device
    /// verification. That's one device/firmware, so the UI keeps a "keep a backup alarm" caveat for
    /// anything critical. Do NOT guess additional fields beyond the captured frame.
    public static func setAlarmPayload(epochSec: UInt32) -> [UInt8] {
        [0x01,
         UInt8(epochSec & 0xFF),
         UInt8((epochSec >> 8) & 0xFF),
         UInt8((epochSec >> 16) & 0xFF),
         UInt8((epochSec >> 24) & 0xFF),
         0x00, 0x00, // subseconds (always 0 — minute precision)
         0x00, 0x00] // haptic-mode field (from the official-app wire capture, #535)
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

    /// COMMAND packet type byte (PacketType.COMMAND).
    static let commandType: UInt8 = 35

    /// Build a complete, framed COMMAND packet ready to write to char 61080002.
    ///
    /// Layout (verified against community research's WhoopPacket.framed_packet):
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
