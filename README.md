<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/icon-dark.svg">
    <img src=".github/icon-light.svg" alt="Linda app icon" width="128" height="128">
  </picture>
</p>

<h1 align="center">Linda</h1>

A native Mac and iPhone client for [Open WebUI](https://github.com/open-webui/open-webui), written in SwiftUI.

Linda signs in to your own Open WebUI server and gives you chats, models, tools and functions, citations, sub-agents, computer use, voice, and a quick-ask bar on the Mac, in an app that feels at home on Apple platforms.

> Linda is an independent project. It is not affiliated with or endorsed by Open WebUI, Anthropic, OpenAI, Google or any model provider.

![Linda on the Mac: a chat whose sub-agents researched composting methods, with a comparison table and one sub-agent's cited findings open beside it](.github/screenshot.png)

## Download

Get the latest signed and notarized Mac app from [Releases](https://github.com/mubranch/linda-client/releases/latest). Open the `.dmg` and drag Linda to Applications.

## Features

**Chat**
- Streaming replies with thinking, tool calls, citations and sources
- Markdown with code highlighting, tables, math (KaTeX) and diagrams (Mermaid)
- Ask several models at once and compare their replies side by side
- Edit, regenerate, continue and queue messages, with follow-up suggestions
- Slash commands for your Open WebUI prompts, plus model, effort and tool pickers in the chat bar
- Split view, to keep two chats open together

**Agents**
- Sub-agents that research in parallel, each with its own thread you can open
- Automations that run prompts on a schedule
- Tool approvals, and to-do lists the model keeps while it works

**Computer use**
- The model can see and use a Mac's screen, through Cua Driver on this Mac or Tether on one of your devices
- Linda asks first, shows when the screen is in use, and lets you stop or steer

**Organization**
- Pinned chats, folders with pages of their own, and archived chats
- Chats (by title and text) and automations are found from Spotlight
- Notifications from your server

**Voice**
- Dictation, Read Aloud, and a hands-free voice mode

**On the Mac**
- Quick Ask: a floating bar for asking from anywhere, with its own model and folder
- Notifications when a reply or automation finishes
- Optional 1Password vault for secrets

**Workspace and settings**
- Your server's tools, functions and skills
- Per-model settings for admins, including Image Generation
- Personalization and account settings
- Server settings for admins: users, groups, permissions, connections and more

## Requirements

- Xcode 27.2 or later (the project uses the JSON `.xcproj` format)
- macOS 15 or iOS 18 (Liquid Glass on macOS 26 and iOS 26 and later)
- An Open WebUI server you can sign in to

## Build

1. Clone the repository.
2. Copy the config template and fill in your own values:

   ```bash
   cp Config/Local.xcconfig.template Config/Local.xcconfig
   ```

   | Setting | What it is |
   | --- | --- |
   | `DEVELOPMENT_TEAM` | Your Apple Developer Team ID, for signing |
   | `LINDA_BUNDLE_ID` | A bundle identifier that's unique to your team |
   | `LINDA_DEFAULT_SERVER` | Optional. The server the sign-in screen starts with. Write it as `https:/$()/your.server` because `//` starts a comment in xcconfig files |
   | `LINDA_OP_VAULT` | Optional. The 1Password vault name suggested in Settings |

   `Config/Local.xcconfig` is gitignored, so your values stay on your machine.
3. Open `Linda.xcodeproj` and run the `Linda` scheme, or build from the command line:

   ```bash
   xcodebuild -scheme Linda -destination 'platform=macOS' build
   ```

Run the unit tests with:

```bash
xcodebuild -scheme Linda -destination 'platform=macOS' test
```

## Optional: 1Password

On the Mac, Linda can read secrets from a 1Password vault through a service account and the `op` command-line tool (installed with Homebrew). Set it up in Settings › Secrets. Nothing is read from 1Password unless you turn it on.

## Third-party code

Math and diagrams in replies are rendered with [KaTeX](https://katex.org) and [Mermaid](https://mermaid.js.org), which are loaded from jsDelivr at runtime. Both are MIT licensed.

## Contributions

This is a personal project shared as-is. Pull requests aren't accepted, including AI-generated ones, and the repository is set up so only its owner can open them. You're welcome to fork it under the license below.

## License

[MIT](LICENSE)
