package com.github.catvod.spider;

import android.content.Context;
import com.github.catvod.crawler.Spider;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.zip.GZIPInputStream;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * 香蕉视频（jar:zakatv:ZakaXj / zakaxj / xj2 共用本类）。
 * 2026-12-15 播放失败修复（源码自 jar 反编译后改）：
 * 1. actor_tags 是 JSONArray，旧代码 optString 后成 "[]" 塞进
 *    vod_actor，详情页显「主演：[]」；现解析 tagname 拼接，空不写。
 * 2. playerContent 旧代码只打一次 reqplay，retcode=6（游客限额）
 *    或瞬时失败就回空 url，壳报播放失败；现旋转 X-Forwarded-For
 *    重试 3 次（含一次不带 XFF），认 httpurls 兜底，全失败再退
 *    列表缓存里的 preview_url 预览流，不再空手而归。
 * 3. ensureBase 旧代码先把 baseReady 置真再探域名，默认域名在
 *    用户网络下不通时整场会话钉死在死域名；现 call 失败时清掉
 *    ready 重新发现一次再重试。
 */
public class ZakaXjAmns extends Spider {
    private static final String DEFAULT_BASE = "https://rbjk2xj61ip3.025vslo7kf.com";
    private static final String[] DISCOVER_DOMAINS = {"ios.bxguwen.com", "025vslo7kf.com", "5usaoh4t88.com", "xzjgz.com", "hm789.top"};
    private static final String UA = "Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";
    private String baseUrl = null;
    private boolean baseReady = false;
    private final Map<String, JSONObject> cache = new HashMap();

    @Override // com.github.catvod.crawler.Spider
    public void init(Context context, String str) throws Exception {
        String strTrim;
        if (str == null) {
            strTrim = "";
        } else {
            try {
                strTrim = str.trim();
            } catch (Exception e) {
                return;
            }
        }
        if (strTrim.startsWith("{")) {
            String strTrim2 = new JSONObject(strTrim).optString("host", "").trim();
            while (strTrim2.endsWith("/")) {
                strTrim2 = strTrim2.substring(0, strTrim2.length() - 1);
            }
            if (!strTrim2.isEmpty()) {
                if (!strTrim2.startsWith("http")) {
                    strTrim2 = "https://" + strTrim2;
                }
                synchronized (this) {
                    this.baseUrl = strTrim2;
                    this.baseReady = true;
                }
            }
        }
    }

    @Override // com.github.catvod.crawler.Spider
    public String getName() {
        return "香蕉视频";
    }

    @Override // com.github.catvod.crawler.Spider
    public void destroy() {
    }

    private static String randSub() {
        Random random = new Random();
        StringBuilder sb = new StringBuilder(12);
        for (int i = 0; i < 12; i++) {
            sb.append("abcdefghijklmnopqrstuvwxyz0123456789".charAt(random.nextInt("abcdefghijklmnopqrstuvwxyz0123456789".length())));
        }
        return sb.toString();
    }

    private static String randIP() {
        Random random = new Random();
        return (random.nextInt(254) + 1) + "." + random.nextInt(256) + "." + random.nextInt(256) + "." + random.nextInt(256);
    }

    private synchronized String ensureBase() {
        JSONObject jSONObjectHttpGetJson = null;
        if (this.baseReady && this.baseUrl != null) {
            return this.baseUrl;
        }
        this.baseReady = true;
        this.baseUrl = DEFAULT_BASE;
        int i = -1;
        try {
            JSONObject jSONObjectHttpGetJson2 = httpGetJson("https://rbjk2xj61ip3.025vslo7kf.com/getGlobalData", null, 15000);
            if (jSONObjectHttpGetJson2 != null && jSONObjectHttpGetJson2.optInt("retcode", -1) == 0) {
                return this.baseUrl;
            }
        } catch (Exception e) {
        }
        for (String str : DISCOVER_DOMAINS) {
            for (int i2 = 0; i2 < 3; i2++) {
                String string = (str.contains("ios") ? new StringBuilder().append("https://").append(str) : new StringBuilder().append("https://").append(randSub()).append(".").append(str)).toString();
                try {
                    jSONObjectHttpGetJson = httpGetJson(string + "/getGlobalData", null, 15000);
                } catch (Exception e2) {
                }
                if (jSONObjectHttpGetJson != null && jSONObjectHttpGetJson.optInt("retcode", i) == 0) {
                    this.baseUrl = string;
                    return this.baseUrl;
                }
            }
        }
        return this.baseUrl;
    }

    private static byte[] readAll(InputStream inputStream) throws Exception {
        ByteArrayOutputStream byteArrayOutputStream = new ByteArrayOutputStream();
        byte[] bArr = new byte[8192];
        while (true) {
            int i = inputStream.read(bArr);
            if (i <= 0) {
                return byteArrayOutputStream.toByteArray();
            }
            byteArrayOutputStream.write(bArr, 0, i);
        }
    }

    private JSONObject httpGetJson(String str, Map<String, String> map, int i) throws Exception {
        HttpURLConnection httpURLConnection = (HttpURLConnection) new URL(str).openConnection();
        httpURLConnection.setConnectTimeout(i);
        httpURLConnection.setReadTimeout(i);
        httpURLConnection.setRequestProperty("User-Agent", UA);
        if (map != null) {
            for (Map.Entry<String, String> entry : map.entrySet()) {
                httpURLConnection.setRequestProperty(entry.getKey(), entry.getValue());
            }
        }
        int responseCode = httpURLConnection.getResponseCode();
        if (responseCode != 200) {
            throw new Exception("http " + responseCode);
        }
        byte[] all = readAll(httpURLConnection.getInputStream());
        String headerField = httpURLConnection.getHeaderField("Content-Encoding");
        if (headerField != null && headerField.contains("gzip")) {
            all = readAll(new GZIPInputStream(new ByteArrayInputStream(all)));
        }
        return new JSONObject(new String(all, StandardCharsets.UTF_8));
    }

    private JSONObject call(String str, Map<String, String> map) throws Exception {
        try {
            return httpGetJson(ensureBase() + str, map, 20000);
        } catch (Exception e) {
            // 当前域名在用户网络下不通（ensureBase 先置 ready 钉死）：
            // 清掉 ready 重新发现一次再打，仍失败才抛。
            synchronized (this) {
                this.baseReady = false;
                this.baseUrl = null;
            }
            return httpGetJson(ensureBase() + str, map, 20000);
        }
    }

    private static boolean isPaid(JSONObject jSONObject) {
        return jSONObject != null && "1".equals(jSONObject.optString("isvip", ""));
    }

    private JSONObject card(JSONObject jSONObject, boolean z) throws JSONException {
        String strOptString = jSONObject.optString("vodid", "");
        String strOptString2 = jSONObject.optString("title", "");
        if (strOptString.isEmpty() || strOptString2.isEmpty()) {
            return null;
        }
        boolean zIsPaid = isPaid(jSONObject);
        if (zIsPaid && !z) {
            return null;
        }
        String strOptString3 = zIsPaid ? "付费" : jSONObject.optString("catename", "");
        if (strOptString3.isEmpty() && !zIsPaid) {
            strOptString3 = jSONObject.optString("definition", "");
        }
        JSONObject jSONObject2 = new JSONObject();
        jSONObject2.put("vod_id", strOptString);
        jSONObject2.put("vod_name", strOptString2);
        jSONObject2.put("vod_pic", jSONObject.optString("coverpic", ""));
        jSONObject2.put("vod_remarks", strOptString3);
        jSONObject2.put("type_name", jSONObject.optString("catename", ""));
        jSONObject2.put("vod_content", jSONObject.optString("intro", ""));
        synchronized (this.cache) {
            this.cache.put(strOptString, jSONObject);
        }
        return jSONObject2;
    }

    private JSONArray cards(JSONArray jSONArray) throws JSONException {
        JSONArray jSONArray2 = new JSONArray();
        ArrayList arrayList = new ArrayList();
        if (jSONArray != null) {
            for (int i = 0; i < jSONArray.length(); i++) {
                JSONObject jSONObjectOptJSONObject = jSONArray.optJSONObject(i);
                if (jSONObjectOptJSONObject != null) {
                    arrayList.add(jSONObjectOptJSONObject);
                }
            }
        }
        HashSet hashSet = new HashSet();
        Iterator it = arrayList.iterator();
        while (it.hasNext()) {
            JSONObject jSONObjectCard = card((JSONObject) it.next(), false);
            if (jSONObjectCard != null && hashSet.add(jSONObjectCard.optString("vod_id"))) {
                jSONArray2.put(jSONObjectCard);
            }
        }
        if (jSONArray2.length() == 0) {
            Iterator it2 = arrayList.iterator();
            while (it2.hasNext()) {
                JSONObject jSONObjectCard2 = card((JSONObject) it2.next(), true);
                if (jSONObjectCard2 != null && hashSet.add(jSONObjectCard2.optString("vod_id"))) {
                    jSONArray2.put(jSONObjectCard2);
                }
            }
        }
        return jSONArray2;
    }

    private int normPg(String str) throws NumberFormatException {
        try {
            int i = Integer.parseInt(str);
            if (i < 1) {
                return 1;
            }
            return i;
        } catch (Exception e) {
            return 1;
        }
    }

    private JSONArray classes() throws JSONException {
        JSONArray jSONArray = new JSONArray();
        String[][] strArr = {new String[]{"home:latestrows", "首页·最新视频"}, new String[]{"home:likerows", "首页·猜你喜欢"}, new String[]{"home:a_vodrows", "首页·偷拍自拍"}, new String[]{"home:b_vodrows", "首页·成人动漫"}, new String[]{"home:c_vodrows", "首页·经典伦理"}, new String[]{"home:d_vodrows", "首页·中文字幕"}, new String[]{"home:tagvodrows", "首页·不雅视频"}, new String[]{"home:hotrows", "首页·热片视频"}, new String[]{"vod:recommend", "榜单·推荐"}, new String[]{"vod:hot", "榜单·热点"}, new String[]{"vod:latest", "榜单·最新"}, new String[]{"specials", "专题"}, new String[]{"mini:topzan", "短视频·点赞榜"}, new String[]{"mini:topcomment", "短视频·评论榜"}, new String[]{"mini:topplay", "短视频·播放榜"}, new String[]{"mini:topnew", "短视频·最新榜"}, new String[]{"mini:topcoin", "短视频·投币榜"}};
        for (int i = 0; i < 17; i++) {
            String[] strArr2 = strArr[i];
            JSONObject jSONObject = new JSONObject();
            jSONObject.put("type_id", strArr2[0]);
            jSONObject.put("type_name", strArr2[1]);
            jSONArray.put(jSONObject);
        }
        return jSONArray;
    }

    private JSONObject listObj(JSONArray jSONArray, int i) throws JSONException {
        JSONObject jSONObject = new JSONObject();
        jSONObject.put("list", jSONArray);
        jSONObject.put("page", i);
        if (jSONArray.length() > 0) {
            i++;
        }
        jSONObject.put("pagecount", i);
        jSONObject.put("limit", 20);
        jSONObject.put("total", jSONArray.length());
        return jSONObject;
    }

    @Override // com.github.catvod.crawler.Spider
    public String homeContent(boolean z) throws Exception {
        JSONArray jSONArray;
        JSONObject jSONObject = new JSONObject();
        jSONObject.put("class", classes());
        jSONObject.put("filters", new JSONObject());
        new JSONArray();
        try {
            JSONObject jSONObjectOptJSONObject = call("/vod/recommend-0-0-0-0-0-0-0-0-0-1", null).optJSONObject("data");
            jSONArray = cards(jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray("vodrows") : null);
        } catch (Exception e) {
            jSONArray = new JSONArray();
        }
        jSONObject.put("list", jSONArray);
        return jSONObject.toString();
    }

    @Override // com.github.catvod.crawler.Spider
    public String homeVideoContent() throws Exception {
        try {
            JSONObject jSONObjectOptJSONObject = call("/vod/recommend-0-0-0-0-0-0-0-0-0-1", null).optJSONObject("data");
            return listObj(cards(jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray("vodrows") : null), 1).toString();
        } catch (Exception e) {
            JSONObject jSONObject = new JSONObject();
            jSONObject.put("list", new JSONArray());
            return jSONObject.toString();
        }
    }

    @Override // com.github.catvod.crawler.Spider
    public String categoryContent(String str, String str2, boolean z, HashMap<String, String> map) throws Exception {
        JSONArray jSONArrayOptJSONArray;
        int iNormPg = normPg(str2);
        if (str == null) {
            str = "";
        }
        try {
            if (str.startsWith("home:")) {
                if (iNormPg > 1) {
                    return listObj(new JSONArray(), iNormPg).toString();
                }
                JSONObject jSONObjectOptJSONObject = call("/index", null).optJSONObject("data");
                return listObj(cards(jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray(str.substring(5)) : null), iNormPg).toString();
            }
            if (str.startsWith("vod:")) {
                JSONObject jSONObjectOptJSONObject2 = call("/vod/" + str.substring(4) + "-0-0-0-0-0-0-0-0-0-" + iNormPg, null).optJSONObject("data");
                return listObj(cards(jSONObjectOptJSONObject2 != null ? jSONObjectOptJSONObject2.optJSONArray("vodrows") : null), iNormPg).toString();
            }
            if (str.equals("specials")) {
                if (iNormPg > 1) {
                    return listObj(new JSONArray(), iNormPg).toString();
                }
                JSONObject jSONObjectOptJSONObject3 = call("/special/listing-0-0-1", null).optJSONObject("data");
                JSONArray jSONArray = new JSONArray();
                if (jSONObjectOptJSONObject3 != null && (jSONArrayOptJSONArray = jSONObjectOptJSONObject3.optJSONArray("rows")) != null) {
                    for (int i = 0; i < jSONArrayOptJSONArray.length(); i++) {
                        JSONObject jSONObjectOptJSONObject4 = jSONArrayOptJSONArray.optJSONObject(i);
                        if (jSONObjectOptJSONObject4 != null) {
                            String strOptString = jSONObjectOptJSONObject4.optString("spid", "");
                            String strOptString2 = jSONObjectOptJSONObject4.optString("spname", "");
                            if (!strOptString.isEmpty() && !strOptString2.isEmpty()) {
                                JSONObject jSONObject = new JSONObject();
                                jSONObject.put("vod_id", "dir:special:" + strOptString);
                                jSONObject.put("vod_name", strOptString2);
                                jSONObject.put("vod_pic", jSONObjectOptJSONObject4.optString("coverpic", ""));
                                jSONObject.put("vod_remarks", jSONObjectOptJSONObject4.optString("itemcount", ""));
                                jSONObject.put("vod_tag", "folder");
                                jSONObject.put("type_name", "专题");
                                jSONArray.put(jSONObject);
                            }
                        }
                    }
                }
                return listObj(jSONArray, iNormPg).toString();
            }
            if (str.startsWith("mini:")) {
                JSONObject jSONObjectOptJSONObject5 = call("/minivod/" + str.substring(5) + "-0-0-0-0-0-0-0-0-0-0-" + iNormPg, null).optJSONObject("data");
                return listObj(cards(jSONObjectOptJSONObject5 != null ? jSONObjectOptJSONObject5.optJSONArray("vodrows") : null), iNormPg).toString();
            }
            if (str.startsWith("dir:actor:")) {
                return searchContent(str.substring(10), false, "1");
            }
            JSONObject jSONObjectOptJSONObject6 = call("/vod/recommend-0-0-0-0-0-0-0-0-0-" + iNormPg, null).optJSONObject("data");
            return listObj(cards(jSONObjectOptJSONObject6 != null ? jSONObjectOptJSONObject6.optJSONArray("vodrows") : null), iNormPg).toString();
        } catch (Exception e) {
            JSONObject jSONObject2 = new JSONObject();
            jSONObject2.put("list", new JSONArray());
            jSONObject2.put("page", iNormPg);
            jSONObject2.put("pagecount", iNormPg);
            jSONObject2.put("limit", 20);
            jSONObject2.put("total", 0);
            return jSONObject2.toString();
        }
    }

    private static String joinHash(List<String> parts) {
        StringBuilder sb = new StringBuilder();
        for (String part : parts) {
            if (sb.length() > 0) sb.append('#');
            sb.append(part);
        }
        return sb.toString();
    }

    private JSONObject findVideo(String str) {
        String[] strArr = {"/vod/recommend-0-0-0-0-0-0-0-0-0-1", "/vod/hot-0-0-0-0-0-0-0-0-0-1", "/vod/latest-0-0-0-0-0-0-0-0-0-1"};
        int i = 0;
        while (true) {
            if (i >= 3) {
                return null;
            }
            try {
                JSONObject jSONObjectOptJSONObject = call(strArr[i], null).optJSONObject("data");
                JSONArray jSONArrayOptJSONArray = jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray("vodrows") : null;
                if (jSONArrayOptJSONArray != null) {
                    for (int i2 = 0; i2 < jSONArrayOptJSONArray.length(); i2++) {
                        JSONObject jSONObjectOptJSONObject2 = jSONArrayOptJSONArray.optJSONObject(i2);
                        if (jSONObjectOptJSONObject2 != null && str.equals(jSONObjectOptJSONObject2.optString("vodid", ""))) {
                            return jSONObjectOptJSONObject2;
                        }
                    }
                }
            } catch (Exception e) {
            }
            i++;
        }
    }

    /** actor_tags 是 [{tagname:…}] 数组，拼成人话；空数组回空串。 */
    public static String actorNames(JSONObject row) {
        if (row == null) return "";
        JSONArray tags = row.optJSONArray("actor_tags");
        if (tags == null) {
            String raw = row.optString("actor_tags", "").trim();
            return ("[]".equals(raw) || "null".equals(raw)) ? "" : raw;
        }
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < tags.length(); i++) {
            JSONObject tag = tags.optJSONObject(i);
            String name = tag != null ? tag.optString("tagname", "").trim()
                    : tags.optString(i, "").trim();
            if (!name.isEmpty()) {
                if (sb.length() > 0) sb.append("、");
                sb.append(name);
            }
        }
        return sb.toString();
    }

    /** reqplay 回包取播放地址：httpurl 优先，httpurls 数组兜底。 */
    public static String playUrlOf(JSONObject resp) {
        if (resp == null || resp.optInt("retcode", -1) == 6) return "";
        JSONObject data = resp.optJSONObject("data");
        if (data == null) return "";
        String url = data.optString("httpurl", "").trim();
        if (!url.isEmpty()) return url;
        JSONArray urls = data.optJSONArray("httpurls");
        if (urls != null) {
            for (int i = 0; i < urls.length(); i++) {
                JSONObject item = urls.optJSONObject(i);
                String candidate = item != null
                        ? item.optString("httpurl", "").trim()
                        : urls.optString(i, "").trim();
                if (!candidate.isEmpty()) return candidate;
            }
        }
        return "";
    }

    @Override // com.github.catvod.crawler.Spider
    public String detailContent(List<String> list) throws Exception {
        JSONObject jSONObjectFindVideo;
        JSONArray jSONArray = new JSONArray();
        if (list == null) {
            list = new ArrayList<>();
        }
        for (String str : list) {
            if (str != null) {
                try {
                    int i = 0;
                    if (str.startsWith("dir:special:")) {
                        String strSubstring = str.substring(12);
                        JSONObject jSONObjectOptJSONObject = call("/special/detail/" + strSubstring, null).optJSONObject("data");
                        JSONObject jSONObjectOptJSONObject2 = jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONObject("row") : null;
                        if (jSONObjectOptJSONObject2 != null) {
                            strSubstring = jSONObjectOptJSONObject2.optString("spname", strSubstring);
                        }
                        String strOptString = jSONObjectOptJSONObject2 != null ? jSONObjectOptJSONObject2.optString("coverpic", "") : "";
                        String strOptString2 = jSONObjectOptJSONObject2 != null ? jSONObjectOptJSONObject2.optString("intro", "") : "";
                        JSONArray jSONArrayCards = cards(jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray("vodrows") : null);
                        ArrayList arrayList = new ArrayList();
                        while (i < jSONArrayCards.length()) {
                            JSONObject jSONObjectOptJSONObject3 = jSONArrayCards.optJSONObject(i);
                            if (jSONObjectOptJSONObject3 != null) {
                                arrayList.add(jSONObjectOptJSONObject3.optString("vod_name") + "$" + jSONObjectOptJSONObject3.optString("vod_id"));
                            }
                            i++;
                        }
                        JSONObject jSONObject = new JSONObject();
                        jSONObject.put("vod_id", str);
                        jSONObject.put("vod_name", strSubstring);
                        jSONObject.put("vod_pic", strOptString);
                        jSONObject.put("vod_content", strOptString2);
                        jSONObject.put("type_name", "专题");
                        jSONObject.put("vod_play_from", "香蕉视频");
                        jSONObject.put("vod_play_url", joinHash(arrayList));
                        jSONArray.put(jSONObject);
                    } else {
                        synchronized (this.cache) {
                            jSONObjectFindVideo = this.cache.get(str);
                        }
                        if (jSONObjectFindVideo == null) {
                            jSONObjectFindVideo = findVideo(str);
                        }
                        String strOptString3 = jSONObjectFindVideo != null ? jSONObjectFindVideo.optString("title", "") : "";
                        String strOptString4 = jSONObjectFindVideo != null ? jSONObjectFindVideo.optString("coverpic", "") : "";
                        String strOptString5 = jSONObjectFindVideo != null ? jSONObjectFindVideo.optString("catename", "") : "";
                        String strOptString6 = jSONObjectFindVideo != null ? jSONObjectFindVideo.optString("intro", "") : "";
                        if (strOptString3.isEmpty()) {
                            strOptString3 = "视频" + str;
                        }
                        if (jSONObjectFindVideo != null && isPaid(jSONObjectFindVideo)) {
                            i = 1;
                        }
                        JSONObject jSONObject2 = new JSONObject();
                        jSONObject2.put("vod_id", str);
                        jSONObject2.put("vod_name", strOptString3);
                        jSONObject2.put("vod_pic", strOptString4);
                        if (i != 0) {
                            strOptString5 = "付费";
                        }
                        jSONObject2.put("vod_remarks", strOptString5);
                        jSONObject2.put("vod_content", strOptString6);
                        if (jSONObjectFindVideo != null) {
                            String actors = actorNames(jSONObjectFindVideo);
                            if (!actors.isEmpty()) {
                                jSONObject2.put("vod_actor", actors);
                            }
                        }
                        jSONObject2.put("vod_play_from", "香蕉视频");
                        jSONObject2.put("vod_play_url", i != 0 ? "" : "正片$" + str);
                        jSONArray.put(jSONObject2);
                    }
                } catch (Exception e) {
                }
            }
        }
        JSONObject jSONObject3 = new JSONObject();
        jSONObject3.put("list", jSONArray);
        return jSONObject3.toString();
    }

    @Override // com.github.catvod.crawler.Spider
    public String searchContent(String str, boolean z) throws Exception {
        return searchContent(str, z, "1");
    }

    @Override // com.github.catvod.crawler.Spider
    public String searchContent(String str, boolean z, String str2) throws Exception {
        int iNormPg = normPg(str2);
        if (str == null) {
            str = "";
        }
        JSONArray jSONArray = new JSONArray();
        if (!str.isEmpty()) {
            try {
                JSONObject jSONObjectOptJSONObject = call("/search?page=" + iNormPg + "&wd=" + URLEncoder.encode(str, "UTF-8"), null).optJSONObject("data");
                JSONArray jSONArrayOptJSONArray = jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray("vodrows") : null;
                if (jSONArrayOptJSONArray == null || jSONArrayOptJSONArray.length() == 0) {
                    jSONArrayOptJSONArray = jSONObjectOptJSONObject != null ? jSONObjectOptJSONObject.optJSONArray("hotrows") : null;
                }
                jSONArray = cards(jSONArrayOptJSONArray);
            } catch (Exception e) {
                jSONArray = new JSONArray();
            }
        }
        JSONObject jSONObject = new JSONObject();
        jSONObject.put("list", jSONArray);
        jSONObject.put("page", iNormPg);
        jSONObject.put("pagecount", iNormPg);
        jSONObject.put("limit", 20);
        jSONObject.put("total", jSONArray.length());
        return jSONObject.toString();
    }

    @Override // com.github.catvod.crawler.Spider
    public String playerContent(String str, String str2, List<String> list) throws Exception {
        String strOptString = "";
        if (str2 == null) {
            str2 = "";
        }
        if (str2.contains("$")) {
            str2 = str2.substring(str2.indexOf(36) + 1);
        }
        JSONObject jSONObject = new JSONObject();
        jSONObject.put("User-Agent", UA);
        jSONObject.put("Referer", ensureBase() + "/");
        JSONObject jSONObject2 = new JSONObject();
        jSONObject2.put("parse", 0);
        jSONObject2.put("playUrl", "");
        jSONObject2.put("header", jSONObject);
        if (str == null) {
            str = "";
        }
        jSONObject2.put("flag", str);
        if (str2.startsWith("http")) {
            jSONObject2.put("url", str2);
            return jSONObject2.toString();
        }
        // 游客限额按 IP 计（retcode=6）：旋转 XFF 重试，最后一次不带
        // XFF 用真实 IP；三次都拿不到再退列表缓存的 preview_url，
        // 不回空 url 让壳报播放失败。
        for (int attempt = 0; attempt < 3 && strOptString.isEmpty(); attempt++) {
            try {
                HashMap map = new HashMap();
                if (attempt < 2) {
                    map.put("X-Forwarded-For", randIP());
                }
                strOptString = playUrlOf(call("/vod/reqplay/" + str2, map));
            } catch (Exception e) {
            }
        }
        if (strOptString.isEmpty()) {
            synchronized (this.cache) {
                JSONObject cached = this.cache.get(str2);
                if (cached != null) {
                    strOptString = cached.optString("preview_url", "").trim();
                }
            }
        }
        jSONObject2.put("url", strOptString);
        return jSONObject2.toString();
    }

    @Override // com.github.catvod.crawler.Spider
    public Object[] proxy(Map<String, String> map) {
        try {
            if (map == null) {
                return new Object[]{404, "text/plain", new ByteArrayInputStream(new byte[0])};
            }
            String str = map.get("u");
            if (str == null || str.isEmpty()) {
                str = map.get("url");
            }
            if (str != null && !str.isEmpty()) {
                HttpURLConnection httpURLConnection = (HttpURLConnection) new URL(str).openConnection();
                httpURLConnection.setConnectTimeout(20000);
                httpURLConnection.setReadTimeout(20000);
                httpURLConnection.setRequestProperty("User-Agent", UA);
                if (httpURLConnection.getResponseCode() != 200) {
                    return new Object[]{404, "text/plain", new ByteArrayInputStream(new byte[0])};
                }
                byte[] all = readAll(httpURLConnection.getInputStream());
                String lowerCase = str.split("\\?")[0].toLowerCase();
                String str2 = "application/octet-stream";
                if (lowerCase.endsWith(".m3u8")) {
                    str2 = "application/vnd.apple.mpegurl";
                } else if (lowerCase.endsWith(".jpg") || lowerCase.endsWith(".jpeg")) {
                    str2 = "image/jpeg";
                } else if (lowerCase.endsWith(".png")) {
                    str2 = "image/png";
                }
                return new Object[]{200, str2, new ByteArrayInputStream(all)};
            }
            return new Object[]{404, "text/plain", new ByteArrayInputStream(new byte[0])};
        } catch (Exception e) {
            return new Object[]{500, "text/plain", new ByteArrayInputStream(new byte[0])};
        }
    }

    public Object[] proxyLocal(Map<String, String> map) {
        return proxy(map);
    }

    @Override // com.github.catvod.crawler.Spider
    public boolean isVideoFormat(String str) {
        if (str == null) {
            return false;
        }
        String lowerCase = str.split("\\?")[0].toLowerCase();
        return lowerCase.endsWith(".m3u8") || lowerCase.endsWith(".mp4") || lowerCase.endsWith(".flv") || lowerCase.endsWith(".mkv") || lowerCase.endsWith(".ts");
    }

    @Override // com.github.catvod.crawler.Spider
    public boolean manualVideoCheck() {
        return false;
    }
}
