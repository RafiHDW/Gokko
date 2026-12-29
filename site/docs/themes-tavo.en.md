## Importing a .thm

A Tavo theme is a ZIP with `theme.json` and an `assets/` folder. Gokko accepts
it through the same import as its own themes. The result is an ordinary Gokko
theme: it appears in **My Themes** and can be exported and shared like any
other.

The import maps the parts Tavo and Gokko have in common:

| Tavo | Gokko |
|------|-------|
| Background, console and status colours | App palette and background |
| User and character bubble colours, radii and fonts | Chat bubble and font settings |
| Avatar and name visibility, including group settings | The matching chat switches |
| `background.image` from the archive | App background image |
| `background.charAvatar` | Character avatar as the chat background |
| `custom_css` | Page, message-body and chrome stylesheets |

## What happens to custom CSS

Tavo themes style a different DOM. Gokko adds Tavo's public `.tavo-*` class
names as aliases next to its own, then sorts the rules by what they can reach:

- Rules for the page, message sections, bubbles, avatars, speaker names,
  reasoning, attachments and action buttons go to the page stylesheet.
- Rules that reach the text inside a message, such as `.tavo-message-content p`
  or `q::after`, go to each message's shadow root. The user/character
  distinction is kept with `:host(.user)` and `:host(.char)`.
- Composer rules go to the chrome stylesheet. The app draws the composer itself,
  so they do not change it.

A few Tavo constructs have a direct Gokko equivalent:

| Tavo | Gokko |
|------|-------|
| `<q>` and `a[href="#speech"]` | The quote and speech styling, `.chat-quote` and `.chat-quote-text` |
| Reasoning `<summary>` | The reasoning header |
| Legacy `.tav-*` selectors | Normalised to `.tavo-*` |

Tavo's `url("theme/assets/...")` references are replaced with the file from the
archive as a `data:` image. External URLs and fonts are not fetched.

## Limits

Only Tavo's documented public selectors are translated. Private classes may
match by accident, but they are not covered and can change.

Tavo's visual-novel display mode has no Gokko equivalent. Such a theme imports
as a normal chat with the colours, fonts and CSS it carries.

A converted theme will not always be pixel-identical: the two apps arrange
avatars, headers and message parts differently. The CSS is kept as a starting
point: the background and text can be adjusted under **Customize** and **Chat
text**, while the rest is edited in the exported JSON and imported again.
