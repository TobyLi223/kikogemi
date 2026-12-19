import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/eara_api_service.dart';
import '../services/storage_service.dart';

/// 首页内容源（asmr.one 即 Kikoeru 在线服务，与自建 Kikoeru 归为同一源）。
/// - [kikoeru]：Kikoeru / asmr.one；已配置服务器时直连，未登录时自动走 Eara asmr-one 通道。
/// - [eara]：Eara（经 earaasmr.com `/api/jp-asmr` 通道访问）。
enum HomeFeedSource {
  kikoeru('kikoeru', 'Kikoeru'),
  eara('eara', 'Eara');

  const HomeFeedSource(this.key, this.label);

  final String key;
  final String label;

  static HomeFeedSource fromKey(String? raw) {
    if (raw == eara.key) return HomeFeedSource.eara;
    return HomeFeedSource.kikoeru;
  }
}

class HomeSourceNotifier extends StateNotifier<HomeFeedSource> {
  HomeSourceNotifier()
      : super(HomeFeedSource.fromKey(StorageService.getString(prefKey)));

  static const String prefKey = 'pref_home_feed_source';

  Future<void> setSource(HomeFeedSource source) async {
    if (state != source) {
      state = source;
    }
    await StorageService.setString(prefKey, source.key);
  }
}

final homeSourceProvider =
    StateNotifierProvider<HomeSourceNotifier, HomeFeedSource>(
  (ref) => HomeSourceNotifier(),
);

class EaraDefaultSubSourceNotifier extends StateNotifier<EaraSearchSource> {
  EaraDefaultSubSourceNotifier() : super(_readInitial());

  static const String prefKey = 'pref_eara_default_source';

  static EaraSearchSource _readInitial() {
    final raw = StorageService.getString(prefKey);
    if (raw == EaraSearchSource.asmrOne.apiPath) {
      return EaraSearchSource.asmrOne;
    }
    return EaraSearchSource.japaneseAsmr;
  }

  Future<void> setSource(EaraSearchSource source) async {
    if (state != source) {
      state = source;
    }
    await StorageService.setString(prefKey, source.apiPath);
  }
}

final earaDefaultSubSourceProvider =
    StateNotifierProvider<EaraDefaultSubSourceNotifier, EaraSearchSource>(
  (ref) => EaraDefaultSubSourceNotifier(),
);

/// Eara 配置变更计数器，用于在设置页保存后通知首页自动刷新。
final earaConfigVersionProvider = StateProvider<int>((ref) => 0);
