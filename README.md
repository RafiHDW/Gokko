<p align="center">
  <img src="assets/logos/gokko.png" width="256" alt="Gokko logo">
</p>

# Gokko (ごっこ)

[![Releases](https://img.shields.io/github/v/release/RafiHDW/Gokko?include_prereleases&label=release&color=F2B544)](https://github.com/RafiHDW/Gokko/releases)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)

Gokko (ごっこ, as in ごっこ遊び, "playing pretend") is a local AI roleplay chat app built with Flutter, based on [Glaze by hydall](https://github.com/hydall/Glaze). It used to be called Glaze-R. It uses its own app IDs and data directories (`%APPDATA%\Gokko` / `%APPDATA%\Gokko-dev` on Windows), so you can run it alongside original Glaze without overwriting your data.

## Author's Note

Hey, I'm Rafi! Original Glaze is great and packs a ton of features, which is awesome for power users, but I only use a small slice of it for my own roleplay. Gokko is my personal fork to trim things down to the parts I actually use and make everyday roleplaying on Android and Windows a bit simpler.

I'm still actively simplifying the codebase and reworking the UI, so expect things to move around for a while. Also a quick heads up: most of my changes here are built with heavy AI assistance (vibecoded), so please keep your expectations reasonable and feel free to open an issue if something breaks.

## What it does

- **OpenAI-compatible APIs**: Connect to any Chat Completion provider, with built-in parsing for native reasoning blocks and custom preset reasoning tags.
- **Local-first storage**: Characters, chats, presets, personas, lorebooks, regex rules, and API configs live in a local SQLite database on your device.
- **SillyTavern compatibility**: Import and export SillyTavern V2 character cards (PNG and JSON), use JSON writing presets, lorebooks, regex scripts, basic macros, and import SillyTavern `.zip` backups. Import personas from SillyTavern and Tavo, and export your own. Drop any of these files on the desktop app, or share them with Gokko on Android, and each goes to the right place.
- **Long chats that cost less**: The AI rereads the chat for every reply, so a growing chat costs more and more tokens. When a chat gets long, Gokko swaps the old messages for a short summary by itself, so each reply sends less and the story stays. Your real messages stay in the chat. It's on by default and already tuned, so there's nothing to set up. Writing a summary takes a few extra requests now and then.
- **Memory and lore**: Auto-memory (MemoryBook) that brings back what matters, lorebooks, personas, character galleries, and a built-in roleplay glossary.
- **Plugins and catalogs**: Installable `.glzp` / Tavo `.tpg` plugins, plus built-in browsing and import from supported character catalogs.
- **Pictures (optional)**: Connect your own [SwarmUI](https://github.com/mcmonkeyprojects/SwarmUI), ComfyUI or AUTOMATIC1111/Forge for free pictures, or an online service with an API key (OpenAI, Google AI Studio, NovelAI, xAI, OpenRouter, Electron Hub, rout.my, Naistera, Tensor Art or a compatible address), and Gokko can redraw the chat background whenever the scene changes, and draw pictures right inside the replies, at the spots the AI picks. No preset changes needed. Two separate switches, both off by default.
- **Backup**: Put everything in one file and restore it on another device to move between Android and Windows. SillyTavern `.zip` and Tavo `.tbk` backups can be imported too.
- **Background generation**: Keep generating replies in the background and get a notification when they finish.

## How it differs from original Glaze

Original Glaze packs a lot of power features. Gokko is trimming that surface down so the app stays fast and easy to read:

- Removing heavy or niche subsystems for pure text roleplay (Studio multi-agent pipeline, ExtBlocks, eight image services, built-in translator, embeddings, interactive tours, and internal dev demos).
- Simplifying everyday screens: visible message actions instead of nested menus, cleaner lorebook defaults, and straightforward light/dark + accent color theming.
- Focused mainly on Android and Windows.

## Platforms and building

- **Android** and **Windows** are the primary targets.
- Download the [latest release](https://github.com/RafiHDW/Gokko/releases/latest) for Android (APK) or Windows (installer or zip). The release notes say which file to pick.
- To build from source, check [`CONTRIBUTING.md`](CONTRIBUTING.md) for Flutter setup, codegen, and test commands. Git and PR conventions are in [`docs/WORKFLOW.md`](docs/WORKFLOW.md).

## Credits

- [hydall/Glaze](https://github.com/hydall/Glaze), created by [hydall](https://github.com/hydall) and its contributors. Gokko is built on top of their work.
- [SillyTavern-CharacterLibrary](https://github.com/Sillyanonymous/SillyTavern-CharacterLibrary), referenced for JanitorAI browser extraction.

## License

Licensed under the [GNU Affero General Public License v3.0](LICENSE), inherited from original [hydall/Glaze](https://github.com/hydall/Glaze).
