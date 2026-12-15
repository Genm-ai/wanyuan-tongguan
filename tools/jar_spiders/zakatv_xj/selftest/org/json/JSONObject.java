package org.json;
import java.util.LinkedHashMap;
import java.util.Map;
/** Minimal recursive JSON for selftests only (not shipped in dex). */
public class JSONObject {
    final Map<String,Object> map = new LinkedHashMap<String,Object>();
    public JSONObject() {}
    public JSONObject(String json) {
        Object v = new Parser(json == null ? "{}" : json).parseValue();
        if (v instanceof JSONObject) map.putAll(((JSONObject) v).map);
    }
    public JSONObject put(String k, Object v) { map.put(k,v); return this; }
    public JSONObject put(String k, int v) { map.put(k,Integer.valueOf(v)); return this; }
    public String optString(String k) { return optString(k, ""); }
    public String optString(String k, String def) {
        Object v = map.get(k);
        return v == null ? def : String.valueOf(v);
    }
    public int optInt(String k, int def) {
        Object v = map.get(k);
        if (v instanceof Number) return ((Number) v).intValue();
        try { return Integer.parseInt(String.valueOf(v)); } catch (Exception e) { return def; }
    }
    public JSONObject optJSONObject(String k) {
        Object v = map.get(k);
        return v instanceof JSONObject ? (JSONObject) v : null;
    }
    public JSONArray optJSONArray(String k) {
        Object v = map.get(k);
        return v instanceof JSONArray ? (JSONArray) v : null;
    }
    public Object opt(String k) { return map.get(k); }
    public boolean optBoolean(String k) { Object v=map.get(k); return v instanceof Boolean && (Boolean)v; }
    static String quote(String s) {
        StringBuilder b=new StringBuilder("\"");
        for(int i=0;i<s.length();i++){char c=s.charAt(i);
            if(c=='"'||c=='\\') b.append('\\').append(c);
            else if(c=='\n') b.append("\\n");
            else if(c=='\r') b.append("\\r");
            else if(c=='\t') b.append("\\t");
            else b.append(c);}
        return b.append('"').toString();
    }
    static String value(Object v) {
        if(v==null) return "null";
        if(v instanceof Number || v instanceof Boolean) return String.valueOf(v);
        if(v instanceof JSONObject || v instanceof JSONArray) return v.toString();
        return quote(String.valueOf(v));
    }
    public String toString() {
        StringBuilder b=new StringBuilder("{"); boolean first=true;
        for(Map.Entry<String,Object> e:map.entrySet()){
            if(!first)b.append(','); first=false;
            b.append(quote(e.getKey())).append(':').append(value(e.getValue()));}
        return b.append('}').toString();
    }
    static class Parser {
        final String s; int i;
        Parser(String s) { this.s = s; }
        void ws() { while (i < s.length() && Character.isWhitespace(s.charAt(i))) i++; }
        Object parseValue() {
            ws();
            if (i >= s.length()) return null;
            char c = s.charAt(i);
            if (c == '{') return parseObject();
            if (c == '[') return parseArray();
            if (c == '"') return parseString();
            if (s.startsWith("true", i)) { i += 4; return Boolean.TRUE; }
            if (s.startsWith("false", i)) { i += 5; return Boolean.FALSE; }
            if (s.startsWith("null", i)) { i += 4; return null; }
            int start = i;
            while (i < s.length() && "-+0123456789.eE".indexOf(s.charAt(i)) >= 0) i++;
            String num = s.substring(start, i);
            try { return Long.valueOf(num); } catch (Exception e) {
                try { return Double.valueOf(num); } catch (Exception e2) { return num; }
            }
        }
        JSONObject parseObject() {
            JSONObject obj = new JSONObject();
            i++; ws();
            if (i < s.length() && s.charAt(i) == '}') { i++; return obj; }
            while (i < s.length()) {
                ws();
                String key = parseString();
                ws();
                if (i < s.length() && s.charAt(i) == ':') i++;
                obj.map.put(key, parseValue());
                ws();
                if (i < s.length() && s.charAt(i) == ',') { i++; continue; }
                if (i < s.length() && s.charAt(i) == '}') i++;
                break;
            }
            return obj;
        }
        JSONArray parseArray() {
            JSONArray arr = new JSONArray();
            i++; ws();
            if (i < s.length() && s.charAt(i) == ']') { i++; return arr; }
            while (i < s.length()) {
                arr.put(parseValue());
                ws();
                if (i < s.length() && s.charAt(i) == ',') { i++; continue; }
                if (i < s.length() && s.charAt(i) == ']') i++;
                break;
            }
            return arr;
        }
        String parseString() {
            StringBuilder b = new StringBuilder();
            i++;
            while (i < s.length()) {
                char c = s.charAt(i++);
                if (c == '"') break;
                if (c == '\\' && i < s.length()) {
                    char e = s.charAt(i++);
                    if (e == 'n') b.append('\n');
                    else if (e == 't') b.append('\t');
                    else if (e == 'r') b.append('\r');
                    else if (e == 'u' && i + 4 <= s.length()) {
                        b.append((char) Integer.parseInt(s.substring(i, i + 4), 16));
                        i += 4;
                    } else b.append(e);
                } else b.append(c);
            }
            return b.toString();
        }
    }
}
