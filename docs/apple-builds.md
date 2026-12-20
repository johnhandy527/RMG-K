<!-- coderabbit-ai-generated:v1 -->

# Apple builds and Kaillera crossplay

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:5138d0abaf658e20a78064af23ba39028d79a870297b1934d6ab1480c78121f4 -->

The [Apple builds workflow](../.github/workflows/apple.yml) uses GitHub's Apple Silicon macOS 26 runner and Xcode 26.4. Artifact names include the version from `VERSION`:

| Artifact | Contents |
| --- | --- |
| `RMG-K-macOS-arm64-<version>` | Ad hoc signed macOS app bundle with the core, plugins, Qt libraries, and data. The packaging probe launches the app from a separate directory. |
| `RMG-K-iphonesimulator-<version>` | ARM64 simulator app. CI boots an iPhone 17 simulator and checks that the embedded core, plugins, and Kaillera client initialize. |
| `RMG-K-iOS-<version>-unsigned` | Unsigned ARM64 IPA for iPhones and iPads running iOS 17 or later. To install it on a device, build the app with your Xcode team and provisioning profile and package the signed app. |

Apple bundle metadata uses `VERSION`. Untagged builds still use their development revision as the in-app and Kaillera identity; tagged builds use the tag.

<!-- /coderabbit-ai-generated:v1 -->

The iOS app imports an N64 cartridge ROM through Files and uses a paired physical controller. Pair your controller before launching a game. The left stick controls the N64 stick, the right stick controls the C buttons, and either trigger acts as Z. The initial iOS build supports offline play and Kaillera server rooms. Direct connect codes, the GekkoNet lobby, desktop USB adapters, and on-screen game controls are outside this mobile build.

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:e5c461d68c51113ae09e99231a83324907e9b27f3c8f649b7f7e8436d2683fa0 -->

## Strata file-picker compatibility

In RMG-K, open **Picker fixes** to enable **Fix File Picker** or **Legacy Fix File Picker** when running in Strata or LiveContainer. The first uses a private iOS host-identity workaround and may stop working after an iOS update. The legacy option requests a copy and imports the chosen ROM into a new folder under Documents/Imported ROMs; previous imports are not overwritten. If either option reports that it is unavailable, enable the corresponding setting in Strata and retry. Both options are off by default.

## Build on Apple Silicon

<!-- /coderabbit-ai-generated:v1 -->

Select Xcode 26.4 or a compatible version. For macOS:

```sh
brew install cmake ninja pkgconf qtbase qtsvg qttools qtwebsockets sdl3 \
  libusb hidapi libsamplerate speexdsp minizip freetype fontconfig vulkan-headers
cmake -S . -B Build/macOS -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PREFIX_PATH="$(brew --prefix)" -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DNETPLAY=ON
cmake --build Build/macOS --parallel 3
cmake --install Build/macOS --prefix Build/macOS/stage
MACDEPLOYQT="$(brew --prefix qtbase)/bin/macdeployqt" \
  Package/macOS/Package.sh Build/macOS/stage Build/RMG-K-macOS-arm64.zip
```

For the iOS simulator:

```sh
cmake -S . -B Build/iphonesimulator -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
cmake --build Build/iphonesimulator --config Release --target RMG-K-iOS -- \
  CODE_SIGNING_ALLOWED=NO
```

For a physical device, generate a separate build directory with `-DCMAKE_OSX_SYSROOT=iphoneos`. Build and run the `RMG-K-iOS` scheme on the connected device with your signing team selected. Set a unique bundle ID if your team cannot register `com.rmgk.emulator.ios`. Package the signed device app with:

```sh
Package/iOS/CreateIPA.sh /path/to/RMG-K-iOS.app Build/RMG-K-iOS.ipa
```

The script preserves the existing signature. Use Xcode Organizer to export an archive for TestFlight or App Store distribution. The macOS ZIP is a packaging probe; public distribution needs Developer ID signing and notarization.

## Play across Apple, Windows, and Linux

1. Build each peer from the same revision. On Windows and Linux, launch RMG-K with `--kaillera-apple-crossplay`. Apple builds select the compatible mode automatically for Kaillera server rooms.
<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:368e40a8c18f16f64273e654c24a6f73e2e3dba28503c5d65213e4084bb04bc4 -->

2. Open the same ROM revision on every peer and connect to the same Kaillera server. Enter the server address, port, and nickname in the iOS app. On iOS, **Rooms** shows all server rooms and explains game-name and build mismatches. Matching names do not verify ROM contents; use identical ROM files. After joining or hosting, open **Room** for the player list and room chat.

<!-- /coderabbit-ai-generated:v1 -->
3. Host a room on one peer. On the other peer, join the room labeled with the matching RMG-K version and `[Interpreter]`. Start the match.
4. Check that each peer can control its own player, play through an active match, return to the room, and start again. Repeat with each platform hosting: iOS ↔ Windows, iOS ↔ Linux, macOS ↔ Windows, and macOS ↔ Linux.

<!-- coderabbit-ai-generated:v1 -->

<!-- coderabbit-ai-generated-section:v1:1e1c9daa792d93ed906d592c4f7aa5c64d089df3c2898538afdae21950d89395 -->

These rooms use the cached interpreter, GLideN64, and the HLE RSP on all peers. The stock desktop launch still uses the dynamic recompiler in regular Kaillera rooms. Interpreter rooms are labeled separately because mixing CPU backends can desync a match.

On iOS, **Direct code** hosts or joins the desktop P2P connect-code service using standard netplay. The host can copy the code; both players select **Ready**. Desktop peers must launch with `--kaillera-apple-crossplay` and build from the same revision.

Choose **Rollback** to connect to the GekkoNet lobby and host or join an interpreter room for the same ROM. Desktop peers must use the same revision and `--kaillera-apple-crossplay`. The iOS interface supports open rooms; password-protected rooms, ping-limited rooms, late joins and additional local players are not available. The default lobby uses an unencrypted WebSocket at its configured server address.

Packaging and startup probes do not verify input exchange, performance, or synchronization in a live match.

<!-- /coderabbit-ai-generated:v1 -->
