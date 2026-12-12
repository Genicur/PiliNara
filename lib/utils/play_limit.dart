/// 播放限制的可读文案。
///
/// 接口在「只能看一部分 / 完全不能播」时会给出原因，而不是直接报错：
/// * APP gRPC：`PlayViewReply.playLimit`（枚举）；
/// * Web：`/x/player/*/playurl` 响应里的 `play_check`
///   （`limit_play_reason` + `play_detail`）与同层的 `play_video_type`。
///
/// 不翻译这些字段的后果不是「播不了」，而是**播不了时没有任何提示**：档位
/// 列表为空，播放器只能显示通用错误，用户分不清是该登录、该开大会员，还是
/// 内容已下架。
abstract final class PlayLimitText {
  /// `play_check` 可能挂在响应根、`data`、`result` 或 `result.video_info` 下。
  static const _containers = ['data', 'result', 'video_info'];

  /// 从 Web 播放接口的响应体里取限制原因；没有限制时返回 null。
  static String? ofJson(Object? root) {
    final found = _find(root, 3);
    if (found == null) return null;
    final (reason, detail) = found;

    // 显式原因优先：有原因就是最终结论，不再看播放范围。
    if (reason.isNotEmpty) {
      return switch (reason) {
        'AREA_LIMIT' => '该视频存在区域限制，当前地区无法播放',
        'PAY_LIMIT' => '该视频为付费内容，购买后才能观看',
        'VIP_LIMIT' => '该视频需要大会员才能播放',
        'TIME_LOCK' => '该视频尚未到开放播放的时间',
        _ => '该视频存在播放限制（$reason）',
      };
    }

    // 原因缺失时才按范围判断。范围取值未知（接口会演进）时不拦：
    // 宁可让播放器自己报错，也不能把正常可播的响应判成受限。
    return switch (detail.toUpperCase()) {
      'PLAY_PREVIEW' || 'PREVIEW' => '该视频仅提供试看片段：请登录并在需要时开通大会员',
      'PLAY_NONE' || 'NONE' => '当前账号无法播放该视频：可能未登录、非大会员，或内容已下架、受地区限制',
      _ => null,
    };
  }

  /// APP gRPC 通道的 `PlayViewReply.play_limit.code` 取值。
  ///
  /// 这里刻意只接受 int，不收 protobuf 消息：判据是纯数值映射，不需要为此
  /// 把整个生成代码拉进依赖；顺带让这个文件保持零 import。
  ///
  /// `PLCUnkown`(0) 表示没有限制 —— 不能按字面当成「未知错误」，否则所有
  /// 正常播放的响应都会被判成受限。
  static String? ofGrpcCode(int code) {
    return switch (code) {
      1 => '该视频为付费稿件，购买后才能观看', // PLCUgcNotPayed
      2 => '该视频为充电专属，完成充电后才能观看', // PLCChargingPlusNotPass
      3 => '充电专属稿件：当前充电档位不足，升级后才能观看', // PLCChargingPlusUpgrade
      // 0 与后续新增取值都表示「没有明确限制」：这是一层提示，
      // 判错方向必须是不提示，而不是误拦可播的稿件。
      _ => null,
    };
  }

  static (String, String)? _find(Object? node, int depth) {
    if (depth < 0 || node is! Map) return null;

    final playCheck = node['play_check'];
    var reason = '';
    var detail = '';
    if (playCheck is Map) {
      reason = _str(playCheck['limit_play_reason']);
      detail = _str(playCheck['play_detail']);
    }
    // 少数响应只给 play_video_type，没有 play_check 对象
    if (detail.isEmpty) detail = _str(node['play_video_type']);
    if (playCheck is Map || detail.isNotEmpty) return (reason, detail);

    for (final name in _containers) {
      final child = _find(node[name], depth - 1);
      if (child != null) return child;
    }
    return null;
  }

  static String _str(Object? value) => value is String ? value : '';
}

// ci-check
