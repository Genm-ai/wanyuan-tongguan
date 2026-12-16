#!/usr/bin/env python3
"""内置站点热更新清单发布（双版共用一套内置站点）。

内置站点库是随包资产，热补丁（libapp.so）带不了资产，修
站点此前只能等整包。本脚本把 assets/site_library 的
site_library.sql.gz + roster.json 成套发到公开仓
fanren-apk-plugins：Release 资产 builtin-sites-<version> +
builtin-sites/manifest.json 清单条目。壳内
BuiltinSiteUpdateService 自动查清单、下载验大小/SHA-256/
站点库签名/名单对平后原子落盘顶替随包资产，当场生效，
不用重装、不用重启。

用法（令牌只经环境变量临时用，不落盘不打印）：
  GH_TOKEN=... python3 scripts/publish_builtin_sites.py \
      --notes "51站域名迁移/超时修复" \
      --max-shell-version-code 202612138
  --version 缺省用当前日期时分（如 202612161030），只认
  比已装大的；--dry-run 只验库+算清单条目不上传。

--max-shell-version-code 挡整包升级后旧热库倒退覆盖新
随包库：发新整包时随包已含更新站点，旧条目自动失效；
下一套热更新再发新条目并抬上限。0=不限（慎用）。
"""
import argparse
import base64
import hashlib
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

REPO = "hoyittvggfh45/fanren-apk-plugins"
MANIFEST_PATH = "builtin-sites/manifest.json"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def api(token, method, url, data=None, ctype="application/json"):
    req = urllib.request.Request(url, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("User-Agent", "hongmeng-builtin-sites")
    body = None
    if data is not None:
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        req.add_header("Content-Type", ctype)
    try:
        with urllib.request.urlopen(req, body, timeout=180) as resp:
            raw = resp.read()
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as err:
        raw = err.read()
        try:
            return err.code, json.loads(raw) if raw else {}
        except Exception:
            return err.code, {"raw": raw[:200].decode(errors="ignore")}


def file_entry(data, url=None):
    entry = {"sha256": hashlib.sha256(data).hexdigest(), "size": len(data)}
    if url:
        entry = {"url": url, **entry}
    return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, default=0,
                        help="单调递增版本号，缺省日期时分")
    parser.add_argument("--sql", default=os.path.join(
        ROOT, "assets/site_library/site_library.sql.gz"))
    parser.add_argument("--roster", default=os.path.join(
        ROOT, "assets/site_library/roster.json"))
    parser.add_argument("--notes", default="")
    parser.add_argument("--min-shell-version-code", type=int, default=0)
    parser.add_argument("--max-shell-version-code", type=int, default=0)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    version = args.version or int(
        datetime.now(timezone.utc).strftime("%Y%m%d%H%M"))
    # 发布前先验站点库签名/哈希/站数（与壳内验签同口径），
    # 坏库不许上清单——壳侧装前还会再验一遍。
    verify = subprocess.run(
        [sys.executable,
         os.path.join(ROOT, "scripts/verify_site_library.py"), args.sql],
        capture_output=True, text=True)
    print(verify.stdout.strip())
    if verify.returncode != 0:
        sys.exit("站点库复验不过，不发布")

    sql_data = open(args.sql, "rb").read()
    roster_data = open(args.roster, "rb").read()
    roster = json.loads(roster_data)
    stations = roster.get("stations", [])
    station_count = len(stations)
    if station_count <= 0:
        sys.exit("名单为空，不发布")

    entry = {
        "version": version,
        "stationCount": station_count,
        "notes": args.notes,
        "publishedAt": datetime.now(timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%SZ"),
        "minShellVersionCode": args.min_shell_version_code,
        "maxShellVersionCode": args.max_shell_version_code,
        "sql": file_entry(sql_data),
        "roster": file_entry(roster_data),
    }
    if args.dry_run:
        print(json.dumps(entry, ensure_ascii=False, indent=2))
        return

    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not token:
        sys.exit("缺 GH_TOKEN/GITHUB_TOKEN 环境变量（令牌不落盘）")

    tag = f"builtin-sites-{version}"
    status, rel = api(token, "GET",
                      f"https://api.github.com/repos/{REPO}/releases/tags/{tag}")
    if status == 404:
        status, rel = api(token, "POST",
                          f"https://api.github.com/repos/{REPO}/releases", {
                              "tag_name": tag,
                              "name": f"内置站点热更新 {version}（{station_count} 站）",
                              "body": args.notes or f"内置站点 {station_count} 站",
                              "draft": False,
                              "prerelease": False,
                          })
    assert status in (200, 201), f"release: {status} {rel.get('message')}"
    for name, data, key in (
            ("site_library.sql.gz", sql_data, "sql"),
            ("roster.json", roster_data, "roster")):
        for asset in rel.get("assets", []):
            if asset["name"] == name:
                api(token, "DELETE",
                    f"https://api.github.com/repos/{REPO}/releases/assets/{asset['id']}")
        upload = rel["upload_url"].split("{")[0] + f"?name={name}"
        status, asset = api(token, "POST", upload, data,
                            "application/octet-stream")
        assert status == 201, f"upload {name}: {status} {asset.get('message')}"
        entry[key] = file_entry(data, asset["browser_download_url"])
        print(f"{tag} {name} {asset['size']}B {entry[key]['url']}")

    url = f"https://api.github.com/repos/{REPO}/contents/{MANIFEST_PATH}"
    status, cur = api(token, "GET", url + "?ref=main")
    manifest = {"version": 1, "updates": []}
    sha = None
    if status == 200:
        sha = cur["sha"]
        manifest = json.loads(base64.b64decode(cur["content"]))
    updates = [u for u in manifest.get("updates", [])
               if u.get("version") != version]
    updates.append(entry)
    updates.sort(key=lambda u: u.get("version", 0))
    manifest = {"version": 1, "updates": updates}
    body = {
        "message": f"builtin-sites: 内置站点热更新 {version}（{station_count} 站）",
        "content": base64.b64encode(
            json.dumps(manifest, ensure_ascii=False, indent=2).encode()
        ).decode(),
        "branch": "main",
    }
    if sha:
        body["sha"] = sha
    status, res = api(token, "PUT", url, body)
    assert status in (200, 201), f"manifest put: {status} {res.get('message')}"
    print(f"manifest committed {res['commit']['sha'][:9]} updates={len(updates)}")
    try:
        urllib.request.urlopen(
            f"https://purge.jsdelivr.net/gh/{REPO}@main/{MANIFEST_PATH}",
            timeout=30).read()
        print("jsdelivr purge ok")
    except Exception as err:
        print(f"jsdelivr purge failed (non-fatal): {err}")


if __name__ == "__main__":
    main()
