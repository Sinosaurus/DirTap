"""Validate the two languages actually shipped in the local installer and its payload."""
import argparse
from collections import Counter
from html.parser import HTMLParser
from pathlib import Path
import plistlib
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote, urlsplit
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def release_versions():
    app = plistlib.loads((ROOT / "Packaging/App-Info.plist").read_bytes())
    store = (ROOT / "Packaging/Store/Store.xcconfig").read_text()
    fields = {"CFBundleShortVersionString": "MARKETING_VERSION", "CFBundleVersion": "CURRENT_PROJECT_VERSION"}
    for key, setting in fields.items():
        match = re.findall(rf"^{setting}\s*=\s*([^\s/]+)", store, re.MULTILINE)
        assert match == [app[key]], f"{setting} is {match}, expected {app[key]} from Packaging/App-Info.plist"
    return {key: app[key] for key in fields}


def read_table(path):
    # .strings files use Apple's text plist syntax.
    data = subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", path])
    return plistlib.loads(data)


class Links(HTMLParser):
    def __init__(self, document):
        super().__init__()
        self.language = ""
        self.hrefs = set()
        self.feed(document)
        self.close()

    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if tag == "html":
            self.language = values.get("lang", "")
        if tag == "a" and values.get("href"):
            self.hrefs.add(values["href"])


def verify_links(pages, hosted):
    locales = ("en", "zh-Hans")
    suffix = "" if hosted else ".lproj"
    contacts = {"mailto:qixilian@sina.com", "mailto:shuiqing1991@gmail.com"}
    for language, other in (locales, locales[::-1]):
        for name, counterpart in (("Support", "Privacy"), ("Privacy", "Support")):
            folder = language + suffix
            path = folder + "/" + name + ".html"
            links = Links(pages[path])
            assert links.language == language and contacts.issubset(links.hrefs), path
            local = set()
            for href in links.hrefs:
                url = urlsplit(href)
                if not url.scheme and not url.netloc:
                    dest = posixpath.normpath(posixpath.join(folder, unquote(url.path))) if url.path else path
                    assert dest in pages, (path, href)
                    local.add(dest)
            assert f"{folder}/{counterpart}.html" in local, path
            assert f"{other}{suffix}/{name}.html" in local, path
    if hosted:
        assert {"en/Support.html", "zh-Hans/Support.html"}.issubset(Links(pages["index.html"]).hrefs)


def verify_website(resources, scratch):
    # Run the exporter's public entry point using the candidate's four pages
    # in an isolated project, so the user's website ZIP is never overwritten.
    project = scratch / "website-fixture"
    exporter = project / "Release/Tools/export-website.py"
    exporter.parent.mkdir(parents=True)
    shutil.copyfile(ROOT / "Release/Tools/export-website.py", exporter)
    bundled = {}
    for language in ("en", "zh-Hans"):
        for page in ("Support.html", "Privacy.html"):
            relative = Path(language + ".lproj") / page
            source = resources / relative
            copy = project / "Sources/App" / relative
            copy.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, copy)
            bundled[relative.as_posix()] = source.read_text(encoding="utf-8")
    verify_links(bundled, False)
    subprocess.run([sys.executable, exporter], check=True, stdout=subprocess.DEVNULL)
    with ZipFile(project / "build/DirTap-website.zip") as archive:
        paths = {key.replace(".lproj/", "/") for key in bundled} | {"index.html"}
        assert set(archive.namelist()) == paths
        verify_links({path: archive.read(path).decode("utf-8") for path in paths}, True)


def verify_privacy(bundle, target):
    filename = "PrivacyInfo.xcprivacy"
    manifest = plistlib.loads((bundle / "Contents/Resources" / filename).read_bytes())
    assert manifest == plistlib.loads((ROOT / "Sources" / target / filename).read_bytes()), target
    assert manifest["NSPrivacyTracking"] is False and manifest["NSPrivacyCollectedDataTypes"] == [], target
    entries = manifest["NSPrivacyAccessedAPITypes"]
    assert len(entries) == 1 and entries[0]["NSPrivacyAccessedAPIType"] == "NSPrivacyAccessedAPICategoryUserDefaults", target
    required = {"1C8F.1", "CA92.1"} if target == "App" else {"1C8F.1"}
    assert set(entries[0]["NSPrivacyAccessedAPITypeReasons"]) == required, target


def verify(bundle, target, versions):
    info = read_table(bundle / "Contents/Info.plist")
    for key, expected in versions.items():
        assert info[key] == expected, (bundle.name, key, info[key], expected)
    assert info["CFBundleLocalizations"] == ["en", "zh-Hans"]
    assert (bundle / "Contents/MacOS" / info["CFBundleExecutable"]).is_file()
    icon = (bundle / "Contents/Resources" / info["CFBundleIconFile"]).with_suffix(".icns")
    assert icon.read_bytes() == (ROOT / "Assets/AppIcon.icns").read_bytes(), (target, icon)
    if target in ("App", "FinderExtension"):
        verify_privacy(bundle, target)
    if target == "FinderExtension":
        assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.FinderSync", target
    for table in ("Localizable", "Shared", "InfoPlist"):
        translations = {}
        source = ROOT / "Sources" / ("Shared" if table == "Shared" else target)
        for locale in ("en", "zh-Hans"):
            relative = Path(locale + ".lproj") / (table + ".strings")
            strings = read_table(bundle / "Contents/Resources" / relative)
            assert strings == read_table(source / relative), (bundle.name, relative)
            translations[locale] = strings
        english, chinese = translations["en"], translations["zh-Hans"]
        assert english.keys() == chinese.keys(), (target, table)
        for key in english:
            assert english[key].strip() and chinese[key].strip(), (target, key)
            placeholders = r"%(?:[0-9]+\$)?[@diu]"
            assert Counter(re.findall(placeholders, english[key])) == Counter(re.findall(placeholders, chinese[key])), key
        if table == "Shared":
            assert english["brand.name"] == "DirTap" and chinese["brand.name"] == "顺手开"
        if table == "InfoPlist":
            title = "Install DirTap" if target == "Installer" else "DirTap"
            localized = "安装顺手开" if target == "Installer" else "顺手开"
            assert info["CFBundleDisplayName"] == title
            for key in ("CFBundleName", "CFBundleDisplayName"):
                assert english[key] == title and chinese[key] == localized
    if target == "App":
        assert info["ITSAppUsesNonExemptEncryption"] is False
        for locale in ("en", "zh-Hans"):
            for page in ("Privacy.html", "Support.html"):
                relative = Path(locale + ".lproj") / page
                assert (bundle / "Contents/Resources" / relative).read_bytes() == (ROOT / "Sources/App" / relative).read_bytes()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("installer", nargs="?", type=Path, default=ROOT / "build/Install DirTap.app")
    installer = parser.parse_args().installer
    versions = release_versions()
    verify(installer, "Installer", versions)
    with tempfile.TemporaryDirectory(prefix="dirtap-languages-") as scratch:
        payload = installer / "Contents/Resources/DirTap.zip"
        subprocess.run(["ditto", "-x", "-k", payload, scratch], check=True)
        host = Path(scratch) / "DirTap.app"
        verify(host, "App", versions)
        verify(host / "Contents/PlugIns/FinderExtension.appex", "FinderExtension", versions)
        verify_website(host / "Contents/Resources", Path(scratch))
    print("PASS PKG-01…04 · versions, both locales, icons, privacy manifests, bundled and exported website links")


if __name__ == "__main__":
    main()
