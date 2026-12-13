"""Regression checks that exercise fixtures only, without modifying the project board."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import board


HEADER = "| " + " | ".join(board.HEADERS) + " |\n| " + " | ".join(["---"] * 11) + " |\n"


def entry(num, state="PROPOSED", deps="-", priority="Normal", proof="-", progress="-"):
    return f"| DO-{num:03d} | Prova {num} | Kit | {state} | {priority} | A{num} | {deps} | - | {progress} | {proof} | - |\n"


class PlanningTests(unittest.TestCase):
    def invalid(self, rows, message):
        with self.assertRaisesRegex(ValueError, message):
            board.parse(HEADER + rows)

    def test_source_has_complete_task_details(self):
        rows, _ = board.parse(board.SOURCE.read_text("utf-8-sig"))
        self.assertTrue(all(r["details"] for r in rows.values()))

    def test_bad_rows(self):
        self.invalid(entry(1) * 2, "duplicato")
        self.invalid(entry(1, "NOT_A_STATE"), "stato")
        self.invalid(entry(1, priority="Unknown"), "priorità")
        self.invalid(entry(1) + "\n### DO-222 — test\n", "senza riga")
        self.invalid(entry(1).replace("Kit |", ""), "colonne")
        self.invalid(entry(1) + "\n### DO-001\n### DO-001\n", "due schede")

    def test_waiting_and_done(self):
        self.invalid(entry(1, "DONE"), "evidenza")
        self.invalid(entry(1, "BLOCKED"), "blocco")
        rows, _ = board.parse(HEADER + entry(1, "APPROVED") + entry(2, "BLOCKED", progress="File occupato"))
        self.assertIsNone(board.next_item(rows))

    def test_missing_repeated_or_cyclic_dependency(self):
        self.invalid(entry(1, deps="DO-002"), "inesistente")
        self.invalid(entry(1, deps="DO-001"), "Ciclo")
        self.invalid(entry(1, deps="DO-002") + entry(2, deps="DO-001"), "Ciclo")
        self.invalid(entry(1) + entry(2, deps="DO-001, DO-001"), "ripetute")
        self.invalid(entry(1) + entry(2, "READY", "DO-001"), "aperto")
        self.invalid(entry(1) + entry(2, "DONE", "DO-001", proof="ok"), "aperto")

    def test_priority_then_table_order(self):
        rows, _ = board.parse(HEADER + entry(1, "READY") + entry(3, "READY", priority="High")
                              + entry(2, "READY", priority="High") + entry(4, "IDEA", priority="Critical"))
        self.assertEqual(board.next_item(rows)["id"], "DO-003")

    def test_update_only_its_row(self):
        old = (HEADER + entry(1, "VERIFY", proof="controllare") + entry(2, "APPROVED", "DO-001")
               + "\n### DO-001 — Prova\n\n- Vincolo\n").replace("\n", "\r\n")
        for change in ({"progress": "a|b"}, {"owner": "a\nb"}, {"state": "DONE"}, {"state": "BLOCKED"}):
            with self.assertRaises(ValueError):
                board.edit_task(old, "DO-001", change)
        new, rows = board.edit_task(old, "DO-001", {"state": "DONE", "evidence": "passato"})
        self.assertEqual(old.replace("VERIFY", "DONE").replace("controllare", "passato"), new)
        self.assertEqual(rows["DO-001"]["details"], "- Vincolo")
        self.assertIsNone(board.next_item(rows))
        _, updated = board.edit_task(new, "DO-002", {"state": "READY"})
        self.assertEqual(board.next_item(updated)["id"], "DO-002")

    def test_reject_outside_or_unsafe_links(self):
        for dest in ("javascript:alert", "data:text/html,test", "file:///C:/Windows", "//server/path",
                     "../../../../else.md"):
            self.invalid(entry(1) + "\n[esempio](" + dest + ")", "non ammesso")
        self.assertIn("backlog.md", board.reference("backlog.md"))
        self.assertEqual(board.reference("codex://threads/abc"), "codex://threads/abc")

    def test_missing_files_do_not_disable_reading_an_offline_plan(self):
        missing = "no-such-reference-test-1234.md"
        source = HEADER + entry(1) + "\n[example](" + missing + ")"
        rows, _ = board.parse(source)
        self.assertIn("DO-001", rows)
        self.assertIn('"no-such-reference-test-1234.md": ""', board.dashboard(source, rows))
        with self.assertRaisesRegex(ValueError, "mancante"):
            board.validate_links(source)

    def test_escape_embedded_json(self):
        payload = "</script><img src=x onerror=alert(1)>"
        source = HEADER + entry(1, progress=payload)
        html = board.dashboard(source, board.parse(source)[0])
        self.assertNotIn(payload, html)
        parsed = json.loads(html.split('type="application/json">')[1].split("</script>")[0])
        self.assertEqual(parsed["items"][0]["progress"], payload)

    def test_compare_before_replace(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "fixture.md"
            path.write_bytes(b"new")
            with self.assertRaisesRegex(ValueError, "parallelo"):
                board.publish(path, "mine", previous=b"old")
            self.assertEqual(path.read_bytes(), b"new")
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_cli_writes_and_opens_local_view(self):
        with tempfile.TemporaryDirectory() as work:
            page = Path(work) / "board.html"
            with patch.object(board, "OUTPUT", page), patch("sys.argv", ["board", "open"]), \
                    patch("board.webbrowser.open") as browser, patch("board.os.startfile", create=True) as start, \
                    patch("builtins.print"):
                board.main()
            self.assertEqual(start.call_count + browser.call_count, 1)
            self.assertIn("DO-001", page.read_text("utf-8"))


if __name__ == "__main__":
    unittest.main()
