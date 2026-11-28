# 柴柴TV

Emby / Jellyfin 的 Android TV 客户端（Flutter + fluent_ui），以遥控器 D-Pad 操作为先。

- 服务器管理、备用线路、多服务器聚合搜索与跨服版本
- mpv（media_kit）播放 + 弹弹play 兼容弹幕（最多 5 个源），可选 Media3 内核
- 字幕优先级、在线字幕（ASSRT）、自定义字幕字体、片头片尾跳过（章节 / IntroDB / TheIntroDB / 手动标记）
- 应用内 mihomo v1.19.34：只给本应用的请求使用，不开 VPN、不改系统代理、不监听局域网
- 电视显示二维码，手机网页可修改全部设置、服务器、弹幕源、节点、字体、WebDAV
- Trakt、WebDAV 备份、DLNA 投屏接收、直播频道、应用内更新

手机控制台使用明文 HTTP，只应在可信局域网中开启；空闲后自动关闭，配对码单次有效。

本项目参照 ChaiChaiEmbyTV 的功能行为独立实现，不包含原版代码或素材。

## 构建

APK 由 GitHub Actions 构建（`.github/workflows/android.yml`），使用固定签名，并校验证书与内置 mihomo 核心的 SHA-256。
