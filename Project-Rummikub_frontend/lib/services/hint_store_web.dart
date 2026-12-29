import 'package:web/web.dart' as web;

// Storage can be off (private browsing): the hint then shows once per visit.

bool isSeen(String hint) {
  try {
    return web.window.localStorage.getItem('hint-$hint') != null;
  } catch (_) {
    return false;
  }
}

void setSeen(String hint) {
  try {
    web.window.localStorage.setItem('hint-$hint', '1');
  } catch (_) {}
}
