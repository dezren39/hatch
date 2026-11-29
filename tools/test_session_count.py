#!/usr/bin/env python3
"""Offline tests for session-count.py (run: python3 -m unittest test_session_count -v).

Covers the tally's payload-shape handling and the paginated live
fetch, including the code#16546 regression: the server rejecting
limit=1000 with an InvalidRequestError payload (no 'data' key) must
surface as an exit-3 enumeration failure with the server's message,
never as a crash or a silent zero.
"""
import importlib.util
import pathlib
import unittest

_spec = importlib.util.spec_from_file_location(
    "session_count", pathlib.Path(__file__).with_name("session-count.py")
)
sc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sc)


def record(sid, **kw):
    r = {"id": sid, "title": f"title-{sid}"}
    r.update(kw)
    return r


ACTIVITY = {"sessions": {"a": {}, "b": {}, "c": {}, "d": {}, "e": {}}}
LIST_ITEMS = [
    record("a"),                                            # unfinished root
    record("b", parentID="a"),                              # subsession
    record("c", time={"archived": 1795000000000}),          # archived
    record("d", outcome="succeeded"),                       # finished
    # "e" has no list record -> unrecorded
]


class TallyShapeTests(unittest.TestCase):
    def test_data_envelope(self):
        r = sc.tally({"data": LIST_ITEMS}, ACTIVITY)
        self.assertEqual(r["unfinished_roots"], 1)
        self.assertEqual(r["subsessions"], 1)
        self.assertEqual(r["archived"], 1)
        self.assertEqual(r["finished"], 1)
        self.assertEqual(r["unrecorded"], 1)
        self.assertEqual(r["unfinished"][0]["id"], "a")

    def test_bare_list_payload(self):
        # The old code crashed with AttributeError here ('list' has no .get).
        r = sc.tally(list(LIST_ITEMS), ACTIVITY)
        self.assertEqual(r["unfinished_roots"], 1)
        self.assertEqual(r["unrecorded"], 1)

    def test_server_error_payload_exits_3(self):
        err = {
            "_tag": "InvalidRequestError",
            "message": 'Expected a value less than or equal to 200\n  at ["limit"]',
            "kind": "Query",
        }
        with self.assertRaises(SystemExit) as cm:
            sc.tally(err, ACTIVITY)
        self.assertEqual(cm.exception.code, 3)

    def test_dict_without_data_exits_3(self):
        with self.assertRaises(SystemExit) as cm:
            sc.tally({"unexpected": True}, ACTIVITY)
        self.assertEqual(cm.exception.code, 3)

    def test_empty_activity_map_exits_3(self):
        with self.assertRaises(SystemExit) as cm:
            sc.tally({"data": LIST_ITEMS}, {"sessions": {}})
        self.assertEqual(cm.exception.code, 3)


class FetchPaginationTests(unittest.TestCase):
    def setUp(self):
        self.orig_page = sc._fetch_list_page
        self.orig_activity = sc._fetch_activity_payload

    def tearDown(self):
        sc._fetch_list_page = self.orig_page
        sc._fetch_activity_payload = self.orig_activity

    def install(self, pages, activity):
        calls = []

        def fake_page(cursor):
            calls.append(cursor)
            return pages[len(calls) - 1]

        sc._fetch_list_page = fake_page
        sc._fetch_activity_payload = lambda: activity
        return calls

    def test_pages_chained_until_no_cursor(self):
        pages = [
            ([record("a"), record("b")], "tok1"),
            ([record("c")], None),
        ]
        calls = self.install(pages, {"sessions": {"z": {}}})
        payload, _ = sc.fetch_live()
        self.assertEqual([s["id"] for s in payload["data"]], ["a", "b", "c"])
        self.assertEqual(calls, [None, "tok1"])

    def test_stops_early_when_activity_covered(self):
        pages = [
            ([record("a"), record("b")], "tok1"),
            ([record("c")], None),
        ]
        calls = self.install(pages, {"sessions": {"a": {}, "b": {}}})
        payload, _ = sc.fetch_live()
        self.assertEqual([s["id"] for s in payload["data"]], ["a", "b"])
        self.assertEqual(calls, [None])  # page 2 never fetched

    def test_duplicate_ids_across_pages_deduped(self):
        pages = [
            ([record("a"), record("b")], "tok1"),
            ([record("b"), record("c")], None),
        ]
        self.install(pages, {"sessions": {"z": {}}})
        payload, _ = sc.fetch_live()
        self.assertEqual([s["id"] for s in payload["data"]], ["a", "b", "c"])

    def test_page_cap_bounds_runaway_cursor(self):
        pages = [([record(f"s{i}")], "tok") for i in range(sc.MAX_PAGES + 5)]
        calls = self.install(pages, {"sessions": {"never-covered": {}}})
        payload, _ = sc.fetch_live()
        self.assertEqual(len(calls), sc.MAX_PAGES)
        self.assertEqual(len(payload["data"]), sc.MAX_PAGES)


class ListPageShapeTests(unittest.TestCase):
    """_fetch_list_page against canned _agent_json payloads."""

    def setUp(self):
        self.orig = sc._agent_json

    def tearDown(self):
        sc._agent_json = self.orig

    def test_error_payload_exits_3(self):
        sc._agent_json = lambda remote, timeout=120: {
            "_tag": "InvalidRequestError",
            "message": "Expected a value less than or equal to 200",
            "kind": "Query",
        }
        with self.assertRaises(SystemExit) as cm:
            sc._fetch_list_page(None)
        self.assertEqual(cm.exception.code, 3)

    def test_cursor_next_extracted(self):
        sc._agent_json = lambda remote, timeout=120: {
            "data": [record("a")],
            "cursor": {"next": "tok-next", "previous": "tok-prev"},
        }
        items, nxt = sc._fetch_list_page(None)
        self.assertEqual([s["id"] for s in items], ["a"])
        self.assertEqual(nxt, "tok-next")

    def test_no_cursor_means_last_page(self):
        sc._agent_json = lambda remote, timeout=120: {"data": [record("a")]}
        _, nxt = sc._fetch_list_page(None)
        self.assertIsNone(nxt)

    def test_page_limit_never_exceeds_server_max(self):
        seen = {}

        def fake(remote, timeout=120):
            seen["remote"] = remote
            return {"data": []}

        sc._agent_json = fake
        sc._fetch_list_page(None)
        self.assertIn("limit=200", seen["remote"])
        self.assertNotIn("limit=1000", seen["remote"])


if __name__ == "__main__":
    unittest.main()
