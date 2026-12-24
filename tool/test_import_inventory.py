"""Offline tests for the operator import. No Supabase credentials required."""
import csv
import io
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import MagicMock, patch
from zipfile import ZipFile

from import_inventory import COLUMNS, Supabase, read_package, reconcile, timestamp


class InventoryImportTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / "inventory.zip"
        self.row = dict.fromkeys(COLUMNS, "")
        self.row.update(name="Motor, small", namespace="crate", qty="2", status="low",
                        tags="motor; small", created="2026-12-15T07:00:00.456789+05:30",
                        updated="2026-12-15T02:00:00Z", image_file="images/motor.jpg")
        self.images = {"images/motor.jpg": b"\xff\xd8\xffsample\xff\xd9"}

    def package(self, *rows):
        text = io.StringIO(newline="")
        writer = csv.DictWriter(text, fieldnames=COLUMNS)
        writer.writeheader()
        writer.writerows(rows or [self.row])
        with ZipFile(self.path, "w") as archive:
            archive.writestr("inventory.csv", text.getvalue().encode("utf-8-sig"))
            for key, data in self.images.items():
                archive.writestr(key, data)
        return read_package(self.path)

    def test_stable_id_and_source_precision(self):
        items, images = self.package()
        row = items[0]
        self.assertEqual(row["name"], "Motor, small")
        self.assertEqual(row["tags"], ["motor", "small"])
        self.assertEqual(row["created"], "2026-12-15T01:30:00.456789+00:00")
        self.assertIn(row["image"].split("/", 3)[3], images)
        self.assertEqual(row["id"], self.package(dict(self.row, qty="3", created=row["created"]))[0][0]["id"])

    def test_bad_timestamps_and_fields(self):
        for value in ["2026-02-30T00:00:00Z", "2026-01-01", "2026-01-01T00:00:00",
                      "2026-01-01T00:00:00+01:75", "2026-01-01T00:00:00.1234567Z"]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                timestamp(value)
        for edit in [dict(updated="2025-01-01T00:00:00Z"), dict(qty="-1"),
                     dict(qty="2147483648"), dict(name=" "), dict(status="bad"),
                     dict(image_file="images/missing.jpg"), dict(namespace="unknown")]:
            with self.subTest(edit=edit), self.assertRaises(ValueError):
                self.package(dict(self.row, **edit))

    def test_duplicate_instant_and_reused_reference(self):
        second = dict(self.row, created="2026-12-15T01:30:00.456789Z")
        with self.assertRaisesRegex(ValueError, "duplicate creation"):
            self.package(self.row, second)
        with self.assertRaisesRegex(ValueError, "reused photo"):
            self.package(self.row, dict(second, created="2026-12-15T01:30:00Z"))

    def test_unlinked_or_unsafe_photo(self):
        original = self.images.copy()
        for extra in ("images/extra.jpg", "../motor.jpg", "images/Motor.jpg"):
            self.images = {**original, extra: next(iter(original.values()))}
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                self.package()
        self.images = {"images/motor.jpg": b"not an image"}
        with self.assertRaisesRegex(ValueError, "signature"):
            self.package()

    def test_verify_never_writes(self):
        client = MemoryClient()
        with self.assertRaisesRegex(ValueError, "missing"):
            reconcile(client, *self.package(), verify_only=True)
        self.assertEqual((client.rows, client.photos), ({}, {}))

    def test_idempotent_retry_and_byte_readback(self):
        client = MemoryClient()
        items, uploads = self.package()
        self.assertEqual(reconcile(client, items, uploads), 1)
        self.assertEqual(reconcile(client, items, uploads), 0)
        client.rows.clear()  # Interrupt after the upload, before commit.
        self.assertEqual(reconcile(client, items, uploads), 1)
        client.photos[next(iter(client.photos))] = b"changed"
        with self.assertRaisesRegex(ValueError, "photo readback"):
            reconcile(client, items, uploads, verify_only=True)
        client.rows.clear()
        with self.assertRaises(RuntimeError):
            reconcile(client, items, uploads)
        self.assertFalse(client.rows)

    def test_never_overwrites_edits_or_tombstones(self):
        client = MemoryClient()
        items, uploads = self.package()
        reconcile(client, items, uploads)
        saved = client.rows[items[0]["id"]]
        saved["deleted"] = True
        with self.assertRaisesRegex(ValueError, "archived"):
            reconcile(client, items, uploads)
        saved.update(deleted=False, data=dict(items[0], qty=5))
        with self.assertRaisesRegex(ValueError, "differs"):
            reconcile(client, items, uploads)
        self.assertEqual(saved["data"]["qty"], 5)

    @patch("import_inventory.time.sleep")
    def test_retry_only_reads(self, sleep):
        client = Supabase.__new__(Supabase)
        client.url, client.headers, client.http = "https://example.invalid", {}, MagicMock()
        response = MagicMock()
        response.__enter__.return_value.read.return_value = b"ok"
        client.http.open.side_effect = [ConnectionResetError(), response, ConnectionResetError()]
        self.assertEqual(client.request("/resource"), b"ok")
        with self.assertRaises(RuntimeError):
            client.request("/resource", b"data")
        self.assertEqual(client.http.open.call_count, 3)
        sleep.assert_called_once_with(1)

    def test_refuses_wrong_destination(self):
        with patch.dict(os.environ, {"SUPABASE_URL": "https://wrong.example.invalid"}):
            with self.assertRaisesRegex(ValueError, "Destination"):
                Supabase("a" * 20)


class MemoryClient:
    def __init__(self):
        self.rows, self.photos = {}, {}

    def request(self, path, body=None, content_type=None):
        if body is None:
            return self.photos[path]
        if path in self.photos:
            raise RuntimeError("Object already exists")
        self.photos[path] = body

    def records(self, items):
        return self.rows.copy()

    def seed(self, items):
        for item in items:
            self.rows[item["id"]] = dict(data=item, deleted=False)
        return dict(inserted=len(items), skipped=0)
