abstract final class Validators {
  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? email(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Email is required';
    if (!_email.hasMatch(s)) return 'Enter a valid email address';
    return null;
  }

  static String? password(String? v) {
    final s = v ?? '';
    if (s.isEmpty) return 'Password is required';
    if (s.length < 8) return 'Use at least 8 characters';
    if (!RegExp(r'[A-Za-z]').hasMatch(s) || !RegExp(r'\d').hasMatch(s)) {
      return 'Include at least one letter and one number';
    }
    return null;
  }

  static String? loginPassword(String? v) => (v == null || v.isEmpty) ? 'Password is required' : null;

  static String? Function(String?) required(String label, {int min = 1, int max = 200}) {
    return (v) {
      final s = v?.trim() ?? '';
      if (s.isEmpty) return '$label is required';
      if (s.length < min) return '$label is too short';
      if (s.length > max) return '$label is too long (max $max)';
      return null;
    };
  }

  static String? Function(String?) optional({int max = 500}) {
    return (v) => (v != null && v.trim().length > max) ? 'Too long (max $max)' : null;
  }

  static String? inviteCode(String? v) {
    final s = (v ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (s.isEmpty) return 'Enter the invitation code';
    if (s.length < 6 || s.length > 12) return 'Codes are 8 characters long';
    return null;
  }

  static String? Function(String?) confirm(String Function() other) {
    return (v) => v != other() ? 'Passwords do not match' : null;
  }
}
