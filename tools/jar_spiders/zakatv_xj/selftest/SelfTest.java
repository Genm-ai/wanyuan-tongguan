import com.github.catvod.spider.ZakaXjAmns;
import org.json.JSONObject;

/** 香蕉修复自测：actor_tags 数组解析 + reqplay 回包取址。 */
public class SelfTest {
    static void check(String name, Object actual, Object expected) {
        if (!String.valueOf(actual).equals(String.valueOf(expected))) {
            throw new AssertionError(name + ": got " + actual + " want " + expected);
        }
        System.out.println("ok " + name);
    }

    public static void main(String[] args) throws Exception {
        check("actor empty array",
                ZakaXjAmns.actorNames(new JSONObject("{\"actor_tags\":[]}")), "");
        check("actor names",
                ZakaXjAmns.actorNames(new JSONObject(
                        "{\"actor_tags\":[{\"tagname\":\"女神凛\"},{\"tagname\":\"清原みゆう\"}]}")),
                "女神凛、清原みゆう");
        check("actor raw string",
                ZakaXjAmns.actorNames(new JSONObject("{\"actor_tags\":\"张三\"}")), "张三");
        check("play httpurl",
                ZakaXjAmns.playUrlOf(new JSONObject(
                        "{\"retcode\":0,\"data\":{\"httpurl\":\"https://x/index.m3u8\"}}")),
                "https://x/index.m3u8");
        check("play httpurls fallback",
                ZakaXjAmns.playUrlOf(new JSONObject(
                        "{\"retcode\":0,\"data\":{\"httpurl\":\"\",\"httpurls\":[{\"hdtype\":\"默认\",\"httpurl\":\"https://y/index.m3u8\"}]}}")),
                "https://y/index.m3u8");
        check("play retcode6 empty",
                ZakaXjAmns.playUrlOf(new JSONObject(
                        "{\"retcode\":6,\"data\":{\"httpurl\":\"https://x/index.m3u8\"}}")),
                "");
        System.out.println("ALL PASS");
    }
}
