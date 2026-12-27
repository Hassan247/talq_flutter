import 'dart:async';

/// The screens of the app the customer opened, for the agent helping them.
/// Only names and times, sent a few at a time.
class ScreenTrail {
  /// Sends them, and tells whether they got there.
  final Future<bool> Function(List<Map<String, dynamic>> screens, bool hasLeft)
  send;

  /// Nobody is signed in yet, so they wait.
  final bool Function() canSend;

  /// How long screens gather before they go out.
  final Duration pause;

  /// How often it says that the customer is still there.
  final Duration beat;

  static const int _most = 30;

  List<({String name, DateTime at})> _waiting = [];
  String? _current;
  bool _isAway = false;
  Timer? _sending;
  Timer? _beating;

  ScreenTrail({
    required this.send,
    required this.canSend,
    this.pause = const Duration(seconds: 5),
    this.beat = const Duration(minutes: 5),
  });

  void show(String name) {
    final shown = name.trim();
    if (shown.isEmpty || shown == _current) return;
    _current = shown;
    if (!_isAway) _add(shown);
  }

  void _add(String name) {
    _waiting = _last([..._waiting, (name: name, at: DateTime.now())]);
    _plan();
    _beating ??= Timer.periodic(beat, (_) => _go(hasLeft: false));
  }

  /// Someone signed in, so what has waited can go.
  void ready() {
    if (_waiting.isNotEmpty) _plan();
  }

  void setActive(bool active) {
    if (_isAway != active) return;
    _isAway = !active;
    final current = _current;
    if (current == null) return;
    if (active) return _add(current);
    _beating?.cancel();
    _beating = null;
    _sending?.cancel();
    unawaited(_go(hasLeft: true));
  }

  /// Another customer's screens are not this one's.
  void clear() {
    _sending?.cancel();
    _beating?.cancel();
    _beating = null;
    _waiting = [];
    _current = null;
  }

  void _plan() {
    _sending?.cancel();
    _sending = Timer(pause, () => _go(hasLeft: _isAway));
  }

  Future<void> _go({required bool hasLeft}) async {
    if (!canSend()) return;
    final views = _waiting;
    _waiting = [];
    final now = DateTime.now();
    final arrived = await send([
      for (final view in views)
        {
          'name': view.name,
          'secondsAgo': now.difference(view.at).inSeconds.clamp(0, 86400),
        },
    ], hasLeft);
    if (!arrived) _waiting = _last([...views, ..._waiting]);
  }

  static List<T> _last<T>(List<T> all) =>
      all.length > _most ? all.sublist(all.length - _most) : all;
}
