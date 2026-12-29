import 'package:flutter/foundation.dart' show visibleForTesting;

import 'hint_store_stub.dart' if (dart.library.js_interop) 'hint_store_web.dart'
    as store;

/// Which first-time hints this player has already followed. The web app
/// remembers them in the browser; elsewhere they last until the app closes.
class HintStore {
  HintStore._();

  static final _seen = <String>{};

  static bool seen(String hint) => _seen.contains(hint) || store.isSeen(hint);

  static void markSeen(String hint) {
    if (_seen.add(hint)) store.setSeen(hint);
  }

  @visibleForTesting
  static void reset() => _seen.clear();
}
