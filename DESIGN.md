Build a basic native iPhone app (SwiftUI, iOS 17+, Xcode project, no third-party dependencies) that shows live data from my Solis S6 hybrid inverter, model SOL-S6-EH1P10K-L-PLUS-UK (single-phase, low-voltage 48 V battery), over Modbus TCP. The address of my inverter is 192.168.3.193

## Look and feel
Copy the layout and visual style of Richard Russell's inverter monitor. A screenshot is in this folder as `inverter_main.png. Open it and study it before writing any UI code. Match it as closely as is practical on an iPhone screen in portrait: the same arrangement of panels and power-flow elements, the same kind of colour coding, number formatting and labels. If something in the screenshot doesn't make sense for a Solis S6, keep the spot in the layout and fill it with the closest Solis value. Write a short note in README.md listing every place you substituted a value.

## Connection
- Plain Modbus TCP to a user-configurable host, port (default 502) and unit ID (default 1). This could be a Solis S2-WL-ST datalogger with Modbus TCP enabled, or an RS485-to-Ethernet gateway on the inverter's COM port.
- Write a small Modbus TCP client yourself with Network.framework (NWConnection): MBAP header, function code 0x04 (read input registers), transaction IDs, timeouts, and decoding of exception responses. Keep it in its own file with unit tests for frame encoding and decoding.
- Group reads into as few contiguous block requests as you can (e.g. 33029–33060, 33071–33095, 33126–33180) rather than one request per register. Some loggers handle only one request at a time, so send requests one after another, never in parallel.
- Poll every 5 seconds while the app is in the foreground, and stop in the background.
- Add NSLocalNetworkUsageDescription to Info.plist.
- **Read-only:** the app must never send a write function code (0x05, 0x06, 0x0F or 0x10). Enforce this in the client code.

## Registers (Solis hybrid/energy-storage map: input registers, FC 04, 0-based addresses as below)
These come from community integrations. Treat them as a starting point: check each one against the official "Solis Modbus Map for Hybrid Energy Storage Inverters" and put the scaling and sign conventions in one table in code (RegisterMap.swift) so I can fix them easily.
- PV total power: 33057–33058, U32, W
- PV1 / PV2 voltage and current: 33049–33052, U16, ×0.1 V / ×0.1 A
- Grid voltage: 33073, U16, ×0.1 V
- Inverter temperature: 33093, S16, ×0.1 °C
- Meter/grid power: 33130–33131, S32, W (believed positive = export, negative = import; verify)
- Battery voltage: 33133, ×0.1 V. Battery current: 33134, ×0.1 A. Battery direction: 33135 (0 = charge, 1 = discharge)
- Battery SOC: 33139, U16, %. Battery SOH: 33140, %
- House load power: 33147, U16, W. Backup load power: 33148, U16, W
- Battery power: 33149–33150, S32, W (check the sign convention against 33135)
- Today's energy (kWh, ×0.1; verify the addresses): PV generation, battery charge and discharge, grid import and export, and load consumption, in the 33035 and 33161–33180 area

Decode 32-bit values as high word first. Show "—" for any value that fails to read, instead of 0.

## App structure
- `ModbusTCPClient` (transport), `SolisInverter` (register map, decoding, polling, published state), SwiftUI views.
- A settings sheet for host, port, unit ID and poll interval, stored in UserDefaults.
- A small connection-status indicator (connected / retrying / error message), with automatic reconnect using backoff.
- A "Demo mode" toggle that generates plausible fake data, so the UI can be built and previewed without the inverter. SwiftUI previews should use it.

## Deliverables
1. An Xcode project that builds and runs in the simulator in demo mode.
2. Unit tests for Modbus framing and register decoding (signed and unsigned values, 32-bit word order, scaling).
3. README.md: how to enable Modbus TCP on the S2-WL-ST datalogger or wire an RS485 gateway, how to run the app on my own phone with a free Apple ID, the register table, and the list of layout substitutions.

Work in steps: (1) look at the screenshot and describe the layout back to me, (2) Modbus client and tests, (3) register map and demo data, (4) UI, (5) README. Stop after step 1 so I can confirm you've read the layout correctly.