import 'dart:js_interop';

@JS('window.location')
external _BrowserLocation get _location;

extension type _BrowserLocation(JSObject _) implements JSObject {
  external set href(JSString value);
}

void openBusinessSite(String url) {
  _location.href = url.toJS;
}
