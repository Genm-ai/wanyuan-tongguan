"""py 桥宿主注入对象单测（2026-12-15）。

新 API 蜘蛛靠宿主注入 self.net/local/dialog/js 取页，桥此前没注入，
imported_py 新站一进 catalog 就 AttributeError: 'Spider' object has
no attribute 'net'。这里用假 HTTP 层验 net 全形态 + 截图同款蜘蛛
（__init__ 里 self.net=None 等注入、catalog 里 self.net.req）。
"""

import importlib.util
import json
import os
import sys
import tempfile
import unittest

HOST_PATH = os.path.join(
    os.path.dirname(__file__),
    "..",
    "android",
    "app",
    "src",
    "main",
    "python",
    "py_spider_host.py",
)


def load_host():
    spec = importlib.util.spec_from_file_location("py_spider_host", HOST_PATH)
    module = importlib.util.module_from_spec(spec)
    sys.modules["py_spider_host"] = module
    spec.loader.exec_module(module)
    return module


host = load_host()


class FakeHttp:
    def __init__(self):
        self.calls = []

    def __call__(self, method, url, headers=None, cookies=None, data=None,
                 payload=None, timeout=None, redirect=True):
        self.calls.append(
            {
                "method": method,
                "url": url,
                "headers": dict(headers or {}),
                "data": data,
                "timeout": timeout,
                "redirect": redirect,
            }
        )
        if "fail" in url:
            raise ConnectionError("boom")
        if url.endswith("/json"):
            body = json.dumps({"ok": True, "n": 3})
            return host._FetchResult(
                body, 200, {"Content-Type": "application/json"}, url,
                body.encode(),
            )
        if url.endswith("/bin"):
            raw = b"\x00\x7f\x80\xff"
            return host._FetchResult(
                raw.decode("utf-8", "ignore"), 200,
                {"Content-Type": "application/octet-stream"}, url, raw,
            )
        if url.endswith("/redir"):
            return host._FetchResult(
                "", 302, {"Location": "https://x.test/land"}, url, b""
            )
        if url.endswith("/cookie"):
            return host._FetchResult(
                "ok", 200, {"Set-Cookie": "sid=abc; Path=/"}, url, b"ok"
            )
        return host._FetchResult("hello", 200, {"Content-Type": "text/html"},
                                  url, b"hello")


class NetBridgeTest(unittest.TestCase):
    def setUp(self):
        self.fake = FakeHttp()
        self.orig = host._do_http
        host._do_http = self.fake
        self.net = host._NetBridge()

    def tearDown(self):
        host._do_http = self.orig

    def test_req_dict_shape_and_params(self):
        r = self.net.req(
            "https://x.test/list",
            {"params": {"pg": 1, "tag": ["a", "b"], "skip": None},
             "headers": {"X-A": "1"}, "timeout": 5000},
        )
        self.assertEqual(r["code"], 200)
        self.assertEqual(r["content"], "hello")
        self.assertEqual(r["contentType"], "text/html")
        self.assertNotIn("error", r)
        call = self.fake.calls[-1]
        self.assertIn("pg=1", call["url"])
        self.assertIn("tag=a", call["url"])
        self.assertIn("tag=b", call["url"])
        self.assertNotIn("skip", call["url"])
        self.assertEqual(call["timeout"], 5.0)

    def test_req_error_field(self):
        r = self.net.req("https://x.test/fail")
        self.assertIn("boom", r["error"])
        self.assertEqual(r["code"], 0)

    def test_json_raises_and_parses(self):
        self.assertEqual(self.net.json("https://x.test/json"), {"ok": True, "n": 3})
        with self.assertRaises(RuntimeError):
            self.net.json("https://x.test/fail")

    def test_post_forms(self):
        self.net.req("https://x.test/p",
                     {"method": "POST", "postType": "form",
                      "data": {"a": " 1 ", "b": 2}})
        call = self.fake.calls[-1]
        self.assertEqual(call["data"], b"a=1&b=2")
        self.assertIn("application/x-www-form-urlencoded",
                      call["headers"]["Content-Type"])
        self.net.req("https://x.test/p", {"method": "POST", "data": {"a": 1}})
        call = self.fake.calls[-1]
        self.assertEqual(json.loads(call["data"]), {"a": 1})
        self.assertEqual(call["headers"]["Content-Type"], "application/json")
        self.net.req("https://x.test/p",
                     {"method": "POST", "body": [0, 127, 255], "buffer": 3})
        self.assertEqual(self.fake.calls[-1]["data"], b"\x00\x7f\xff")

    def test_buffer_modes_keep_raw_bytes(self):
        self.assertEqual(
            self.net.req("https://x.test/bin", {"buffer": 3})["content"],
            b"\x00\x7f\x80\xff",
        )
        self.assertEqual(
            self.net.req("https://x.test/bin", {"buffer": 1})["content"],
            [0, 127, 128, 255],
        )
        import base64
        self.assertEqual(
            base64.b64decode(
                self.net.req("https://x.test/bin", {"buffer": 2})["content"]
            ),
            b"\x00\x7f\x80\xff",
        )

    def test_redirect_off(self):
        r = self.net.req("https://x.test/redir", {"redirect": 0})
        self.assertEqual(r["code"], 302)
        self.assertFalse(self.fake.calls[-1]["redirect"])

    def test_cookie_session_isolation(self):
        self.net.req("https://x.test/cookie", {"cookie": True})
        self.assertEqual(self.net.getCookie("https://x.test/"), "sid=abc")
        self.net.req("https://x.test/list", {"cookie": True})
        self.assertEqual(self.fake.calls[-1]["headers"].get("Cookie"), "sid=abc")
        with self.net.session() as session:
            self.assertEqual(session.getCookie("https://x.test/"), "")
            session.setCookie("https://x.test/", "sid=zzz")
            self.assertEqual(session.getCookie("https://x.test/"), "sid=zzz")
        self.assertEqual(self.net.getCookie("https://x.test/"), "sid=abc")
        self.net.setCookie("https://x.test/", "sid=; Max-Age=0")
        self.assertEqual(self.net.getCookie("https://x.test/"), "")

    def test_batch_map_sleep(self):
        rows = self.net.batch(
            [{"url": "https://x.test/a"}, {"url": "https://x.test/json"}], 2
        )
        self.assertEqual([r["code"] for r in rows], [200, 200])
        self.assertEqual(
            self.net.map([1, 2, 3], lambda item, index: item + index, 2),
            [1, 3, 5],
        )
        self.net.sleep(1)

    def test_cached_peek_clear(self):
        calls = []
        loader = lambda: calls.append(1) or {"v": len(calls)}
        self.assertEqual(
            self.net.cached("k", {"ttl": 60000, "stale": False}, loader),
            {"v": 1},
        )
        self.assertEqual(
            self.net.cached("k", {"ttl": 60000, "stale": False}, loader),
            {"v": 1},
        )
        self.assertEqual(self.net.peek("k"), {"v": 1})
        self.assertEqual(
            json.loads(self.net.cachedText("k", {"ttl": 60000}, loader)),
            {"v": 1},
        )
        self.net.clearCache("k")
        self.assertIsNone(self.net.peek("k"))

    def test_stream_and_download(self):
        with self.net.openStream("https://x.test/bin") as reader:
            self.assertEqual(reader.read(2), b"\x00\x7f")
            self.assertEqual(reader.read(99), b"\x80\xff")
            self.assertIsNone(reader.read(1))
        joined = self.net.stream(iter([b"ab", bytearray(b"cd")]))
        self.assertEqual(joined, b"abcd")
        forwarded = self.net.stream("https://x.test/bin")
        self.assertEqual(forwarded["code"], 200)
        self.assertEqual(forwarded["stream"], b"\x00\x7f\x80\xff")
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "sub", "f.bin")
            self.assertTrue(self.net.download("https://x.test/bin", path))
            with open(path, "rb") as handle:
                self.assertEqual(handle.read(), b"\x00\x7f\x80\xff")


SPIDER_SRC = '''
try:
    from base.spider import BaseSpider
except Exception:
    class BaseSpider:
        pass


class Spider(BaseSpider):
    def __init__(self):
        self.net = None

    def getName(self):
        return "nettest"

    def init(self, extend=""):
        self.local.set("seen", {"ext": extend})

    def homeContent(self, filter=False):
        return {"class": [{"type_id": "1", "type_name": "全部"}], "list": []}

    def homeVideoContent(self):
        return {"list": []}

    def categoryContent(self, tid, pg, filter=False, extend=None):
        data = self.net.json("https://x.test/json")
        text = self.net.req("https://x.test/list")["content"]
        return {"list": [{"vod_id": "1", "vod_name": text,
                          "vod_pic": self.proxyUrl({"id": "a+b"}),
                          "vod_remarks": str(data["n"])}],
                "page": pg, "pagecount": 1}

    def detailContent(self, ids):
        return {"list": [{"vod_id": ids[0], "vod_name": "t",
                          "vod_play_from": "s", "vod_play_url": "1$1"}]}

    def searchContent(self, key, quick=False, pg="1"):
        return {"list": []}

    def playerContent(self, flag, id, vipFlags=None):
        return {"parse": 0, "url": "https://x.test/v.m3u8", "header": {}}

    def proxy(self, params):
        return [200, "text/plain", "proxied:" + params.get("id", ""), {}]
'''


class SpiderInjectionTest(unittest.TestCase):
    def setUp(self):
        self.fake = FakeHttp()
        self.orig = host._do_http
        host._do_http = self.fake
        self.tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.tmp.name, "one.py")
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write(SPIDER_SRC)

    def tearDown(self):
        host.dispose_all()
        host._do_http = self.orig
        self.tmp.cleanup()

    def call(self, request):
        raw = host.handle(self.path, json.dumps(request))
        return json.loads(raw)

    def test_catalog_with_injected_net(self):
        result = self.call(
            {"action": "catalog", "category": "1", "page": 1,
             "siteKey": "seed_one"}
        )
        self.assertTrue(result["ok"], result)
        item = result["data"]["list"][0]
        self.assertEqual(item["vod_name"], "hello")
        self.assertEqual(item["vod_remarks"], "3")
        self.assertTrue(item["vod_pic"].startswith("proxy://"))
        self.assertIn("siteKey=seed_one", item["vod_pic"])
        self.assertIn("id=a%2Bb", item["vod_pic"])

    def test_proxy_new_name_dispatch(self):
        self.call({"action": "categories", "siteKey": "seed_one"})
        result = self.call(
            {"action": "proxy", "param": {"id": "9", "siteKey": "seed_one"}}
        )
        self.assertTrue(result["ok"], result)
        import base64
        body = base64.b64decode(result["data"]["bodyBase64"]).decode()
        self.assertEqual(body, "proxied:9")


if __name__ == "__main__":
    unittest.main()
