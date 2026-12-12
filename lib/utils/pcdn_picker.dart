/// PCDN 节点识别与直链择优。
///
/// 背景：B 站给 APP 通道下发的直链里有相当一部分是 **PCDN**（把用户设备当边缘
/// 节点）。PCDN 的速度取决于当时有多少人在做种：热门视频很快，冷门视频或深夜
/// 会慢到几 KB/s，表现为「有的视频卡得没法看」。
///
/// 判据沿用 BBDown（`BBDown.Core/CdnHost.cs`）的实测结论：
/// **authority 带显式端口就是 PCDN**，例如
///   `xy115x231x41x11xy.mcdn.bilivideo.cn:8082`
///   `19e949o.edge.mountaintoys.cn:4483`
/// 而官方 CDN 是 `upos-sz-mirror*.bilivideo.com`（无端口）。
///
/// 实测（2026-11-15，真实 APP 直链逐条验证）：
/// * upos 型换 host：9/9 全部 206；
/// * mcdn 型换 host：3/3 全部 403（签名与节点绑定）。
///
/// 所以策略是：**优先选不带端口的官方节点**，全都带端口时才退回第一个。
abstract final class PcdnPicker {
  /// authority 带显式端口 → PCDN。
  static final RegExp _portRegex = RegExp(r'://[^/]+:\d+/');

  /// 主机名里含 `.mcdn.bilivideo.` → PCDN（个别节点不带端口）。
  static final RegExp _mcdnHostRegex = RegExp(r'://[^/]*\.mcdn\.bilivideo\.');

  /// 是否为 PCDN 直链。
  ///
  /// 两条判据**取并集**，缺一不可：
  /// * 端口：`xxx.mcdn.bilivideo.cn:8082`、`1.2.3.4:8080`、
  ///   `edge.mountaintoys.cn:4483`；
  /// * 主机名：不带端口的 mcdn 节点。
  ///
  /// 只用端口会漏掉不带端口的 mcdn；只用主机名会漏掉 IP:端口与
  /// mountaintoys。任一遗漏都会让 [VideoUtils.getCdnUrl] 把地址改写成 upos
  /// 官方节点，而 `uparams` 里的 `os=mcdn` 与节点绑定 → **403 黑屏**。
  static bool isPcdn(String url) =>
      _portRegex.hasMatch(url) || _mcdnHostRegex.hasMatch(url);

  /// 从候选直链里挑一条最可能不卡的。
  ///
  /// 规则：
  /// 1. 优先第一条**非 PCDN**的地址；
  /// 2. 全是 PCDN 时，退回第一条（不能返回空）。
  static String pick(Iterable<String> urls) {
    final list = urls.where((e) => e.isNotEmpty).toList(growable: false);
    if (list.isEmpty) return '';
    for (final url in list) {
      if (!isPcdn(url)) return url;
    }
    return list.first;
  }

  /// 把 [primary] 与 [backups] 合成候选表后择优。
  static String pickWithBackups(String? primary, Iterable<String>? backups) {
    return pick([
      if (primary != null && primary.isNotEmpty) primary,
      ...?backups,
    ]);
  }
}
