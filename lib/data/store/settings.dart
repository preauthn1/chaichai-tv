import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kinds of editable settings. The same descriptors drive the TV settings screens and the
/// phone web console, so every user-editable option is reachable from the phone.
enum SettingKind { toggle, choice, number, text, secret }

class SettingOption {
  const SettingOption(this.value, this.label);
  final Object value;
  final String label;
  Map<String, dynamic> toJson() => {'value': value, 'label': label};
}

class SettingDef {
  const SettingDef({
    required this.key,
    required this.section,
    required this.label,
    required this.kind,
    required this.defaultValue,
    this.help,
    this.options = const [],
    this.min,
    this.max,
    this.step,
    this.unit,
    this.multiline = false,
    this.visibleIf,
  });

  final String key, section, label;
  final SettingKind kind;
  final Object defaultValue;
  final String? help, unit;
  final List<SettingOption> options;
  final num? min, max, step;
  final bool multiline;

  /// `key=value` dependency for display only (e.g. hide proxy host when proxy is off).
  final String? visibleIf;

  Object? coerce(Object? v) {
    switch (kind) {
      case SettingKind.toggle:
        if (v is bool) return v;
        if (v is String) {
          return switch (v) {
            'true' || '1' => true,
            'false' || '0' => false,
            _ => null,
          };
        }
        if (v is num) return v != 0;
        return null;
      case SettingKind.choice:
        for (final o in options) {
          if (o.value == v || '${o.value}' == '$v') return o.value;
        }
        return null;
      case SettingKind.number:
        final n = v is num ? v : num.tryParse('$v');
        if (n == null || n.isNaN) return null;
        final c = n.clamp(min ?? double.negativeInfinity, max ?? double.infinity);
        return defaultValue is int ? c.round() : c.toDouble();
      case SettingKind.text:
      case SettingKind.secret:
        if (v == null) return null;
        final s = '$v';
        return s.length > 8192 ? null : s;
    }
  }

  Map<String, dynamic> toJson(Object? current) => {
    'key': key,
    'section': section,
    'label': label,
    'kind': kind.name,
    if (help != null) 'help': help,
    if (unit != null) 'unit': unit,
    if (options.isNotEmpty) 'options': options.map((o) => o.toJson()).toList(),
    if (min != null) 'min': min,
    if (max != null) 'max': max,
    if (step != null) 'step': step,
    if (multiline) 'multiline': true,
    if (visibleIf != null) 'visibleIf': visibleIf,
    // Secrets are never echoed; only whether one is set.
    if (kind == SettingKind.secret) 'isSet': '${current ?? ''}'.isNotEmpty else 'value': current,
  };
}

class SettingSection {
  const SettingSection(this.id, this.title, this.icon);
  final String id, title, icon;
}

/// Section ids double as TV routes (`/settings/<id>`) and console tabs.
const settingSections = <SettingSection>[
  SettingSection('appearance', '外观', 'color'),
  SettingSection('home', '首页与媒体库', 'home'),
  SettingSection('playback', '播放', 'play'),
  SettingSection('decoder', '解码与内核', 'chip'),
  SettingSection('versions', '版本与音轨优先级', 'list'),
  SettingSection('subtitle', '字幕', 'cc'),
  SettingSection('danmaku', '弹幕', 'chat'),
  SettingSection('skip', '片头片尾', 'skip'),
  SettingSection('network', '网络与代理', 'globe'),
  SettingSection('trakt', 'Trakt 同步', 'sync'),
  SettingSection('webdav', 'WebDAV 备份', 'cloud'),
  SettingSection('dlna', 'DLNA 投屏', 'cast'),
  SettingSection('console', '手机控制', 'phone'),
  SettingSection('about', '关于与更新', 'info'),
];

List<SettingOption> _opts(List<(Object, String)> l) => [for (final (v, s) in l) SettingOption(v, s)];

const _langs = [('chi', '中文'), ('eng', '英语'), ('jpn', '日语'), ('kor', '韩语'), ('cht', '繁体中文'), ('none', '不限')];

final settingDefs = <SettingDef>[
  // ---------------- 外观 ----------------
  SettingDef(
    key: 'theme.preset',
    section: 'appearance',
    label: '主题',
    kind: SettingKind.choice,
    defaultValue: 'dark',
    options: _opts([('dark', '深色'), ('light', '亮色')]),
    help: '深色适合夜间和影院环境，亮色适合白天和高亮环境',
  ),
  SettingDef(
    key: 'theme.dark',
    section: 'appearance',
    label: '深色风格',
    kind: SettingKind.choice,
    defaultValue: 'ember_orange',
    visibleIf: 'theme.preset=dark',
    options: _opts([('pure_black', '纯黑'), ('ember_orange', '余烬暗橙'), ('obsidian_violet', '曜石暗紫'), ('midnight_blue', '子夜深蓝'), ('pine_green', '松影暗绿'), ('graphite', '石墨深灰'), ('noir_magenta', '夜幕品红')]),
  ),
  SettingDef(
    key: 'theme.light',
    section: 'appearance',
    label: '亮色背景',
    kind: SettingKind.choice,
    defaultValue: 'plain_white',
    visibleIf: 'theme.preset=light',
    options: _opts([('plain_white', '素白'), ('morning_blue', '晨雾蔚蓝'), ('sakura_blush', '樱语柔粉'), ('iris_breeze', '鸢尾晴岚'), ('spring_mint', '春芽薄荷'), ('apricot_dawn', '杏霞晨光'), ('coral_haze', '珊瑚轻霞')]),
  ),
  SettingDef(
    key: 'theme.glow',
    section: 'appearance',
    label: '色雾位置',
    kind: SettingKind.choice,
    defaultValue: 'left_top',
    options: _opts([('left_top', '左上'), ('center_top', '中上'), ('right_top', '右上')]),
  ),
  SettingDef(key: 'theme.accentFollows', section: 'appearance', label: '强调色跟随主题', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'theme.focusBorder', section: 'appearance', label: '悬浮边框', kind: SettingKind.toggle, defaultValue: true, help: '焦点卡片显示白色描边'),
  SettingDef(key: 'theme.cardSize', section: 'appearance', label: '卡片大小等级', kind: SettingKind.number, defaultValue: 5, min: 1, max: 12, step: 1),
  SettingDef(key: 'ui.clock', section: 'appearance', label: '系统时间', kind: SettingKind.choice, defaultValue: 'hm', options: _opts([('off', '关闭'), ('hm', '时:分'), ('hms', '时:分:秒')])),
  SettingDef(key: 'ui.netSpeed', section: 'appearance', label: '系统网速', kind: SettingKind.choice, defaultValue: 'off', options: _opts([('off', '关闭'), ('player', '仅播放时'), ('always', '常驻')])),
  SettingDef(
    key: 'ui.netSpeedPos',
    section: 'appearance',
    label: '网速位置',
    kind: SettingKind.choice,
    defaultValue: 'top_right',
    options: _opts([('top_right', '顶部右侧'), ('top_center', '顶部居中'), ('bottom_right', '底部右侧')]),
  ),
  SettingDef(
    key: 'ui.resolutionLabel',
    section: 'appearance',
    label: '分辨率角标',
    kind: SettingKind.choice,
    defaultValue: 'short',
    options: _opts([('off', '关闭'), ('short', '4K/1080P'), ('full', '3840×2160')]),
  ),

  // ---------------- 首页 ----------------
  SettingDef(key: 'icons.libraries', section: 'home', label: '自定义图标库', kind: SettingKind.text, defaultValue: '', multiline: true, help: '每行一个图标库 JSON 地址（http/https），会和内置图标库一起出现在「更换图标」里'),
  SettingDef(key: 'home.resume', section: 'home', label: '显示继续观看', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'home.favorites', section: 'home', label: '显示收藏', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'home.latestPerLibrary', section: 'home', label: '显示各媒体库最新', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'home.latestLimit', section: 'home', label: '每行数量', kind: SettingKind.number, defaultValue: 20, min: 6, max: 60, step: 2),
  SettingDef(key: 'home.followLibrarySort', section: 'home', label: '首页跟随媒体库排序', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'home.backdrop', section: 'home', label: '焦点背景图', kind: SettingKind.toggle, defaultValue: true, help: '焦点移动时背景显示当前条目的剧照'),
  SettingDef(key: 'home.snapshotCache', section: 'home', label: '首页快照缓存', kind: SettingKind.toggle, defaultValue: true, help: '启动时先显示上次的首页，后台刷新'),
  SettingDef(key: 'home.unplayedOnly', section: 'home', label: '首页只显示未观看', kind: SettingKind.toggle, defaultValue: false, help: '媒体首页各媒体库列表只显示未观看内容'),
  SettingDef(key: 'home.moreButton', section: 'home', label: '列表左端显示更多按钮', kind: SettingKind.toggle, defaultValue: true, help: '在媒体库列表第一个卡片处向左按，显示「更多内容」进入媒体库'),
  SettingDef(key: 'home.titleClickable', section: 'home', label: '媒体库标题可点击', kind: SettingKind.toggle, defaultValue: false, help: '首页媒体库区块标题可聚焦，按确认进入媒体库'),
  SettingDef(key: 'home.backToTop', section: 'home', label: '返回键先回到顶部', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'home.tabNeedsConfirm', section: 'home', label: '切换顶部按钮不刷新', kind: SettingKind.toggle, defaultValue: true, help: '聚焦到「媒体 / 收藏 / 历史 / 搜索」时不自动切换，需按确认键'),
  SettingDef(key: 'home.transparentTabs', section: 'home', label: '顶部按钮透明背景', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'library.perLibrarySort', section: 'home', label: '各媒体库独立排序', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'aggregate.entry', section: 'home', label: '显示聚合视界入口', kind: SettingKind.toggle, defaultValue: true, help: '服务器列表和切换弹窗显示聚合视界'),
  SettingDef(key: 'aggregate.inSearch', section: 'home', label: '搜索页使用聚合搜索', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'aggregate.versionTags', section: 'home', label: '聚合视界显示版本标签', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'detail.aggregateVersions', section: 'home', label: '详情页显示多服版本', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'detail.focusableOverview', section: 'home', label: '简介可聚焦', kind: SettingKind.toggle, defaultValue: false, help: '详情页剧情简介可聚焦并展开查看完整内容'),
  SettingDef(key: 'player.posterWhileLoading', section: 'playback', label: '播放前海报展示', kind: SettingKind.toggle, defaultValue: true, help: '首帧出来前显示海报，关闭则为黑屏'),
  SettingDef(
    key: 'library.defaultSort',
    section: 'home',
    label: '媒体库默认排序',
    kind: SettingKind.choice,
    defaultValue: 'dateAdded',
    options: _opts([('dateAdded', '添加时间'), ('nameAsc', '标题正序'), ('nameDesc', '标题倒序'), ('premiere', '发行年份'), ('rating', '评分'), ('played', '最近播放'), ('random', '随机')]),
  ),
  SettingDef(key: 'search.cloudSuggest', section: 'home', label: '云端联想', kind: SettingKind.toggle, defaultValue: true, help: '输入时显示爱奇艺联想词'),
  SettingDef(
    key: 'aggregate.sort',
    section: 'home',
    label: '聚合搜索排序',
    kind: SettingKind.choice,
    defaultValue: 'server',
    options: _opts([('server', '按服务器'), ('name', '按标题'), ('year', '按年份'), ('rating', '按评分')]),
  ),

  // ---------------- 播放 ----------------
  SettingDef(
    key: 'player.engine',
    section: 'decoder',
    label: '播放内核',
    kind: SettingKind.choice,
    defaultValue: 'mpv',
    options: _opts([('mpv', 'MPV（支持弹幕、ASS 特效字幕）'), ('media3', 'Media3 原生（自动帧率，不支持弹幕）')]),
  ),
  SettingDef(
    key: 'decoder.mode',
    section: 'decoder',
    label: '视频解码',
    kind: SettingKind.choice,
    defaultValue: 'auto',
    options: _opts([('auto', '自动（硬解直连，失败退回兼容）'), ('hw', '硬解直连'), ('hw_copy', '硬解（兼容）'), ('sw', '软解码')]),
    help: '4K / HEVC / HDR 需要硬解直连；画面异常或黑屏时改为「硬解（兼容）」',
  ),
  SettingDef(key: 'decoder.audioPassthrough', section: 'decoder', label: '音频直通', kind: SettingKind.toggle, defaultValue: false, help: 'AC3/EAC3/DTS 交给功放解码'),
  SettingDef(
    key: 'decoder.frameRateMatch',
    section: 'decoder',
    label: '帧率匹配',
    kind: SettingKind.choice,
    defaultValue: 'off',
    options: _opts([('off', '关闭'), ('start', '起播时切换'), ('always', '始终')]),
    help: '仅 Media3 内核生效',
  ),
  SettingDef(
    key: 'decoder.bufferMb',
    section: 'decoder',
    label: '缓冲大小',
    kind: SettingKind.number,
    defaultValue: 128,
    min: 32,
    max: 512,
    step: 16,
    unit: 'MB',
    help: '4K 原盘码率高，缓冲太小会频繁卡顿；内存 1 GB 的盒子建议不超过 128 MB',
  ),
  SettingDef(key: 'decoder.bufferSec', section: 'decoder', label: '缓冲时长', kind: SettingKind.number, defaultValue: 120, min: 10, max: 600, step: 10, unit: '秒', help: '先达到缓冲大小或时长中的任意一个就停止预读'),

  SettingDef(
    key: 'player.playMode',
    section: 'playback',
    label: '播放方式',
    kind: SettingKind.choice,
    defaultValue: 'auto',
    options: _opts([('auto', '自动（优先直连）'), ('direct', '仅直接播放'), ('transcode', '转码播放')]),
  ),
  SettingDef(
    key: 'player.transcodeBitrate',
    section: 'playback',
    label: '转码质量',
    kind: SettingKind.choice,
    defaultValue: 0,
    options: _opts([
      (0, '原画'),
      (40000000, '40 Mbps'),
      (20000000, '20 Mbps'),
      (10000000, '10 Mbps 1080P'),
      (6000000, '6 Mbps'),
      (4000000, '4 Mbps 720P'),
      (2000000, '2 Mbps'),
      (1000000, '1 Mbps 480P'),
    ]),
  ),
  SettingDef(
    key: 'player.defaultSpeed',
    section: 'playback',
    label: '默认倍速',
    kind: SettingKind.choice,
    defaultValue: 1.0,
    options: _opts([(0.5, '0.5x'), (0.75, '0.75x'), (1.0, '1.0x'), (1.25, '1.25x'), (1.5, '1.5x'), (2.0, '2.0x'), (3.0, '3.0x')]),
  ),
  SettingDef(
    key: 'player.resize',
    section: 'playback',
    label: '画面比例',
    kind: SettingKind.choice,
    defaultValue: 'fit',
    options: _opts([('fit', '自动'), ('fill', '拉伸'), ('zoom', '裁切'), ('16:9', '16:9'), ('4:3', '4:3')]),
  ),
  SettingDef(key: 'player.seekStep', section: 'playback', label: '快进快退步长', kind: SettingKind.number, defaultValue: 10, min: 5, max: 120, step: 5, unit: '秒'),
  SettingDef(key: 'player.holdSpeed', section: 'playback', label: '长按确认键倍速', kind: SettingKind.number, defaultValue: 3.0, min: 1.0, max: 5.0, step: 0.5, unit: '×', help: '按住确认键临时倍速播放，松开恢复；设为 1 关闭'),
  SettingDef(key: 'player.autoNext', section: 'playback', label: '自动播放下一集', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'player.preloadNext', section: 'playback', label: '预加载下一集', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'player.resumePrompt', section: 'playback', label: '续播方式', kind: SettingKind.choice, defaultValue: 'auto', options: _opts([('auto', '自动续播'), ('ask', '询问'), ('start', '从头播放')])),
  SettingDef(key: 'player.reportInterval', section: 'playback', label: '进度上报间隔', kind: SettingKind.number, defaultValue: 10, min: 5, max: 60, step: 5, unit: '秒'),
  SettingDef(key: 'player.statusTextSize', section: 'playback', label: '状态文字大小', kind: SettingKind.choice, defaultValue: 'normal', options: _opts([('small', '小'), ('normal', '中'), ('large', '大')])),
  SettingDef(key: 'player.showClock', section: 'playback', label: '播放时显示时间', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'player.strmDirect', section: 'playback', label: 'STRM 直连播放', kind: SettingKind.toggle, defaultValue: false, help: 'strm 文件直接打开其内部地址'),

  // ---------------- 版本优先级 ----------------
  SettingDef(
    key: 'prio.video',
    section: 'versions',
    label: '视频版本优先',
    kind: SettingKind.choice,
    defaultValue: 'resolution',
    options: _opts([('resolution', '分辨率最高'), ('bitrate', '码率最高'), ('size', '文件最小'), ('hdr', 'HDR 优先'), ('sdr', 'SDR 优先'), ('first', '服务器顺序')]),
  ),
  SettingDef(key: 'prio.maxResolution', section: 'versions', label: '最高分辨率', kind: SettingKind.choice, defaultValue: 0, options: _opts([(0, '不限'), (2160, '4K'), (1080, '1080P'), (720, '720P')])),
  SettingDef(key: 'prio.rememberVersion', section: 'versions', label: '记住所选版本', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'prio.audioLang', section: 'versions', label: '音轨语言优先', kind: SettingKind.choice, defaultValue: 'chi', options: _opts(_langs)),
  SettingDef(
    key: 'prio.audioCodec',
    section: 'versions',
    label: '音频格式优先',
    kind: SettingKind.choice,
    defaultValue: 'default',
    options: _opts([('default', '默认音轨'), ('lossless', '无损优先'), ('atmos', '全景声优先'), ('compat', '兼容优先 AAC/AC3')]),
  ),
  SettingDef(key: 'prio.rememberAudio', section: 'versions', label: '记住所选音轨', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'prio.subtitleLang', section: 'versions', label: '字幕语言优先', kind: SettingKind.choice, defaultValue: 'chi', options: _opts(_langs)),
  SettingDef(
    key: 'prio.subtitleFormat',
    section: 'versions',
    label: '字幕格式优先',
    kind: SettingKind.choice,
    defaultValue: 'ass',
    options: _opts([('ass', 'ASS/SSA 优先'), ('srt', 'SRT 优先'), ('pgs', '图形字幕优先'), ('none', '不限')]),
  ),
  SettingDef(
    key: 'prio.subtitleMode',
    section: 'versions',
    label: '默认字幕',
    kind: SettingKind.choice,
    defaultValue: 'auto',
    options: _opts([('auto', '按优先级自动'), ('default', '服务器默认'), ('forced', '仅强制字幕'), ('off', '关闭字幕')]),
  ),

  // ---------------- 字幕 ----------------
  SettingDef(key: 'sub.size', section: 'subtitle', label: '字幕大小', kind: SettingKind.number, defaultValue: 100, min: 50, max: 250, step: 10, unit: '%'),
  SettingDef(
    key: 'sub.color',
    section: 'subtitle',
    label: '字幕颜色',
    kind: SettingKind.choice,
    defaultValue: 'FFFFFFFF',
    options: _opts([('FFFFFFFF', '白色'), ('FFFFEB3B', '黄色'), ('FF4FC3F7', '蓝色'), ('FF81C784', '绿色'), ('FFFF8A65', '橙色'), ('FFE57373', '红色'), ('FF4DD0E1', '青色')]),
  ),
  SettingDef(key: 'sub.border', section: 'subtitle', label: '描边粗细', kind: SettingKind.number, defaultValue: 3, min: 0, max: 8, step: 1),
  SettingDef(key: 'sub.bottomMargin', section: 'subtitle', label: '垂直偏移', kind: SettingKind.number, defaultValue: 30, min: 0, max: 200, step: 5),
  SettingDef(key: 'sub.delayMs', section: 'subtitle', label: '默认字幕延迟', kind: SettingKind.number, defaultValue: 0, min: -30000, max: 30000, step: 100, unit: '毫秒'),
  SettingDef(key: 'sub.assOverride', section: 'subtitle', label: 'ASS 样式覆盖', kind: SettingKind.choice, defaultValue: 'no', options: _opts([('no', '保留原样式'), ('scale', '仅缩放'), ('force', '强制统一样式')])),
  SettingDef(key: 'sub.font', section: 'subtitle', label: '字幕字体', kind: SettingKind.text, defaultValue: '', help: '通过手机上传字体后在此选择，留空用系统字体'),
  SettingDef(key: 'sub.assrtToken', section: 'subtitle', label: 'ASSRT 在线字幕 Token', kind: SettingKind.secret, defaultValue: '', help: '在 assrt.net 个人中心获取'),
  SettingDef(key: 'sub.autoOnline', section: 'subtitle', label: '无字幕时自动搜索在线字幕', kind: SettingKind.toggle, defaultValue: false),

  // ---------------- 弹幕 ----------------
  SettingDef(key: 'dm.enabled', section: 'danmaku', label: '显示弹幕', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'dm.autoMatch', section: 'danmaku', label: '自动匹配', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'dm.aggressive', section: 'danmaku', label: '积极匹配', kind: SettingKind.toggle, defaultValue: false, help: '文件名匹配失败时按剧名和集数搜索'),
  SettingDef(key: 'dm.size', section: 'danmaku', label: '弹幕大小', kind: SettingKind.number, defaultValue: 1.0, min: 0.5, max: 2.5, step: 0.1, unit: '倍'),
  SettingDef(key: 'dm.speed', section: 'danmaku', label: '弹幕速度', kind: SettingKind.number, defaultValue: 1.0, min: 0.5, max: 2.0, step: 0.1, unit: '倍'),
  SettingDef(key: 'dm.opacity', section: 'danmaku', label: '透明度', kind: SettingKind.number, defaultValue: 90, min: 10, max: 100, step: 5, unit: '%'),
  SettingDef(key: 'dm.area', section: 'danmaku', label: '显示区域', kind: SettingKind.choice, defaultValue: 0.5, options: _opts([(0.25, '1/4 屏'), (0.5, '半屏'), (0.75, '3/4 屏'), (1.0, '全屏')])),
  SettingDef(key: 'dm.top', section: 'danmaku', label: '顶部弹幕', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'dm.bottom', section: 'danmaku', label: '底部弹幕', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'dm.scroll', section: 'danmaku', label: '滚动弹幕', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'dm.colorful', section: 'danmaku', label: '彩色弹幕', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'dm.density', section: 'danmaku', label: '密度上限', kind: SettingKind.number, defaultValue: 0, min: 0, max: 200, step: 10, unit: '条/10秒', help: '0 为不限'),
  SettingDef(key: 'dm.offsetSec', section: 'danmaku', label: '弹幕延迟', kind: SettingKind.number, defaultValue: 0.0, min: -60, max: 60, step: 0.5, unit: '秒'),
  SettingDef(key: 'dm.chConvert', section: 'danmaku', label: '简繁转换', kind: SettingKind.choice, defaultValue: 0, options: _opts([(0, '不转换'), (1, '转简体'), (2, '转繁体')])),
  SettingDef(key: 'dm.blockWords', section: 'danmaku', label: '屏蔽词', kind: SettingKind.text, defaultValue: '', multiline: true, help: '每行一个，支持 /正则/'),
  SettingDef(key: 'dm.dandanAppId', section: 'danmaku', label: '弹弹play AppId', kind: SettingKind.text, defaultValue: '', help: '使用官方 api.dandanplay.net 时需要'),
  SettingDef(key: 'dm.dandanAppSecret', section: 'danmaku', label: '弹弹play AppSecret', kind: SettingKind.secret, defaultValue: ''),

  // ---------------- 片头片尾 ----------------
  SettingDef(key: 'skip.intro', section: 'skip', label: '跳过片头', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'skip.introConfirm', section: 'skip', label: '跳过片头前提示', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'skip.outro', section: 'skip', label: '跳过片尾', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'skip.outroConfirm', section: 'skip', label: '跳过片尾前提示', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'skip.promptSec', section: 'skip', label: '提示阈值', kind: SettingKind.number, defaultValue: 5, min: 0, max: 30, step: 1, unit: '秒'),
  SettingDef(key: 'skip.useChapters', section: 'skip', label: '使用服务器章节标记', kind: SettingKind.toggle, defaultValue: true, help: 'Emby IntroStart/IntroEnd 章节'),
  SettingDef(key: 'skip.introDb', section: 'skip', label: 'IntroDB 在线数据', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'skip.theIntroDb', section: 'skip', label: 'TheIntroDB 在线数据', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'skip.autoPriority', section: 'skip', label: '手动标记优先', kind: SettingKind.toggle, defaultValue: true),

  // ---------------- 网络 ----------------
  SettingDef(
    key: 'net.mode',
    section: 'network',
    label: '应用网络出口',
    kind: SettingKind.choice,
    defaultValue: 'direct',
    options: _opts([('direct', '直连'), ('proxy', '自定义代理'), ('mihomo', '内置 mihomo 节点')]),
    help: '只影响本应用的请求，不修改系统代理，不开启 VPN',
  ),
  SettingDef(
    key: 'proxy.protocol',
    section: 'network',
    label: '代理协议',
    kind: SettingKind.choice,
    defaultValue: 'http',
    visibleIf: 'net.mode=proxy',
    options: _opts([('http', 'HTTP'), ('socks5', 'SOCKS5')]),
  ),
  SettingDef(key: 'proxy.host', section: 'network', label: '代理地址', kind: SettingKind.text, defaultValue: '', visibleIf: 'net.mode=proxy'),
  SettingDef(key: 'proxy.port', section: 'network', label: '代理端口', kind: SettingKind.number, defaultValue: 7890, min: 1, max: 65535, step: 1, visibleIf: 'net.mode=proxy'),
  SettingDef(key: 'proxy.username', section: 'network', label: '代理用户名', kind: SettingKind.text, defaultValue: '', visibleIf: 'net.mode=proxy'),
  SettingDef(key: 'proxy.password', section: 'network', label: '代理密码', kind: SettingKind.secret, defaultValue: '', visibleIf: 'net.mode=proxy'),
  SettingDef(key: 'proxy.bypassLan', section: 'network', label: '局域网地址直连', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(
    key: 'proxy.scope',
    section: 'network',
    label: '代理范围',
    kind: SettingKind.choice,
    defaultValue: 'all',
    options: _opts([('all', '全部请求'), ('external', '仅弹幕/字幕/Trakt 等外部服务'), ('media', '仅媒体服务器')]),
  ),
  SettingDef(
    key: 'mihomo.mode',
    section: 'network',
    label: 'mihomo 模式',
    kind: SettingKind.choice,
    defaultValue: 'rule',
    visibleIf: 'net.mode=mihomo',
    options: _opts([('rule', '规则'), ('global', '全局'), ('direct', '直连')]),
  ),

  // ---------------- Trakt ----------------
  SettingDef(key: 'trakt.enabled', section: 'trakt', label: '启用 Trakt 同步', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'trakt.clientId', section: 'trakt', label: 'Client ID', kind: SettingKind.text, defaultValue: ''),
  SettingDef(key: 'trakt.clientSecret', section: 'trakt', label: 'Client Secret', kind: SettingKind.secret, defaultValue: ''),
  SettingDef(key: 'trakt.scrobble', section: 'trakt', label: '播放时同步进度（scrobble）', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'trakt.syncLocal', section: 'trakt', label: '本地进度同步到 Trakt', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'trakt.promptCloud', section: 'trakt', label: '云端进度较新时提示', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'trakt.minDiffSec', section: 'trakt', label: '进度差提示阈值', kind: SettingKind.number, defaultValue: 120, min: 10, max: 3600, step: 10, unit: '秒'),

  // ---------------- WebDAV ----------------
  SettingDef(key: 'webdav.url', section: 'webdav', label: 'WebDAV 地址', kind: SettingKind.text, defaultValue: ''),
  SettingDef(key: 'webdav.username', section: 'webdav', label: '用户名', kind: SettingKind.text, defaultValue: ''),
  SettingDef(key: 'webdav.password', section: 'webdav', label: '密码', kind: SettingKind.secret, defaultValue: ''),
  SettingDef(key: 'webdav.dir', section: 'webdav', label: '备份目录', kind: SettingKind.text, defaultValue: 'chaichai-tv'),
  SettingDef(key: 'webdav.syncSettings', section: 'webdav', label: '同步应用设置', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'webdav.syncServers', section: 'webdav', label: '同步服务器配置', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(key: 'webdav.includeSecrets', section: 'webdav', label: '包含密码与令牌', kind: SettingKind.toggle, defaultValue: false, help: '关闭时恢复后需重新登录'),

  // ---------------- DLNA ----------------
  SettingDef(key: 'dlna.enabled', section: 'dlna', label: '启用 DLNA 投屏接收', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'dlna.name', section: 'dlna', label: '设备名称', kind: SettingKind.text, defaultValue: '柴柴TV'),

  // ---------------- 手机控制 ----------------
  SettingDef(key: 'console.autostart', section: 'console', label: '启动时开启手机控制', kind: SettingKind.toggle, defaultValue: false),
  SettingDef(key: 'console.idleMinutes', section: 'console', label: '空闲自动关闭', kind: SettingKind.number, defaultValue: 30, min: 5, max: 240, step: 5, unit: '分钟'),
  SettingDef(key: 'input.mode', section: 'console', label: '电视输入框', kind: SettingKind.choice, defaultValue: 'tv', options: _opts([('tv', 'Flutter 输入框'), ('native', '原生 EditText（兼容部分盒子输入法）')])),

  // ---------------- 关于 ----------------
  SettingDef(key: 'update.auto', section: 'about', label: '启动时检查更新', kind: SettingKind.toggle, defaultValue: true),
  SettingDef(
    key: 'update.channel',
    section: 'about',
    label: '更新通道',
    kind: SettingKind.choice,
    defaultValue: 'rolling',
    help: '每次构建：每次修复都能立即更新；正式版：只在发布版本时更新',
    options: _opts([('rolling', '每次构建（推荐）'), ('stable', '正式版')]),
  ),
  SettingDef(key: 'update.repo', section: 'about', label: '更新源仓库', kind: SettingKind.text, defaultValue: 'preauthn1/chaichai-tv'),
];

final Map<String, SettingDef> settingIndex = {for (final d in settingDefs) d.key: d};

/// Persisted settings with change notification. Non-secret values live in
/// SharedPreferences under `s.<key>`; secrets are delegated to [SecretBox].
class Settings extends ChangeNotifier {
  Settings._(this._prefs, this._secrets);
  final SharedPreferences _prefs;
  final SecretBox _secrets;
  final Map<String, Object?> _secretCache = {};

  static Future<Settings> load(SecretBox secrets) async {
    final s = Settings._(await SharedPreferences.getInstance(), secrets);
    for (final d in settingDefs.where((d) => d.kind == SettingKind.secret)) {
      s._secretCache[d.key] = await secrets.read('s.${d.key}') ?? '';
    }
    for (final key in ['mihomo.sub', 'mihomo.yaml', 'b.trakt.token']) {
      final legacy = s._prefs.getString(key);
      final stored = await secrets.read(key);
      if (stored == null && legacy != null) await secrets.write(key, legacy);
      s._secretCache[key] = stored ?? legacy;
      if (legacy != null) await s._prefs.remove(key);
    }
    return s;
  }

  String? privateValue(String key) => _secretCache[key] as String?;

  Future<void> setPrivateValue(String key, String? value) async {
    if (value == null) {
      await _secrets.delete(key);
    } else {
      await _secrets.write(key, value);
    }
    _secretCache[key] = value;
  }

  SharedPreferences get prefs => _prefs;

  T get<T>(String key) {
    final d = settingIndex[key]!;
    if (d.kind == SettingKind.secret) return (_secretCache[key] ?? '') as T;
    final raw = _prefs.get('s.$key');
    final v = raw == null ? d.defaultValue : (d.coerce(raw) ?? d.defaultValue);
    if (T == double && v is num) return v.toDouble() as T;
    if (T == int && v is num) return v.round() as T;
    return v as T;
  }

  bool b(String k) => get<bool>(k);
  int i(String k) => get<int>(k);
  double d(String k) => get<double>(k);
  String s(String k) => '${get<Object>(k)}';

  /// Returns null on success, else a validation message.
  Future<String?> set(String key, Object? value) async {
    final d = settingIndex[key];
    if (d == null) return '未知设置项 $key';
    final v = d.coerce(value);
    if (v == null) return '「${d.label}」取值无效';
    await _write(d, v);
    notifyListeners();
    return null;
  }

  Future<void> _write(SettingDef d, Object v) async {
    final key = d.key;
    if (d.kind == SettingKind.secret) {
      await _secrets.write('s.$key', '$v');
      _secretCache[key] = v;
    } else if (v is bool) {
      await _prefs.setBool('s.$key', v);
    } else if (v is int) {
      await _prefs.setInt('s.$key', v);
    } else if (v is double) {
      await _prefs.setDouble('s.$key', v);
    } else {
      await _prefs.setString('s.$key', '$v');
    }
  }

  /// Validates the whole batch first, then writes; nothing is written on any error.
  Future<String?> setMany(Map<String, Object?> values) async {
    for (final e in values.entries) {
      final d = settingIndex[e.key];
      if (d == null) return '未知设置项 ${e.key}';
      if (d.coerce(e.value) == null) return '「${d.label}」取值无效';
    }
    for (final e in values.entries) {
      final d = settingIndex[e.key]!;
      await _write(d, d.coerce(e.value)!);
    }
    if (values.isNotEmpty) notifyListeners();
    return null;
  }

  Map<String, dynamic> describe({String? section}) => {
    'sections': [
      for (final s in settingSections) {'id': s.id, 'title': s.title, 'icon': s.icon},
    ],
    'items': [
      for (final d in settingDefs)
        if (section == null || d.section == section) d.toJson(get<Object>(d.key)),
    ],
  };

  /// Export for WebDAV backup. Secrets only when asked.
  Map<String, Object?> export({bool secrets = false}) => {
    for (final d in settingDefs)
      if (d.kind != SettingKind.secret || secrets) d.key: get<Object>(d.key),
  };

  Future<void> import(Map<String, dynamic> m) async {
    for (final e in m.entries) {
      if (settingIndex.containsKey(e.key)) await set(e.key, e.value);
    }
  }

  // Free-form JSON blobs (memories, caches) outside the registry.
  T? blob<T>(String key) {
    final s = _prefs.getString('b.$key');
    if (s == null) return null;
    try {
      return jsonDecode(s) as T;
    } catch (_) {
      return null;
    }
  }

  Future<void> setBlob(String key, Object? v, {int? maxBytes}) async {
    final data = v == null ? null : jsonEncode(v);
    if (data == null || (maxBytes != null && utf8.encode(data).length > maxBytes)) {
      await _prefs.remove('b.$key');
    } else {
      await _prefs.setString('b.$key', data);
    }
  }
}

/// Secure storage facade (flutter_secure_storage on device, memory in tests).
abstract class SecretBox {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class MemorySecretBox implements SecretBox {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Simple debouncer used by stores that persist frequently changing values.
class Debouncer {
  Debouncer(this.delay);
  final Duration delay;
  Timer? _t;
  void call(void Function() f) {
    _t?.cancel();
    _t = Timer(delay, f);
  }

  void dispose() => _t?.cancel();
}
