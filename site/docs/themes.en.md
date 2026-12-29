## What a theme is

A theme is a preset that changes how Gokko looks. It can recolour the app and
the chat, set fonts and backgrounds, and stop there. It can also bring its own
chat layout: an HTML template and CSS that rearrange the messages.

Themes are local files. Gokko has no theme server and does not fetch anything
from the internet when a theme is applied.

## Make a theme in the app

1. Open **More → Appearance**. Under **Theme Presets**, tap **My Themes**.
2. Tap **Add**, then **Create new theme**. Type a name and tap **Create**. The
   theme starts from your current look. Gokko switches to it and opens the
   **Appearance** page.
3. On that page, choose light, dark or the device's setting, and pick an
   **Accent Color**.
4. Under **Chat**, open **Customize** for the background, text size and chat
   layout. Open **Chat text** for the font and the colours of text, italics,
   bold, code and dialogue. Both screens show a preview at the top.
5. To share the theme, go back to **My Themes**, open the theme's menu and tap
   **Export**.

There is no save button: every change goes straight into the theme you use now.
To change the theme later, open its menu in **My Themes** and tap **Edit
Theme**.

Some parts have no control in the app, such as bubble colours, corner rounding
and avatars. Export the theme, [edit the file](#themes-json) and import it
again.

The list marks a theme that brings its own layout or CSS with a CSS chip. It
can be exported and shared like any other.

## Import and export

In **My Themes**, tap **Add** and choose the import option. The theme is added
to the list; tap it to use it. Gokko accepts four kinds of file:

| File | What it is |
|------|------------|
| `.json` | A theme preset. This is what Export writes. |
| `.gtheme` | A ZIP with `theme.json` at the root and, usually, files under `layout/` and `assets/`. |
| `.zip` | The same container as `.gtheme`; the extension is just a convenience. |
| `.thm` | A theme made for Tavo, converted on import. See [Tavo themes](#themes-tavo). |

Export writes one JSON file with everything inline, including any templates and
stylesheets, so it can be imported on another device without the original
archive. The `id` is assigned by Gokko on import; `name` is what the list shows.

On iOS the file picker offers all files, and Gokko checks the extension when
the file arrives.

You can change a theme made outside Gokko under **Customize** and **Chat text**.
The light and dark setting, the accent and **Chat Layout** on the **Appearance**
page belong to Gokko's own look, so changing one of them switches you back to
the default theme.

## What a theme can change

| Layer | What it covers |
|-------|----------------|
| App palette | Accent, surfaces, text, borders, corner rounding, fonts, the app background and glass effects. |
| Chat | Chat font, bubble colours, gradients and radii, quote, text and italic colours, avatars, names, timestamps and tokens, chat background. |
| Layout | A message template, plus page and message-body stylesheets. |

## The smallest useful theme

A JSON preset works on its own. This one sets a dark palette, bubble layout and
a plain chat background:

```json
{
  "name": "Cherry glass",
  "author": "you",
  "themeMode": "dark",
  "accentColor": "#C42A4A",
  "chatLayout": "bubble",
  "userBubbleColor": "#5A2230",
  "charBubbleColor": "#2B2B33",
  "userBubbleRadius": 20,
  "charBubbleRadius": 20,
  "chatBgMode": "color",
  "chatBgColor": "#141418"
}
```

Save it as `cherry.json`, import it, then tap it in the list to apply it.

## Start from the template

The source tree includes a small theme under `docs/theme_template`: a message
template, two stylesheets, a `settings.json` declaration and an example
`theme.json`. It is a working starting point for a custom layout.

Zip the **contents** of the folder, so `theme.json` is at the root of the
archive, then import the archive.

## Next

- [The theme file](#themes-json) lists every field a preset understands.
- [Chat layout](#themes-layouts) covers templates, CSS and theme settings.
- [Tavo themes](#themes-tavo) explains what happens to a `.thm` file.
