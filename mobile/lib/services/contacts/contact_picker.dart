export 'contact_picker_stub.dart' if (dart.library.js_interop) 'contact_picker_web.dart';

/// One person picked from the phone's contacts: only what the user chose to share.
class PickedContact {
  const PickedContact({required this.name, required this.phones});

  final String name;
  final List<String> phones;
}
