import 'contact_picker.dart';

/// No contacts access on this platform yet (native builds will plug a contacts plugin in here).
bool get contactPickerSupported => false;

Future<PickedContact?> pickContact() async => null;
