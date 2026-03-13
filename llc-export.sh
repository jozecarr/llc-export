#!/bin/bash
# Reads LosslessCut .llc project files and exports clips using ffmpeg re-encoding.
# Usage: ./llc-export.sh <directory> [output_dir]
#   - directory: path containing .llc files and their matching videos
#   - output_dir: optional, defaults to "Clips" folder inside the input directory

set -euo pipefail

if [ $# -lt 1 ]; then
    echo "Usage: $0 <directory> [output_dir]"
    exit 1
fi

INPUT_DIR="$(cd "$1" && pwd)"
OUT_DIR="${2:-}"

shopt -s nullglob
LLC_FILES=("$INPUT_DIR"/*.llc)

if [ ${#LLC_FILES[@]} -eq 0 ]; then
    echo "No .llc files found in $INPUT_DIR"
    exit 1
fi

echo "Found ${#LLC_FILES[@]} .llc file(s) in $INPUT_DIR"

for LLC_FILE in "${LLC_FILES[@]}"; do
    LLC_DIR="$INPUT_DIR"
    export LLC_FILE LLC_DIR OUT_DIR

    echo ""
    echo "=== Processing: $(basename "$LLC_FILE") ==="

    python3 << 'PYEOF'
import re, json, os, subprocess, sys

llc_file = os.environ.get("LLC_FILE", "") or sys.exit("No LLC_FILE set")
llc_dir = os.environ.get("LLC_DIR", "") or sys.exit("No LLC_DIR set")
out_dir_override = os.environ.get("OUT_DIR", "")

with open(llc_file) as f:
    content = f.read()

# Convert JSON5 to valid JSON
content = re.sub(r'//.*', '', content)
content = re.sub(r',\s*([}\]])', r'\1', content)
content = re.sub(r'(\w+):', r'"\1":', content)
content = content.replace("'", '"')

data = json.loads(content)
media_file = data['mediaFileName']

# Find source video
source = None
for candidate in [
    os.path.join(llc_dir, media_file),
    os.path.join(llc_dir, '..', media_file),
]:
    if os.path.isfile(candidate):
        source = os.path.abspath(candidate)
        break

if not source:
    sys.exit(f"Error: Cannot find source video '{media_file}'")

# Output directory
if out_dir_override:
    out_dir = out_dir_override
else:
    out_dir = os.path.join(llc_dir, "Clips")
os.makedirs(out_dir, exist_ok=True)

base = os.path.splitext(media_file)[0]

segments = data['cutSegments']
for i, seg in enumerate(segments):
    if not seg.get('selected', True):
        continue

    start = seg['start']
    end = seg['end']
    name = seg.get('name', '').strip()
    seg_num = i + 1

    if name:
        out_name = f"{base}-{name}.MOV"
    else:
        def fmt_ts(t):
            h = int(t // 3600)
            m = int((t % 3600) // 60)
            s = int(t % 60)
            ms = int((t % 1) * 1000)
            return f"{h:02d}.{m:02d}.{s:02d}.{ms:03d}"
        out_name = f"{base}-{fmt_ts(start)}-{fmt_ts(end)}-seg{seg_num}.MOV"

    out_path = os.path.join(out_dir, out_name)
    print(f"Exporting seg{seg_num}: {start:.3f}s - {end:.3f}s -> {out_name}")

    subprocess.run([
        'ffmpeg', '-y',
        '-ss', str(start),
        '-to', str(end),
        '-i', source,
        '-c:v', 'libx264', '-preset', 'medium', '-crf', '18',
        '-c:a', 'aac', '-b:a', '192k',
        '-movflags', '+faststart',
        out_path,
    ], capture_output=True)

    print(f"  Done: {out_path}")

print(f"\nAll {len(segments)} segments exported to: {out_dir}")
PYEOF

done
