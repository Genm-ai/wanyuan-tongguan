#!/usr/bin/env python3
"""女优库远程读取分片生成（2026-12-15 用户令：加载和读取远程
数据库都加上）。

从同一份 slim 库切分片，与整包加载同源同版：合库更新在线库
时跑本脚本，把输出目录整份推到插件市场仓 actress-remote/，
壳侧 ActressDbRemoteClient 按 manifest 拉命中分片远程读，
不下整包。桶算法 FNV-1a 与 Dart 侧逐字一致，改桶数两边同改。

用法: actress_remote_shards.py <slim.db> <输出目录>
"""
import gzip
import hashlib
import json
import os
import sqlite3
import sys
from collections import defaultdict

WORK_BUCKETS = 128
ACTRESS_BUCKETS = 64


def bucket_of(key: str, buckets: int) -> int:
    h = 0x811C9DC5
    for byte in key.encode("utf-8"):
        h ^= byte
        h = (h * 0x01000193) & 0xFFFFFFFF
    return h % buckets


def write_shard(out_dir: str, rel: str, payload) -> dict:
    raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
    blob = gzip.compress(raw, compresslevel=9, mtime=0)
    path = os.path.join(out_dir, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(blob)
    return {
        "file": rel,
        "sha256": hashlib.sha256(blob).hexdigest(),
        "size": len(blob),
        "count": len(payload),
    }


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    db_path, out_dir = sys.argv[1], sys.argv[2]
    db = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    meta = dict(db.execute("SELECT key, value FROM schema_meta"))
    version = meta.get("library_version", "")
    if not version:
        print("schema_meta 缺 library_version，停")
        return 1

    play_urls = defaultdict(list)
    for vod_id, url, play_from in db.execute(
        "SELECT vod_id, play_url, play_from FROM video_play_urls "
        "ORDER BY vod_id, play_url"
    ):
        play_urls[vod_id].append([url or "", play_from or ""])

    actress_names = defaultdict(list)
    actress_works = defaultdict(list)
    works = {}
    for vod_id, title, pic, category, tags, stills in db.execute(
        "SELECT vod_id, title, pic_url, category, tags, stills FROM videos"
    ):
        works[vod_id] = [vod_id, title or "", pic or "", category or "",
                         tags or "", stills or ""]
    for vod_id, cate_id in db.execute(
        "SELECT vod_id, cate_id FROM video_actress"
    ):
        if vod_id in works:
            actress_works[cate_id].append(works[vod_id][:4])
    name_of = {}
    roster = []
    counts = {cate_id: len(rows) for cate_id, rows in actress_works.items()}
    for cate_id, name, avatar in db.execute(
        "SELECT cate_id, name, avatar FROM actresses"
    ):
        name_of[cate_id] = name or ""
        roster.append([cate_id, name or "", avatar or "",
                       counts.get(cate_id, 0)])
    for vod_id, cate_id in db.execute(
        "SELECT vod_id, cate_id FROM video_actress"
    ):
        name = name_of.get(cate_id, "")
        if name and name not in actress_names[vod_id]:
            actress_names[vod_id].append(name)

    os.makedirs(out_dir, exist_ok=True)
    manifest = {
        "format": "actress_remote_shards",
        "version": version,
        "counts": {
            "works": len(works),
            "actresses": len(roster),
            "playUrls": sum(len(v) for v in play_urls.values()),
        },
        "categories": [
            {"name": name or "", "count": count}
            for name, count in db.execute(
                "SELECT category, COUNT(*) FROM videos "
                "GROUP BY category ORDER BY COUNT(*) DESC"
            )
        ],
        "roster": write_shard(out_dir, "roster.json.gz", roster),
        "workShards": {},
        "actressShards": {},
    }

    work_buckets = defaultdict(list)
    for vod_id, row in works.items():
        full = row + ["|".join(actress_names.get(vod_id, [])),
                      play_urls.get(vod_id, [])]
        work_buckets[bucket_of(vod_id, WORK_BUCKETS)].append(full)
    for bucket, rows in sorted(work_buckets.items()):
        rows.sort(key=lambda r: r[0])
        manifest["workShards"][str(bucket)] = write_shard(
            out_dir, f"works/{bucket}.json.gz", rows)

    # 大女优（素人 19 万部级）单独拆子分片按页拉，不许一桶
    # 十几 MB；普通女优进哈希桶。
    manifest["actressLarge"] = {}
    actress_buckets = defaultdict(dict)
    for cate_id, rows in actress_works.items():
        rows.sort(key=lambda r: r[0], reverse=True)
        if len(rows) > 5000:
            tag = hashlib.md5(cate_id.encode()).hexdigest()[:12]
            refs = []
            for index in range(0, len(rows), 2000):
                refs.append(write_shard(
                    out_dir,
                    f"actress/large-{tag}-{index // 2000}.json.gz",
                    rows[index:index + 2000],
                ))
            manifest["actressLarge"][cate_id] = {
                "count": len(rows), "shards": refs}
        else:
            actress_buckets[bucket_of(cate_id, ACTRESS_BUCKETS)][cate_id] = rows
    for bucket, mapping in sorted(actress_buckets.items()):
        manifest["actressShards"][str(bucket)] = write_shard(
            out_dir, f"actress/{bucket}.json.gz", mapping)

    with open(os.path.join(out_dir, "manifest.json"), "w") as f:
        json.dump(manifest, f, ensure_ascii=False, separators=(",", ":"))
    total = sum(
        os.path.getsize(os.path.join(root, name))
        for root, _, names in os.walk(out_dir) for name in names
    )
    print(f"version={version} works={len(works)} actresses={len(roster)} "
          f"shards={len(manifest['workShards']) + len(manifest['actressShards']) + 1} "
          f"total_bytes={total}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
