"""The site's navigation bar, for the pages this tool generates.

``/download/`` and ``/update/`` are written by pengyos-release; the rest of
pengyos.catbee.ca (home, docs, blog) is hand-maintained. Both kinds carry the
same bar, so a person who lands on a generated page from a search or a link can
get to the rest of the site, and an agent reading one page sees the site's map.
The links are the hand-maintained pages' own top-level destinations.
"""

from __future__ import annotations

LINKS = [
    ("/download/", "Download"),
    ("/docs/", "Docs"),
    ("/update/", "Updates"),
    ("/blog/", "Blog"),
    ("https://github.com/patw/pengyos", "Source"),
]

CSS = """nav.site { display: flex; align-items: center; gap: 4px 16px; flex-wrap: wrap;
  border-bottom: 1px solid #d0d7de; padding: 0 0 12px; margin: -16px 0 24px; font-size: .9rem; }
nav.site .home { display: flex; align-items: center; gap: 8px; font-weight: 700; color: #1f2328;
  text-decoration: none; margin-right: auto; }
nav.site .home img { width: 26px; height: 26px; }
nav.site a { color: #656d76; text-decoration: none; } nav.site a:hover { color: #0f766e; }
nav.site a.here { color: #1f2328; font-weight: 600; }"""


def nav(current: str) -> str:
    """The bar, with ``current`` (a path from LINKS) marked as the page you are on."""
    here = ' class="here" aria-current="page"'
    links = "".join(
        f'<a href="{href}"{here if href == current else ""}>{label}</a>' for href, label in LINKS)
    return (f'<nav class="site" aria-label="PengyOS site"><a class="home" href="/">'
            f'<img src="/pengy.png" alt="">PengyOS</a>{links}</nav>')
