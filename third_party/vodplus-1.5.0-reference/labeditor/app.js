/** Lab.json 可视化编辑、应用内配置读写及大屏页内终端逻辑。 */
const { createApp, ref, reactive, computed, watch, nextTick } = Vue;

const app = createApp({
  setup() {
    // ===== 核心数据 =====
    const data = reactive(getDefaultData());
    const activePanel = ref('global');
    const activePkgIndex = ref(0);
    const activePkgTab = ref('basic');
    const showJsonPreview = ref(false);
    const toast = ref(null);
    const fileInput = ref(null);
    const sidebarOpen = ref(false);
    const isDark = ref(localStorage.getItem('lab_editor_theme') === 'dark');
    const serverMode = ref(location.protocol.startsWith('http') && location.pathname.includes('/labeditor/'));
    // 大屏通过参数启用页内终端，普通浏览器编辑器保持原有布局。
    const tvMode = /(?:^|&)from=tv(?:&|$)/i.test(location.search) || location.hash === '#tv';
    const terminalView = ref(false);
    const terminalSessions = ref([]);
    const activeTerminalId = ref('');
    const terminalOutput = ref('');
    const terminalInput = ref('');
    const terminalOutputRef = ref(null);
    const terminalInputRef = ref(null);
    const terminalEventSource = ref(null);
    const terminalShortcuts = [
      { label: 'ESC', value: '\u001b' },
      { label: 'TAB', value: '\t' },
      { label: 'CTRL', value: '\u0003' },
      { label: 'UP', value: '\u001b[A' },
      { label: 'DOWN', value: '\u001b[B' },
      { label: 'LEFT', value: '\u001b[D' },
      { label: 'RIGHT', value: '\u001b[C' }
    ];
    const TERMINAL_API = '/lab/terminal';
    const LAB_CONFIG_API = '/lab/editor/config';

    // ===== 自定义模态框 =====
    const modal = reactive({ show: false, title: '', message: '', inputVal: '', type: 'confirm', placeholder: '', _resolve: null });
    const pasteModal = reactive({ show: false, text: '' });
    function showModal(title, opts = {}) {
      return new Promise(resolve => {
        modal.title = title;
        modal.message = opts.message || '';
        modal.type = opts.type || 'confirm'; // 'confirm' | 'prompt'
        modal.placeholder = opts.placeholder || '';
        modal.inputVal = opts.defaultValue || '';
        modal._resolve = resolve;
        modal.show = true;
        nextTick(() => { const el = document.querySelector('.modal-input'); if (el) el.focus(); });
      });
    }
    function modalOk() {
      modal.show = false;
      if (modal._resolve) modal._resolve(modal.type === 'prompt' ? modal.inputVal : true);
    }
    function modalCancel() {
      modal.show = false;
      if (modal._resolve) modal._resolve(modal.type === 'prompt' ? null : false);
    }

    // 应用主题
    function applyTheme() {
      document.documentElement.setAttribute('data-theme', isDark.value ? 'dark' : 'light');
    }
    function toggleTheme() {
      isDark.value = !isDark.value;
      localStorage.setItem('lab_editor_theme', isDark.value ? 'dark' : 'light');
      applyTheme();
    }
    applyTheme();

    const pkgTabs = [
      { key: 'basic', label: '基本信息', icon: 'list' },
      { key: 'commands', label: '命令', icon: 'terminal' },
      { key: 'downloads', label: '下载', icon: 'download' },
    ];

    const varTypes = ['text', 'number', 'select', 'switch', 'file', 'directory', 'text_multiline'];
    const clickActions = ['open', 'webview', 'copy', 'qrcode', 'share', 'alert', 'toast'];
    const runtimeOptions = [
      { label: 'Android 二进制', value: 'android' },
      { label: 'Ubuntu Rootfs', value: 'ubuntu' }
    ];
    const installModeOptions = [
      { label: '静默安装', value: 'silent' },
      { label: '终端安装', value: 'terminal' }
    ];

    // ===== 计算属性 =====
    const currentPkg = computed(() => {
      if (activePanel.value !== 'pkg') return null;
      return data.lists?.[activePkgIndex.value] || null;
    });

    const activeTerminal = computed(() =>
      terminalSessions.value.find(session => session.id === activeTerminalId.value) || null
    );

    // ===== 大屏页内终端 =====
    function scrollTerminalOutput() {
      const element = terminalOutputRef.value;
      if (element) element.scrollTop = element.scrollHeight;
    }

    function updateTerminalSession(snapshot) {
      if (!snapshot?.id) return;
      const index = terminalSessions.value.findIndex(session => session.id === snapshot.id);
      if (index < 0) terminalSessions.value.unshift(snapshot);
      else terminalSessions.value[index] = { ...terminalSessions.value[index], ...snapshot };
    }

    function closeTerminalStream() {
      if (terminalEventSource.value) terminalEventSource.value.close();
      terminalEventSource.value = null;
    }

    function connectTerminalStream(id) {
      closeTerminalStream();
      if (!id) return;
      const source = new EventSource(`${TERMINAL_API}/events?id=${encodeURIComponent(id)}`);
      terminalEventSource.value = source;
      source.addEventListener('snapshot', event => {
        try {
          const snapshot = JSON.parse(event.data);
          updateTerminalSession(snapshot);
          terminalOutput.value = snapshot.output || '';
          nextTick(scrollTerminalOutput);
        } catch (error) {
          showToast('终端历史解析失败: ' + error.message, 'error');
        }
      });
      source.addEventListener('output', event => {
        try {
          const message = JSON.parse(event.data);
          const value = message.data || '';
          terminalOutput.value = (terminalOutput.value + value).slice(-512 * 1024);
          const session = terminalSessions.value.find(item => item.id === id);
          if (session) session.output = ((session.output || '') + value).slice(-512 * 1024);
          nextTick(scrollTerminalOutput);
        } catch (error) {
          showToast('终端输出解析失败: ' + error.message, 'error');
        }
      });
      source.addEventListener('closed', () => {
        const session = terminalSessions.value.find(value => value.id === id);
        if (session) session.alive = false;
      });
    }

    async function loadTerminalSessions() {
      const response = await fetch(`${TERMINAL_API}/sessions`, { cache: 'no-store' });
      if (!response.ok) throw new Error(await response.text());
      const result = await response.json();
      terminalSessions.value = result.sessions || [];
      if (!activeTerminalId.value || !terminalSessions.value.some(session => session.id === activeTerminalId.value)) {
        const first = terminalSessions.value.find(session => session.alive) || terminalSessions.value[0];
        if (first) selectTerminal(first.id);
      }
    }

    async function createTerminal() {
      const title = `终端 ${terminalSessions.value.length + 1}`;
      const response = await fetch(`${TERMINAL_API}/sessions`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=utf-8' },
        body: JSON.stringify({ title })
      });
      const result = await response.json().catch(() => ({}));
      if (!response.ok || !result.ok) throw new Error(result.message || '创建终端失败');
      terminalSessions.value.unshift(result.session);
      selectTerminal(result.session.id);
    }

    function selectTerminal(id) {
      const session = terminalSessions.value.find(value => value.id === id);
      if (!session) return;
      activeTerminalId.value = id;
      terminalOutput.value = session.output || '';
      terminalInput.value = '';
      connectTerminalStream(id);
      nextTick(() => {
        terminalInputRef.value?.focus();
        scrollTerminalOutput();
      });
    }

    async function sendTerminalInput() {
      if (!activeTerminalId.value || !terminalInput.value) return;
      const value = terminalInput.value;
      terminalInput.value = '';
      await sendTerminalData(value + '\n');
    }

    async function sendTerminalShortcut(value) {
      await sendTerminalData(value);
      nextTick(() => terminalInputRef.value?.focus());
    }

    async function sendTerminalData(value) {
      if (!activeTerminalId.value) return;
      try {
        const response = await fetch(`${TERMINAL_API}/input`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json; charset=utf-8' },
          body: JSON.stringify({ id: activeTerminalId.value, data: value })
        });
        const result = await response.json().catch(() => ({}));
        if (!response.ok || !result.ok) showToast(result.message || '终端输入失败', 'error');
      } catch (error) {
        showToast('终端连接失败: ' + error.message, 'error');
      }
    }

    async function closeTerminal(id) {
      try {
        const response = await fetch(`${TERMINAL_API}/close`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json; charset=utf-8' },
          body: JSON.stringify({ id })
        });
        const result = await response.json().catch(() => ({}));
        if (!response.ok || !result.ok) {
          showToast(result.message || '关闭终端失败', 'error');
          return;
        }
        const session = terminalSessions.value.find(value => value.id === id);
        if (session) session.alive = false;
        if (id === activeTerminalId.value) {
          closeTerminalStream();
          const next = terminalSessions.value.find(value => value.id !== id && value.alive);
          if (next) selectTerminal(next.id);
        }
      } catch (error) {
        showToast('关闭终端失败: ' + error.message, 'error');
      }
    }

    function closeTerminalView() {
      closeTerminalStream();
      terminalView.value = false;
    }

    async function openTerminal() {
      terminalView.value = true;
      try {
        await loadTerminalSessions();
        if (!terminalSessions.value.length || !terminalSessions.value.some(session => session.alive)) {
          await createTerminal();
        }
        nextTick(() => terminalInputRef.value?.focus());
      } catch (error) {
        terminalView.value = false;
        showToast(error.message || '终端不可用', 'error');
      }
    }

    const mkdirStr = computed(() => {
      const pkg = currentPkg.value;
      if (!pkg || !pkg.mkdir) return '';
      if (typeof pkg.mkdir === 'string') return pkg.mkdir;
      if (Array.isArray(pkg.mkdir)) return pkg.mkdir.join(', ');
      return '';
    });

    const prettyJson = computed(() => {
      try {
        return JSON.stringify(cleanForExport(data), null, 4);
      } catch { return '{}'; }
    });

    // ===== 自动保存到 localStorage =====
    const STORAGE_KEY = 'lab_editor_data';
    const saved = localStorage.getItem(STORAGE_KEY);
    if (saved) {
      try {
        const parsed = JSON.parse(saved);
        Object.assign(data, parsed);
        // 恢复 _expanded 状态
        (data.lists || []).forEach(pkg => {
          if (pkg.terminal_auto_open === undefined) pkg.terminal_auto_open = false;
          if (pkg.install_required === undefined) pkg.install_required = true;
          (pkg.commands || []).forEach(cmd => { if (cmd._expanded === undefined) cmd._expanded = false; });
          (pkg.downloads || []).forEach(dl => { if (dl._expanded === undefined) dl._expanded = false; });
        });
      } catch {}
    }

    watch(() => JSON.stringify(data), () => {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(data));
    }, { deep: true });

    // ===== Toast =====
    function showToast(msg, type = 'success') {
      toast.value = { msg, type };
      setTimeout(() => { toast.value = null; }, 2000);
    }

    // ===== 导入/导出 =====
    function importJson() { pasteModal.show = true; pasteModal.text = ''; }

    function importFromFile() { pasteModal.show = false; fileInput.value?.click(); }

    function importFromPaste() {
      const text = pasteModal.text.trim();
      if (!text) { showToast('请输入 JSON 内容', 'error'); return; }
      try {
        const parsed = JSON.parse(text);
        const importedType = applyImportedData(parsed);
        pasteModal.show = false;
        showToast(importedType === 'package' ? '已导入单个包' : '导入成功');
      } catch (err) {
        showToast('导入失败: ' + err.message, 'error');
      }
    }

    function onFileImport(e) {
      const file = e.target.files?.[0];
      if (!file) return;
      const reader = new FileReader();
      reader.onload = (ev) => {
        try {
          const parsed = JSON.parse(ev.target.result);
          const importedType = applyImportedData(parsed);
          showToast(importedType === 'package' ? '已导入单个包' : '导入成功');
        } catch (err) {
          showToast('导入失败: ' + err.message, 'error');
        }
      };
      reader.readAsText(file);
      e.target.value = '';
    }

    function applyImportedData(parsed) {
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        throw new Error('内容必须是 JSON 对象');
      }

      // 单包 JSON 追加到当前配置，完整 lab.json 仍按原逻辑整体载入。
      if (!Object.prototype.hasOwnProperty.call(parsed, 'lists') &&
          Object.prototype.hasOwnProperty.call(parsed, 'name')) {
        if (!Array.isArray(data.lists)) data.lists = [];
        const pkg = JSON.parse(JSON.stringify(parsed));
        preparePackageForEditor(pkg);
        data.lists.push(pkg);
        activePkgIndex.value = data.lists.length - 1;
        activePanel.value = 'pkg';
        activePkgTab.value = 'basic';
        return 'package';
      }

      Object.keys(data).forEach(k => delete data[k]);
      Object.assign(data, parsed);
      (data.lists || []).forEach(pkg => {
        preparePackageForEditor(pkg);
      });
      activePanel.value = 'global';
      return 'lab';
    }

    /** 补齐编辑器需要的包字段，不改变包的业务配置。 */
    function preparePackageForEditor(pkg) {
      if (!pkg.runtime) pkg.runtime = 'android';
      if (pkg.terminal_auto_open === undefined) pkg.terminal_auto_open = false;
      if (pkg.install_required === undefined) pkg.install_required = true;
      if (!pkg.var_path) pkg.var_path = {};
      if (!Array.isArray(pkg.commands)) pkg.commands = [];
      if (!Array.isArray(pkg.downloads)) pkg.downloads = [];
      if (!Array.isArray(pkg.settings)) pkg.settings = [];
      pkg.commands.forEach(cmd => { cmd._expanded = false; });
      pkg.downloads.forEach(dl => { dl._expanded = false; });
    }

    /** 从应用受控接口载入当前实验室配置。 */
    async function loadCurrentLab() {
      if (!serverMode.value) return;
      try {
        const response = await fetch(LAB_CONFIG_API, { cache: 'no-store' });
        if (!response.ok) throw new Error(await response.text());
        applyImportedData(await response.json());
        showToast('已载入当前实验室配置');
      } catch (error) {
        serverMode.value = false;
        showToast('无法读取当前实验室配置: ' + error.message, 'error');
      }
    }

    /** 保存后由应用切换到本地 lab.json，外部浏览器与应用内行为一致。 */
    async function saveToLab() {
      try {
        const json = JSON.stringify(cleanForExport(data), null, 4);
        const response = await fetch(LAB_CONFIG_API, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json; charset=utf-8' },
          body: json
        });
        const result = await response.json().catch(() => ({}));
        if (!response.ok || !result.ok) throw new Error(result.message || '保存失败');
        showToast('已保存并切换到本地 lab.json');
      } catch (error) {
        showToast(error.message || '保存失败', 'error');
      }
    }

    function exportJson() {
      const json = JSON.stringify(cleanForExport(data), null, 4);
      const blob = new Blob([json], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url; a.download = 'lab.json'; a.click();
      URL.revokeObjectURL(url);
      showToast('已导出 lab.json');
    }

    async function copyJson() {
      const json = JSON.stringify(cleanForExport(data), null, 4);
      await writeClipboard(json, '已复制到剪贴板');
    }

    /** 复制可直接从顶部“导入”粘贴追加的单包 JSON。 */
    async function copyPackageJson() {
      const pkg = currentPkg.value;
      if (!pkg) return;
      const cleanPackage = cleanForExport({ lists: [pkg] }).lists[0];
      const json = JSON.stringify(cleanPackage, null, 4);
      await writeClipboard(json, '已复制此包 JSON');
    }

    /** Clipboard API 不可用时兼容 Android WebView 的传统复制方式。 */
    async function writeClipboard(text, successMessage) {
      try {
        if (!navigator.clipboard?.writeText) throw new Error('Clipboard API unavailable');
        await navigator.clipboard.writeText(text);
      } catch {
        const textarea = document.createElement('textarea');
        textarea.value = text;
        textarea.setAttribute('readonly', '');
        textarea.style.position = 'fixed';
        textarea.style.opacity = '0';
        document.body.appendChild(textarea);
        textarea.select();
        const copied = document.execCommand('copy');
        textarea.remove();
        if (!copied) {
          showToast('复制失败', 'error');
          return;
        }
      }
      showToast(successMessage);
    }

    // ===== 清理导出数据（移除 _expanded 等内部字段）=====
    function cleanForExport(raw) {
      const obj = JSON.parse(JSON.stringify(raw));
      (obj.lists || []).forEach(pkg => {
        delete pkg.deleted_commands;
        delete pkg.imported;
        delete pkg.user_settings_json;
        if (!pkg.runtime || pkg.runtime === 'android') delete pkg.runtime;
        if (!pkg.terminal_auto_open) delete pkg.terminal_auto_open;
        if (pkg.install_required !== false) delete pkg.install_required;
        if (pkg.install) {
          if (!pkg.install.uninstall_command) delete pkg.install.uninstall_command;
          if (!pkg.install.timeout || Number(pkg.install.timeout) === 1800) delete pkg.install.timeout;
          if (!pkg.install.mode || pkg.install.mode === 'silent') delete pkg.install.mode;
          if (!pkg.install.command && !pkg.install.check_command) delete pkg.install;
        }
        // 清理包级别 min_version 为 0 时不导出
        if (!pkg.min_version) delete pkg.min_version;
        (pkg.commands || []).forEach(cmd => {
          delete cmd._expanded;
          delete cmd.cached_variable_values;
          delete cmd.cached_command;
          delete cmd.locally_modified;
          if (!cmd.stop_command) delete cmd.stop_command;
          if (!cmd.check_command) delete cmd.check_command;
          if (!cmd.background) delete cmd.background;
          // 清理命令级别 min_version 为 0 时不导出
          if (!cmd.min_version) delete cmd.min_version;
          // 清理空的 download（save_to 模式允许 url 为空）
          if (cmd.download && !cmd.download.url && !cmd.download.save_to) delete cmd.download;
          // 清理 download 内部默认值
          if (cmd.download) {
            if (!cmd.download.save_to) delete cmd.download.save_to;
            if (!cmd.download.required) delete cmd.download.required;
          }
          // 清理空 mirrors
          if (cmd.download?.mirrors && Object.keys(cmd.download.mirrors).length === 0) delete cmd.download.mirrors;
          // 清理空 variables/clicks
          if (cmd.variables?.length === 0) delete cmd.variables;
          if (cmd.clicks?.length === 0) delete cmd.clicks;
        });
        // 清理空 settings
        if (pkg.settings?.length === 0) delete pkg.settings;
        if (pkg.user_settings_json && Object.keys(pkg.user_settings_json).length === 0) delete pkg.user_settings_json;
        // 清理空 var_path
        if (pkg.var_path && Object.keys(pkg.var_path).length === 0) delete pkg.var_path;
        // 清理空 downloads mirrors
        (pkg.downloads || []).forEach(dl => {
          delete dl._expanded;
          if (dl.mirrors && Object.keys(dl.mirrors).length === 0) delete dl.mirrors;
          // 清理空 version/liburl
          if (!dl.version) delete dl.version;
          if (!dl.liburl) delete dl.liburl;
        });
        // 清理 mkdir
        if (pkg.mkdir === '' || (Array.isArray(pkg.mkdir) && pkg.mkdir.length === 0)) delete pkg.mkdir;
        // 清理 cmd_name
        if (!pkg.cmd_name) delete pkg.cmd_name;
      });
      return obj;
    }

    // ===== 添加操作 =====
    function addGroup() {
      if (!data.groups) data.groups = [];
      const order = data.groups.length + 1;
      data.groups.push({ id: 'group_' + order, name: '新分组', order });
    }

    function addPackage() {
      if (!data.lists) data.lists = [];
      data.lists.push({
        name: '', group: data.groups?.[0]?.id || 'runtime', version: '1.0.0',
        icon: '', auto_install: false, available: true, show: true, min_version: 0,
        info: '', binary_path: '', runtime: 'android', terminal_auto_open: false,
        install_required: true, var_path: {}, commands: [], downloads: [], settings: []
      });
      activePkgIndex.value = data.lists.length - 1;
      activePanel.value = 'pkg';
      activePkgTab.value = 'basic';
    }

    async function deletePackage() {
      const ok = await showModal('确认删除', { message: '确定删除此包？', type: 'confirm' });
      if (!ok) return;
      data.lists.splice(activePkgIndex.value, 1);
      if (activePkgIndex.value >= data.lists.length) {
        activePkgIndex.value = Math.max(0, data.lists.length - 1);
      }
      if (data.lists.length === 0) activePanel.value = 'global';
      showToast('已删除');
    }

    function addCommand() {
      const pkg = currentPkg.value;
      if (!pkg) return;
      if (!pkg.commands) pkg.commands = [];
      pkg.commands.push({
        id: 'cmd_' + Date.now().toString(36), name: '', description: '',
        command: '', stop_command: '', check_command: '', auto_execute: false,
        show_output: true, background: false, min_version: 0,
        variables: [], clicks: [], _expanded: true
      });
    }

    function addInstallConfig() {
      const pkg = currentPkg.value;
      if (!pkg) return;
      pkg.install = {
        command: '', check_command: '', uninstall_command: '', timeout: 1800, mode: 'silent'
      };
    }

    function addVariable(cmd) {
      if (!cmd.variables) cmd.variables = [];
      cmd.variables.push({
        key: '', name: '', type: 'text', default: '', hint: '', required: false
      });
    }

    function addClick(cmd) {
      if (!cmd.clicks) cmd.clicks = [];
      cmd.clicks.push({ title: '', action: 'open', value: '' });
    }

    function addDownload() {
      const pkg = currentPkg.value;
      if (!pkg) return;
      if (!pkg.downloads) pkg.downloads = [];
      pkg.downloads.push({ arch: 'arm64-v8a', url: '', size: '', mirrors: {}, _expanded: true });
    }

    async function addEnvVar() {
      const pkg = currentPkg.value;
      if (!pkg) return;
      if (!pkg.var_path) pkg.var_path = {};
      const key = await showModal('添加环境变量', { type: 'prompt', placeholder: '变量名 (KEY)' });
      if (key) pkg.var_path[key] = '';
    }

    function addSetting() {
      const pkg = currentPkg.value;
      if (!pkg) return;
      if (!pkg.settings) pkg.settings = [];
      pkg.settings.push({ key: '', name: '', type: 'text', default: '', hint: '' });
    }

    async function addMirrorTo(obj) {
      if (!obj.mirrors) obj.mirrors = {};
      const name = await showModal('添加镜像', { type: 'prompt', placeholder: '镜像名称 (如 github, gitlab)' });
      if (name) obj.mirrors[name] = '';
    }

    // ===== 工具方法 =====
    function renameKey(obj, oldKey, newKey) {
      if (!newKey || newKey === oldKey) return;
      const val = obj[oldKey];
      delete obj[oldKey];
      obj[newKey] = val;
    }

    function deleteKey(obj, key) {
      delete obj[key];
    }

    function moveItem(arr, index, dir) {
      const newIndex = index + dir;
      if (newIndex < 0 || newIndex >= arr.length) return;
      const temp = arr[index];
      arr.splice(index, 1);
      arr.splice(newIndex, 0, temp);
    }

    function parseMkdir(val) {
      const pkg = currentPkg.value;
      if (!pkg) return;
      const parts = val.split(',').map(s => s.trim()).filter(Boolean);
      if (parts.length === 0) pkg.mkdir = undefined;
      else if (parts.length === 1) pkg.mkdir = parts[0];
      else pkg.mkdir = parts;
    }

    // ===== 默认数据 =====
    function getDefaultData() {
      return {
        version: '1.0',
        groups: [
          { id: 'runtime', name: '运行环境', order: 1 },
          { id: 'tools', name: '工具插件', order: 2 },
          { id: 'network', name: '网络工具', order: 3 }
        ],
        lists: []
      };
    }

    Vue.onMounted(loadCurrentLab);

    return {
      data, activePanel, activePkgIndex, activePkgTab, showJsonPreview, serverMode, tvMode,
      terminalView, terminalSessions, activeTerminalId, activeTerminal, terminalOutput,
      terminalInput, terminalOutputRef, terminalInputRef, terminalShortcuts,
      toast, fileInput, sidebarOpen, modal, modalOk, modalCancel,
      pasteModal, importFromFile, importFromPaste,
      pkgTabs, varTypes, clickActions, runtimeOptions, installModeOptions,
      currentPkg, mkdirStr, prettyJson, isDark, toggleTheme,
      importJson, onFileImport, exportJson, copyJson, saveToLab,
      openTerminal, closeTerminalView, selectTerminal, createTerminal, closeTerminal,
      sendTerminalInput, sendTerminalShortcut,
      addGroup, addPackage, copyPackageJson, deletePackage, addCommand, addVariable,
      addClick, addDownload, addEnvVar, addSetting, addMirrorTo, addInstallConfig,
      renameKey, deleteKey, moveItem, parseMkdir, showToast
    };
  }
});

installLabIcons(app);

// ===== 自定义下拉组件 =====
app.component('c-select', {
  props: {
    modelValue: [String, Number],
    options: { type: Array, default: () => [] },
    placeholder: { type: String, default: '请选择' }
  },
  emits: ['update:modelValue'],
  inheritAttrs: false,
  setup(props, { emit, attrs }) {
    const open = ref(false);
    const root = ref(null);
    const uid = 'cs-' + Math.random().toString(36).slice(2, 8);

    const currentLabel = computed(() => {
      const opt = props.options.find(o => (o.value ?? o) === props.modelValue);
      return opt ? (opt.label ?? opt) : props.placeholder;
    });

    const labelledBy = computed(() => attrs['aria-labelledby'] || null);
    const ariaLbl = computed(() => attrs['aria-label'] || props.placeholder);

    function toggle() { open.value = !open.value; }
    function select(val) { emit('update:modelValue', val); open.value = false; }

    // 点击外部关闭
    function onClickOutside(e) {
      if (root.value && !root.value.contains(e.target)) open.value = false;
    }
    Vue.onMounted(() => document.addEventListener('click', onClickOutside));
    Vue.onUnmounted(() => document.removeEventListener('click', onClickOutside));

    return { open, root, currentLabel, labelledBy, ariaLbl, uid, toggle, select };
  },
  template: `
    <div class="cs-wrap" ref="root" :class="{open}">
      <div class="cs-trigger" role="combobox" :aria-expanded="open" :aria-labelledby="labelledBy" :aria-label="ariaLbl"
           :aria-controls="uid" tabindex="0" @click="toggle" @keydown.enter.prevent="toggle" @keydown.space.prevent="toggle" @keydown.escape="open=false">
        <span class="cs-label">{{currentLabel}}</span>
        <span class="cs-arrow" aria-hidden="true"><app-icon name="chevron-down"></app-icon></span>
      </div>
      <div class="cs-dropdown" :id="uid" role="listbox" v-show="open">
        <div v-for="opt in options" :key="opt.value ?? opt" role="option"
             :aria-selected="(opt.value ?? opt) === modelValue"
             class="cs-option" :class="{active: (opt.value ?? opt) === modelValue}"
             @click="select(opt.value ?? opt)">
          {{opt.label ?? opt}}
        </div>
      </div>
    </div>
  `
});

app.component('c-number', {
  props: {
    modelValue: { type: [Number, String], default: '' },
    placeholder: { type: String, default: '' },
    id: { type: String, default: '' },
    name: { type: String, default: '' }
  },
  emits: ['update:modelValue'],
  setup(props, { emit }) {
    function step(dir) {
      const cur = Number(props.modelValue) || 0;
      emit('update:modelValue', cur + dir);
    }
    function onInput(e) {
      const v = e.target.value;
      emit('update:modelValue', v === '' ? '' : Number(v));
    }
    return { step, onInput };
  },
  template: `
    <div class="num-wrap">
      <input type="text" inputmode="numeric" :id="id" :name="name" :value="modelValue"
             @input="onInput" :placeholder="placeholder">
      <div class="num-btns">
        <button type="button" class="num-btn" @click="step(1)" tabindex="-1" aria-label="增加"><app-icon name="chevron-right" class="num-up"></app-icon></button>
        <button type="button" class="num-btn" @click="step(-1)" tabindex="-1" aria-label="减少"><app-icon name="chevron-right" class="num-down"></app-icon></button>
      </div>
    </div>
  `
});

app.mount('#app');
