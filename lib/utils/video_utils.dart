import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/video/play/playview_convert.dart';
import 'package:PiliPlus/models/video/play/url.dart'
    show AudioItem, VideoItem, FormatItem;
import 'package:PiliPlus/models_new/live/live_room_play_info/codec.dart';
import 'package:PiliPlus/utils/cdn_node_store.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/pcdn_picker.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;

abstract final class VideoUtils {
  static CDNService cdnService = Pref.defaultCDNService;
  static String? customCDNUrl = Pref.customCDNUrl;
  static String? liveCdnUrl = Pref.liveCdnUrl;
  static bool disableAudioCDN = Pref.disableAudioCDN;

  static const _proxyTf = 'proxy-tf-all-ws.bilivideo.com';

  static final _mirrorRegex = RegExp(
    r'^https?://(?:upos-\w+-(?!302)\w+|(?:upos|proxy)-tf-[^/]+)\.(?:bilivideo|akamaized)\.(?:com|net)/upgcxcode',
  );

  static final _mCdnTfRegex = RegExp(
    r'^https?://(?:(?:(?:\d{1,3}\.){3}\d{1,3}|[^/]+\.mcdn\.bilivideo\.(?:com|cn|net))(?:\:\d{1,5})?/v\d/resource)',
  );

  static const _mediaHostSuffixes = [
    '.bilivideo.com',
    '.bilivideo.cn',
    '.acgvideo.com',
    '.akamaized.net',
    '.edge.mountaintoys.cn',
  ];

  // host 首段为 API/上报类前缀的域名不参与自定义节点替换
  static final _blockedHostPrefix = RegExp(r'^(?:bvc|data|pbp|api)\w*\.');

  /// PCDN 直链判定：签名与节点绑定，**换 host 必然 403**。
  ///
  /// 实测（2026-11-15，真实 APP 直链）：`xy36x250x117x106xy.mcdn.bilivideo.cn:8082`
  /// 原样请求 206，换成 upos-sz-mirror08c / cos / hw **全部 403**。
  /// 因此这类直链必须原样使用，不能参与 CDN 替换。
  ///
  /// 判据统一交给 [PcdnPicker.isPcdn]（端口 + mcdn 主机名取并集）：
  /// 这里曾经只认 `.mcdn.bilivideo.`，会漏掉 `IP:端口` 与
  /// `edge.mountaintoys.cn:4483` 型地址，导致它们被下面的兜底分支替换成
  /// upos → 403。目前只是靠播放前的探测兜着，属于白付一次探测延迟。
  static bool _isPcdnLockedUrl(String url) => PcdnPicker.isPcdn(url);

  /// 把 [url] 的 host 换成 [host]，返回候选地址（不改动原对象）。
  ///
  /// 仅用于「先探测、失败回退」流程：调用方需要拿到一个可以单独请求的候选
  /// 地址去验证可用性，而不是直接替换后交给播放器（换 host 常常 403）。
  ///
  /// 返回 null 表示该地址不该参与替换（非媒体 host、无 host 等）。
  static String? hostReplaced(String url, String host) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || host.isEmpty) {
      return null;
    }
    if (!_isReplaceableMediaHost(uri.host)) {
      return null;
    }
    // PCDN 直链的签名与节点绑定，换 host 只会拿到 403；
    // 返回 null 让调用方（[CdnProbe.resolve]）原样使用，顺便省掉一次探测。
    if (_isPcdnLockedUrl(url)) {
      return null;
    }
    return uri.replace(host: host).toString();
  }

  static bool _isReplaceableMediaHost(String host) {
    final lower = host.toLowerCase();
    if (_blockedHostPrefix.hasMatch(lower)) {
      return false;
    }
    return lower == 'edge.mountaintoys.cn' ||
        _mediaHostSuffixes.any(lower.endsWith);
  }

  /// 完整 URL 提取 host；纯 host 不得含路径/查询/锚点；空白视为 null
  static String? normalizeCustomCDNHost(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) {
      return null;
    }
    if (uri.hasScheme) {
      return uri.host.isEmpty ? null : uri.host;
    }
    if (trimmed.contains('/') ||
        trimmed.contains('?') ||
        trimmed.contains('#') ||
        trimmed.contains(' ')) {
      return null;
    }
    return trimmed;
  }

  /// 当前生效 CDN 的展示文本：自定义节点优先反查节点表标注地区运营商
  static String effectiveCdnDesc() {
    final host = customCDNUrl;
    if (host == null) {
      return cdnService.desc;
    }
    return CdnNodeStore.labelOf(host) ?? '自定义：$host';
  }

  /// 播放器打开链接失败时的提示文案与展示时长
  static (String message, Duration displayTime) openFailureHint() {
    final customHost = customCDNUrl;
    if (customHost != null) {
      return (
        '视频链接打开失败，重试中\n当前自定义CDN节点：$customHost，持续失败可尝试更换或清除',
        const Duration(milliseconds: 3000),
      );
    }
    if (cdnService != CDNService.baseUrl) {
      return (
        '视频链接打开失败，重试中\n当前CDN：${cdnService.desc}，持续失败可尝试切换',
        const Duration(milliseconds: 3000),
      );
    }
    return ('视频链接打开失败，重试中', const Duration(milliseconds: 500));
  }

  /// 替换 CDN host 时统一规范为 HTTPS 默认端口，清除 MCDN/PCDN 携带的非标端口与 http 协议
  static String _replaceCdnHost(Uri uri, String host) =>
      uri.replace(scheme: 'https', host: host, port: 443).toString();

  /// 仅允许标准 /upgcxcode/ 根路径且 uparams 声明参数完整的链接换到 UPOS；
  /// /v1/resource/upgcxcode/... 等 MCDN 边缘专用路径或缺失签名参数（如 trid）
  /// 换到 UPOS 必触发 403。
  static bool _canReplaceAsUpos(Uri uri) {
    if (!uri.path.startsWith('/upgcxcode/')) {
      return false;
    }
    final uparams = uri.queryParameters['uparams'];
    if (uparams != null && uparams.isNotEmpty) {
      for (final rawKey in uparams.split(',')) {
        final key = rawKey.trim();
        if (key.isEmpty) continue;
        final value = uri.queryParameters[key];
        if (value == null || value.isEmpty) {
          return false;
        }
      }
    }
    return true;
  }

  /// [customHost] 显式指定自定义节点（节点测速用）；未传时按 [applyCustomCDN]
  /// 决定是否采用全局自定义节点。全局自定义生效时完全旁路枚举语义。
  static String getCdnUrl(
    Iterable<String> urls, {
    CDNService? defaultCDNService,
    String? customHost,
    bool applyCustomCDN = true,
    bool isAudio = false,
    bool allowProbe = false,
  }) {
    // 【最优先：PCDN 直链一律不换 host】
    //
    // 实测（2026-11-15，三个视频 × 六个节点，逐条验证）：
    //   APP 直链原样（mcdn）→ 206
    //   换成 08c / 08ct / cos / coso1 / hw / ali → **全部 403**
    // 原因是 `uparams` 里含 `os=mcdn`，签名与节点绑定，换 host 即失效。
    //
    // 这个判断必须放在**最前面**：一旦进入下面按 host 分流的逻辑，
    // `/upgcxcode/` 分支会走到 replace(host:)，替换照样发生。
    final first = urls.firstWhere((e) => e.isNotEmpty, orElse: () => '');
    if (first.isNotEmpty && _isPcdnLockedUrl(first)) {
      // PCDN 直链的签名（uparams 含 os=mcdn）与节点绑定，换 host 会 403。
      //
      // 一律原样返回；探测与替换由 [CdnProbe] 在播放前统一负责。
      // 注意：这里**不**提前返回候选地址。
      //
      // PCDN 直链必须由 CdnProbe 在播放前统一处理：它拿到原始地址后构造候选、
      // 探测、失败回退。如果这里先替换成候选，CdnProbe 再看到 host 已匹配就会
      // 认为「无需替换」而跳过探测 —— 用户最终拿到一个 403 的地址（表现为
      // 播放信息里 coso1 + Resolution 0x0、无法播放）。
      //
      // allowProbe 只作为「调用方会负责探测」的标记，返回的仍是原始地址。
      return first;
    }

    defaultCDNService ??= cdnService;
    customHost ??= applyCustomCDN ? customCDNUrl : null;
    final skipAudioCdn = isAudio && disableAudioCDN;
    if (skipAudioCdn) {
      customHost = null;
    }

    // 【PCDN 降优先级】原样播放时，优先选不带端口的官方节点。
    // APP 通道下发的直链里 PCDN（mcdn / mountaintoys:端口）占多数，
    // 冷门视频会慢到没法看；upos 官方节点速度稳定。
    // 注意：这里只挑「用哪条」，不改变已有 CDN 替换逻辑。
    if (customHost == null && defaultCDNService == CDNService.baseUrl) {
      return Pref.preferNonPcdn ? PcdnPicker.pick(urls) : urls.first;
    }

    if (customHost == null &&
        defaultCDNService == CDNService.akamai &&
        !skipAudioCdn) {
      // Akamai URLs have their own signature (e.g. hdnts). Replacing another
      // CDN's host preserves the wrong signature and results in HTTP 403.
      // Keep the API-provided URL intact, including its encoded query string.
      return urls.firstWhere(
        (url) => Uri.tryParse(url)?.host == CDNService.akamai.host,
        orElse: () => urls.first,
      );
    }

    String? mcdnTf;
    String? mcdnMirror;
    String? mcdnUpgcxcode;

    String last = '';
    for (final url in urls) {
      last = url;
      if (_mirrorRegex.hasMatch(url)) {
        final uri = Uri.parse(url);
        if (uri.queryParameters['os'] == 'mcdn') {
          // upos-sz-mirrorcoso1.bilivideo.com os=mcdn
          if (_canReplaceAsUpos(uri)) {
            mcdnMirror ??= url;
          }
          continue;
        } else {
          if (customHost != null) {
            return _replaceCdnHost(uri, customHost);
          }
          if (defaultCDNService == CDNService.backupUrl || skipAudioCdn) {
            return url;
          }
          return _replaceCdnHost(uri, defaultCDNService.host!);
        }
      }

      if (_mCdnTfRegex.hasMatch(url)) {
        mcdnTf ??= url;
        continue;
      }

      // upos-\w*-302.* & bcache & mcdn host with standard /upgcxcode/ path
      if (url.contains('/upgcxcode/')) {
        final uri = Uri.tryParse(url);
        if (uri != null && _canReplaceAsUpos(uri)) {
          mcdnUpgcxcode ??= url;
        }
        continue;
      }

      // may be deprecated
      if (url.contains('szbdyd.com')) {
        final uri = Uri.parse(url);
        final hostname =
            uri.queryParameters['xy_usource'] ??
            customHost ??
            defaultCDNService.host;
        return uri
            .replace(scheme: 'https', host: hostname, port: 443)
            .toString();
      }

      if (kDebugMode) {
        debugPrint('unknown cdn type: $url');
      }
    }

    final fallbackUpgcxcode = mcdnMirror ?? mcdnUpgcxcode;
    if (fallbackUpgcxcode != null) {
      if (skipAudioCdn) {
        return fallbackUpgcxcode;
      }
      // 【PCDN 直链不可换 host】实测：`*.mcdn.bilivideo.*:端口` 型直链的签名
      // 与节点绑定，换任何 host（含 upos 镜像）都返回 403，表现为黑屏/加载失败。
      // 与上游的 `_canReplaceAsUpos` 互补：后者看路径与 uparams 完整性，
      // 但 `mcdn.bilivideo.cn:8082/upgcxcode/...` 这种参数齐全的 PCDN 直链
      // 仍会通过，只有端口/主机名判据能拦住。
      if (_isPcdnLockedUrl(fallbackUpgcxcode)) {
        return fallbackUpgcxcode;
      }
      final uri = Uri.parse(fallbackUpgcxcode);
      if (customHost != null && _isReplaceableMediaHost(uri.host)) {
        return _replaceCdnHost(uri, customHost);
      }
      return _replaceCdnHost(
        uri,
        defaultCDNService.host ?? CDNService.ali.host!,
      );
    }
    return mcdnTf == null
        ? last
        : Uri(
            scheme: 'https',
            host: _proxyTf,
            queryParameters: {'url': mcdnTf},
          ).toString();
  }

  static String getLiveCdnUrl(CodecItem e, {int index = 0}) {
    final urlInfo = e.urlInfo.getOrFirst(index);
    return (liveCdnUrl ?? urlInfo.host) + e.baseUrl + urlInfo.extra;
  }

  static VideoDecodeFormatType selectCodec(
    Iterable<String> codecs,
    List<VideoDecodeFormatType> preferCodecs,
  ) {
    if (preferCodecs.isNotEmpty) {
      int bestIndex = preferCodecs.length;
      for (final e in codecs) {
        for (int i = 0; i < bestIndex; i++) {
          if (preferCodecs[i].codes.any(e.startsWith)) {
            bestIndex = i;
            if (bestIndex == 0) {
              return preferCodecs[0];
            }
            break;
          }
        }
      }
      if (bestIndex < preferCodecs.length) {
        return preferCodecs[bestIndex];
      }
    }
    return VideoDecodeFormatType.fromString(codecs.first);
  }

  /// 在已下发的档位里挑**最高的非 HDR** 档位。
  ///
  /// 用途：本项目播放链路只有 8bit 输出，HDR Vivid(129)/HDR 真彩(125)/
  /// 杜比视界(126) 放出来会发灰偏色，所以「锁定最高画质」要跳过这三个。
  /// 8K(127) 保留——它只是分辨率高，不是 HDR。
  ///
  /// 返回值保证出现在 [videoList] 里；[videoList] 为空时返回 null。
  static int? highestNonHdrQuality(List<VideoItem> videoList) {
    if (videoList.isEmpty) return null;
    // dash.video 已按 id 降序（转换层保证），第一条非 HDR 即最高非 HDR
    for (final v in videoList) {
      if (!PlayViewConverter.isHdrQuality(v.id)) return v.id;
    }
    // 全是 HDR（极罕见）：退回最高档，至少不会黑屏
    return videoList.first.id;
  }

  static int _findAvailableVideoQuality(
    List<VideoItem> videoList,
    List<int>? acceptQuality,
    int preferQuality,
  ) {
    final highestVideoQa = videoList.first.id;
    if (preferQuality >= highestVideoQa) {
      return highestVideoQa;
    }

    if (acceptQuality != null && acceptQuality.isNotEmpty) {
      return acceptQuality.findTargetMedia((e) => e, preferQuality);
    }

    return videoList.findTargetMedia((e) => e.id, preferQuality).quality.code;
  }

  static (
    int targetQuality,
    FormatItem targetFormat,
    VideoDecodeFormatType targetDecode,
    VideoItem targetVideo,
  )
  findTargetVideo(
    List<VideoItem> videoList,
    int preferQuality,
    List<int>? acceptQuality,
    List<FormatItem> supportFormats,
    List<VideoDecodeFormatType> preferCodecs,
  ) {
    assert(videoList.isNotEmpty);

    final targetQuality = _findAvailableVideoQuality(
      videoList,
      acceptQuality,
      preferQuality,
    );

    final targetFormat = supportFormats.firstWhere(
      (e) => e.quality == targetQuality,
      orElse: () => supportFormats.first,
    );

    final targetDecode = VideoUtils.selectCodec(
      targetFormat.codecs!,
      preferCodecs,
    );

    final targetQaVideoList = videoList
        .where((e) => e.id == targetQuality)
        .toList();

    final targetVideo = targetQaVideoList.firstWhere(
      (e) => targetDecode.codes.any(e.codecs!.startsWith),
      orElse: () => targetQaVideoList.first,
    );

    return (targetVideo.id, targetFormat, targetDecode, targetVideo);
  }

  static AudioItem findTargetAudio(
    List<AudioItem> audioList,
    int preferQuality,
  ) {
    assert(audioList.isNotEmpty);

    final preferredRank = AudioQuality.fromCode(preferQuality).rank;
    return audioList.findTargetMedia(
      (audio) => AudioQuality.fromCode(audio.id).rank,
      preferredRank,
    );
  }
}
