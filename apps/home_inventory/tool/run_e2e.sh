#!/usr/bin/env bash
# End-to-end test on the Linux desktop build under a virtual display.
# Leaves test-artifacts/e2e/{result.json,inventory.csv,inventory.pdf,inventory.txt,images.txt,checksums.txt,run.log}.
set -euo pipefail
cd "$(dirname "$0")/.."
export TZ=America/New_York
ART="$PWD/test-artifacts/e2e"
rm -rf "$ART" && mkdir -p "$ART"
xvfb-run -a flutter test integration_test/app_e2e_test.dart -d linux \
  --dart-define=ARTIFACT_DIR="$ART" 2>&1 | tee "$ART/run.log"
pdftotext -layout "$ART/inventory.pdf" "$ART/inventory.txt"
grep -q '10,648.00' "$ART/inventory.txt" || { echo "PDF is missing the total value"; exit 1; }
grep -q '2024-02-29 (expired)' "$ART/inventory.txt" || { echo "PDF is missing the dishwasher warranty"; exit 1; }
pdfimages -list "$ART/inventory.pdf" > "$ART/images.txt"
IMAGES=$(awk 'NR>2 && $3=="image"' "$ART/images.txt" | wc -l)
[ "$IMAGES" -eq 4 ] || { echo "PDF has $IMAGES pictures, expected 4"; exit 1; }
(cd "$ART" && sha256sum inventory.csv > checksums.txt)
# The build as it ships today (Pro free until billing is live, privacy link).
mkdir -p "$ART/free_build"
xvfb-run -a flutter test integration_test/free_build_e2e_test.dart -d linux \
  --dart-define=ARTIFACT_DIR="$ART/free_build" 2>&1 | tee "$ART/free_build/run.log"
echo "PDF pictures: $IMAGES"
# Ads: consent, who sees banners, placement (a fake ad network; Google's SDK
# has no desktop build). A non-test unit id proves debug builds ignore it.
mkdir -p "$ART/ads"
xvfb-run -a flutter test integration_test/ads_e2e_test.dart -d linux \
  --dart-define=ARTIFACT_DIR="$ART/ads" \
  --dart-define=ADMOB_BANNER_ID=ca-app-pub-0000000000000000/0000000000 2>&1 | tee "$ART/ads/run.log"
# First-run tour: consent first, replay from Settings, ads held while it runs.
mkdir -p "$ART/tour"
xvfb-run -a flutter test integration_test/tour_e2e_test.dart -d linux \
  --dart-define=ARTIFACT_DIR="$ART" 2>&1 | tee "$ART/tour/run.log"
# Backup and restore: save, keep working, restore, refuse bad files, undo.
mkdir -p "$ART/backup"
xvfb-run -a flutter test integration_test/backup_e2e_test.dart -d linux \
  --dart-define=ARTIFACT_DIR="$ART" 2>&1 | tee "$ART/backup/run.log"
status=0
for r in "$ART/result.json" "$ART"/free_build/result.json "$ART"/ads/*/result.json "$ART"/tour/result.json "$ART"/backup/result.json; do
  python3 -c "import json,sys;d=json.load(open(sys.argv[1]));print(sys.argv[1].split('e2e/')[-1],'checks passed:',sum(c['pass'] for c in d['checks']),'/',len(d['checks']));sys.exit(0 if d['passed'] else 1)" "$r" || status=1
done
exit $status
