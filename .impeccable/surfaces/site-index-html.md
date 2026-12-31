---
version: 1
slug: "site-index-html"
primary_target: "site/index.html"
related_targets: ["site/docs.html", "site/changelog.html"]
---

# Gokko site (site/index.html, site/docs.html)

Scope: one-page landing (Persuade) plus a docs reader (Read) for the plugin and theme docs. English only. Visitors are JanitorAI leavers, mostly on a phone, often at night.

## Direction contract

THESIS: The landing page is a manga chapter. Every feature is a panel, and the characters act it out. It replaced the visual-novel scene, which read as odd and machine-written.

OWN-WORLD: Night by default: only the page around the panels goes near-black; the panels stay white paper with #111 ink, day and night. Both have one spot colour, Yamabuki #F2B544. Thick square panels with thin gutters, screentone dots and speed lines. Reggae One for headings and shouting, Comic Neue for everything else, both self-hosted. No rounded cards, no icons-in-tiles, no gradients.

STORY: A JanitorAI person sees what Gokko is, that setup is 3 steps, that their characters can come along, and then everything else it does. The last panel is the download. Docs are one tap away for tinkerers.

FIRST VIEWPORT: 3 slanted panels: the headline in a burst with a growing ご sound effect, a real Gokko chat on a phone, and a yellow panel with Download. On a phone they become 3 plain panels, headline first.

RULES:
- A speech bubble with a tail needs a character in the panel. `home.js` aims the tail at the mouth given in `data-mouth`. A line nobody in the panel says is a plain box.
- Text-only panels are fine. A small panel beats a big empty one.
- Copy is short, plain and a bit silly, in Rafi's voice. No feature the released app does not have (built-in presets are out).
- One motion moment: the big ご slams in. Still under reduced motion.
- Night and day share one set of colour tokens in `site.css`. At night, panels keep their day colours and get a white outline, so the black ones still show against the page. The phone in the first panel shows the app's own dark theme. The sun/moon button sits left of Questions and the choice is remembered; the device setting is ignored.
- The Changelog is a reading page like the docs: one row per version, the number beside the notes, yellow only on the newest.
- Docs share the logo, fonts and colours, but stay calm: no panels, no characters.
