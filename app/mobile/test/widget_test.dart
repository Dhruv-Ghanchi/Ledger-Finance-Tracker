import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_mobile/core/widgets/luxury_sheet.dart';
import 'package:ledger_mobile/features/auth/login_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_mobile/core/network/api_client.dart';
import 'package:ledger_mobile/core/utils/formatters.dart';
import 'package:ledger_mobile/core/utils/fy.dart';
import 'package:ledger_mobile/core/utils/premium.dart';

void main() {
  group('formatINR', () {
    test('formats Indian style with lakh grouping', () {
      expect(formatINR(1234567), '₹12,34,567');
      expect(formatINR(1234.5), '₹1,234.50');
      expect(formatINR(1899.75), '₹1,899.75'); // paise never rounded away
      expect(formatINR(43100.25), '₹43,100.25');
      expect(const InrFormat().format(-1899.75), '-₹1,899.75');
      expect(formatINR(0), '₹0');
      expect(formatINR(-5000), '-₹5,000');
    });

    test('compact mode uses K / L / Cr', () {
      expect(formatINR(5000, compact: true), '₹5.0K');
      expect(formatINR(123456, compact: true), '₹1.23 L');
      expect(formatINR(12345678, compact: true), '₹1.23 Cr');
    });

    test('axis ticks stay distinct below 10 units', () {
      expect(axisTick(500), '500');
      expect(axisTick(700), '700');
      expect(axisTick(1050), '1.1k');
      expect(axisTick(1400), '1.4k');
      expect(axisTick(25000), '25k');
      expect(axisTick(-150000), '-1.5L');
    });

    test('sign prefix only on positive values', () {
      expect(formatINR(100, sign: true), '+₹100');
      expect(formatINR(-100, sign: true), '-₹100');
      expect(formatINR(0, sign: true), '₹0');
    });
  });

  group('financial year helpers', () {
    test('currentFYStart uses April as the boundary', () {
      expect(currentFYStart(DateTime(2026, 3, 31)), 2025);
      expect(currentFYStart(DateTime(2026, 4, 1)), 2026);
      expect(currentFYStart(DateTime(2026, 12, 1)), 2026);
    });

    test('fyLabel is two-digit suffix', () {
      expect(fyLabel(2025), 'FY 2025-26');
    });

    test('fyMonths returns Apr..Mar in order', () {
      final months = fyMonths(2025);
      expect(months.length, 12);
      expect(months.first.month, 4);
      expect(months.first.year, 2025);
      expect(months.last.month, 3);
      expect(months.last.year, 2026);
    });

    test('recentFYs returns newest first', () {
      final fys = recentFYs(3);
      expect(fys.length, 3);
      expect(fys[0] > fys[1], true);
      expect(fys[1] > fys[2], true);
    });
  });

  group('premium helpers', () {
    test('lifetime plans never expire', () {
      expect(hasPremiumAccess({'plan': 'lifetime'}), true);
      expect(hasPremiumAccess({'plan': 'lifetimefree'}), true);
    });

    test('active trial grants access until trial_end', () {
      final future = DateTime.now().add(const Duration(days: 10)).toIso8601String();
      expect(hasPremiumAccess({'plan': 'trial', 'trial_end': future}), true);
      final past = DateTime.now().subtract(const Duration(days: 10)).toIso8601String();
      expect(hasPremiumAccess({'plan': 'trial', 'trial_end': past}), false);
    });

    test('free and null users have no access', () {
      expect(hasPremiumAccess(null), false);
      expect(hasPremiumAccess({'plan': 'free'}), false);
    });

    test('paid plan detection', () {
      expect(isPaidPlan({'plan': 'yearly'}), true);
      expect(isPaidPlan({'plan': 'lifetimefree'}), true);
      expect(isPaidPlan({'plan': 'trial'}), false);
    });
  });

  group('apiErrorMessage', () {
    DioException err(int code, Object data) {
      final req = RequestOptions(path: '/x');
      return DioException(requestOptions: req, response: Response(requestOptions: req, statusCode: code, data: data));
    }

    test('null error (client-side validation) returns the fallback instead of throwing', () {
      expect(apiErrorMessage(null, fallback: 'Enter a valid amount'), 'Enter a valid amount');
    });
    test('string detail is shown as-is', () {
      expect(apiErrorMessage(err(400, {'detail': 'Category already exists'})), 'Category already exists');
    });
    test('FastAPI 422 list detail shows the first readable message', () {
      final e = err(422, {
        'detail': [
          {'loc': ['body', 'name'], 'msg': 'Value error, Name cannot be blank', 'type': 'value_error'}
        ]
      });
      expect(apiErrorMessage(e), 'Name cannot be blank');
    });
  });

  test('niceAxisMax rounds chart bounds to round numbers', () {
    expect(niceAxisMax(56300), 60000);
    expect(niceAxisMax(1100), 1500);
    expect(niceAxisMax(0), 0);
  });

  test('amountInputText drops trailing .0 and keeps paise', () {
    expect(amountInputText(12000.0), '12000');
    expect(amountInputText(1500.5), '1500.5');
    expect(amountInputText(349.75), '349.75');
    expect(amountInputText(98765432.99), '98765432.99');
    expect(amountInputText(null), '');
  });

  test('planExpiry is unambiguous', () {
    expect(planExpiry({'plan': 'trial', 'trial_end': '2027-06-05T10:00:00'}), '05 Jun 2027');
    expect(planExpiry({'plan': 'lifetime'}), 'Lifetime');
    expect(planExpiry(null), 'Never');
  });

  test('trialDaysRemaining: fresh 180-day trial shows 180, not 181', () {
    final end = DateTime.now().add(const Duration(days: 180)).toIso8601String();
    expect(trialDaysRemaining({'trial_end': end}), 180);
    final lastHours = DateTime.now().add(const Duration(hours: 3)).toIso8601String();
    expect(trialDaysRemaining({'trial_end': lastHours}), 1);
    final past = DateTime.now().subtract(const Duration(hours: 1)).toIso8601String();
    expect(trialDaysRemaining({'trial_end': past}), 0);
  });

  group('sign-up validation (parity with web Register.jsx)', () {
    String? check({String first = 'Asha', String pw = 'secret1', String confirm = 'secret1', bool terms = true}) =>
        validateSignUp(firstName: first, password: pw, confirmPassword: confirm, agreedToTerms: terms);

    test('valid form passes', () => expect(check(), isNull));
    test('first name required', () => expect(check(first: '  '), 'Enter your first name.'));
    test('passwords must match', () => expect(check(confirm: 'other'), 'Passwords do not match.'));
    test('terms must be accepted', () => expect(check(terms: false), contains('Terms')));
  });

  testWidgets('sign-up mode shows name, confirm-password and terms fields', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: LoginScreen())));
    expect(find.byKey(const Key('signup-first-name')), findsNothing);
    await tester.ensureVisible(find.text("Don't have an account? Sign up"));
    await tester.tap(find.text("Don't have an account? Sign up"));
    await tester.pumpAndSettle();
    for (final k in ['signup-first-name', 'signup-last-name', 'signup-confirm-password', 'signup-terms']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
  });

  group('form sheet scrim tap', () {
    Future<void> openSheet(WidgetTester tester, bool Function() dirty) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => LuxuryBottomSheet(
                hasUnsavedChanges: dirty,
                child: const Text('SHEET'),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20)); // scrim
      await tester.pumpAndSettle();
    }

    testWidgets('closes an untouched sheet', (tester) async {
      await openSheet(tester, () => false);
      expect(find.text('SHEET'), findsNothing);
    });

    testWidgets('asks before discarding a half-filled sheet', (tester) async {
      await openSheet(tester, () => true);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('SHEET'), findsOneWidget);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('SHEET'), findsNothing);
    });
  });
}
