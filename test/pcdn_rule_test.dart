import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/pcdn_picker.dart';
import 'package:PiliPlus/utils/play_limit.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PcdnPicker.isPcdn', () {
    test('端口与 mcdn 主机名都判为 PCDN', () {
      expect(
        PcdnPicker.isPcdn('https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/v1/res'),
        isTrue,
      );
      // 不带端口的 mcdn：只有主机名判据能抓到
      expect(
        PcdnPicker.isPcdn('https://abc.mcdn.bilivideo.com/upgcxcode/a.m4s'),
        isTrue,
      );
      // mountaintoys + 端口：曾被误判成普通地址而改写成 upos → 403
      expect(
        PcdnPicker.isPcdn('https://19e949o.edge.mountaintoys.cn:4483/v1/res'),
        isTrue,
      );
      // 裸 IP + 端口
      expect(PcdnPicker.isPcdn('http://1.2.3.4:8080/v1/res'), isTrue);
    });

    test('官方 upos 节点不是 PCDN', () {
      expect(
        PcdnPicker.isPcdn(
          'https://upos-sz-mirror08c.bilivideo.com/upgcxcode/1/2/a.m4s',
        ),
        isFalse,
      );
    });
  });

  group('getCdnUrl 不清洗 PCDN 直链', () {
    setUp(() {
      VideoUtils.cdnService = CDNService.ali;
      VideoUtils.customCDNUrl = null;
      VideoUtils.disableAudioCDN = false;
    });

    test('mountaintoys:端口 原样返回，不被改写成 upos', () {
      const url = 'https://19e949o.edge.mountaintoys.cn:4483/v1/resource/a.m4s';
      expect(VideoUtils.getCdnUrl([url]), url);
      // 显式指定节点也不能改写
      expect(VideoUtils.getCdnUrl([url], customHost: 'upos-sz-mirror08c.bilivideo.com'), url);
      // 换 host 的候选构造同样要拒绝
      expect(
        VideoUtils.hostReplaced(url, 'upos-sz-mirror08c.bilivideo.com'),
        isNull,
      );
    });

    test('不带端口的 mcdn host 也不被改写', () {
      const url = 'https://abc.mcdn.bilivideo.com/upgcxcode/a.m4s';
      expect(VideoUtils.hostReplaced(url, 'upos-sz-mirror08c.bilivideo.com'), isNull);
    });

    test('普通 upos 直链照常可替换', () {
      const url =
          'https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/video.m4s?e=1';
      expect(
        VideoUtils.hostReplaced(url, 'upos-sz-mirror08c.bilivideo.com'),
        contains('upos-sz-mirror08c.bilivideo.com'),
      );
    });
  });

  group('PlayLimitText', () {
    test('无 play_check / 无范围时不提示', () {
      expect(PlayLimitText.ofJson({'code': 0, 'data': {'dash': {}}}), isNull);
      expect(PlayLimitText.ofJson(null), isNull);
      expect(PlayLimitText.ofJson({'data': {'play_check': {}}}), isNull);
    });

    test('显式原因优先于播放范围', () {
      expect(
        PlayLimitText.ofJson({
          'data': {
            'play_check': {
              'play_detail': 'PLAY_PREVIEW',
              'limit_play_reason': 'VIP_LIMIT',
            },
          },
        }),
        contains('大会员'),
      );
    });

    test('只有范围时按试看 / 不可播给提示', () {
      expect(
        PlayLimitText.ofJson({
          'data': {
            'play_check': {'play_detail': 'PLAY_PREVIEW'},
          },
        }),
        contains('试看'),
      );
      // 深层嵌套（result.video_info）
      expect(
        PlayLimitText.ofJson({
          'result': {
            'video_info': {
              'play_check': {'play_detail': 'PLAY_NONE'},
            },
          },
        }),
        contains('无法播放'),
      );
      // 未知取值不拦
      expect(
        PlayLimitText.ofJson({
          'data': {
            'play_check': {'play_detail': 'SOMETHING_NEW'},
          },
        }),
        isNull,
      );
    });

    test('只给 play_video_type 的响应也能识别', () {
      expect(
        PlayLimitText.ofJson({'data': {'play_video_type': 'PLAY_NONE'}}),
        contains('无法播放'),
      );
    });
  });
}
