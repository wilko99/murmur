# Murmur: local hold-to-talk dictation for macOS

Hold **Option**, speak, then let go. You'll hear a chime and the text is typed into whatever text box has focus. Everything runs on your Mac using Whisper models through WhisperKit (Core ML / Neural Engine). Your clipboard is put back the way it was after each paste.

## Build and run

```bash
cd ~/dev/murmur
bash build.sh
```

You need Xcode, or the command line tools (`xcode-select --install`). The first build takes a few minutes because it downloads the dependencies. The script builds `Murmur.app`, copies it to `~/Applications`, and opens it.

### First launch
1. **Accessibility:** macOS asks for this. Turn on Murmur in System Settings → Privacy & Security → Accessibility. Murmur needs it to see the Option key and to paste.
2. **Microphone:** allow it when macOS asks.
3. The default model downloads (~1.6 GB) and gets compiled for the Neural Engine. The first load can take a few minutes, and the menu bar menu shows progress. Later launches take a few seconds.

> **Rebuilding:** if you have no Apple Development certificate, the app is signed "ad-hoc", and macOS forgets its permissions on every rebuild. You'll need to approve Accessibility and the microphone again. To avoid that, sign in to Xcode → Settings → Accounts with your Apple ID. This creates a free development certificate, and `build.sh` finds and uses it automatically.

## How the hotkey works
- Hold Option by itself (either side; you can change this in the menu) → recording starts.
- Release it → chime, then the text is transcribed and pasted.
- If you tap Option for less than 0.3 s, nothing happens.
- If you press any other key, modifier or mouse button while holding Option, recording is cancelled. Option shortcuts such as ⌥←, ⌥-click and ⌥-drag keep working.

## Picking a model (16 GB M5 MacBook Air)

| Model | Download | Notes |
|---|---|---|
| **Large v3 Turbo** (default) | ~1.6 GB | Best accuracy. Should feel close to instant for normal sentences on an M5. |
| Large v3 Turbo, compressed | ~0.6 GB | Almost the same accuracy, loads faster, uses less RAM. |
| Small (English) | ~0.5 GB | Faster but makes noticeably more mistakes on names and jargon. |
| Base (English) | ~0.15 GB | Fastest. Fine for short, simple phrases. |

To switch models, open **Model** in the menu bar. **All Models** lists everything in `argmaxinc/whisperkit-coreml`, including the distil-whisper variants. Only one model is kept in memory at a time.

**Comparing models:** every dictation adds a row to the speed log (Menu → Open Speed Log). Each row records the model, the length of audio, the time to transcribe and the realtime factor. Only timings are logged, never your text. Try each model for a day, then compare the log against how often you had to fix its output.

## Files
- Models: `~/Library/Application Support/Murmur/huggingface/`. Delete a model's folder to free the disk space.
- Speed log: `~/Library/Application Support/Murmur/timings.csv`

## Known limits
- Pasting sends ⌘V using the "V" key code from a QWERTY layout.
- If an app ever pastes your *old* clipboard contents instead of the dictation, increase `TextInserter.restoreDelay` (0.5 s by default).
- Text won't paste into password fields, because macOS Secure Input blocks it. Use **Copy Last Transcript** instead.
