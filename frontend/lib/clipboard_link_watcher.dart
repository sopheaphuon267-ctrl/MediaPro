import 'package:flutter/services.dart';

class ClipboardLinkWatcher {
  String? _lastSeenUrl;
  String? _dismissedUrl;

  Future<String?> checkForNewUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim();
    if (raw == null || raw.isEmpty) return null;

    final uri = Uri.tryParse(raw);
    final isValid =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    if (!isValid) return null;

    if (raw == _lastSeenUrl || raw == _dismissedUrl) {
      return null;
    }

    _lastSeenUrl = raw;
    return raw;
  }

  void dismissCurrent(String url) {
    _dismissedUrl = url;
  }

  void resetDismissed() {
    _dismissedUrl = null;
  }
}
