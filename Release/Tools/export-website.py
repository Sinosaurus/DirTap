"""Export DirTap's bilingual website or verify its published App Store URLs."""
import argparse
import sys
from html import escape
from html.parser import HTMLParser
from http.client import HTTPException
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import urlopen
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parents[2]
destination = root / "build/DirTap-website"
languages = {"en": "English", "zh-Hans": "简体中文"}
pages = {"Support.html": "Support URL", "Privacy.html": "Privacy Policy URL"}


def page_source(language, page):
    return (root / "Sources/App" / (language + ".lproj") / page).read_text(encoding="utf-8")


def export():
    files = []
    for language in languages:
        locale = destination / language
        locale.mkdir(parents=True, exist_ok=True)
        for page in pages:
            content = page_source(language, page)
            for other in languages:
                content = content.replace(f"../{other}.lproj/", f"../{other}/")
            target = locale / page
            target.write_text(content, encoding="utf-8")
            files.append(target)

    index = destination / "index.html"
    links = "".join(f'<li><a lang="{code}" href="{code}/Support.html">{escape(name)}</a></li>' for code, name in languages.items())
    index.write_text('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>DirTap · 顺手开</title><main><h1>DirTap · 顺手开</h1><p>Support · 使用帮助</p><ul>' + links + '</ul></main></html>\n', encoding="utf-8")
    files.append(index)
    with ZipFile(root / "build/DirTap-website.zip", "w", ZIP_DEFLATED) as archive:
        for path in files:
            archive.write(path, path.relative_to(destination))
    print(destination)


class PageIdentity(HTMLParser):
    def __init__(self, html):
        super().__init__()
        self.language = ""
        self.headings = set()
        self.contacts = set()
        self.heading = None
        self.feed(html)
        self.close()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "html":
            self.language = (attrs.get("lang") or "").casefold()
        elif tag == "h1":
            self.heading = []
        elif tag == "a":
            href = attrs.get("href") or ""
            if href.lower().startswith("mailto:"):
                self.contacts.add(href[7:].partition("?")[0].casefold())

    def handle_endtag(self, tag):
        if tag == "h1" and self.heading is not None:
            self.headings.add(" ".join("".join(self.heading).split()).casefold())
            self.heading = None

    def handle_data(self, data):
        if self.heading is not None:
            self.heading.append(data)


def verify(root_url):
    parts = urlsplit(root_url)
    if parts.scheme != "https" or not parts.hostname or parts.username is not None or parts.query or parts.fragment:
        raise ValueError("Use the public HTTPS site root, including its project path, without credentials, query, or fragment.")
    fields = []
    errors = []
    for language in languages:
        for page, field in pages.items():
            url = f"{root_url.rstrip('/')}/{language}/{page}"
            expected = PageIdentity(page_source(language, page))
            try:
                with urlopen(url, timeout=12) as response:
                    if response.status != 200 or urlsplit(response.url).scheme != "https":
                        raise ValueError("expected a public HTTPS page with HTTP 200")
                    if response.headers.get_content_type() not in {"text/html", "application/xhtml+xml"}:
                        raise ValueError("expected an HTML page")
                    charset = response.headers.get_content_charset() or "utf-8"
                    actual = PageIdentity(response.read().decode(charset))
                if actual.language != expected.language or not expected.headings.intersection(actual.headings):
                    raise ValueError("page language or main heading does not match the published field")
                if not expected.contacts.issubset(actual.contacts):
                    raise ValueError("one or more regional contact links are missing")
                fields.append(f"{language} · {field}: {url}")
            except (OSError, HTTPException, ValueError, LookupError) as error:
                errors.append(f"{url}: {error}")
    if errors:
        raise ValueError("\n".join(errors))
    print("\n".join(fields))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify-url", metavar="HTTPS_SITE_ROOT", help="check all four live pages and print the App Store Connect fields")
    args = parser.parse_args()
    if args.verify_url is None:
        export()
    else:
        try:
            verify(args.verify_url)
        except ValueError as error:
            sys.exit(str(error))
