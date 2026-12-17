# SnowTale 桌面飘雪（OTools 插件）

SnowTale 桌面动态壁纸的 OTools 移植版：Panel 主面板负责设置与音乐，原生视图用
Swift / SpriteKit 在全屏透明覆盖层渲染降雪、Dock 积雪、驯鹿雪橇、雪人、圣诞树与
桌面伙伴。上游项目 <https://github.com/zeyu-snowtale/SnowTale>（MIT），移植基于
commit `55524ebb2b6dee7c82551109753477957b56e139`，详见 `upstream.json` 与 `LICENSE`。

## 宿主要求

- **OTools ≥ 1.1.1**（`minOtoolsVersion`）。原生视图 ABI、Panel 启动原生窗口、
  消息中心角标与版本化 Swift 类热换均依赖该版本宿主。

## 组成

- `plugin.json`：插件清单，`openMode: panel`，`nativeWindow.windowType: wallpaper`。
- `dist/index.html`：Panel 主面板（设置 + 音乐 + 壁纸启动/关闭）。
- `native/*.swift`：Swift/SpriteKit 原生视图 provider，通过共享 C ABI 提供 NSView/SKView。
- `abi/otools_native_view.h`：宿主与插件共享的稳定 C ABI 头（构建时 `-import-objc-header`）。
- `assets/music/`：5 首 CC BY 4.0 节日音乐，由原生层用 AVAudioPlayer 播放。
- `lib/macOS.dylib`：构建产物（gitignore，由 CI 构建；仅 macOS）。

## 构建与打包

需要 macOS（swiftc + AppKit/SpriteKit/AVFoundation）。

```bash
node scripts/build-native.mjs                 # 产出 lib/macOS.dylib
node scripts/pack-plugin.mjs --out dist-pack  # 打包 .oplg
node scripts/verify-plugin.mjs dist-pack      # 校验包
```

`build-native.mjs` 对源码内容取 SHA-256 生成唯一 Swift module name
（`OToolsSnowTale_<hash>`），不同版本类名天然隔离，宿主可在进程内换库。

## 发布

推送 `v<version>` tag，或在 Actions 手动触发 `release-plugin`（建议先 `dry_run`）
构建三件事：原生库 → `.oplg` → GitHub Release；打开 `publish_market` 后同步上架
插件市场（需要仓库 secret `XYCLOUD_PAT` 与 `release` environment）。
