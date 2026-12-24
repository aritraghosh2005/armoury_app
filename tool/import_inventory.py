"""Operator-only import of an Armoury inventory.csv and photos ZIP. Dry-run by default."""

import argparse
import csv
from datetime import datetime, timezone
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import re
import stat
import sys
import time
from http.client import IncompleteRead
from urllib.error import HTTPError, URLError
from urllib.request import build_opener, HTTPRedirectHandler, Request
from zipfile import BadZipFile, ZipFile

COLUMNS = "name namespace category subcategory qty desc location specs status tags created updated image_file".split()
MAX_TOTAL = 64 * 1024 * 1024
MAX_PHOTO = 5 * 1024 * 1024
BUCKET = "component-images"
MIME = {"jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "webp": "image/webp"}


def timestamp(value):
    if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)", value):
        raise ValueError("Expected an ISO timestamp with a time zone")
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(timezone.utc)
    except (ValueError, OverflowError):
        raise ValueError("Invalid calendar date or time") from None


def read_package(path):
    if Path(path).stat().st_size > MAX_TOTAL:
        raise ValueError("Archive exceeds 64 MiB")
    with ZipFile(path) as archive:
        files = archive.infolist()
        if len(files) > 1002 or sum(f.file_size for f in files) > MAX_TOTAL:
            raise ValueError("Too many entries or expanded archive exceeds 64 MiB")
        seen, photos = set(), {}
        for entry in files:
            name = entry.filename
            if name.casefold() in seen or name != entry.orig_filename or entry.flag_bits & 1:
                raise ValueError("Duplicate, truncated or encrypted archive entry")
            seen.add(name.casefold())
            kind = stat.S_IFMT(entry.external_attr >> 16)
            if name == "images/" and not entry.file_size and kind in (0, stat.S_IFDIR):
                continue
            if kind not in (0, stat.S_IFREG) or not entry.file_size:
                raise ValueError("Non-file or empty entry")
            if name == "inventory.csv" and entry.file_size <= 2 * 1024 * 1024:
                continue
            match = re.fullmatch(r"images/[a-zA-Z0-9_-]{1,128}\.(jpg|jpeg|png|webp)", name)
            if not match or entry.file_size > MAX_PHOTO:
                raise ValueError("Unexpected file, invalid name or oversized photo")
            data = archive.read(entry)
            ext = match[1]
            if not {"jpg": data.startswith(b"\xff\xd8\xff") and data.endswith(b"\xff\xd9"),
                    "jpeg": data.startswith(b"\xff\xd8\xff") and data.endswith(b"\xff\xd9"),
                    "png": data.startswith(b"\x89PNG\r\n\x1a\n") and data[-8:-4] == b"IEND",
                    "webp": data[:4] == b"RIFF" and data[8:12] == b"WEBP"}[ext]:
                raise ValueError("Photo signature does not match extension")
            photos[name] = (data, "jpg" if ext == "jpeg" else ext)
        if "inventory.csv" not in archive.namelist():
            raise ValueError("Expected inventory.csv at the archive root")
        text = archive.read("inventory.csv").decode("utf-8-sig", "strict")
    reader = csv.reader(io.StringIO(text, newline=""), strict=True)
    if next(reader, None) != COLUMNS or "\x00" in text:
        raise ValueError("Expected the Armoury CSV header and UTF-8 text")
    items, uploads, identities = [], {}, set()
    for line, values in enumerate(reader, 2):
        if len(values) != len(COLUMNS):
            raise ValueError(f"Invalid column count at row {line}")
        row = dict(zip(COLUMNS, values))
        if not row["name"].strip() or row["namespace"] not in ("crate", "toolkit", "cupboard"):
            raise ValueError(f"Invalid name or namespace at row {line}")
        if not re.fullmatch(r"[0-9]{1,10}", row["qty"]) or int(row["qty"]) > 2147483647:
            raise ValueError(f"Invalid quantity at row {line}")
        if row["status"] not in ("available", "low", "depleted", "checkedOut"):
            raise ValueError(f"Invalid status at row {line}")
        created, updated = timestamp(row["created"]), timestamp(row["updated"])
        if created > updated:
            raise ValueError(f"Update precedes creation at row {line}")
        # Exports omit internal IDs. Keep identity independent of row order,
        # file numbering, photo bytes, stock changes and subsequent edits.
        identity = created.isoformat(timespec="microseconds")
        if identity in identities:
            raise ValueError(f"Ambiguous duplicate creation timestamp at row {line}")
        identities.add(identity)
        item_id = "csv-" + sha256(identity.encode()).hexdigest()
        photo = row.pop("image_file")
        if photo not in photos:
            raise ValueError(f"Missing or reused photo at row {line}")
        data, ext = photos.pop(photo)
        key = f"{item_id}/{sha256(data).hexdigest()}.{ext}"
        uploads[key] = data
        row.update(id=item_id, qty=int(row["qty"]), pic="", image=f"storage://{BUCKET}/{key}",
                   tags=[tag.strip() for tag in row["tags"].split(";") if tag.strip()],
                   created=identity, updated=updated.isoformat(timespec="microseconds"))
        items.append(row)
    if not 1 <= len(items) <= 1000 or photos:
        raise ValueError("Empty or oversized inventory, or unlinked photos")
    return items, uploads


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class Supabase:
    def __init__(self, project):
        if not re.fullmatch("[a-z0-9]{20}", project):
            raise ValueError("Expected the exact destination project reference")
        self.url = f"https://{project}.supabase.co"
        if os.environ.get("SUPABASE_URL") != self.url:
            raise ValueError("Destination does not match SUPABASE_URL")
        key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
        if not key or key.startswith("sb_publishable_"):
            raise ValueError("A server-side deployment key is required")
        self.headers = {"apikey": key}
        if not key.startswith("sb_secret_"):
            self.headers["Authorization"] = "Bearer " + key
        self.http = build_opener(NoRedirect)

    def request(self, path, body=None, content_type="application/json"):
        headers = {**self.headers, "Content-Type": content_type, "x-upsert": "false"}
        if isinstance(body, dict):
            body = json.dumps(body).encode()
        req = Request(self.url + path, data=body, headers=headers)
        # Only reads can be retried blindly. Restart a failed import to
        # reconcile uploads and the transaction against the original ZIP.
        for attempt in range(3):
            try:
                with self.http.open(req, timeout=45) as response:
                    return response.read()
            except HTTPError as exc:
                if body is not None or attempt == 2 or exc.code not in (429, 502, 503, 504):
                    raise RuntimeError(f"{req.get_method()} {path.split('?')[0]} returned HTTP {exc.code}") from None
            except (URLError, ConnectionError, TimeoutError, IncompleteRead):
                if body is not None or attempt == 2:
                    raise RuntimeError("Transfer interrupted. Reconcile with the original archive.") from None
            time.sleep(2 ** attempt)

    def records(self, items):
        result = {}
        for start in range(0, len(items), 40):
            ids = ",".join(item["id"] for item in items[start:start + 40])
            rows = json.loads(self.request(f"/rest/v1/armoury_components?select=id,deleted,data&id=in.({ids})"))
            for record in rows:
                result[record["id"]] = record
        return result

    def seed(self, items):
        return json.loads(self.request("/rest/v1/rpc/armoury_seed_initial_catalog", {"p_components": items}))


def reconcile(client, items, uploads, verify_only=False):
    existing = client.records(items)
    missing = []
    for item in items:
        record = existing.get(item["id"])
        if record is None:
            missing.append(item)
        elif record["deleted"] or record["data"] != item:
            raise ValueError("Existing record differs or is archived. Manual reconciliation required.")
    if missing and verify_only:
        raise ValueError("Expected records are missing")
    if missing:
        for item in missing:
            key = item["image"].split("/", 3)[3]
            path = f"/storage/v1/object/{BUCKET}/{key}"
            try:
                client.request(path, uploads[key], MIME[key.split(".")[-1]])
            except RuntimeError:
                # A prior attempt may have uploaded an object before the DB
                # transaction. Never upsert or delete an existing private file.
                if client.request(path) != uploads[key]:
                    raise
        result = client.seed(missing)
        if result["inserted"] + result["skipped"] != len(missing):
            raise ValueError("Unexpected seed acknowledgement")
    records = client.records(items) if missing else existing
    for item in items:
        record = records.get(item["id"])
        if not record or record["deleted"] or record["data"] != item:
            raise ValueError("Inventory readback mismatch")
        key = item["image"].split("/", 3)[3]
        if client.request(f"/storage/v1/object/{BUCKET}/{key}") != uploads[key]:
            raise ValueError("Private photo readback mismatch")
    return len(missing)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--apply", metavar="PROJECT_REF")
    mode.add_argument("--verify", metavar="PROJECT_REF")
    args = parser.parse_args()
    items, photos = read_package(args.archive)
    print(f"Validated {len(items)} rows and {len(photos)} distinct photo links.")
    if args.apply or args.verify:
        added = reconcile(Supabase(args.apply or args.verify), items, photos, bool(args.verify))
        print(f"Verified all fields and photo bytes. {added} previously missing records.")
    else:
        print("Dry run only. No remote calls.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, RuntimeError, BadZipFile, csv.Error) as exc:
        print(f"Import stopped: {exc}", file=sys.stderr)
        sys.exit(1)
