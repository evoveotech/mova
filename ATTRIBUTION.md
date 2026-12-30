# Attribution

MOVA is an independent, unofficial, local-first app for macOS, Android and iOS, built and
maintained by Evoveo Tech. It is not affiliated with, endorsed by, or connected to WHOOP,
Inc., Oura, Polar, Xiaomi, or any other device maker. Their marks are used nominatively
only to identify the hardware the app interoperates with.

MOVA is derived from [NOOP](https://github.com/ryanbr/noop). Its inherited code and
documentation are the work of [NOOP's contributors](https://github.com/ryanbr/noop/graphs/contributors).
The [changelog](CHANGELOG.md) records contributions by release. Later ports from
NOOP Forge are tracked in the [port roadmap](docs/FORGE_PORT_ROADMAP.md).
See [NOTICE](NOTICE) for required notices.

## WHOOP 4.0 protocol + Swift packages
- `johnmiddleton12/my-whoop` — the WHOOP 4.0 BLE framing/command/decode work that the
  `Packages/WhoopProtocol` and `Packages/WhoopStore` packages are derived from, and the
  iOS collection logic MOVA's `WhoopBLE`/`Collect` layers are adapted from.

## WHOOP 5.0 / MG protocol
- `b-nnett/goose` — the WHOOP 5.0 BLE reverse-engineering (service UUID family
  `fd4b0001-…`, CRC16-Modbus header, CLIENT_HELLO, and the "puffin" packet types)
  that MOVA's `DeviceFamily` Whoop-5 path and `whoop5_protocol.json` are ported from.

## Xiaomi Smart Band (Mi Band) import
- `artyomxx/xiaomi-band-ios-export` — documented the Mi Fitness iOS app's on-device
  SQLite layout. MOVA's `XiaomiBandImporter` is **re-derived** from those findings and
  verified against a real Mi Band 10 export; **no code is copied** (the reference tool is
  AGPL; MOVA is not).
- **Gadgetbridge** (`Freeyourgadget/Gadgetbridge`) — referenced only for *protocol facts*
  about the live Mi-protobuf BLE stack in the roadmap's research notes. GPLv3; MOVA copies
  **none** of its code and has not built the live lane.

## Facts learned from a decompiled app

Where a protocol fact originates in a **decompile of the vendor's own app**, the line is
between the fact and the expression of it:

- **A protocol fact may be re-derived** — a byte offset, field width, enum value, scale
  factor. It is attributed at the point of use, and it ships as an **unvalidated
  candidate**: decoded and logged, never backing a shipped metric, until independent
  captures from real hardware clear it.
- **The implementation may not be copied** — not verbatim, not transcribed. Nor may string
  literals, assets, or anything else that is authored expression rather than an
  observation about the wire.

Worked examples already in the tree: `spo2_candidate_82` (`Interpreter.swift`), the R22
config opcodes (`Whoop5Config.swift` / `.kt`), the disputed battery opcode
(`Commands.swift`, `Enums.kt`), the MG ECG "Labrador" layouts (`Whoop5Ecg.swift` / `.kt`,
`docs/PROTOCOL.md` §9.1), `StrainTargetNotifier` (behaviour re-derived, copy written
fresh), and the rejected `LINK_VALID` handshake (`docs/BLE_REVERSE_ENGINEERING.md` — its
reply payload is authored expression, not a wire fact, so it stays out).

## Oura ring (gen 3/4/5) protocol
MOVA's Oura code is **original clean-room** work — `Strand/BLE/OuraLiveSource.swift` +
`android/.../ble/OuraLiveSource.kt` and the pure `OuraProtocol` package were written from
documented protocol facts only, cited in `docs/OURA_PROTOCOL.md`. Community RE resources
(`open_ring` — GPL-3.0; `open_oura`, `ringverse`, `relue` — unlicensed) were consulted as
facts-only references; **no source code is copied** from them. MOVA reads only the ring's
own decoded raw signals, computes its own Charge/Rest, and never reads or displays Oura's
encrypted readiness or sleep scores.

## Polar protocol
- `polarofficial/polar-ble-sdk` — official Polar BLE SDK, consulted for the PMD service
  protocol facts that `Packages/PolarProtocol` and `com.mova.polar` decode.

## Bundled dependencies
- **GRDB.swift** — MIT — SQLite persistence (via Swift Package Manager)
- **ZIPFoundation** — MIT — archive import/export (via Swift Package Manager)
- **swift-markdown-ui** — MIT — AI Coach Markdown rendering (via Swift Package Manager)

MOVA contains no WHOOP proprietary code, binaries, firmware, logos, or assets, and
performs no DRM circumvention. It operates only with the user's own device and data.
MOVA is **not a medical device**; all metrics (HR, HRV, recovery, strain, sleep,
SpO₂, temperature) are approximations and not clinically validated.
