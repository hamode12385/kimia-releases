#!/usr/bin/env bash
set -euo pipefail

TOKEN_FILE="/root/.config/cloudflare/api_token"
ACCOUNT_ID="d36c84e5c0fa2e1089d3c7bc20a5fa2f"
BUCKET="kimiaservice"
NGINX_VHOST="/etc/nginx/sites-available/kimi"
APP_HTML="/root/kimia-download-page/app.html"
DEPLOY_PATH="/var/www/kimi/app.html"

if [ $# -lt 1 ]; then
  echo "Usage: $0 <path-to-installer-file>"
  echo "  .apk filename -> RFID reader app download"
  echo "  filename containing 'Lite' (case-insensitive) -> Lite download"
  echo "  anything else -> Full download"
  exit 1
fi

FILE_PATH="$1"
if [ ! -f "$FILE_PATH" ]; then
  echo "File not found: $FILE_PATH" >&2
  exit 1
fi

FILENAME=$(basename "$FILE_PATH")
TOKEN=$(cat "$TOKEN_FILE")
ENCODED_KEY=$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$FILENAME")

if echo "$FILENAME" | grep -qi "\.apk$"; then
  VARIANT="RFID"
  LOCATION_BLOCK="location = /download/rfid"
  CONTENT_TYPE="application/vnd.android.package-archive"
  TITLE_ANCHOR="تطبيق قارئ RFID (APK)"
elif echo "$FILENAME" | grep -qi "lite"; then
  VARIANT="Lite"
  LOCATION_BLOCK="location = /download/lite"
  CONTENT_TYPE="application/x-msdownload"
  TITLE_ANCHOR="النسخة الخفيفة (Lite)"
else
  VARIANT="Full"
  LOCATION_BLOCK="location = /download/full"
  CONTENT_TYPE="application/x-msdownload"
  TITLE_ANCHOR="النسخة الكاملة (Full)"
fi

echo "Uploading '$FILENAME' to R2 bucket '$BUCKET' ($VARIANT)..."
RESP_FILE=$(mktemp)
HTTP_CODE=$(curl -s -o "$RESP_FILE" -w "%{http_code}" \
  -X PUT \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: $CONTENT_TYPE" \
  --data-binary "@$FILE_PATH" \
  "https://api.cloudflare.com/client/v4/accounts/$ACCOUNT_ID/r2/buckets/$BUCKET/objects/$ENCODED_KEY")

if [ "$HTTP_CODE" != "200" ]; then
  echo "Upload failed (HTTP $HTTP_CODE):" >&2
  cat "$RESP_FILE" >&2
  rm -f "$RESP_FILE"
  exit 1
fi
rm -f "$RESP_FILE"
echo "Upload succeeded."

# Rewrite only the proxy_pass line inside the matching location block:
# find the block by its "location = /download/(full|lite)" header, then
# replace the object key (the path segment after .../objects/) on the
# proxy_pass line that follows it, within that block only.
python3 - "$NGINX_VHOST" "$LOCATION_BLOCK" "$ENCODED_KEY" <<'PYEOF'
import re, sys

vhost_path, location_header, encoded_key = sys.argv[1], sys.argv[2], sys.argv[3]

with open(vhost_path) as f:
    content = f.read()

block_start = content.find(location_header)
if block_start == -1:
    sys.exit(f"Could not find '{location_header}' block in {vhost_path}")
block_end = content.find("\n    }", block_start)
if block_end == -1:
    sys.exit(f"Could not find end of '{location_header}' block in {vhost_path}")

block = content[block_start:block_end]
new_block, count = re.subn(
    r"(proxy_pass https://api\.cloudflare\.com/client/v4/accounts/[^/]+/r2/buckets/[^/]+/objects/)[^;]+;",
    lambda m: m.group(1) + encoded_key + ";",
    block,
)
if count != 1:
    sys.exit(f"Expected exactly one proxy_pass line in '{location_header}' block, found {count}")

content = content[:block_start] + new_block + content[block_end:]
with open(vhost_path, "w") as f:
    f.write(content)
PYEOF

echo "Testing nginx config..."
nginx -t

echo "Restarting nginx..."
systemctl restart nginx

# Update the version/date line under the matching item's title in app.html.
# Version is parsed from a vYY.MM.DD.HHMM pattern in the filename (this
# project's build-timestamp convention); files without it (e.g. .apk) just
# get today's date as the "added" date.
python3 - "$APP_HTML" "$TITLE_ANCHOR" "$FILENAME" <<'PYEOF'
import re, sys, datetime

app_html_path, title_anchor, filename = sys.argv[1], sys.argv[2], sys.argv[3]

m = re.search(r"v(\d{2})\.(\d{2})\.(\d{2})\.(\d{4})", filename)
if m:
    yy, mm, dd, hhmm = m.groups()
    version = f"{yy}.{mm}.{dd}.{hhmm}"
    date_str = f"20{yy}-{mm}-{dd}"
    meta_text = f"الإصدار {version} · أُضيف {date_str}"
else:
    date_str = datetime.date.today().isoformat()
    meta_text = f"أُضيف {date_str}"

with open(app_html_path) as f:
    content = f.read()

title_pos = content.find(title_anchor)
if title_pos == -1:
    sys.exit(f"Could not find item titled '{title_anchor}' in {app_html_path}")

new_content, count = re.subn(
    r'(<div class="download-item-meta">)[^<]*(</div>)',
    lambda mo: mo.group(1) + meta_text + mo.group(2),
    content[title_pos:],
    count=1,
)
if count != 1:
    sys.exit(f"Could not find a download-item-meta div after '{title_anchor}'")

content = content[:title_pos] + new_content
with open(app_html_path, "w") as f:
    f.write(content)
PYEOF

cp "$APP_HTML" "$DEPLOY_PATH"
chown www-data:www-data "$DEPLOY_PATH"

echo "$VARIANT release updated: '$FILENAME' is now live at /download/$(echo "$VARIANT" | tr 'A-Z' 'a-z'), version/date label refreshed."
