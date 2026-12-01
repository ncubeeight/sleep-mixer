# Sleep Mixer

A native SwiftUI audio studio for iPhone and iPad, targeting iOS 17 or later. Import your own recordings from Files, tune them while listening, and share processed WAV or audio-only MP4 files. All audio processing stays on the device.

The installed app is named **Sleep Mixer**. The Xcode project and bundle identifier remain Hush to preserve the existing app’s recordings and settings.

## Use it

1. Open **Import audio** in Studio or Library and choose a mono or stereo recording from Files. WAV, M4A, MP3, AIFF and CAF work when the file's codec is supported by iOS. Protected media cannot be imported.
2. Play the recording and adjust **Warmth**, **Treble boost**, **Ambiance crispness**, **Rumble filter**, **Room Ambiance**, and **Output level**. The three EQ bands allow boosts up to +24 dB; Room Ambiance uses a 0–100% display scale capped at 50% actual wet mix, with Room (50%), Hall (75%), and Concert Hall (100%) suggestions that select the corresponding acoustic space. Echo has a separate 0–100% control and an Echo decay slider directly below it (0–70% repeat strength). Settings provides 50–1000 ms echo spacing. Pitch spans −12 to +12 semitones, and playback speed spans 0.50× to 2.00×. Each has a switch to hold the other fixed; disabling it links the two like a tape recording.
3. Tap **Analyze & Suggest EQ** for a proposed EQ based on the recording’s frequency balance. Review the measured tendencies and suggested values, then apply or keep your settings. After applying, adjust any slider or use **Undo suggestion** before making further changes.
4. Open **Settings** to edit each band's frequency and allowed frequency/gain range, the detail band's bandwidth, and the rumble/ambience limits. Settings persist across launches.
5. Try one of the nine presets in the 3 × 3 **Find your feeling** pad or save your own. Saved presets include the entire settings profile.
6. Compare **Adjusted** and **Original**. Original also restores normal pitch and speed. Both use the same output attenuation; this is not a loudness-normalized comparison. Export always uses the adjusted profile.
7. Tap **Export audio**, select **WAV · lossless PCM** or **MP4 · AAC audio**, then choose **Save to Files** or a sharing destination. The original recording is unchanged.

Positive EQ gains reserve additional playback/export headroom. Export also reduces peaks above −1 dBFS without boosting quiet audio. Headroom is not a live limiter or a headphone-volume limit. Presets are subjective starting points; there is no universal ASMR optimization.

Below the Studio player, choose **Loop Clip** to repeat the whole recording or **Select Loop** to repeat a section. Adjust the start/end sliders or use **Set start here** and **Set end here** at the playhead. The waveform highlights the selected range, and seeking stays within it while Select Loop is active. Choose **Off** to stop repeating. Changing recordings resets the loop. All sound adjustments remain active; exports still contain the complete recording once.

## Open and build

Open `Hush.xcodeproj` in Xcode, choose the Hush scheme and your iPhone, then Run (⌘R). The project is configured with the development team selected in Xcode during setup. For another developer, select your own team under Signing & Capabilities and use a unique bundle identifier. Xcode may require phone trust, Developer Mode, and signing setup.

The checked-in Xcode project opens without extra dependencies. `project.yml` is the source configuration for XcodeGen; run `xcodegen generate` from this directory after changing it. Audio uses Apple's AVAudioEngine, AVAudioUnitEQ, AVAudioUnitTimePitch and AVAudioUnitReverb; AAC uses AVAssetReader/AVAssetWriter.

## Validation

Build 15 was successfully built and all 17 `HushTests` tests passed on the connected iPhone on December 1, 2026, with zero failures. Tests cover:

- Six analyzer tests: bright/bass-heavy suggestions, silence, cancellation, custom limits, preserved non-EQ settings, sample-rate/coverage handling, and stereo phase/loudness invariance.
- Original audio pipeline: settings persistence, mono/stereo inspection, 16-bit WAV, neutral signal preservation, EQ, reverb tail, peak bounds and invalid files.
- New playback/export tests: legacy profile migration, pitch/speed locks and coupling limits, all nine presets, measured pitch and duration at five speed/pitch combinations, processed mono/stereo AAC MP4 with no video track, cancelled export cleanup, maximum-strength Room/Hall/Concert Hall reverb, and measured echo timing/decay.
- Loop tests: exact stereo selection repeats from a partial first pass, buffered and streaming playback, refill beyond the initially queued segments, cancellation, selection/seek bounds, and reset when changing recordings.

Run these tests with Product → Test (⌘U).

Physical listening, Files provider variations, headphone route changes, background playback and very long recording exports still need hands-on acceptance testing. Command-line audio and Swift macro checks were restricted in the Codex shell; verification used Xcode on the physical device instead.

## Processing details

- Low shelf, parametric bell, and high shelf; optional high-pass rumble filter.
- Original mono/stereo layout is preserved. WAV retains the source sample rate; MP4 AAC uses a sample rate between 32 and 48 kHz. EQ frequencies are constrained below the file's Nyquist frequency.
- The playback and offline export paths share one graph implementation.
- Both export formats include EQ, cutoff, ambiance, pitch and speed. WAV uses 16-bit PCM. MP4 uses a real MPEG-4 container with AAC audio (96 kbps mono / 192 kbps stereo), without a video track. Speed changes output duration; reverb adds a 2/4/6-second tail for Room/Hall/Concert Hall, and echo adds a feedback-dependent decay tail. The AAC path encodes the same processed WAV render. Processing and waveform extraction stream through bounded buffers instead of loading entire files into memory.
- Export can be cancelled. Temporary exports are stored in the app's temporary directory; recordings are stored in the app's Documents directory and are subject to normal device backup behavior.
- No network service, account, telemetry, microphone permission or third-party library is used.
- Device-level interruptions and headphone connection changes pause playback. Background audio is enabled; lock-screen transport controls are not included in this version.
- Exports whose intermediate float audio would exceed approximately 4 GB are rejected with an explanation.

API reference: https://developer.apple.com/documentation/avfaudio/performing-offline-audio-processing

## Automatic EQ suggestions

The analyzer runs locally using Apple's Accelerate DFT. It measures octave-normalized energy across sub-bass, low, middle, upper-middle and high frequency bands. Files up to 24 seconds are analyzed in full; longer files use up to twelve evenly distributed two-second sections. Stereo channels are measured independently so opposite-phase binaural content does not cancel out.

Recommendations are conservative frequency-balance heuristics, not learned preferences, speech detection, noise removal, or a validated predictor of ASMR response. Suggested boosts are at most 1.5 dB and cuts at most 5 dB before applying the user's custom constraints. Silent or insufficient sampled material produces an explanation without applying changes. A quiet/sparse recording gets a caution. Processing does not upload audio.

Analysis never changes settings by itself. Applying changes only the three EQ bands' gains/frequencies and the rumble filter; ambience, reverb space, echo, output, bandwidth, pitch, speed, lock choices, and custom ranges are retained. Manual edits continue to work and clear the one-step suggestion undo. Results are tied to the selected recording.

Implementation reference: https://developer.apple.com/documentation/accelerate/vdsp_dft_zop_createsetup

## Logo assets

The approved rounded moon-eye artwork is in `Hush/Assets.xcassets/SleepMixerLogo.imageset`, available in SwiftUI as `Image("SleepMixerLogo")`. A 1024 × 1024 opaque version is selected in `AppIcon.appiconset`. Previous icon files are retained in `Marketing/LogoHistory`, outside the compiled asset catalog. The approved artwork includes its rounded outline.


## Nine starting points

| Voice | Music | Mood |
| --- | --- | --- |
| Low & Slow: lower pitch, warm EQ, 0.80× | Rich bass: +6 dB low shelf | Calm: warm, softened highs, 0.90×, 8% ambiance |
| Low & Normal: lower pitch, warm EQ, 1× | Elevated tenor: presence at 1.2 kHz | Focused: voice presence, 1×, no ambiance |
| Fast & Crisp: clear EQ, unchanged pitch, 1.50× | High & Low: raised bass/treble, reduced mids | ASMR: warmth, fine detail, softened highs, 4% ambiance |

The home grid displays voice presets across the first row, music across the second, and moods across the third. Presets set EQ gains/frequencies, ambiance, pitch and speed while respecting custom ranges. Saved presets retain the entire profile. Existing stored profiles migrate to the expanded slider limits without changing their current sound.

## Promotional artwork

`Marketing/sleep-mixer-header.png` is the 2172 × 724 promotional banner, made with the built-in imagegen tool using the approved moon-eye logo as reference. `Marketing/header-generation.txt` records its prompt. Apple generates the TestFlight invitation header from the app name, icon and primary colors; this banner is for sharing alongside the beta link. See [Apple's TestFlight invitation overview](https://developer.apple.com/videos/play/wwdc2024/10063/).


## Website and distribution

The repository is public at https://github.com/ncubeeight/sleep-mixer. GitHub Pages builds the Jekyll site from `docs` on `main`:

- Website: https://ncubeeight.github.io/sleep-mixer/
- Privacy policy: https://ncubeeight.github.io/sleep-mixer/privacy/
- Support: https://ncubeeight.github.io/sleep-mixer/support/

The App Store listing name is **Sleep Mixer: Sound Optimizer**; the installed display name remains **Sleep Mixer**. Build 14 adds the required-reason privacy manifest (UserDefaults for app preferences), declares no non-exempt encryption, and includes full iPad orientation support. Release archives and signing material are excluded from Git.

The Studio header uses the wordmark-and-wave portion of `SleepMixerHeader` through a responsive SwiftUI crop. The approved moon-eye app icon remains in place.

Reverb display values are twice the underlying wet mix: Room 50% = 25% wet, Hall 75% = 37.5% wet, Concert Hall 100% = 50% wet. Both profile validation and the audio graph enforce the 50% wet ceiling. Older stored profiles are clamped to that ceiling.
