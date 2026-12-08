import 'package:intl/intl.dart';

/// Premium-access rules. Mirrors backend `subscriptions/checker.py`
/// and web `lib/premium.js`.
bool hasPremiumAccess(Map<String, dynamic>? user) {
  if (user == null) return false;
  final plan = user['plan'];

  if (plan == 'lifetime' || plan == 'lifetimefree') return true;

  if (plan == 'trial') {
    final end = user['trial_end'];
    if (end != null) {
      final dt = DateTime.tryParse(end.toString());
      if (dt != null && dt.isAfter(DateTime.now())) return true;
    }
  }

  if (user['subscription_status'] == 'active' ||
      user['subscription_status'] == 'cancelled') {
    final exp = user['subscription_expiry'];
    if (exp != null) {
      final dt = DateTime.tryParse(exp.toString());
      if (dt != null && dt.isAfter(DateTime.now())) return true;
    }
  }

  return false;
}

String planLabel(Map<String, dynamic>? user) {
  if (user == null) return 'FREE';
  final plan = user['plan']?.toString() ?? 'free';
  if (plan == 'lifetime' || plan == 'lifetimefree') return 'LIFETIME';
  if (plan == 'trial' && hasPremiumAccess(user)) return 'TRIAL';
  if (plan == 'monthly' || plan == 'yearly') return plan.toUpperCase();
  return 'FREE';
}

/// True for paid or lifetime plans (monthly, yearly, lifetime, lifetimefree).
bool isPaidPlan(Map<String, dynamic>? user) {
  if (user == null) return false;
  const paid = ['monthly', 'yearly', 'lifetime', 'lifetimefree'];
  return paid.contains(user['plan']);
}

/// True when the user has premium access via an active trial (not paid).
bool isTrialActive(Map<String, dynamic>? user) {
  return hasPremiumAccess(user) && !isPaidPlan(user);
}

/// Days left on an active trial (0 if none/expired). Use alongside
/// [isTrialActive] to decide whether this is meaningful to show.
int trialDaysRemaining(Map<String, dynamic>? user) {
  if (user == null) return 0;
  final end = user['trial_end'];
  if (end == null) return 0;
  final dt = DateTime.tryParse(end.toString());
  if (dt == null) return 0;
  // Round the exact remaining time up: a fresh 180-day trial shows 180 (the old
  // `inDays + 1` showed 181), and the last partial day still shows 1.
  final secs = dt.difference(DateTime.now()).inSeconds;
  return secs > 0 ? (secs / 86400).ceil() : 0;
}

/// The effective expiry date for the user's current access, if any.
String planExpiry(Map<String, dynamic>? user) {
  if (user == null) return 'Never';
  final plan = user['plan'];
  if (plan == 'lifetime' || plan == 'lifetimefree') return 'Lifetime';

  final expiry = user['subscription_expiry'] ?? user['trial_end'];
  if (expiry == null) return 'Never';
  final dt = DateTime.tryParse(expiry.toString());
  if (dt == null) return 'Never';
  // Unambiguous and in the user's timezone (5/6/2027 reads as 6 May to some users).
  return DateFormat('dd MMM yyyy').format(dt.toLocal());
}
