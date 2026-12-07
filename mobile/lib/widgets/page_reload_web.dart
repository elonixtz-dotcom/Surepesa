import 'dart:js_interop';
import 'dart:js_interop_unsafe';

const _key = 'sp_reloaded_at';

/// Reloads the browser page, fetching the latest build. Returns true once the reload is asked for.
bool reloadPage() {
  globalContext.getProperty<JSObject>('location'.toJS).callMethod<JSAny?>('reload'.toJS);
  return true;
}

/// Reloads the page unless it already did so in the last minute, so a page that keeps failing
/// cannot loop. Returns true when a reload was asked for.
bool reloadPageOnce() {
  try {
    final storage = globalContext.getProperty<JSObject>('sessionStorage'.toJS);
    final last = int.tryParse(storage.callMethod<JSString?>('getItem'.toJS, _key.toJS)?.toDart ?? '') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < 60000) return false;
    storage.callMethod<JSAny?>('setItem'.toJS, _key.toJS, '$now'.toJS);
  } catch (_) {
    return false; // storage blocked: leave it to the Try again button
  }
  return reloadPage();
}
