#!/usr/bin/env bash
# Publishes the current build: GitHub release with the IPA and the no-widget IPA, then the
# AltStore / SideStore source (which serves the no-widget IPA).
#   ./release.sh notes.md     (build first with ./build.sh)
set -euo pipefail
cd "$(dirname "$0")"
notes=${1:?usage: ./release.sh notes.md}
read ver build < <(python3 -c 'import plistlib;d=plistlib.load(open("Support/Info.plist","rb"));print(d["CFBundleShortVersionString"],d["CFBundleVersion"])')
ipa="xtool/energiCAN-$ver.ipa"
[[ -f "$ipa" ]] || { echo "Missing $ipa: run ./build.sh first"; exit 1; }
git diff --quiet && git diff --cached --quiet || { echo "Commit your changes first"; exit 1; }
nowidget="xtool/energiCAN-$ver-no-widget.ipa"
# The AltStore / SideStore build: the same IPA without the widget extension (PlugIns/).
python3 -I - "$ipa" "$nowidget" <<'PY'
import sys, zipfile
src, dst = sys.argv[1:3]
with zipfile.ZipFile(src) as zi, zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zo:
    for it in zi.infolist():
        if "/PlugIns/" not in it.filename:
            zo.writestr(it, zi.read(it.filename))
PY
git push -q
gh release create "v$ver" "$ipa" "$nowidget" --title "energiCAN $ver" --notes-file "$notes"
python3 altstore/update_source.py "$ver" "$build" "$nowidget" "$notes"
# Add the notes to CHANGELOG.md, above the newest entry.
python3 -I - "$ver" "$notes" <<'PY'
import datetime, sys
ver, notes = sys.argv[1], open(sys.argv[2]).read().strip()
text = open("CHANGELOG.md").read()
head = f"## {ver} ("
if head not in text:
    i = text.find("\n## ")
    entry = f"\n## {ver} ({datetime.date.today().isoformat()})\n\n{notes}\n"
    text = text[:i] + entry + text[i:] if i >= 0 else text.rstrip() + "\n" + entry
    open("CHANGELOG.md", "w").write(text)
PY
git add altstore/source.json CHANGELOG.md
git commit -q -m "AltStore source: $ver"
git push -q
# Refresh the combined "shotnine" source (github.com/shotnine/altstore) right away.
gh workflow run merge.yml -R shotnine/altstore || echo "Combined source will update within the hour."
echo "Released $ver. Source: https://raw.githubusercontent.com/shotnine/energiCAN/main/altstore/source.json"
