Future<void> registerNotifications(String uid) async {
  try {
    final messaging = FirebaseMessaging.instance;

    final settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    if (settings.authorizationStatus ==
        AuthorizationStatus.denied) {
      debugPrint('Notifications refusées.');
      return;
    }

    final token = await messaging.getToken();

    if (token == null) return;

    final devices = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('devices');

    await devices.doc(token).set({
      'token': token,
      'updatedAt': FieldValue.serverTimestamp(),
    });

    messaging.onTokenRefresh.listen((newToken) async {
      await devices.doc(newToken).set({
        'token': newToken,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    debugPrint('Notifications configurées.');
  } catch (e) {
    debugPrint('Erreur notifications : $e');
  }
}
