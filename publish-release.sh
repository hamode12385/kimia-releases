#!/usr/bin/env bash
set -euo pipefail

TOKEN_FILE="/root/.config/cloudflare/api_token"
ACCOUNT_ID="d36c84e5c0fa2e1089d3c7bc20a5fa2f"
BUCKET="kimiaservice"
NGINX_VHOST="/etc/nginx/sites-available/kimi"
VERSIONS_JSON="/root/kimia-download-page/versions.json"
APP_HTML="/root/kimia-download-page/app.html"
DEPLOY_PATH="/var/www/kimi/app.html"
GENERATOR="/root/kimia-download-page/generate_downloads.py"

if [ $# -lt 1 ]; then
  echo "Usage: $0 <path-to-installer-file>"
  echo "  .apk filename -> RFID reader app download"
  echo "  filename containing 'Lite' (case-insensitive) -> Lite download"
  echo "  anything else -> Full download"
  echo ""
  echo "Old versions are never removed — this just adds a new one at the top."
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
  VARIANT="rfid"
  CONTENT_TYPE="application/vnd.android.package-archive"
elif echo "$FILENAME" | grep -qi "lite"; then
  VARIANT="lite"
  CONTENT_TYPE="application/x-msdownload"
else
  VARIANT="full"
  CONTENT_TYPE="application/x-msdownload"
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

SIZE=$(stat -c%s "$FILE_PATH")

# Prepend a new entry to versions.json for this variant (index 0 = latest).
python3 - "$VERSIONS_JSON" "$VARIANT" "$FILENAME" "$SIZE" "$CONTENT_TYPE" <<'PYEOF'
import json, re, sys, datetime

versions_path, variant, filename, size, content_type = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]

with open(versions_path) as f:
    versions = json.load(f)

m = re.search(r"v(\d{2})\.(\d{2})\.(\d{2})\.(\d{4})", filename)
if m:
    yy, mm, dd, hhmm = m.groups()
    version = f"{yy}.{mm}.{dd}.{hhmm}"
    date_str = f"20{yy}-{mm}-{dd}"
else:
    version = None
    date_str = datetime.date.today().isoformat()

entry = {
    "filename": filename,
    "version": version,
    "date": date_str,
    "size": size,
    "content_type": content_type,
}

versions.setdefault(variant, []).insert(0, entry)

with open(versions_path, "w") as f:
    json.dump(versions, f, ensure_ascii=False, indent=2)
    f.write("\n")
PYEOF

echo "Regenerating nginx locations and app.html version list..."
python3 "$GENERATOR"

echo "Testing nginx config..."
nginx -t

echo "Restarting nginx..."
systemctl restart nginx

cp "$APP_HTML" "$DEPLOY_PATH"
chown www-data:www-data "$DEPLOY_PATH"

echo "'$FILENAME' ($VARIANT) is now live and marked as the latest — all older versions remain downloadable."
