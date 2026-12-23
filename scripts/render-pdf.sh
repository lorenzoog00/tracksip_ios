#!/usr/bin/env bash
# Prints an HTML page to PDF with Chrome, for review reports and anything else the owner reads.
#
#   scripts/render-pdf.sh build/review/review-3.html      -> build/review/review-3.pdf
#
# Chrome sometimes stays open after writing the file, so it is stopped once the PDF has
# stopped growing, or after 60 seconds.
set -euo pipefail

HTML=${1:?usage: scripts/render-pdf.sh <page.html> [out.pdf]}
PDF=${2:-${HTML%.html}.pdf}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "error: Google Chrome is not installed" >&2; exit 1; }
HTML=$(cd "$(dirname "$HTML")" && pwd)/$(basename "$HTML")
rm -f "$PDF"

"$CHROME" --headless --disable-gpu --no-pdf-header-footer --print-to-pdf="$PDF" "file://$HTML" \
  > /dev/null 2>&1 &
pid=$!
last=-1
for _ in $(seq 60); do
  sleep 1
  kill -0 $pid 2> /dev/null || break
  size=$(stat -f %z "$PDF" 2> /dev/null || echo 0)
  [ "$size" -gt 0 ] && [ "$size" = "$last" ] && break
  last=$size
done
kill $pid 2> /dev/null || true
[ -s "$PDF" ] || { echo "error: no PDF was written" >&2; exit 1; }
echo "$PDF"
