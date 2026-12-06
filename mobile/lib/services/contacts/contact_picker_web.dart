import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'contact_picker.dart';

/// The browser's Contact Picker (Chrome on Android): the phone shows its own contacts list and
/// the user picks one person. The page never sees the rest of the address book.
bool get contactPickerSupported {
  final navigator = globalContext['navigator'] as JSObject?;
  return navigator != null && navigator.has('contacts') && globalContext.has('ContactsManager');
}

Future<PickedContact?> pickContact() async {
  if (!contactPickerSupported) return null;
  final contacts = (globalContext['navigator'] as JSObject)['contacts'] as JSObject;
  final options = JSObject()..['multiple'] = false.toJS;
  final props = <JSString>['name'.toJS, 'tel'.toJS].toJS;
  final result = await contacts.callMethod<JSPromise<JSArray<JSObject>>>('select'.toJS, props, options).toDart;
  final list = result.toDart;
  if (list.isEmpty) return null;
  final c = list.first;
  List<String> strings(String key) {
    final v = c[key];
    if (v == null) return const [];
    return (v as JSArray<JSString>).toDart.map((s) => s.toDart).toList();
  }

  final names = strings('name');
  return PickedContact(name: names.isEmpty ? '' : names.first, phones: strings('tel'));
}
