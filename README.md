# Solis Monitor

> [!WARNING]
> This app is entirely AI generated and was conceived as a learning exercise. Use at your own risk!

A small native iPhone app (SwiftUI, iOS 17+, no third-party dependencies) that shows live data from a
Solis S6 hybrid inverter (SOL-S6-EH1P10K-L-PLUS-UK) over Modbus TCP. The layout follows Richard Russell's
inverter monitor: the same 640 × 512 screen at the same proportions, scaled to the phone's width and
placed near the top rather than stretched to fill the display. I had recently swapped from GivEnergy to Solis and really missed the simplicity of the app.

<p>
  <img src="docs/screenshot-flow.png" width="260" alt="Power-flow screen">
  &nbsp;
  <img src="docs/screenshot-today.png" width="260" alt="Today screen">
</p>

* **Read-only.** The app only sends function code 04 (read input registers). The Modbus client refuses
  anything outside a read-only allow-list, so 0x05, 0x06, 0x0F and 0x10 can never reach the inverter
  (see `ModbusReadOnlyPolicy`).
* Polls every 5 seconds (adjustable 2–60 s) while the app is on screen, and stops in the background.
* Each poll makes two requests, sent one after the other: registers 33035–33095 and 33130–33179.
  The serial number (33004–33019) is read once.
* Values that fail to read show "—", never 0.
* **Demo mode** generates plausible fake data, so you can run the app without the inverter. The simulator
  and the SwiftUI previews start in demo mode.

---

## Build and run in the simulator

1. Open `SolisMonitor.xcodeproj` in Xcode 16 or later (built and tested with Xcode 26.2).
2. Choose an iPhone simulator and press **Run** (⌘R). The app starts in demo mode.
3. **Product › Test** (⌘U) runs the unit tests.

From the command line:

```sh
xcodebuild test -project SolisMonitor.xcodeproj -scheme SolisMonitor \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

If `xcodebuild` says it "requires Xcode", your command-line tools point at CommandLineTools. Either run
`sudo xcode-select -s /Applications/Xcode.app`, or prefix the command with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

Launch arguments override the saved settings, which is handy in the scheme editor. For example,
`-demoMode NO -host 192.168.1.103` makes the simulator talk to the real inverter (through the Home Assistant
proxy) over your Mac's network.

## Run it on your own iPhone with a free Apple ID

1. **Xcode › Settings › Accounts** → **+** → **Apple ID**, and sign in.
2. Select the **SolisMonitor** project → **SolisMonitor** target → **Signing & Capabilities**:
   * **Team:** *Your Name (Personal Team)*
   * **Bundle Identifier:** change `com.example.SolisMonitor` to something unique to you, such as
     `com.yourname.SolisMonitor`. Signing registers the ID to your team, so it must not already be taken.
3. Connect the iPhone with a cable, unlock it, and tap **Trust** on the phone.
4. Turn on **Developer Mode**: on the iPhone, go to **Settings › Privacy & Security › Developer Mode**,
   switch it on and restart. (The option appears after the phone has been connected to Xcode once.)
5. Choose the iPhone as the run destination in Xcode and press **Run**.
6. On the first launch iOS may say *Untrusted Developer*. Go to **Settings › General › VPN & Device
   Management**, tap your Apple ID and **Trust** it, then open the app again.
7. When asked, **allow Local Network access**. If you tapped *Don't Allow*, turn it on in
   **Settings › Privacy & Security › Local Network › Solis**.
8. Tap the ⚙︎ in the app and check: address `192.168.1.103` (the Modbus proxy on Home Assistant; see
   [Sharing the logger with Home Assistant](#sharing-the-logger-with-home-assistant)), port `502`, unit ID `1`,
   Demo mode off (it is off by default on a real phone).

With a free Apple ID the app stops launching after **7 days**. Connect the phone and press Run in Xcode
again to renew it.

## Connecting to the inverter

The app needs a Modbus TCP server that passes requests to the inverter's RS485 bus. There are two options.

### Option A: Solis S2-WL-ST datalogger with Modbus TCP

Solis documents Modbus TCP for the S2-WL-ST Wi-Fi/LAN logger
([Solis: Modbus TCP/IP](https://usservice.solisinverters.com/support/solutions/articles/73000660897-modbus-tcp-ip),
[Modbus TCP guide for S2-WL-ST](https://usservice.solisinverters.com/support/solutions/articles/73000670200-modbus-tcp-communication-guide-for-s2-wl-st-wi-fi-lan-logger)):

* The logger's Modbus TCP port is **502** by default, and the inverter's unit (slave) ID is normally **1**.
* The logger's built-in web page is at `10.10.100.254` when your computer is plugged directly into it.
  Solis gives the login as `admin` with initial password `123456789`, but a later revision of the guide
  changed the password instructions, so check the label on your stick. A static IP can be set under
  **Advanced › LAN Settings**.
* You can also set the IP in the **SolisCloud** app: **Service › Local Debugging › Bluetooth Connection**,
  pick `D_<logger serial>`, then **⚙︎ › LAN Port Settings › Static IP**.

Solis' public pages don't give a single switch for turning Modbus TCP on. Reports from users and Solis'
own procedure suggest:
* Some firmware has a **Transfer Protocol** setting that must be **Modbus_TCP**.
* Local Modbus TCP and SolisCloud reporting may not run at the same time.
* The logger accepts only one TCP connection at a time (see
  [Sharing the logger with Home Assistant](#sharing-the-logger-with-home-assistant)).

If you can't find the option, Solis support can confirm what your logger's firmware supports.

**Give the logger a fixed address** (192.168.3.193 here) with a DHCP reservation on your router or a static
IP. Then check it from a computer before using the app, for example with
[mbpoll](https://github.com/epsilonrt/mbpoll):

```sh
# Input registers (-t 3), 0-based addresses (-0), unit 1, once (-1): battery SOC and SOH
mbpoll -m tcp -a 1 -t 3 -0 -r 33139 -c 2 -1 192.168.3.193
```

### Sharing the logger with Home Assistant

The S2-WL-ST accepts **one** Modbus TCP connection. A Home Assistant integration such as
[solax_modbus](https://github.com/wills106/homeassistant-solax-modbus) keeps its connection open all the
time. While it does, the logger silently ignores new connections, so the app's attempts time out rather
than being refused. Ping and the logger's other ports still answer, so this looks like a network fault
even though it isn't. The app shows *Datalogger not accepting connections: it allows only one Modbus
client*.

The fix is a Modbus proxy on the Home Assistant machine. The proxy holds the single connection to the
logger and queues requests from any number of clients, one at a time:

1. In Home Assistant's app (add-on) store, open **⋮ › Repositories**, add
   `https://github.com/Akulatraxas/ha-modbusproxy` and install **modbus-proxy**.
2. On its **Configuration** tab set `upstreamhost: 192.168.3.193`, `upstreamport: 502` and
   `listenport: 502`. Leave `timeout: 10` as it is, then start the proxy.
3. Point solax_modbus at the proxy: **Settings › Devices & services › SolaX Inverter Modbus ›
   Configure**. Keep *TCP / Ethernet*, press **Submit**, and on the next page change the host to the
   Home Assistant machine's own IP address (port 502). The entities keep their names. Once HA drops its
   direct connection, the logger may take up to a minute to accept the proxy.
4. In the app's Settings, enter the Home Assistant machine's IP address, port 502, unit ID 1.

Check the proxy from a computer with the same `mbpoll` command as above, using the Home Assistant
machine's address. Because the proxy queues requests, a read from the app can wait behind a Home
Assistant poll. The app's 5-second timeout allows for that. The app still sends only FC 04 through the
proxy.

### Option B: an RS485-to-Ethernet gateway on the inverter's COM port

Any Modbus RTU↔TCP gateway works, for example Waveshare RS485 TO ETH (B), Elfin EW11/EE11, or USR-TCP232.
Configure it as:
* Protocol conversion **Modbus TCP ⇄ Modbus RTU**, acting as a **TCP server on port 502**
* Serial **9600 baud, 8 data bits, no parity, 1 stop bit** (the usual Solis settings; check your
  inverter's manual)
* In the app, unit ID = the inverter's Modbus address, normally **1**

Wiring: Solis documents the 4-pin COM (datalogger) port as follows
([Solis: troubleshooting RS485 on the 4-pin COM port](https://usservice.solisinverters.com/support/solutions/articles/73000646806-troubleshooting-rs485-communication-on-the-4-pin-com-port)):

| Pin | Signal | Wire colour in Solis cables | Measure |
|---|---|---|---|
| 1 | +5 V | red | 5 V DC between pins 1 and 2 |
| 2 | 0 V / GND (Solis labels it "−5 V") | black | |
| 3 | RS485 + (A) | yellow | about 1.7 V DC between pins 3 and 4 |
| 4 | RS485 − (B) | blue | |

Connect pin 3 to the gateway's A/+ and pin 4 to B/−. Join the grounds if the gateway has a GND terminal.
Power the gateway from its own supply rather than pin 1.

* **Check your model's manual before wiring.** Solis notes that some S6 hybrid models use an RJ45 port
  for the logger instead of the 4-pin connector, with a model-specific pin-out. Measure the voltages
  above to confirm.
* RS485 allows **one master**. Unplug the datalogger stick if you connect a gateway to the same port.
* Don't use the BMS or meter RS485 ports; those are separate buses.

## Registers

All registers are input registers (FC 04) with 0-based addresses. 32-bit values are read high word first.
**Every address, type, scale and sign is in one table, `SolisMonitor/Inverter/RegisterMap.swift`.**
Edit it there: the read blocks are recalculated automatically and demo mode encodes through the same
table.

I checked the table against a copy of Solis' *RS485_MODBUS energy storage inverter communication
protocol* (ESINV-33000ID)
([PDF copy](https://www.scss.tcd.ie/brian.coghlan/Elios4you/RS485_MODBUS-Hybrid-BACoghlan-201811228-1854.pdf))
and against the community
[hn/ginlong-solis ESPHome config](https://github.com/hn/ginlong-solis/blob/master/solis-modbus-esinv.yaml).
That copy of the map dates from 2018. The items marked **checked** were confirmed against a live read from
this SOL-S6-EH1P10K-L-PLUS-UK on 2026-11-23.

| Value | Address | Type | Scale | Unit | Notes |
|---|---|---|---|---|---|
| Serial number | 33004–33019 | 16 × U16 | – | – | Read once. Decoded as two ASCII characters per register; falls back to nibble-swapped hex (as in the ESPHome config) |
| PV generation today | 33035 | U16 | 0.1 | kWh | The map calls it "inverter power generation today" |
| PV1 voltage | 33049 | U16 | 0.1 | V | |
| PV1 current | 33050 | U16 | 0.1 | A | |
| PV2 voltage | 33051 | U16 | 0.1 | V | |
| PV2 current | 33052 | U16 | 0.1 | A | |
| PV total power | 33057–33058 | U32 | 1 | W | |
| Grid voltage | 33073 | U16 | 0.1 | V | Phase A |
| Inverter temperature | 33093 | S16 | 0.1 | °C | The map says U16; read as S16 so below-zero readings decode correctly |
| Grid frequency | 33094 | U16 | 0.01 | Hz | |
| Inverter status | 33095 | U16 | – | code | Map Appendix II; 0x0003 = Generating |
| Meter / grid power | 33130–33131 | S32 | 1 | W | **+ = export, − = import**. **Checked:** read −65 W while importing |
| Battery voltage | 33133 | U16 | 0.1 | V | |
| Battery current | 33134 | S16 | 0.1 | A | Magnitude used; direction comes from 33135 |
| Battery direction | 33135 | U16 | – | – | 0 = charging, 1 = discharging |
| Battery SOC | 33139 | U16 | 1 | % | |
| Battery SOH | 33140 | U16 | 1 | % | |
| House load power | 33147 | U16 | 1 | W | Reads 0 on this installation, where the house is on the backup port |
| Backup load power | 33148 | S16 | 1 | W | Backup (EPS) port; negative = power flowing into the port. Added to the house figure (see below) |
| Battery power | 33149–33150 | S32 | 1 | W | The map gives no sign convention. The app uses \|value\| with direction from 33135, so either firmware behaviour works. **Checked:** this firmware sends the magnitude (545 W at 53.0 V × 10.3 A, discharging) |
| Battery charge today | 33163 | U16 | 0.1 | kWh | |
| Battery discharge today | 33167 | U16 | 0.1 | kWh | |
| Grid import today | 33171 | U16 | 0.1 | kWh | |
| Grid export today | 33175 | U16 | 0.1 | kWh | The map labels it "imported", but it sits in the export group (33173–33176). Home Assistant's solis_fb00 plugin also calls it export |
| House load today | 33179 | U16 | 0.1 | kWh | |

Changes from the starting list in DESIGN.md:
* Added grid frequency 33094, status 33095 and the serial number 33004–33019.
* Typed 33093 as S16.
* Confirmed the 33130 sign from the map.
* Settled the "today" energy addresses: 33035, 33163, 33167, 33171, 33175, 33179.

**Sign conventions inside the app:**
* Battery flow: + = discharging, toward the house.
* Grid flow: + = exporting.

Two switches in `RegisterMap`:
* `houseFigureIncludesBackupLoad` (on) adds 33148 to the house figure. This house is wired to the backup
  port, so 33147 reads 0 and the real load is on 33148. With nothing on the backup port 33148 reads 0, so the
  switch is harmless there.
* `maxGapToBridge` controls how readily nearby registers are merged into one request.

## Layout substitutions

These are the places where the screen differs from the reference screenshot, or where a Solis value
fills a spot:

| Spot in the screenshot | Reference shows | This app shows |
|---|---|---|
| Top-left | Inverter serial `CE1234S678` | Solis serial from 33004–33019. If it can't be read, the inverter's address; in demo mode `DEMO-S6EH1P10K` |
| Top-right | `5 secs` | **Seconds since the last successful read** (turns amber when stale: over 3 poll intervals and at least 15 s), plus a status dot (green connected, amber connecting/retrying, red repeated failures or bad settings, cyan demo) and a ⚙︎ settings button |
| Above the battery | Battery temperature `18°C` | **Battery voltage** (33133). The Solis map has no battery temperature register |
| Below the battery | `97%` | Battery SOC (33139) |
| Battery fill | Green | Green; **amber below 30 %, red below 15 %** (the screenshot only shows a full battery) |
| Above the pylon | `49.92 Hz` | Grid frequency (33094) |
| Below the pylon | `242.0 V` | Grid voltage (33073) |
| Yellow line (solar) | `1365 W` | PV total power (33057–33058) |
| Blue line (battery) | `1584 W` | Battery power (33149–33150), direction from 33135 |
| Red line (grid) | `15 W` | Meter power (33130–33131) |
| Green line (house) | `2964 W` | House load (33147) **plus backup-port load (33148)**, because this house is wired to the backup port |
| Line animation | Static image | Fixed colours; dashes move in the direction of flow. Lines are dimmed and still below 10 W or when the value is unknown |
| Bottom-left | `Inverter status: normal` | Status code 33095 in Solis' words from Appendix II: 0x0003 shows as **Generating** (the reference says "normal"). Names start with a capital letter. Faults use short names and turn red, and unknown codes show as hex |
| Bottom-right | `Inverter temp: 33.6°C` | Inverter temperature (33093) |
| `‹` `›` arrows | Other screens (contents unknown) | Tap or swipe to a **Today** page: today's energy totals, PV1/PV2 V/A/W, battery SOC/SOH/voltage/current, house and backup-port load |
| *(new)* below the screen | – | Status text: demo mode, connecting, or the current error with a retry countdown |
| Screen | 640 × 512 | The same 5:4 screen with everything at the reference's positions and sizes, scaled to the phone's width (about 0.6×, so text is about 12 pt) and placed just below the status bar. The rest of the phone's display stays black. The phone is held in portrait |

## Code layout

```
SolisMonitor/
  Modbus/ModbusTCPClient.swift    MBAP framing, FC 04, exceptions, timeouts, read-only policy, NWConnection transport
  Inverter/RegisterMap.swift      THE register table, read-block planning, decoding helpers, status names
  Inverter/InverterSnapshot.swift One decoded poll, flows in app sign conventions
  Inverter/SolisInverter.swift    Polling loop, backoff (2, 4, 8 … 60 s), connection state, demo/live switch
  Inverter/DemoDataGenerator.swift  Fake but balanced data, encoded through RegisterMap
  Inverter/InverterSettings.swift Host, port, unit ID, poll interval, demo mode (UserDefaults)
  Views/                          PowerFlowView, TodayView, StatusBars, SettingsView, ContentView, Theme
SolisMonitorTests/
  ModbusFrameTests.swift          Request bytes, response/exception decoding, malformed frames, read-only policy
  ModbusTCPClientTests.swift      Real sockets against a fake server on 127.0.0.1: timeouts, reconnects,
                                  one-request-at-a-time, transaction IDs, refused write frames
  RegisterDecodingTests.swift     U16/S16/U32/S32, word order, scaling, missing values, battery direction,
                                  read-block planning, serial decoding, demo round trip and power balance
```

## Troubleshooting

| Message | Likely cause |
|---|---|
| *Connection refused: is Modbus TCP enabled on the datalogger?* | Nothing is listening on that port. Check the logger's Modbus TCP setting or the gateway's TCP server port |
| *Can't reach the inverter: check Wi-Fi, and Local Network access* | The phone isn't on the home network, or Local Network permission is off |
| *Datalogger not accepting connections: it allows only one Modbus client* | The TCP connection was never accepted. Usually another client (Home Assistant, Modbus Poll) holds the logger's only connection. Use a [proxy](#sharing-the-logger-with-home-assistant). Otherwise, the address is wrong or a firewall drops port 502 |
| *No response (timed out)* | Connected, but no reply. Wrong unit ID, or the RS485 wiring/baud rate is wrong (gateway) |
| *Inverter rejected request … illegal data address* | The firmware doesn't expose a block. Those values show "—"; adjust `RegisterMap.swift` |
| A value looks wrong by ×10 or has the wrong sign | Fix its `scale` or `sign` in `RegisterMap.swift` |
