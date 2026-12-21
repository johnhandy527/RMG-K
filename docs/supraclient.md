<!-- coderabbit-ai-generated:v1 -->

# SupraClient compatibility for Kaillera rooms

Select the connection type the room host uses before connecting to the Kaillera server.

- **iOS:** Select **Server rooms**, then tap **Standard (LAN)** to choose a SupraClient preset. Open the same ROM as the host, connect, and tap **Rooms**.
- **Windows and Linux:** In the Kaillera server browser, use the **Standard (LAN)** dropdown next to **Frame Delay**. Reconnect to change the preset for an existing connection.

The presets correspond to the Kaillera packet intervals exposed by [SupraClient](https://github.com/Jay-Day/SupraclientC/blob/e776cca7d92ed197a92ab401878a5e81be002f69/kailleramessages.h#L452-L459): LAN, Excellent, Good, Average, Low, and Bad. Everyone in a room should select the same type. Desktop frame-delay overrides are available for LAN; the server assigns delay for the other connection types.

The option uses RMG-K's built-in Kaillera client and keeps its emulator identity. The server list reports emulator names, so it cannot identify which players use the SupraClient library. A SupraClient preset lets you try a waiting room with the same game name and a different emulator label after confirmation. Some servers require matching emulators at match start, and different emulators can desync even with identical ROMs.

For RMG-K interpreter rooms, use the same RMG-K build on all devices and launch Windows or Linux with `--kaillera-apple-crossplay`. Agree on the same connection preset if you change it from **Standard (LAN)**.
