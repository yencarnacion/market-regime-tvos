# Market Regime for Apple TV

A native tvOS dashboard for the Go server in `~/market-regime-server`. The overview is sized for a 1080p television, with spot VIX, five- and fifteen-minute VIX changes, stock breadth, and the first four configured equity benchmarks. The Markets screen includes all configured equities and indices.

## Run on Apple TV

1. Start `./go.sh` on the Ubuntu server and note its LAN client URL.
2. Open `MarketRegimeTV.xcodeproj` in Xcode. Select the **MarketRegimeTV** scheme and the paired Apple TV or a tvOS simulator. The deployment target is tvOS 17. On a physical device, select your Apple development team under **Signing & Capabilities** if needed. Press **Run**.
3. The first launch shows a labeled demo. Use the Siri Remote to focus **Server** and press Select. Enter the server's LAN address, such as `192.168.1.20:8080`, and select **Connect**. Allow local network access if prompted.

The address is saved on the TV. A bare hostname or IP defaults to port 8080. You can also paste the full URL printed by the Go server. The Apple TV and Ubuntu host must be able to reach each other on the LAN. On a physical TV, `localhost` refers to the TV itself.

## Operation

- **Overview** shows VIX and its recent observations, participation above session VWAP, advances and declines, their eligible counts, and the configured equity benchmarks. The VIX line accumulates observations received by the app over the last 15 minutes. Gaps longer than one minute break the line. The server supplies the five- and fifteen-minute percentage changes independently.
- **Equity benchmarks** show the ETF price, dollar change and percentage change. SPY follows the S&P 500, QQQ the Nasdaq-100, IWM the Russell 2000 and DIA the Dow Jones Industrial Average. Select a card for a larger chart. White shows the previous trading session and the dotted vertical divider marks the next open. Green and red indicate the current session above and below the prior close. The horizontal dashed line marks that close. The four mini charts share one percentage scale. Missing minutes break the line.
- Benchmark history comes from the server. Connecting at 2 p.m. includes the morning, and a holiday or early close uses the exchange calendar. Headline prices can update outside regular hours. Charts cover regular hours only.
- **Sectors** ranks the 11 S&P 500 sector ETFs by day change. Signed percentages and bars aligned at zero show direction and size on the same scale. The right column compares each ETF's move with SPY in percentage points. Stale or unavailable rows follow current ones. The shared scale follows research on graphical comparisons. [Cleveland and McGill, 1984](https://www.tandfonline.com/doi/full/10.1080/01621459.1984.10478080)
- Overview alternates with the sector board every **45 seconds** when sector data is available. **Hold view** freezes the page and **Resume rotation** restarts it. Choosing the **Sectors** tab keeps that page on screen. Change the interval to 30, 45, 60 or 90 seconds under **Server**. Rotation pauses in benchmark detail, on other tabs, when disconnected and while VoiceOver is active.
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

Use **Server → Voice alerts** to enable or mute Spanish announcements, set your Kokoro speech URL and voice, and select **Test voice**. The initial URL is `http://10.17.17.99:8880/v1/audio/speech` with the Spanish voice `ef_dora`. Each TV calls Kokoro directly, so it needs LAN access to both Kokoro and the market server. The TV requests speech only for a new, confirmed change while connected and active. Its first snapshot after connecting or resuming establishes a silent baseline. [Kokoro-FastAPI configuration](https://github.com/remsky/Kokoro-FastAPI/blob/master/docs/configuration.md)
