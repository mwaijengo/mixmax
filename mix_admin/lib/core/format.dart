class Fmt {
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String money(num n) {
    final s = n.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String tzs(num n) => 'TSh ${money(n)}';

  /// 1.2K / 3.4M style for tight spaces.
  static String compact(num n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(n >= 10000000 ? 0 : 1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}K';
    return n.round().toString();
  }

  /// Parses ISO / SQLite UTC timestamps into local time.
  static DateTime? parse(dynamic v) {
    if (v == null) return null;
    var s = v.toString().trim();
    if (s.isEmpty) return null;
    if (!s.contains('T')) s = s.replaceFirst(' ', 'T');
    if (!s.endsWith('Z') && !RegExp(r'[+-]\d\d:?\d\d$').hasMatch(s)) s += 'Z';
    return DateTime.tryParse(s)?.toLocal();
  }

  static String two(int n) => n.toString().padLeft(2, '0');

  static String time(DateTime d) => '${two(d.hour)}:${two(d.minute)}';

  static String date(dynamic v) {
    final d = parse(v);
    if (d == null) return '-';
    return '${d.day} ${_months[d.month - 1]} ${d.year}';
  }

  static String dateTime(dynamic v) {
    final d = parse(v);
    if (d == null) return '-';
    return '${d.day} ${_months[d.month - 1]}, ${time(d)}';
  }

  static String ago(dynamic v) {
    final d = parse(v);
    if (d == null) return '-';
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 30) return '${diff.inDays}d ago';
    return date(v);
  }

  static String shortDay(String ymd) {
    final p = ymd.split('-');
    if (p.length != 3) return ymd;
    return '${int.tryParse(p[2]) ?? p[2]} ${_months[(int.tryParse(p[1]) ?? 1) - 1]}';
  }

  static String slug(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
}
