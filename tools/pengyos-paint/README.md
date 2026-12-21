# pengyos-paint (Pengy Paint)

Fast PengyOS-native screenshot markup and simple image annotation editor for COSMIC.

## Features
- **One-click Screenshot Capture** (`pengyos-paint --screenshot`, or the **Screenshot** button): triggers the COSMIC Screenshot portal and opens the captured region/window/screen directly in the editor.
- **Wayland PNG Clipboard**: `Ctrl+V` pastes an image from the clipboard; `Ctrl+C` copies the flattened annotated PNG straight back to the clipboard.
- **Markup Tools**: Arrow, Rectangle, Ellipse, Freehand Pen, Highlighter, Text, Pixelate Redact, Numbered Step Badges (`1`, `2`, `3`), and Crop.
- **Undo / Redo**: Full snapshot history (`Ctrl+Z` / `Ctrl+Shift+Z`), including crop.
- **Headless CLI**: `pengyos-paint --info FILE` or `--crop X,Y,W,H -o OUT FILE` / `--redact X,Y,W,H -o OUT FILE`.
