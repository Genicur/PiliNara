import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart';

typedef _RcmdBatchContext = ({
  Account account,
  List<RcmdSource> sources,
  List<Object?> filters,
});

class RcmdController extends CommonListController<
    List<BaseRcmdVideoItemModel>, BaseRcmdVideoItemModel> {
  late bool enableSaveLastData = Pref.enableSaveLastData;
  List<RcmdSource> rcmdSources = Pref.rcmdSources;
  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  final _sourcePages = <RcmdSource, int>{};
  final _pendingVideos = <BaseRcmdVideoItemModel>[];
  DateTime? _pendingFetchedAt;
  _RcmdBatchContext? _batchContext;
  static const _pendingMaxAge = Duration(minutes: 30);
  /// 去重后整批都被过滤时，最多连续再取几次，避免刷不出新内容。
  static const _maxDedupRetry = 4;
  static const _maxSeenKeys = 5000;
  double _lastScrollOffset = 0;
  bool _replaceOnNextBatch = false;
  bool _refreshRequested = false;
  Future<void>? _loadingFuture;
  int _generation = 0;

  /// 首页推荐去重：记录本次会话已出现过的视频，避免跨批次重复。
  bool dedupRcmd = Pref.dedupRcmd;
  final _seenKeys = <String>{};

  static String? _keyOf(BaseRcmdVideoItemModel item) {
    final aid = item.aid;
    if (aid != null && aid != 0) return 'av${aid}';
    final bvid = item.bvid;
    if (bvid != null && bvid.isNotEmpty) return bvid;
    return null;
  }

  /// 重新以「当前可见列表 + 待展示缓存」为准同步去重记录。
  ///
  /// 刷新时如果保留了旧内容，这些视频仍显示在页面上，
  /// 必须继续算作「已出现」，否则下一批会把它们当新视频再塞一遍。
  void _reseedSeen(List<BaseRcmdVideoItemModel>? visible) {
    if (!dedupRcmd) return;
    _seenKeys.clear();
    if (visible != null) {
      for (final item in visible) {
        final key = _keyOf(item);
        if (key != null) _seenKeys.add(key);
      }
    }
    for (final item in _pendingVideos) {
      final key = _keyOf(item);
      if (key != null) _seenKeys.add(key);
    }
  }

  /// 过滤掉已经出现过的视频，只保留新内容。
  List<BaseRcmdVideoItemModel> _dedup(List<BaseRcmdVideoItemModel> list) {
    if (!dedupRcmd) return list;
    // 记录无限增长最终会把一切都判成重复。超过上限就整体重置，
    // 相当于让「老视频」在很久之后可以重新出现，行为自愈。
    if (_seenKeys.length > _maxSeenKeys) _seenKeys.clear();
    final fresh = <BaseRcmdVideoItemModel>[];
    for (final item in list) {
      final key = _keyOf(item);
      if (key == null) {
        fresh.add(item);
        continue;
      }
      if (_seenKeys.add(key)) fresh.add(item);
    }
    return fresh;
  }

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    scrollController.addListener(_loadMoreOnScroll);
    page = 0;
    queryData();
  }

  void _loadMoreOnScroll() {
    if (scrollController.positions.length != 1) return;
    final position = scrollController.position;
    final movingDown = position.pixels > _lastScrollOffset;
    _lastScrollOffset = position.pixels;
    if (Pref.rcmdLoadLimit > 0 && !isLoading && movingDown &&
        position.extentBefore > 0 && position.extentAfter < 200) {
      onLoadMore();
    }
  }

  Future<LoadingState<List<BaseRcmdVideoItemModel>>> _fetch(
    RcmdSource source,
    int freshIdx,
  ) async {
    try {
      return await switch (source) {
        RcmdSource.app => VideoHttp.rcmdVideoListApp(freshIdx: freshIdx),
        RcmdSource.web => VideoHttp.rcmdVideoList(freshIdx: freshIdx, ps: 20),
        RcmdSource.desktop => VideoHttp.rcmdVideoList(
          freshIdx: freshIdx, ps: 30, desktop: true,
        ),
      };
    } catch (e) {
      return Error(e.toString());
    }
  }

  @override
  Future<LoadingState<List<BaseRcmdVideoItemModel>>> customGetData() async {
    final generation = _generation;
    final sources = List<RcmdSource>.of(rcmdSources);
    final results = await Future.wait([
      for (final source in sources) _fetch(source, _sourcePages[source] ?? 0),
    ]);
    if (isClosed || generation != _generation) return const Success([]);

    final lists = <List<BaseRcmdVideoItemModel>>[];
    Error? error;
    for (var i = 0; i < results.length; i++) {
      switch (results[i]) {
        case Success(:final response):
          lists.add(response);
          _sourcePages[sources[i]] = (_sourcePages[sources[i]] ?? 0) + 1;
        case Error failure:
          error = failure;
          logger.w('${sources[i].label}推荐获取失败: $failure');
        default:
      }
    }
    if (lists.isEmpty) return error ?? const Error('推荐获取失败');
    if (sources.length == 1) return Success(_dedup(lists.single));

    final seen = <String>{};
    final merged = <BaseRcmdVideoItemModel>[];
    for (var index = 0; lists.any((list) => index < list.length); index++) {
      for (final list in lists) {
        if (index >= list.length) continue;
        final item = list[index];
        final key = item.aid != null ? 'av${item.aid}' : item.bvid;
        if (key == null || seen.add(key)) merged.add(item);
      }
    }
    return Success(_dedup(merged));
  }

  _RcmdBatchContext _readBatchContext() => (
    account: Accounts.get(.recommend),
    sources: List<RcmdSource>.of(rcmdSources),
    filters: <Object?>[
      Pref.banWordForRecommend,
      Pref.banWordForRecommendUpName,
      Pref.banWordForZone,
      Pref.minDurationForRcmd,
      Pref.minPlayForRcmd,
      Pref.minLikeRatioForRecommend,
      Pref.exemptFilterForFollowed,
      Pref.removeBlockedRcmd,
      Set<int>.of(Pref.blackMids),
      Pref.whitelistMids.keys.toSet(),
      Pref.recommendBlockedMids.keys.toSet(),
    ],
  );

  bool _hasBatchContextChanged(_RcmdBatchContext context) {
    final previous = _batchContext;
    const equality = DeepCollectionEquality();
    return previous == null || previous.account != context.account ||
        !equality.equals(previous.sources, context.sources) ||
        !equality.equals(previous.filters, context.filters);
  }

  void _invalidateBatchContext(_RcmdBatchContext context) {
    final accountChanged = _batchContext != null &&
        _batchContext!.account != context.account;
    _batchContext = context;
    _generation++;
    _pendingVideos.clear();
    _pendingFetchedAt = null;
    _sourcePages.clear();
    _seenKeys.clear();
    page = 0;
    isLoading = false;
    _loadingFuture = null;
    _refreshRequested = false;
    if (accountChanged) _replaceOnNextBatch = true;
  }

  @override
  Future<void> queryData([bool isRefresh = true]) {
    if (isClosed) return Future.value();
    final context = _readBatchContext();
    if (_hasBatchContextChanged(context)) _invalidateBatchContext(context);
    if (_loadingFuture != null) {
      _refreshRequested |= isRefresh;
      return _loadingFuture!;
    }
    return _loadingFuture = _loadBatch(isRefresh);
  }

  Future<void> _loadBatch(bool isRefresh) async {
    if (_replaceOnNextBatch ||
        loadingState.value is! Success<List<BaseRcmdVideoItemModel>?>) {
      isRefresh = true;
    }
    final generation = _generation;
    isLoading = true;
    try {
      if (_pendingFetchedAt != null &&
          DateTime.now().difference(_pendingFetchedAt!) >= _pendingMaxAge) {
        _pendingVideos.clear();
        _pendingFetchedAt = null;
      }
      final usePending = _pendingVideos.isNotEmpty;
      if (isRefresh) {
        if (!usePending) _sourcePages.clear();
      }
      // 缓存也异步交付，避免列表构建时触发加载更多并立即修改响应式列表。
      var res = await (usePending
          ? Future.value(Success(_pendingVideos))
          : customGetData());
      if (isClosed || generation != _generation) return;
      // 去重可能把整批都滤掉（推荐源内容高度重合时很常见）。
      // 此时继续取下一批，直到拿到新内容或用尽重试次数。
      if (dedupRcmd && !usePending) {
        for (var attempt = 0; attempt < _maxDedupRetry; attempt++) {
          final List<BaseRcmdVideoItemModel> current;
          if (res case Success(:final response)) {
            current = response;
          } else {
            break;
          }
          if (current.isNotEmpty) break;
          final retry = await customGetData();
          if (isClosed || generation != _generation) return;
          res = retry;
        }
      }
      isRefresh |= _refreshRequested;
      final context = _readBatchContext();
      if (_hasBatchContextChanged(context)) {
        _invalidateBatchContext(context);
        return await queryData(isRefresh);
      }
      _refreshRequested = false;
      if (res case Success(:final response)) {
        if (!usePending) {
          _pendingVideos.addAll(response);
          _pendingFetchedAt = DateTime.now();
        }
        final limit = Pref.rcmdLoadLimit;
        final count = limit > 0 && limit < _pendingVideos.length
            ? limit : _pendingVideos.length;
        final items = _pendingVideos.sublist(0, count);
        _pendingVideos.removeRange(0, count);
        if (_pendingVideos.isEmpty) _pendingFetchedAt = null;
        if (isRefresh) {
          int? nextRefreshAt;
          if (enableSaveLastData && !_replaceOnNextBatch) {
            if (loadingState.value case Success(:final response)) {
              if (response != null && response.isNotEmpty) {
                nextRefreshAt = savedRcmdTip ? items.length : null;
                items.addAll(response.length > 200 ? response.take(50) : response);
              }
            }
          }
          page = 0;
          lastRefreshAt = nextRefreshAt;
          loadingState.value = Success(items);
          _reseedSeen(items);
        } else if (loadingState.value case Success(:final response)) {
          response?.addAll(items);
          loadingState.refresh();
          _reseedSeen(response);
        }
        _replaceOnNextBatch = false;
        page++;
      } else if (res case Error failure) {
        if (isRefresh && (_replaceOnNextBatch || !enableSaveLastData ||
            loadingState.value is! Success<List<BaseRcmdVideoItemModel>?>)) {
          lastRefreshAt = null;
          loadingState.value = failure;
        } else {
          failure.toast();
        }
      }
    } finally {
      if (generation == _generation) {
        isLoading = false;
        _loadingFuture = null;
      }
    }
  }

  @override
  Future<void> onRefresh() {
    return queryData();
  }

  Future<void> switchSources(List<RcmdSource> sources) {
    rcmdSources = List.of(sources);
    return onReload();
  }
}
