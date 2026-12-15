#!/usr/bin/env bash
# Renders App/Icon/AppIcon.svg into the app's icon set, every size macOS asks for. Needs Inkscape.
# Run it after editing the SVG and commit the PNGs: builds and CI don't need Inkscape.
set -euo pipefail
cd "$(dirname "$0")/.."
svg=App/Icon/AppIcon.svg
out=App/Assets.xcassets/AppIcon.appiconset
inkscape=$(command -v inkscape || true)
[[ -n "$inkscape" ]] || { echo "render-icon: inkscape not found" >&2; exit 1; }
mkdir -p "$out"
images=()
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((size * scale))
    suffix=""
    if ((scale == 2)); then suffix="@2x"; fi
    name="icon_${size}x${size}${suffix}.png"
    "$inkscape" "$svg" --export-type=png --export-filename="$out/$name" -w "$px" -h "$px" >/dev/null 2>&1
    images+=("{\"idiom\":\"mac\",\"size\":\"${size}x${size}\",\"scale\":\"${scale}x\",\"filename\":\"$name\"}")
  done
done
{
  echo '{"images":['
  (IFS=,; echo "${images[*]}")
  echo '],"info":{"author":"xcode","version":1}}'
} | python3 -m json.tool > "$out/Contents.json"
echo '{"info":{"author":"xcode","version":1}}' | python3 -m json.tool > App/Assets.xcassets/Contents.json
echo "render-icon: wrote $(ls "$out"/*.png | wc -l | tr -d ' ') images to $out"
