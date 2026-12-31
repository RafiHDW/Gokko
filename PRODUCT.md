# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Stack

Static HTML/CSS with minimal JS, served from `site/` on GitHub Pages (`.github/workflows/pages.yml` deploys every push to `main` that touches it). The app itself is Flutter; this record covers the website.

## Users

People leaving JanitorAI: used to a simple hosted chat site, they want a roleplay app on their own phone or PC without learning a power-user tool like SillyTavern or Glaze. They arrive from a link, decide in a minute whether Gokko is for them, and want to know how to get it.

## Product Purpose

Gokko (ごっこ, as in ごっこ遊び, "playing pretend") is an AI roleplay chat app for Android and Windows. The site explains what it is, gets visitors to the download, and hosts the plugin and theme docs.

## Positioning

- **Simple by default:** fewer, clearer screens than the feature-heavy app it came from; advanced features are tucked away rather than in the way.
- **Imports your cards:** SillyTavern V2 character cards, presets and lorebooks; built-in catalog browsing (including JanitorAI) to bring characters in.

## Operating Context

Visitors come from Discord, Reddit or a friend's link, mostly on a phone. They need an API key from a model provider to chat; no Gokko account exists.

## Capabilities and Constraints

- Platforms: Android and Windows are the primary targets.
- The first release, v26.12.1, came out on 24 December 2026. The Changelog page and the version in the download box are filled from the GitHub releases on every deploy. Download links point to https://github.com/RafiHDW/Gokko/releases/latest.
- Docs (plugins, themes) are English Markdown in `site/docs/*.en.md`. The plugin API namespace is `glaze.*` and keeps that name.
- English only.

## Brand Commitments

- Name: Gokko, written ごっこ in Japanese. Formerly Glaze-R.
- Mark: a custom heavy ご glyph in Yamabuki #F2B544 on an ink tile #141218 (`assets/logos/gokko.svg`); white mono version (`gokko_mono.svg`); logo with the "gokko" wordmark in Mochiy Pop One, outlined (`gokko_logo.svg`).
- Yamabuki fills carry dark text (#1A1300); thin Yamabuki accents on light backgrounds use #A8700A.
- Rejected directions: orange on pure black, purple, sakura pink, mono as the default.
- Credit stays: based on Glaze by hydall, AGPL-3.0.

## Evidence on Hand

- Brand art: `assets/logos/gokko.svg`, `gokko_mono.svg`, `gokko_logo.svg`, `gokko.png`.
- Gokko screenshots: the chat on a phone and on a computer, and the character library, in `site/assets/img/`. Do not show Glaze screenshots as Gokko.
- The site's cast (Mirelle Mistletein, Nerys, Oswin, Juno, Bram, Sable and "Totally Not Rafi") are example characters. They do not ship with the app.
- No testimonials, user counts, ratings or press. Do not invent any.

## Product Principles

1. Simple first: say less, and make the next step obvious.
2. Meet JanitorAI people where they are: familiar words, no jargon.
3. Honest: no claims beyond what the app does today; no fake proof.
4. Credit the source: Glaze by hydall stays visible.
