<!-- coderabbit-ai-generated:v1 -->

# Kaillera match recordings

RMG-K saves controller inputs from a Kaillera server match to a `.krec` file when recording is enabled. Replays require the original ROM and a matching emulator build and CPU mode.

- **iOS:** Leave **Record rooms** on before connecting. After the match, disconnect from the server, open the original ROM and tap **Replays** to choose the recording.
- **Windows and Linux:** In the connected Kaillera browser, leave **Record game** checked before starting the match. After the match, open **Replays** from the main window. Use **Open Folder** to find the recording files.

An Apple crossplay match should identify the recording as an interpreter session. On Windows and Linux, launch RMG-K with `--kaillera-apple-crossplay` before watching one of those recordings.
