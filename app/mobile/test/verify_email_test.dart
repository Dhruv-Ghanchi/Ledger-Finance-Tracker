import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_mobile/core/providers/auth_provider.dart';
import 'package:ledger_mobile/features/auth/verify_email_screen.dart';

class _FakeAuth extends AuthNotifier {
  _FakeAuth() : super(Dio(), autoInit: false);
  int reloads = 0;
  @override
  Future<User?> reloadUser() async {
    reloads++;
    return null;
  }
}

void main() {
  testWidgets('verify screen has no manual button and re-checks on its own', (tester) async {
    final fake = _FakeAuth();
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith((ref) => fake)],
      child: const MaterialApp(home: VerifyEmailScreen()),
    ));
    expect(find.byKey(const Key('verify-check')), findsNothing);
    expect(find.text('Waiting for you to open the link…'), findsOneWidget);
    expect(fake.reloads, 0);
    await tester.pump(VerifyEmailScreenPoll.interval);
    expect(fake.reloads, 1);
    await tester.pump(VerifyEmailScreenPoll.interval);
    expect(fake.reloads, 2);
    // Leaving the screen stops the polling.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(VerifyEmailScreenPoll.interval * 3);
    expect(fake.reloads, 2);
  });
}
