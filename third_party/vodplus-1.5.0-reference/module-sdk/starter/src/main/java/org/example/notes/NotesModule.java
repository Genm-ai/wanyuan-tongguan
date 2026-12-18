/* 便签示例展示模块私有存储、原生输入控件和桌面页面入口。 */
package org.example.notes;

import android.content.SharedPreferences;
import android.widget.LinearLayout;
import com.fongmi.vodplus.module.ModuleEntry;
import com.fongmi.vodplus.module.ModuleEnvironment;
import com.fongmi.vodplus.module.ModulePage;
import com.fongmi.vodplus.module.ModuleUi;
import com.fongmi.vodplus.module.PageProvider;

public final class NotesModule implements ModuleEntry, PageProvider {
    private SharedPreferences notes;

    @Override public void attach(ModuleEnvironment environment) {
        notes = environment.context().getSharedPreferences("notes", 0);
    }

    @Override public PageProvider pages() { return this; }
    @Override public String settingsRoute() { return "note"; }

    @Override public ModulePage create(String route, String instanceId) {
        return (host, state) -> {
            LinearLayout form = ModuleUi.column(host.context());
            ModuleUi.Input note = ModuleUi.input(host.context(), "便签", notes.getString("text", ""), false);
            form.addView(note.view);
            form.addView(ModuleUi.button(host.context(), "保存", () -> {
                notes.edit().putString("text", note.text()).apply();
                host.message("已保存");
            }));
            return form;
        };
    }
}
