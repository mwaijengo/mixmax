/// Swahili date/number helpers.
class Fmt {
  static const _months = ['Jan', 'Feb', 'Mac', 'Apr', 'Mei', 'Jun', 'Jul', 'Ago', 'Sep', 'Okt', 'Nov', 'Des'];
  // DateTime.weekday: 1 = Monday
  static const _days = ['Jumatatu', 'Jumanne', 'Jumatano', 'Alhamisi', 'Ijumaa', 'Jumamosi', 'Jumapili'];

  static String money(int amount) {
    final s = amount.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String two(int n) => n.toString().padLeft(2, '0');

  static String time(DateTime d) {
    final l = d.toLocal();
    return '${two(l.hour)}:${two(l.minute)}';
  }

  /// "11 Des"
  static String dayMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  /// "17 Des 2026"
  static String date(DateTime d) {
    final l = d.toLocal();
    return '${l.day} ${_months[l.month - 1]} ${l.year}';
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// "Leo", "Kesho" or weekday name.
  static String relativeDay(DateTime d) {
    final today = _dateOnly(DateTime.now());
    final diff = _dateOnly(d.toLocal()).difference(today).inDays;
    if (diff == 0) return 'Leo';
    if (diff == 1) return 'Kesho';
    if (diff == -1) return 'Jana';
    return _days[d.toLocal().weekday - 1];
  }

  /// Parses "YYYY-MM-DD" as a local calendar date.
  static DateTime parseDay(String ymd) {
    final p = ymd.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  static String clock(Duration d) {
    // Up to 2h show total minutes ("90:00", like a match clock); longer shows h:mm:ss.
    final s = d.inSeconds.remainder(60);
    if (d.inHours < 2) return '${two(d.inMinutes)}:${two(s)}';
    return '${d.inHours}:${two(d.inMinutes.remainder(60))}:${two(s)}';
  }

  /// Compares semantic versions "1.2.3". Returns <0 if a<b.
  static int compareVersions(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x - y;
    }
    return 0;
  }
}
