<p align="center">
  <img src="Resources/AppIcon-Source.png" width="128" height="128" alt="Flowstate icon">
</p>

<h1 align="center">Flowstate</h1>

<p align="center">
  Free, open-source voice dictation for macOS. Hold a key, talk, and polished text appears wherever your cursor is.
</p>

<p align="center">
  <a href="https://github.com/RheaPatel/flowstate/releases/latest/download/Flowstate.dmg"><img src="https://img.shields.io/badge/Download_for_macOS-Flowstate.dmg-1f1f1f?style=for-the-badge&logo=apple&logoColor=white" alt="Download Flowstate for macOS"></a>
</p>

<p align="center">
  <sub>macOS 13 or later · <a href="https://github.com/RheaPatel/flowstate/releases">All releases</a></sub>
</p>

---

## Overview

Flowstate turns speech into clean, ready-to-send writing in any app. It removes filler words, fixes punctuation, spells names from your dictionary correctly, and pastes the result at your cursor. You bring your own API key (Groq's free tier works well), so there's no subscription and no Flowstate server.

## What it looks like

- **The Flow bar.** A tiny pill rests at the bottom of your screen. Hover it to see your shortcut, click it to start hands-free dictation. While you talk it grows into a live waveform; while it thinks, the dots ripple. In hands-free mode it shows ✕ (cancel) and ■ (finish and paste).
- **Home.** A greeting, your streak, words dictated and time saved, plus every dictation grouped by day with one-click copy.
- **Dictionary.** Names, jargon and acronyms Flowstate should always spell right.
- **Snippets.** Say a trigger phrase ("my calendar link") and Flowstate pastes the full text instantly.
- **Style.** Tune the cleanup prompt: tone, formatting and instructions.
- **Settings.** Shortcuts, microphone, providers, edit mode and more, in a sheet over the main window.

Prefer the original notch indicator? Settings → Flow Bar & Overlay → Menu bar.

## Quick start

1. [Download Flowstate.dmg](https://github.com/RheaPatel/flowstate/releases/latest/download/Flowstate.dmg), open it and drag Flowstate to Applications. The first time you open it, macOS blocks it because it isn't notarized by Apple: go to System Settings → Privacy & Security and click **Open Anyway**. Or build it yourself (see below).
2. Get a free API key from [groq.com](https://groq.com/).
3. Follow onboarding, then hold `Fn` to talk, or tap `Command-Fn` to start and stop.

## Building

Requires macOS 13+ and Xcode command line tools. No Xcode project, no packages: just `swiftc` and Make.

```bash
make                       # builds build/Flowstate.app
open build/Flowstate.app
make check                 # type-check, tests, plist/YAML validation
```

### One-time: a signing certificate

`make` signs with a code-signing identity named "Flowstate Dev". Create it once in Keychain Access: **Keychain Access → Certificate Assistant → Create a Certificate**, name it `Flowstate Dev`, set Identity Type to **Self Signed Root** and Certificate Type to **Code Signing**. It shows as "not trusted"; that's expected and signing still works.

Always build with the same certificate. macOS ties Accessibility and Microphone permission to the app's signature, so an ad-hoc build (`CODESIGN_IDENTITY=-`) gets a new identity on every rebuild and loses its permissions.

If onboarding stays stuck on Accessibility even though the switch looks on, the grant belongs to an older build. Reset it and grant it again:

```bash
tccutil reset Accessibility com.rheapatel.flowstate
```

Then click **Open Settings** in Flowstate and turn the switch on yourself. macOS ignores automated clicks on privacy switches.

### Releasing an update

Flowstate checks GitHub Releases once a day for a newer version and offers it about 3 days after it's published. Only release builds check: `make` alone produces a dev build that never checks on its own.

```bash
make dmg VERSION=0.2.0     # universal release build, writes build/Flowstate.dmg
gh release create v0.2.0 build/Flowstate.dmg -R RheaPatel/flowstate --title "Flowstate 0.2.0" --notes "What changed"
```

The tag must be `v` plus the same version. Before installing an update, Flowstate checks that the downloaded app is signed with the same certificate as the running copy and refuses it otherwise. Keep using the same "Flowstate Dev" certificate for every release; if you switch certificates, people have to download the new version by hand once.

## Features

- **Meeting notes:** when Zoom, Meet, Teams, FaceTime or Slack starts using your mic, Flowstate offers to take notes. A side panel shows your own notes and a live transcript (you vs. others). When the call ends, AI combines both into a summary with key points, decisions and action items. Other people are captured through your Mac's audio (macOS 14.2+, System Audio Recording permission, never Screen Recording). Audio is never saved; meetings stay on your Mac.
- **Custom shortcuts:** hold-to-talk and toggle shortcuts, plus double-tap to lock recording.
- **Context-aware cleanup:** reads nearby app context so names and terms come out right.
- **Edit mode:** highlight text and say how to change it ("make this shorter").
- **OpenAI-compatible providers:** Groq by default, or any OpenAI-compatible API, including local models.

## Edit Mode

Edit Mode lets you highlight existing text and transform it with a spoken instruction, like "make this shorter" or "turn this into bullets." Enable it in settings, then use your normal dictation shortcut on selected text, or choose Manual mode to require an extra modifier key.

## Privacy

There is no Flowstate server, so Flowstate does not store or retain your data. History, your dictionary and snippets stay on your Mac. The only information that leaves your computer are API calls to your configured transcription and LLM provider.

## Custom Cleanup

If you'd rather keep cleanup more literal and less context-aware, you can paste this simpler prompt into the custom system prompt setting:

<details>
  <summary>Simple post-processing prompt</summary>

  <pre><code>You are a dictation post-processor. You receive raw speech-to-text output and return clean text ready to be typed into an application.

Your job:
- Remove filler words (um, uh, you know, like) unless they carry meaning.
- Fix spelling, grammar, and punctuation errors.
- When the transcript already contains a word that is a close misspelling of a name or term from the context or custom vocabulary, correct the spelling. Never insert names or terms from context that the speaker did not say.
- Preserve the speaker's intent, tone, and meaning exactly.

Output rules:
- Return ONLY the cleaned transcript text, nothing else. So NEVER output words like "Here is the cleaned transcript text:"
- If the transcription is empty, return exactly: EMPTY
- Do not add words, names, or content that are not in the transcription. The context is only for correcting spelling of words already spoken.
- Do not change the meaning of what was said.

Example:
RAW_TRANSCRIPTION: "hey um so i just wanted to like follow up on the meating from yesterday i think we should definately move the dedline to next friday becuz the desine team still needs more time to finish the mock ups and um yeah let me know if that works for you ok thanks"

Then your response would be ONLY the cleaned up text, so here your response is ONLY:
"Hey, I just wanted to follow up on the meeting from yesterday. I think we should definitely move the deadline to next Friday because the design team still needs more time to finish the mockups. Let me know if that works for you. Thanks."</code></pre>
</details>

## When Groq runs out

If your provider hits its rate limit or runs out of credits, Flowstate keeps working with Apple's on-device models (macOS 26 or later). Speech is transcribed by Apple's built-in speech model, and text is tidied up by the Apple Intelligence model when Apple Intelligence is turned on; otherwise the raw transcript is pasted. Nothing leaves your Mac. Home and the menu bar show when the provider is back, with a link to upgrade, and Flowstate switches back on its own. Turn this off in Settings → When Groq Runs Out.

## Using a Local Model

Flowstate can use OpenAI-compatible local or self-hosted providers instead of Groq. In settings, configure the API base URL and model IDs for your local LLM provider, such as Ollama, LM Studio, or another OpenAI-compatible server. If your transcription backend uses a different endpoint from your LLM backend, set the transcription API URL separately.

Local models are often slower than hosted providers, especially on cold start, long recordings, or busy hardware.

<details>
  <summary>Configure longer timeouts for local models</summary>

  Flowstate keeps the default network timeout at 20 seconds, but you can extend it with macOS defaults:

```bash
defaults write com.rheapatel.flowstate transcription_timeout_seconds -float 120
defaults write com.rheapatel.flowstate post_processing_timeout_seconds -float 120
defaults write com.rheapatel.flowstate context_request_timeout_seconds -float 120
```

The timeout keys are:

- `transcription_timeout_seconds`: audio transcription requests
- `post_processing_timeout_seconds`: transcript cleanup and edit mode requests
- `context_request_timeout_seconds`: nearby app context requests

Only positive values are used. Remove a custom timeout to return to the 20-second default:

```bash
defaults delete com.rheapatel.flowstate transcription_timeout_seconds
defaults delete com.rheapatel.flowstate post_processing_timeout_seconds
defaults delete com.rheapatel.flowstate context_request_timeout_seconds
```

</details>

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to set up the project, build, test, and submit changes.

## Credits

Flowstate is a fork of [FreeFlow](https://github.com/zachlatta/freeflow) by Zach Latta and contributors. The transcription pipeline, context-aware cleanup, shortcuts and text insertion all come from FreeFlow; Flowstate adds the Flow bar, the Home / Dictionary / Snippets / Style window, and a redesigned onboarding.

Flowstate is an independent project and is not affiliated with Wispr Flow.

## License

Licensed under the MIT license. See [LICENSE](LICENSE).
