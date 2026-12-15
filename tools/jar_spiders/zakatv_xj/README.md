# 内置香蕉视频（zakatv.jar / ZakaXjAmns）

内置站 `jar:zakatv:ZakaXj`（🔞香蕉视频）、`jar:zakatv:zakaxj`
（🍌香蕉视频┃免登入直取）、`jar:zakatv:xj2`（🔞香蕉视频免登入）
共用本类；H5 版是另一个类 `ZakaXjH5Amns`，不在本目录。

2026-12-15 用户截图播放失败定根修复（源码自 jar 反编译后改）：
真网实证 API 活着（getGlobalData retcode 0、截图同片 vodid 87330
reqplay 回 m3u8），失败在取流单次空回与字段形态：

1. `actor_tags` 是 JSONArray，旧代码 optString 成 `"[]"` 塞进
vod_actor，详情页显「主演：[]」「」；现解析 tagname 拼接。
2. playerContent 旧代码只打一次 reqplay，retcode=6（游客限额按
IP 计）或瞬时失败就回空 url，壳报播放失败；现旋转
X-Forwarded-For 重试 3 次（含一次不带 XFF），认 httpurls
兜底，全失败退列表缓存的 preview_url 预览流。
3. ensureBase 先置 ready 再探域名，默认域名在用户网络不通时
整场钉死；现 call 失败清 ready 重新发现一次再重试。

壳侧同批：parseTvboxPlay 认 JSON 字符串形态 header（H5 版回
字符串头，旧解析整批丢、CDN 拒播），parseTvboxDetail 把
`[]`/数组串扩展字段归一，不再显 []。

## 文件

- `src/`：交付源码（ZakaXjAmns.java）
- `stubs/`：编译期 stub（Spider 基类），不进 dex
- `selftest/`：actorNames/playUrlOf 自测（含递归 org.json）
- `build.sh`：编译 → d8 classes134.dex → baksmali 摘旧类 →
重打包 assets/jars/zakatv.jar → 同步 MD5 指纹。合 jar 后必跑
`flutter test test/jar_builtin_test.dart`。

## 自测

```bash
export JAVA_HOME=$HOME/workspace/tools/jdk-21.0.13+9
export PATH=$JAVA_HOME/bin:$PATH
ANDROID_JAR=$HOME/workspace/tools/android-sdk/platforms/android-35/android.jar
javac --release 8 -encoding UTF-8 -cp "$ANDROID_JAR" -d ~/workspace/.tmp_muse/xj_selftest \
stubs/com/github/catvod/crawler/Spider.java \
selftest/org/json/JSONObject.java selftest/org/json/JSONArray.java \
src/com/github/catvod/spider/ZakaXjAmns.java selftest/SelfTest.java
java -cp ~/workspace/.tmp_muse/xj_selftest:$ANDROID_JAR SelfTest
```
