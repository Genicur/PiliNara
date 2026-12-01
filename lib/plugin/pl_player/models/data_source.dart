import 'package:PiliPlus/utils/path_utils.dart';
import 'package:path/path.dart' as path;

sealed class DataSource {
  final String videoSource;
  final String? audioSource;

  DataSource({
    required this.videoSource,
    required this.audioSource,
  });
}

class NetworkSource extends DataSource {
  NetworkSource({
    required super.videoSource,
    required super.audioSource,
    this.videoCandidates,
    this.audioCandidates,
  });

  /// 同一画质的备用节点（服务端下发的主地址 + backup_url）。
  ///
  /// PCDN 直链的签名与节点绑定，换 host 会 403；但**换节点**是有效的
  /// —— 不同 mcdn 节点的实际速度差异可以达到几倍。播放卡缓冲时按此列表
  /// 依次切换，是这里唯一可行的兜底手段。
  ///
  /// 为空表示没有备用节点，此时不做自动切换。
  final List<String>? videoCandidates;
  final List<String>? audioCandidates;

  /// [index] 对应的视频地址；越界返回 null。
  String? videoAt(int index) {
    final list = videoCandidates;
    if (list == null || index < 0 || index >= list.length) {
      return null;
    }
    return list[index];
  }

  String? audioAt(int index) {
    final list = audioCandidates;
    if (list == null || index < 0 || index >= list.length) {
      return null;
    }
    return list[index];
  }

  /// 可用节点数（没有候选时视为 1，即当前地址本身）。
  int get nodeCount {
    final n = videoCandidates?.length ?? 0;
    return n > 1 ? n : 1;
  }
}

class FileSource extends DataSource {
  final String dir;
  final bool isMp4;

  FileSource({
    required this.dir,
    required this.isMp4,
    required bool hasDashAudio,
    required String typeTag,
  }) : super(
         videoSource: path.join(
           dir,
           typeTag,
           isMp4 ? PathUtils.videoNameType1 : PathUtils.videoNameType2,
         ),
         audioSource: isMp4 || !hasDashAudio
             ? null
             : path.join(dir, typeTag, PathUtils.audioNameType2),
       );
}
