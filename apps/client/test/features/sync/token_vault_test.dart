import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wcalendar/core/storage/preferences.dart';
import 'package:wcalendar/core/storage/token_vault.dart';
import 'package:wcalendar/data/providers.dart';
import 'package:wcalendar/features/sync/application/account_controller.dart';

import '../../support.dart';
import '../sharing/sharing_flow_test.dart' show signedIn;
import 'fake_sync_server.dart';

void main() {
  test('tokens move from preferences to the vault and back', () async {
    SharedPreferences.setMockInitialValues(signedIn());
    final prefs = await SharedPreferences.getInstance();
    final vault = MemoryTokenVault();
    final db = testDatabase();
    final server = FakeSyncServer()..offline = true;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        tokenVaultProvider.overrideWithValue(vault),
        databaseProvider.overrideWithValue(db),
        syncHttpClientProvider.overrideWithValue(server.httpClient),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final state = container.listen(accountControllerProvider, (_, _) {}).read();
    expect(state.session!.tokens!.refreshToken, 'refresh');
    final stored = jsonDecode(prefs.getString('account.session')!) as Map;
    expect(stored.containsKey('tokens'), isFalse);
    expect(stored['user'], isNotNull);
    expect((jsonDecode(vault.read()!) as Map)['refreshToken'], 'refresh');

    // A new start reads the tokens from the vault.
    final again = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        tokenVaultProvider.overrideWithValue(vault),
        databaseProvider.overrideWithValue(db),
        syncHttpClientProvider.overrideWithValue(server.httpClient),
      ],
    );
    addTearDown(again.dispose);
    expect(
      again
          .listen(accountControllerProvider, (_, _) {})
          .read()
          .session!
          .tokens!
          .accessToken,
      'token',
    );
  });
}
