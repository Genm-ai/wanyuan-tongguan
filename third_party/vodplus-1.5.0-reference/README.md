# VodPlus 1.5.0（TV+）融合对照 — 2026-12-18

来源包：`VodPlus-1.5.0-脱壳还原-源码与工具.zip`（com.fongmi.vodplus / 1.5.0 / arm64-v8a）。

## 先说能合到什么程度

包里**没有主程序源码**：`com.fongmi.android.tv.*` 那部分被商业壳加密在
`libysjg.so` 的 `YJG1` 载荷里，AES-256-GCM 密钥是 native 运行时按包签名
派生的，静态解不开（包里附了 Frida / panda-dex-dumper 两条 dump 脚本，
要真机跑一次才能拿到）。所以能搬的只有：

| 包里还原出来的东西 | 性质 | 本仓库怎么处理 |
|---|---|---|
| `02-assets源码/glsl/*.glsl`（6 个 Anime4K） | 可直接用 | **已合并**：`assets/vodplus/shaders/anime4k/` + `lib/services/anime4k_shaders.dart` + MPV 内核「画质增强」菜单 |
| `02-assets源码/wvcore/player/*.js`（3 个 WebView 播放注入） | 可参考 | 存 `third_party/vodplus-1.5.0-reference/wvcore/`（本仓库 WebView 侧已有自己的海阔跑壳/媒体桥，不另起一套） |
| `02-assets源码/labeditor/`（Vue3 规则实验室）+ `lab.json` | 可参考 | 存 `third_party/vodplus-1.5.0-reference/`（它编辑的是 VodPlus「实验室」运行环境清单：php/python/nodejs/mihomo/alist/frp/aria2 的下载启停，本仓库没有可执行文件下载链路） |
| `03-模块源码-java/模块开发SDK示例/`（SKILL.md / protocol.md / pages.md / vpn.md / starter） | 设计参考 | 存 `third_party/vodplus-1.5.0-reference/module-sdk/`（VPM 签名模块协议；本仓库插件市场是 `.idjplugin` + wasm/QuickJS 路线，不相容） |
| 模块 Java 源码：Legado 引擎 / AI 字幕(sherpa-onnx) / 语音广告识别(NCNN) / Python / MPV / 迅雷 | 反编译代码 | **未合**：1) 是 Java + 宿主 `com.fongmi.*` SDK，Flutter 侧跑不了；2) 字幕/广告识别靠的 `.so`（sherpa-onnx、ncnn）不在还原包里；本仓库已有 Python(Chaquopy)/Legado 导入/MPV/迅雷 对应能力 |
| `01-清单与资源/res`、`04-壳源码`、`05-工具` | 资源/逆向工具 | 不合并（与功能无关） |

## 已合并的那一项：Anime4K 画质增强

- 资源：`assets/vodplus/shaders/anime4k/`（6 个 GLSL，来自 VodPlus `assets/glsl`）
- 逻辑：`lib/services/anime4k_shaders.dart`
  - 档位：关 / 动漫·标准（Clamp+Restore_CNN_M+Upscale_CNN_x2_M）/ 动漫·柔和（Clamp+Restore_CNN_Soft_M+Upscale_CNN_x2_S）/ 降噪·强力（Clamp+Upscale_Denoise_CNN_x2_M+Upscale_CNN_x2_M）
  - 着色器从 asset 落到临时目录，按 mpv 约定用 `:` 串联，写 `glsl-shaders` 属性
  - 档位持久化键 `mpv_anime4k_preset`
- 入口：MPV 内核播放页右上「更多」→「画质增强 · 档位」→ 选档即刻生效（下次进播放页自动恢复）
- 只作用于 MPV 内核（media_kit/libmpv，vo=gpu）；EXO / MDK 不挂。
- 真机效果未验：libmpv 在 Android 上 `vo=gpu` + 硬件解码时用户着色器生效情况取决于设备
  （如果开了没观感变化，属于这条路径本身不落地，关掉即恢复原样，不影响播放）。
