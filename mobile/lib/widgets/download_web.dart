// Web implementation: triggers a browser download via a Blob URL.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

void downloadText(String filename, String content) {
  final blob = (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(
    [content.toJS].toJS,
    {'type': 'text/csv'}.jsify(),
  );
  final urls = globalContext['URL'] as JSObject;
  final url = urls.callMethod<JSString>('createObjectURL'.toJS, blob);
  final document = globalContext['document'] as JSObject;
  final link = document.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
  link['href'] = url;
  link.callMethod<JSAny?>('setAttribute'.toJS, 'download'.toJS, filename.toJS);
  link.callMethod<JSAny?>('click'.toJS);
  urls.callMethod<JSAny?>('revokeObjectURL'.toJS, url);
}
