package org.json;
import java.util.ArrayList;
import java.util.List;
public class JSONArray {
    final List<Object> list = new ArrayList<Object>();
    public JSONArray put(Object v) { list.add(v); return this; }
    public int length() { return list.size(); }
    public JSONObject getJSONObject(int i) { return (JSONObject)list.get(i); }
    public JSONObject optJSONObject(int i) { Object v=i<list.size()?list.get(i):null; return v instanceof JSONObject?(JSONObject)v:null; }
    public String optString(int i, String def) { Object v=i<list.size()?list.get(i):null; return v==null?def:String.valueOf(v); }
    public String toString() {
        StringBuilder b=new StringBuilder("[");
        for(int i=0;i<list.size();i++){if(i>0)b.append(',');b.append(JSONObject.value(list.get(i)));}
        return b.append(']').toString();
    }
}
