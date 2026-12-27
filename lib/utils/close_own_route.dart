import 'package:flutter/widgets.dart';

/// Closes the sheet, dialog or screen that [context] is in, and nothing else.
///
/// For use after a wait: closed by hand in the meantime, it is still there
/// while it slides away, and a bare pop would take the screen under it.
void closeOwnRoute(BuildContext context) {
  if (ModalRoute.of(context)!.isCurrent) Navigator.of(context).pop();
}
