import 'dart:async';

/// One short-lived lookup for the active DASH selection. The result never
/// supplies bytes to an existing transport: the next source validates itself.
class BtrSourcePrefetch<T extends Object> {
  final _age = Stopwatch();
  Object? _key;
  Future<T?>? _pending;

  void clear() {
    _pending = null;
    _key = null;
    _age.stop();
  }

  void prime(Object key, Future<T> Function() request) {
    if (_key == key && _pending != null) return;
    _key = key;
    _age
      ..reset()
      ..start();
    _pending = _load(request);
  }

  Future<T?> _load(Future<T> Function() request) async {
    try {
      return await request().timeout(const Duration(seconds: 8));
    } catch (_) {
      return null;
    }
  }

  Future<T?>? take(Object key) {
    final result = _key == key && _age.elapsed < const Duration(seconds: 45)
        ? _pending
        : null;
    clear();
    return result;
  }
}
