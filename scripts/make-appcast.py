"""Writes a single-item Sparkle appcast to stdout.

Only the newest release needs to be in the feed: the feed URL is
.../releases/latest/download/appcast.xml, so every release replaces it.
Release notes are a small Markdown subset (## headings, - bullets, paragraphs, **bold**, `code`).
"""
import argparse
import html
import os
import re
from email.utils import formatdate


def inline(text: str) -> str:
    text = html.escape(text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    text = re.sub(r"`(.+?)`", r"<code>\1</code>", text)
    return text


def markdown_to_html(markdown: str) -> str:
    out, in_list, paragraph = [], False, []

    def flush_paragraph():
        if paragraph:
            out.append("<p>" + inline(" ".join(paragraph)) + "</p>")
            paragraph.clear()

    for raw in markdown.splitlines():
        line = raw.strip()
        if line.startswith("- "):
            flush_paragraph()
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append("<li>" + inline(line[2:]) + "</li>")
            continue
        if in_list:
            out.append("</ul>")
            in_list = False
        if not line:
            flush_paragraph()
        elif line.startswith("#"):
            flush_paragraph()
            out.append("<h3>" + inline(line.lstrip("#").strip()) + "</h3>")
        else:
            paragraph.append(line)
    flush_paragraph()
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--signature-attrs", required=True, help='output of sign_update: sparkle:edSignature="…" length="…"')
    parser.add_argument("--notes", required=True)
    parser.add_argument("--release-page", required=True)
    args = parser.parse_args()

    signature = re.search(r'sparkle:edSignature="([^"]+)"', args.signature_attrs)
    length = re.search(r'length="(\d+)"', args.signature_attrs)
    if not signature or not length:
        raise SystemExit(f"Unexpected sign_update output: {args.signature_attrs!r}")

    notes_html = f"<p>See the release page for details.</p>"
    if os.path.exists(args.notes):
        with open(args.notes, encoding="utf-8") as handle:
            notes_html = markdown_to_html(handle.read())

    print(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>LocalFlow</title>
    <link>{html.escape(args.release_page)}</link>
    <item>
      <title>LocalFlow {html.escape(args.version)}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{html.escape(args.build)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(args.version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>{html.escape(args.release_page)}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[{notes_html}]]></description>
      <enclosure url="{html.escape(args.url)}"
                 type="application/octet-stream"
                 sparkle:edSignature="{signature.group(1)}"
                 length="{length.group(1)}" />
    </item>
  </channel>
</rss>""")


if __name__ == "__main__":
    main()
