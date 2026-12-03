# Market Regime for Apple TV

A native tvOS dashboard for the Go server in `~/market-regime-server`. The overview is sized for a 1080p television, with spot VIX, five- and fifteen-minute VIX changes, stock breadth, and the first four configured equity benchmarks. The Markets screen includes all configured equities and indices.

## Run on Apple TV

1. Start `./go.sh` on the Ubuntu server and note its LAN client URL.
2. Open `MarketRegimeTV.xcodeproj` in Xcode. Select the **MarketRegimeTV** scheme and the paired Apple TV or a tvOS simulator. The deployment target is tvOS 17. On a physical device, select your Apple development team under **Signing & Capabilities** if needed. Press **Run**. If Xcode requests the Metal Toolchain for the live player, install it in **Xcode → Settings → Components** or run `xcodebuild -downloadComponent MetalToolchain`.
3. The first launch shows a labeled demo. Use the Siri Remote to focus **Server** and press Select. Enter the server's LAN address, such as `192.168.1.20:8080`, and select **Connect**. Allow local network access if prompted.

The address is saved on the TV. A bare hostname or IP defaults to port 8080. You can also paste the full URL printed by the Go server. The Apple TV and Ubuntu host must be able to reach each other on the LAN. On a physical TV, `localhost` refers to the TV itself.

## Operation

Overview plays the ZowieBox feed at `rtsp://10.17.17.207:554/main/av` directly on each Apple TV. The video stays visible through Overview rotation. Use **Unmute** or **Mute** in the video panel to control only this feed. Each TV starts muted and remembers its own choice. When unmuted, the feed remains audible on the other dashboard pages. Playback pauses when the app leaves the foreground.

When an English market alert starts playing, an amber border pulses once and the alert text stays on screen for the announcement. Reduce Motion uses a steady border. **Server → Voice alerts → Test voice** previews the sound and visual cue.

- **Overview** shows VIX and its recent observations, participation above session VWAP, advances and declines, their eligible counts, and the configured equity benchmarks. The VIX line shows regular-session minute closes for the previous session in white and the latest session in green above its opening VIX or red below. Missing minutes stay blank. After the equity close, the VIX headline holds the last minute of the regular equity session. A later VIX observation appears separately with its Eastern timestamp. Each TV caches its chart and can collect ticks from older market servers. The server supplies the five- and fifteen-minute percentage changes independently.
- **Equity benchmarks** show the ETF price, dollar change and percentage change. SPY follows the S&P 500, QQQ the Nasdaq-100, IWM the Russell 2000 and DIA the Dow Jones Industrial Average. Select a card for a larger chart. White shows the previous trading session and the dotted vertical divider marks the next open. Green and red indicate the current session above and below the prior close. The horizontal dashed line marks that close. Each instrument uses its own labeled price scale. Outside regular hours the headline and day change hold the most recent regular close. Any later quote appears separately with its New York timestamp. Shortened sessions use the exchange calendar. The closing dot includes the reported daily close when available. If only the last regular minute is available, its value is labeled **Final minute**. Missing minutes break the line.
- Benchmark history comes from the server. Connecting at 2 p.m. includes the morning, and a holiday or early close uses the exchange calendar. The plots cover regular hours only.
- **Markets** shows ONEQ, the Fidelity Nasdaq Composite Index ETF, with its price, daily change and trade time. Sector and breadth timestamps reflect the latest observations from the server.
- **Sectors** ranks the 11 S&P 500 sector ETFs by day change. Signed percentages and bars aligned at zero show direction and size on the same scale. The right column compares each ETF's move with SPY in percentage points. Stale or unavailable rows follow current ones. The shared scale follows research on graphical comparisons. [Cleveland and McGill, 1984](https://www.tandfonline.com/doi/full/10.1080/01621459.1984.10478080)
- Overview rotates through the available benchmark, sector and regime views every **15 seconds** by default. Use the footer arrows to cycle immediately in either direction. Choosing a card restarts its countdown. **Hold view** pauses automatic rotation while keeping the arrows available, and **Resume rotation** restarts it. Choosing the **Sectors** tab keeps that page on screen. Under **Server**, choose a preset or enter a positive whole number in **Custom seconds** and select **Set**. Each TV remembers its own interval. Rotation pauses in benchmark detail, on other tabs, when disconnected and while VoiceOver is active.
- **Markets** pages through all returned instruments. Choose **Indices** or **Equities** with the remote. Observation times use U.S. Eastern Time.
- **Server** shows the saved address, connectivity and each collector's status. **View demo** switches to sample values and preserves the last address for reconnecting.
- The client subscribes to `/api/v1/market` over WebSocket. It reconnects on foregrounding or loss of the stream. Last-seen values are marked stale while disconnected. A dash indicates unavailable data. The demo is never substituted for a live connection failure.
- The Apple TV stays awake while the app is active. The server holds the provider credentials.

## Development

The Xcode project is included. After changing the target or file layout, regenerate it with `xcodegen generate` using the included `project.yml`.

Run the tests with **Product → Test** on a tvOS simulator. They cover snapshot decoding, session returns and gaps, sector ranking, local server addresses, VIX history, remote navigation and automatic rotation.

## Continuous market dashboard and speech

Live connections start with the regime reading. **Overview** rotates between the regime, benchmark and available sector pages. Select **Regime** to hold its page. The top row gives the bias and qualitative conditions for directional breakouts and reversion to VWAP. The evidence panel, phase price path, sampled stock-price pressure, dollar, gold, oil, 10-year yield and spot VIX provide context. The footer gives realized SPY setup counts for the phase. The closed-market view includes the preceding regular close and next opening. Old or insufficient observations leave setups unrated.

All displayed times use New York, including trading date changes on Sunday nights and EST/EDT transitions. The TV's local time zone can be set to Puerto Rico or any other zone.

English announcements are on by default. While connected, the TV also announces a spot VIX rise or fall of at least one index point and 5% within five minutes. Two distinct publications must confirm both the baseline and the move. A gap longer than a minute resets the comparison. Each direction has a ten-minute cooldown, so a confirmed reversal can still be heard. Under **Server → Voice alerts**, you can mute them, change the Kokoro endpoint or English voice, and select **Test voice**. Each TV requests WAV audio directly from `http://10.17.17.99:9084/v1/audio/speech` using the American English voice `af_heart`. The TV speaks new, confirmed changes while connected and active on any dashboard tab. Its first snapshot after connecting or resuming establishes a silent baseline. Confirmed alerts from older Spanish-language servers are also spoken in English.
